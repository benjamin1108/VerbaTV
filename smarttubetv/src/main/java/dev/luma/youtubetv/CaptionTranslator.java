package dev.luma.youtubetv;

import android.content.Context;
import org.json.JSONObject;
import java.io.File;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.logging.Logger;

/** 按播放器时钟安排请求。每个时间片只有一个写入者，读取字幕不等待网络或磁盘。 */
public final class CaptionTranslator implements AutoCloseable {
    private static final Logger LOG = Logger.getLogger("VerbaCaptions");
    private static final long HALF_HOUR = 30 * 60 * 1000L;
    private static final long START_INTERVAL = 2000;
    private static final int PARALLEL = 6;
    private static final long LANDING_MS = 150, FIRST_DRAFT_MS = 750, OPENING_MAX_MS = 1000, OPENING_READ_MS = 1200;
    // Upper bound for serialized transcript construction on TV. Not a model token limit.
    private static final int MAX_CONTEXT_CHARS = 2_000_000;
    static final int REVIEW_BATCH = 24;
    private static final int LOCAL_DRAFT_BATCH = 96;

    public static final class Frame {
        public final String source, translation, status;
        public final int translatedCount, totalCount;

        private Frame(String source, String translation, String status, int translatedCount, int totalCount) {
            this.source = source;
            this.translation = translation;
            this.status = status;
            this.translatedCount = translatedCount;
            this.totalCount = totalCount;
        }
    }

    private static final Frame EMPTY = new Frame("", "", "", 0, 0);
    private final ExecutorService workers = Executors.newFixedThreadPool(PARALLEL);
    private final ExecutorService closer = Executors.newSingleThreadExecutor();
    private final File directory;
    private final CaptionReviewQueue backgroundQueue;
    private Track track;
    private boolean paused, closed;

    public CaptionTranslator(Context context) {
        this(new File(context.getCacheDir(), "ai-captions"), CaptionReviewQueue.shared(context));
    }
    CaptionTranslator(File directory) { this(directory, null); }
    CaptionTranslator(File directory, CaptionReviewQueue backgroundQueue) {
        this.directory = directory;
        this.backgroundQueue = backgroundQueue;
    }

    public synchronized void setTrack(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
                                      long durationMs) {
        setTrack(video, kind, cues, settings, durationMs, null);
    }

    synchronized void setTrack(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
                              long durationMs, List<CaptionCue> traceSource) {
        setTrack(video, kind, cues, settings, durationMs, traceSource, null);
    }

    synchronized void setTrack(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
                               long durationMs, List<CaptionCue> traceSource, String title) {
        setTrack(video, kind, cues, settings, durationMs, traceSource, title, null);
    }

    synchronized void setTrack(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
                               long durationMs, List<CaptionCue> traceSource, String title, String channel) {
        Track departing = track;
        if (departing != null) {
            cancelAll(departing);
            if (departing.draftRequests + departing.reviewRequests > 0) {
                LOG.info("stage=usage durationMs=" + departing.durationMs + " drafts=" + departing.draftRequests
                        + " reviews=" + departing.reviewRequests + " reviewTargets=" + departing.reviewTargets
                        + " failedRows=" + departing.reviewFailures + " approved=" + departing.reviewed);
            }
        }
        track = null;
        if (closed || cues == null || settings == null) {
            syncBackgroundPriority();
            if (!closed) handoffToBackground(departing);
            return;
        }
        Track t = track = new Track(cues, settings, durationMs, title, kind, video, channel);
        syncBackgroundPriority();
        if (departing != null && !video.equals(departing.video)) {
            handoffToBackground(departing);
        }
        if (!t.enabled || t.pending.isEmpty()) return;
        workers.execute(() -> {
            if (traceSource != null) t.trace = CaptionAudit.openTrace();
            CaptionCache cache = CaptionCache.open(directory, video, kind, settings, t.cues);
            String[] saved = cache.read(t.cues.size());
            synchronized (this) {
                if (track != t) return;
                for (int i = 0; i < saved.length; i++) {
                    if (saved[i] != null && t.pending.get(i)) {
                        t.cached.set(i);
                        t.store(i, saved[i]);
                    }
                }
                t.cache = cache;
            }
            if (!settings.reviewEnabled || t.sparse) {
                if (t.trace != null) {
                    t.trace.source(settings, traceSource);
                    t.trace.cache(settings, t.cues, saved, t.proofs);
                }
                // The first player tick often arrives during this disk read.
                // Use its actual position as soon as the cache is ready. Never
                // guess a position for a track that has not been opened yet.
                synchronized (this) {
                    if (track == t && !paused && t.lastPosition >= 0 && t.running == 0
                            && t.draftRequests == 0 && !t.pending.isEmpty()) update(t.lastPosition);
                }
                return;
            }
            CaptionCache proofCache = CaptionCache.open(directory, video, kind, settings, t.cues, true);
            CaptionReview.Group[] proofs = new CaptionReview.Group[saved.length];
            BitSet occupied = new BitSet();
            List<CaptionReview.Group> records = proofCache.readProofs(saved);
            // Newest complete record wins. Never partially restore overlapping groups.
            for (int i = records.size() - 1; i >= 0; i--) {
                CaptionReview.Group g = records.get(i);
                int overlap = occupied.nextSetBit(g.first);
                if (overlap >= 0 && overlap <= g.last) continue;
                CaptionReview.Check result = CaptionReview.checkGroup(t.cues, saved, g, settings.targetLanguage, 1, null);
                if (result.text == null) continue;
                java.util.Arrays.fill(proofs, g.first, g.last + 1, g);
                occupied.set(g.first, g.last + 1);
            }
            if (t.trace != null) {
                t.trace.source(settings, traceSource);
                t.trace.cache(settings, t.cues, saved, proofs);
            }
            synchronized (this) {
                if (track != t) return;
                for (int i = 0; i < proofs.length; i++) {
                    CaptionReview.Group g = proofs[i];
                    if (g == null || i != g.first) continue;
                    t.proofCached.set(g.first, g.last + 1);
                    t.approve(g);
                }
                t.proofCache = proofCache;
                if (t.reviewable.isEmpty() && t.pending.isEmpty()) return;
            }
            t.glossary = CaptionReview.glossary(t.cues);
        });
    }

    synchronized Frame displayAt(long positionMs) {
        return displayAt(positionMs, 1, null);
    }

    synchronized Frame displayAt(long positionMs, float speed, CaptionRhythm.Layout layout) {
        return displayAt(positionMs, speed, layout, false);
    }

    synchronized Frame displayAt(long positionMs, float speed, CaptionRhythm.Layout layout, boolean preroll) {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        t.speed = speed > 0 && speed <= 8 ? speed : 1;
        Frame latest = update(positionMs);
        // Buffering can last seconds after the track loads. The first display
        // opportunity is the first active cue, not the creation of this track.
        if (preroll && t.firstDeadline == 0) return EMPTY;
        if ((t.firstDeadline == 0 && t.active >= 0) || (t.window.jumped(positionMs) && !t.landing)) {
            t.firstPair = t.firstDeadline == 0 && t.active == 0 && !t.window.jumped(positionMs);
            t.firstDeadline = t.active < 0 ? 0 : now() + LANDING_MS;
            t.landing = true;
            t.shown = null;
            t.screens.reset();
        }
        // A ready draft needs no delay. Only sources still waiting for a draft or
        // a local review read are eligible, and never after committing a screen.
        boolean readingReview = t.settings.reviewEnabled && t.active >= 0 && t.cached.get(t.active)
                && (t.sparse ? t.pending.isEmpty() && !t.patchChecked && !t.reviewStopped : t.proofCache == null);
        if (t.enabled && t.active >= 0 && t.proofs[t.active] == null
                && (now() < t.firstDeadline || t.awaitFirstPair(positionMs))
                && (latest.translation.isEmpty() || readingReview)
                && t.cues.get(t.active).endMs - positionMs > 400 && (!t.window.started() || t.landing)) return EMPTY;
        t.firstPair = t.landing = false;
        CaptionWindow.Line line = t.window.at(positionMs, t.active, t.preceding, t.translations,
                t.cached, t.proofs, t.proofCached, t.speed, layout);
        if (t.sparse) line = t.screens.present(line, t.changes, t.translations, t.patchCached);
        if (line != null && line.reviewed && !line.text.isEmpty()) {
            boolean merged = !t.sparse && t.proofs[line.index].last > t.proofs[line.index].first;
            if (!t.reviewShown || merged && !t.mergeShown) {
                LOG.info("stage=screen reviewed=true merged=" + merged + " cached=" + line.cached
                        + " first=" + line.index + " last=" + line.last + " positionMs=" + positionMs
                        + " startMs=" + line.cue.startMs + " endMs=" + line.cue.endMs);
                t.reviewShown = true;
                t.mergeShown |= merged;
            }
        }
        t.shown = line;
        syncBackgroundPriority();
        return new Frame(line == null ? "" : line.cue.text, line == null ? "" : line.text,
                latest.status, latest.translatedCount, latest.totalCount);
    }

    synchronized long nextWakeMs(long positionMs, float speed, boolean playing) {
        if (!playing || positionMs < 0) return 100L;
        Track t = track;
        if (t == null || t.cues.isEmpty()) return 100L;
        float rate = speed > 0 && speed <= 8 ? speed : 1f;
        long nearestMediaMs = Long.MAX_VALUE;
        if (t.shown != null && t.shown.cue.endMs > positionMs) {
            nearestMediaMs = Math.min(nearestMediaMs, t.shown.cue.endMs - positionMs);
        }
        int following = t.firstStartingAfter(positionMs);
        if (following < t.cues.size()) {
            long toStart = t.cues.get(following).startMs - positionMs;
            if (toStart > 0) nearestMediaMs = Math.min(nearestMediaMs, toStart);
        }
        if (t.active >= 0 && t.cues.get(t.active).endMs > positionMs) {
            nearestMediaMs = Math.min(nearestMediaMs, t.cues.get(t.active).endMs - positionMs);
        }
        long delay = 40L;
        if (nearestMediaMs < Long.MAX_VALUE) {
            long wallMs = Math.round(nearestMediaMs / rate);
            delay = Math.min(delay, Math.max(8L, wallMs));
        }
        if (t.firstDeadline > 0) {
            long toDeadline = t.firstDeadline - now();
            if (toDeadline > 0) delay = Math.min(delay, Math.max(8L, toDeadline));
        }
        return Math.max(8L, Math.min(100L, delay));
    }

    private void syncBackgroundPriority() {
        if (backgroundQueue == null) return;
        Track t = track;
        if (t == null || !t.enabled || paused || t.stopped || t.credentialsRejected) {
            backgroundQueue.setForegroundState(t == null ? "" : t.settings.accountId, "", false);
            return;
        }
        boolean busy = !t.pending.isEmpty() || t.running > 0 || (t.sparse && t.changes == null && !t.reviewStopped)
                || (!t.sparse && t.settings.reviewEnabled && !t.reviewable.isEmpty() && !t.reviewStopped);
        backgroundQueue.setForegroundState(t.settings.accountId, t.video, busy);
    }

    private void handoffToBackground(Track t) {
        if (backgroundQueue == null || t == null || !t.enabled || !t.sparse || t.tooLong > 0
                || t.changes != null || t.reviewStopped || t.stopped || t.credentialsRejected) return;
        if (t.video == null || t.video.isEmpty() || t.cues.isEmpty()) return;
        backgroundQueue.enqueue(new CaptionReviewQueue.Job(t.video, t.kind, t.cues, t.settings, t.title, t.channel));
    }

    // 播放器在暂停播放时也每 100 ms 调用；按单调时钟错开发送，与上一段何时返回无关。
    synchronized Frame update(long positionMs) {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        int following = t.firstStartingAfter(positionMs);
        int current = following - 1;
        while (current >= 0 && t.prefixEnd[current] > positionMs && t.cues.get(current).endMs <= positionMs) current--;
        if (current >= 0 && t.cues.get(current).endMs <= positionMs) current = -1;
        t.active = current;
        t.preceding = following - 1;
        int priority = current >= 0 ? current : Math.min(following, t.cues.size()-1);
        boolean seek = t.lastPosition >= 0 && (positionMs < t.lastPosition-150 || positionMs > t.lastPosition+1500);
        if (seek) {
            t.urgent = true;
            if (!t.sparse && t.review != null && !t.reviewIds.get(priority)) cancelReview(t);
        }
        if (!paused && t.cache != null && !t.stopped && now() >= t.cooldown) {
            if (t.settings.superseded()) pause();
            else {
                int missing = t.pending.nextSetBit(priority);
                boolean urgent = t.urgent && missing >= 0 && missing <= priority+3;
                if (!t.pending.isEmpty() && (urgent || now() >= t.nextStart)) {
                    schedule(t, urgent ? missing : priority, urgent);
                }
                t.urgent = false;
                if (t.sparse) schedulePatch(t);
                else if (t.settings.reviewEnabled) scheduleReview(t, priority, positionMs);
            }
        }
        t.lastPosition = positionMs;
        syncBackgroundPriority();
        String translated = current < 0 ? null : t.translations[current];
        return new Frame(current < 0 ? "" : t.cues.get(current).text, translated == null ? "" : translated,
                t.status(), t.completed, t.cues.size());
    }

    private void schedule(Track t, int priority, boolean seek) {
        int start = 0;
        while (t.segments.get(start).end <= priority) start++;
        Segment current = t.segments.get(start);
        if (seek && t.pending.get(priority) && !t.provisional.get(priority)) {
            if (current.client != null && current.next != priority) cancel(t, current);
            if (current.client == null && t.running == PARALLEL) {
                for (int n = t.segments.size() - 1; n > 0; n--) {
                    Segment other = t.segments.get((start + n) % t.segments.size());
                    if (other.client != null) { cancel(t, other); break; }
                }
            }
        }
        long time = now();
        if (!seek && time < t.nextStart || t.running >= PARALLEL) return;
        for (int n = 0; n < (seek ? 1 : t.segments.size()); n++) {
            Segment part = t.segments.get((start + n) % t.segments.size());
            if (part.client != null || part.stopped || time < part.retryAt) continue;
            int low = t.pending.nextSetBit(part.start);
            if (low < 0 || low >= part.end) continue;
            int from = part == current ? t.pending.nextSetBit(priority) : low;
            int first = from < 0 || from >= part.end ? low : from;
            BitSet ids = (BitSet) t.pending.clone();
            ids.clear(0, part.start);
            if (ids.length() > part.end) ids.clear(part.end, ids.length());
            boolean local = seek || t.longContext || part.local;
            if (local) {
                ids.clear(0, first);
                int limit = Math.min(part.end, first + Math.min(seek ? 4 : LOCAL_DRAFT_BATCH, part.limit));
                if (ids.length() > limit) ids.clear(limit, ids.length());
            } else if (low < first && part.end - first <= REVIEW_BATCH) {
                // 片尾只有少量台词时，避免模型在同一批次里把片头译文串到末尾。仍提供完整上下文。
                ids.clear(0, first);
            }
            if (part.separate.get(first)) ids.clear(first+1,ids.length());
            else ids.andNot(part.separate);
            TranslationService client = part.client = new TranslationService(t.cues, part.checklist);
            part.next = first;
            part.waitSince = time;
            t.running++;
            if (t.draftRequests++ == 0) t.firstRequest = time;
            t.nextStart = time + START_INTERVAL;
            workers.execute(() -> translate(t, part, client, ids, first, local, seek));
            return;
        }
    }

    private void translate(Track t, Segment part, TranslationService client, BitSet ids, int first,
                           boolean local, boolean urgent) {
        long started = now();
        int[] count = {0};
        IOException failure = null;
        if (t.trace != null) client.trace = new CaptionAudit.Exchange();
        BitSet missing = t.trace == null ? null : (BitSet) ids.clone();
        try {
            int around = urgent ? 3 : 12;
            String source = local ? t.excerpt(Math.max(0, first - around),
                    Math.min(t.cues.size(), ids.length() + around)) : t.transcript();
            LOG.info("stage=stream first=" + first + " count=" + ids.cardinality() + " local=" + local + " urgent=" + urgent);
            client.preview = (id, text) -> {
                synchronized (this) {
                    if (track != t || part.client != client || t.settings.superseded()) throw new InterruptedIOException();
                    t.translations[id] = text;
                    t.provisional.set(id);
                    part.waitSince = now();
                }
            };
            client.stream(t.settings, source, ids, first, (id, text) -> {
                synchronized (this) {
                    if (track != t || part.client != client) throw new InterruptedIOException();
                    t.store(id, text);
                    part.waitSince = now();
                    if (count[0] == 0) LOG.info("stage=draft firstMs=" + (now() - started) + " urgent=" + urgent);
                    count[0]++;
                    part.next = t.pending.nextSetBit(id + 1);
                    part.failures = 0;
                    part.error = "";
                }
                t.cache.append(id, text);
                if (client.trace != null) {
                    client.trace.row(id, 1, text, "draft", text);
                    missing.clear(id);
                }
            });
        } catch (IOException e) {
            failure = e;
        } catch (RuntimeException unexpected) {
            failure = new IOException("字幕服务暂不可用。");
        }
        long retryMs = 0;
        boolean cancelled;
        synchronized (this) {
            cancelled = track != t || part.client != client;
            if (!cancelled) {
                t.clearPreviews(part);
                part.client = null;
                t.running--;
                if (client.needsDraftChecklist) {
                    part.checklist = true;
                    part.local = true;
                    part.limit = Math.min(part.limit, DraftSequence.CHECKLIST_SIZE);
                }
                if (client.separate != null && !client.separate.isEmpty()) {
                    part.separate.or(client.separate);
                    t.nextStart = 0;
                } else if (failure != null) failed(t, part, failure, count[0] > 0, local);
                else if (urgent) t.nextStart = 0;
                retryMs = part.stopped || t.stopped ? 0 : Math.max(0, part.retryAt - now());
            }
        }
        if (t.trace != null) t.trace.batch(t.settings, "draft", client.trace, missing,
                cancelled ? "cancelled" : failure == null ? "" : failure.getClass().getSimpleName(), now() - started, retryMs);
        if (cancelled) return;
        LOG.info("stage=draft-end count=" + count[0] + " elapsedMs=" + (now() - started));
        if (failure != null) {
            int status = failure instanceof TranslationService.HttpError ? ((TranslationService.HttpError) failure).statusCode : 0;
            CaptionAudit.write(t.settings, ids.cardinality(), count[0], status, now() - started,
                    failure.getClass().getSimpleName());
        }
    }

    private void failed(Track t, Segment part, IOException failure, boolean progress, boolean local) {
        part.error = "部分字幕尚未返回。";
        part.httpCode = failure instanceof TranslationService.HttpError
                ? ((TranslationService.HttpError) failure).statusCode : 0;
        if (progress && part.httpCode == 0) return;
        part.failures++;
        long delay = START_INTERVAL << Math.min(part.failures - 1, 5);
        if (failure instanceof TranslationSettings.AccountChanged) {
            t.stopped = true;
        } else if (failure instanceof TranslationService.HttpError) {
            TranslationService.HttpError http = (TranslationService.HttpError) failure;
            int code = http.statusCode;
            if (code == 401 || code == 403) t.stopped = t.credentialsRejected = true;
            else if (code == 429) {
                delay = Math.max(30000, http.retryAfterSeconds * 1000L);
                t.cooldown = Math.max(t.cooldown, now() + delay);
            } else if ((code == 400 || code == 413) && (!local || part.limit > 1)) {
                part.local = true;
                part.limit = Math.max(1, Math.min(LOCAL_DRAFT_BATCH, part.limit) / 2);
            } else if (code < 500 && code != 408) t.stopped = true;
        }
        if (t.stopped) cancelAll(t);
        part.stopped = part.failures >= 5;
        part.retryAt = now() + delay;
    }

    // A complete bilingual snapshot is immutable once every draft writer has returned.
    // Seeking changes only which line is displayed, not the input to this single review.
    private void schedulePatch(Track t) {
        if (!t.pending.isEmpty() || t.running != 0 || t.changes != null || t.reviewStopped) return;
        if (t.tooLong > 0 || t.completed != t.cues.size()) {
            t.reviewStopped = true;
            t.rejected = t.completed;
            t.reviewError = "初翻不完整，保留已有字幕";
            return;
        }
        t.reviewWaitSince = now();
        TranslationService client = t.review = new TranslationService();
        t.running++;
        workers.execute(() -> patch(t, client));
    }

    private void patch(Track t, TranslationService client) {
        long started = now();
        CaptionPatch.Result result = null;
        boolean cached = false, saved = true;
        String reason = "", message = "精校结果未通过校验，保留初翻";
        CaptionPatchStore store = null;
        try {
            t.settings.requireCurrent();
            CaptionPatch plan = CaptionPatch.create(t.cues, t.translations, t.settings.targetLanguage, t.title, t.channel);
            store = new CaptionPatchStore(directory, t.video, t.kind, t.settings, plan);
            result = store.load();
            cached = result != null;
            if (!cached) {
                synchronized (this) {
                    if (track != t || t.review != client) return;
                    t.patchChecked = true;
                    t.reviewRequests++;
                    t.reviewTargets += t.cues.size();
                }
                if (t.trace != null) client.trace = new CaptionAudit.Exchange();
                result = client.patch(t.settings, plan);
                t.settings.requireCurrent();
                synchronized (this) {
                    if (track != t || t.review != client) return;
                }
                // The worker persists a complete, revision-bound record before
                // publishing completion. Immediate re-entry must see the same revision.
                saved = store.save(result);
            }
            t.settings.requireCurrent();
        } catch (CaptionPatch.Invalid rejected) {
            reason = rejected.reason;
            if ("context".equals(reason)) message = "全片超过精校容量，保留初翻";
        } catch (TranslationService.HttpError error) {
            reason = "http_" + error.statusCode;
            message = failureLabel("精校", error.statusCode) + "，保留初翻";
        } catch (IOException | RuntimeException error) {
            reason = error.getClass().getSimpleName();
            message = "精校中断，保留初翻";
        }
        boolean cancelled;
        synchronized (this) {
            cancelled = track != t || t.review != client;
            if (!cancelled) {
                t.running--;
                t.review = null;
                t.reviewRequests += client.localizedCalls;
                if (t.settings.superseded()) cancelled = true;
                else if (result != null && reason.isEmpty()) {
                    t.changes = result;
                    t.patchCached = cached;
                    t.patchChecked = true;
                    t.reviewed = t.completed;
                } else {
                    t.reviewError = message;
                    t.reviewStopped = true;
                    t.rejected = t.completed;
                    t.reviewFailures++;
                }
            }
        }
        if (cancelled) reason = "cancelled";
        if (t.trace != null) {
            if (client.trace == null) client.trace = new CaptionAudit.Exchange();
            for (int i=0;i<client.earlier.size();i++) {
                CaptionAudit.Exchange part = client.earlier.get(i);
                long end = (i+1 < client.earlier.size() ? client.earlier.get(i+1) : client.trace).started;
                t.trace.batch(t.settings,i==0?"diagnosis":"candidate",part,new BitSet(),part.retryReason,end-part.started,0);
            }
            t.trace.batch(t.settings, cached ? "patch-cache" : "patch", client.trace,
                    new BitSet(), reason, Math.max(0,System.currentTimeMillis()-client.trace.started), 0);
            t.trace.decision(t.settings,result,cached,saved,reason);
        }
        LOG.info("stage=patch count=" + t.cues.size() + " cached=" + cached
                + " changes=" + (reason.isEmpty() ? result.count : 0) + " saved=" + saved
                + " reason=" + reason + " elapsedMs=" + (now()-started));
    }

    private void scheduleReview(Track t, int priority, long position) {
        long time = now();
        if (t.proofCache == null || t.review != null || t.reviewable.isEmpty() || time < t.reviewAfter
                || t.running >= PARALLEL || t.glossary == null || t.reviewStopped) return;
        int lead = t.ahead(position);
        int first = t.reviewable.nextSetBit(priority);
        boolean nearby = first >= 0 && t.cues.get(first).startMs - position <= (lead + 8000) * t.speed;
        if (!nearby && lead < 30000 && !t.pending.isEmpty()) return;
        if (first < 0 || !nearby) first = t.reviewable.nextSetBit(0);
        if (!t.pending.isEmpty() && (t.pending.get(priority) || lead >= 8000 && t.running >= PARALLEL-1)) return;
        BitSet ids = new BitSet();
        // 连续错位时最后一次单独重译，避免同一批的相邻两行反复互换数字或译文。
        boolean isolate = t.attempts[first] >= 2 && t.reasons[first] != null
                && t.reviewable.get(first+1) && t.reasons[first+1] != null
                && !t.reviewable.get(first+2) && !SpeechCues.endsSentence(t.cues.get(first).text)
                && !t.cues.get(first+1).breakBefore;
        int limit = Math.min(t.cues.size(), first + (isolate ? 1 : REVIEW_BATCH));
        for (int i = first; i < limit; i++) {
            if (t.pending.get(i)) break;
            if (t.reviewable.get(i)) ids.set(i);
        }
        // Give a live stream a short chance to fill a batch instead of resending the full
        // transcript for every few IDs. A stalled draft must not hold up ready subtitles.
        if (ids.length() < limit && t.pending.get(ids.length())) {
            if (t.collectFrom != first) {
                t.collectFrom = first;
                t.collectUntil = time + START_INTERVAL;
            }
            if (time < t.collectUntil) return;
        }
        t.collectFrom = -1;
        TranslationService client = t.review = new TranslationService(t.cues);
        t.reviewIds = ids;
        t.reviewWaitSince = time;
        t.reviewRows = 0;
        t.running++;
        t.reviewRequests++;
        t.reviewTargets += ids.cardinality();
        t.reviewAfter = time + START_INTERVAL;
        float speed = t.speed;
        boolean local = t.reviewLocal;
        workers.execute(() -> review(t, client, ids, speed, local));
    }

    // Counts and elapsed times only. No raw subtitles, prompts or model responses in ordinary logs.
    private static final class ReviewStats {
        final java.util.Map<String, Integer> rejected = new java.util.LinkedHashMap<>();
        long firstRowMs = -1, firstApprovedMs = -1;
        int merged;

        void record(String reason, int count) {
            Integer old = rejected.get(reason);
            rejected.put(reason, (old == null ? 0 : old) + count);
        }
    }

    private void review(Track t, TranslationService client, BitSet ids, float speed, boolean local) {
        long started = now();
        int first = ids.nextSetBit(0);
        BitSet missing = (BitSet) ids.clone();
        int code = 0;
        long delay = START_INTERVAL;
        String error = "";
        ReviewStats stats = new ReviewStats();
        if (t.trace != null) client.trace = new CaptionAudit.Exchange();
        try {
            String source = local ? t.excerpt(Math.max(0, first - REVIEW_BATCH),
                    Math.min(t.cues.size(), ids.length() + REVIEW_BATCH)) : t.transcript();
            CaptionReview.Request request = CaptionReview.context(source, t.cues, t.translations, t.proofs,
                    t.glossary, ids, speed, t.reasons);
            client.review(t.settings, request.data, ids, (id, last, text) -> {
                if (stats.firstRowMs < 0) stats.firstRowMs = now() - started;
                CaptionReview.Group candidate = new CaptionReview.Group(id, last, text);
                CaptionReview.Check result = CaptionReview.checkGroup(t.cues, t.translations, candidate,
                        t.settings.targetLanguage, speed, request.repairs);
                CaptionReview.Group previous = id > 0 ? t.proofs[id-1] : null;
                if (result.text != null && previous != null && result.text.length() >= 8
                        && result.text.equals(previous.text)
                        && !t.cues.get(id).text.equalsIgnoreCase(t.cues.get(id-1).text))
                    result = new CaptionReview.Check(null, "duplicate");
                if (client.trace != null) client.trace.row(id, t.attempts[id] + 1, text, result.reason, result.text);
                CaptionReview.Group accepted = new CaptionReview.Group(id, last, result.text, local);
                synchronized (this) {
                    if (track != t || client != t.review) throw new InterruptedIOException();
                    t.reviewWaitSince = now();
                    t.reviewRows++;
                    if (result.text == null) {
                        stats.record(result.reason, last - id + 1);
                        java.util.Arrays.fill(t.reasons, id, last + 1, result.reason);
                        return;
                    }
                    if (last > id) stats.merged++;
                    if (stats.firstApprovedMs < 0) stats.firstApprovedMs = now() - started;
                    t.approve(accepted);
                    missing.clear(id, last + 1);
                }
                t.proofCache.appendProof(accepted, t.translations);
            });
        } catch (TranslationService.HttpError e) {
            code = e.statusCode;
            error = "HTTP " + code;
            if (code == 429) delay = Math.max(30000, e.retryAfterSeconds * 1000L);
        } catch (IOException | RuntimeException e) {
            error = e.getClass().getSimpleName();
        }
        long retryMs = 0;
        synchronized (this) {
            if (track != t || client != t.review) {
                error = "cancelled";
            } else {
                retryMs = finishReview(t, ids, missing, code, delay, error);
            }
        }
        if (t.trace != null) t.trace.batch(t.settings, "review", client.trace, missing, error, now() - started, retryMs);
        LOG.info("stage=review first=" + first + " local=" + local + " track=" + t.cues.size()
                + " requested=" + ids.cardinality() + " failed=" + missing.cardinality()
                + " merged=" + stats.merged + " firstRowMs=" + stats.firstRowMs + " firstMs=" + stats.firstApprovedMs
                + " rejected=" + stats.rejected
                + " result=" + (error.isEmpty() ? "received" : error) + " elapsedMs=" + (now()-started));
    }

    private long finishReview(Track t, BitSet ids, BitSet missing, int code, long delay, String error) {
        t.review = null;
        t.running--;
        if (!t.reviewLocal && (code == 400 || code == 413)) {
            t.reviewLocal = true;
            t.reviewAfter = now() + START_INTERVAL;
            return START_INTERVAL;
        }
        t.reviewFailures += missing.cardinality();
        if (code == 429) t.cooldown = Math.max(t.cooldown, now() + delay);
        if (code == 401 || code == 403) t.credentialsRejected = t.reviewStopped = true;
        // 只需补校个别句子时维持正常批次节奏，不把本地拒绝当成服务中断。
        if (missing.isEmpty() || error.isEmpty() || code == 0 && !missing.equals(ids)) {
            t.reviewError = "";
            t.failures = 0;
        } else {
            t.reviewError = failureLabel("精校", code);
            if (code != 429 && missing.equals(ids)) t.failures++;
            else t.failures = 0;
            if (t.failures >= 5) t.reviewStopped = true;
            t.reviewAfter = now() + (delay << Math.min(t.failures, 4));
        }
        for (int i = missing.nextSetBit(0); i >= 0; i = missing.nextSetBit(i+1)) {
            if (!t.reviewStopped && code != 429 && ++t.attempts[i] >= 3) {
                t.reviewable.clear(i);
                t.rejected++;
            }
        }
        return t.reviewStopped || !missing.intersects(t.reviewable) ? 0 : Math.max(0, t.reviewAfter - now());
    }

    synchronized String persistentNotice() {
        if (track == null) return "";
        if (track.credentialsRejected) return "请检查 AI 字幕的账号与密钥";
        if (track.stopped) return "部分字幕暂用原文";
        for (Segment part : track.segments) if (part.stopped) return "部分字幕暂用原文";
        return "";
    }

    private void cancel(Track t, Segment part) {
        t.clearPreviews(part);
        part.client.cancel(closer);
        part.client = null;
        t.running--;
    }

    private void cancelAll(Track t) {
        for (Segment part : t.segments) if (part.client != null) cancel(t, part);
        if (t.review != null) cancelReview(t);
    }

    private void cancelReview(Track t) {
        t.review.cancel(closer);
        t.review = null;
        t.running--;
    }

    // 第一行只描述屏幕上的字幕。后台收到或写盘都不能改变这行的来源。
    private static String currentCaption(Track t) {
        CaptionWindow.Line line = t.shown;
        if (line == null) return t.active < 0 ? "当前没有对白" : "正在加载字幕";
        if (line.text.isEmpty()) return "当前显示英文原文";
        String stage = !line.reviewed ? "初翻" : !t.sparse && t.proofs[line.index].local ? "局部精校" : "精校";
        String source = line.mixed ? " · 部分来自缓存" : line.cached ? " · 来自缓存" : "";
        String density = CaptionRhythm.units(line.text) * 1000 * t.speed > 9 * (line.cue.endMs - line.cue.startMs)
                ? " · 本句字数较多" : "";
        return "当前显示" + stage + "字幕" + source + density;
    }

    synchronized DebugInfo debugInfo() {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return new DebugInfo("AI 字幕", "暂无英文字幕");
        String current = currentCaption(t);
        if (!t.enabled) return new DebugInfo(current, "未启用翻译");
        if (t.cache == null && !t.pending.isEmpty()) return new DebugInfo(current, "正在读取字幕缓存");
        if (!t.settings.reviewEnabled && t.pending.isEmpty())
            return new DebugInfo(t, current, t.tooLong == 0 ? "全片初翻完成" : t.tooLong + " 条过长，保留原文", false);
        if (t.sparse && t.reviewStopped) return new DebugInfo(t, current, t.reviewError, true);
        if (t.processed() == t.cues.size()) {
            String summary = t.rejected == 0 && t.tooLong == 0 ? "全片精校完成" :
                    (t.rejected > 0 ? t.rejected + " 条保留初翻" : "")
                    + (t.rejected > 0 && t.tooLong > 0 ? "，" : "")
                    + (t.tooLong > 0 ? t.tooLong + " 条保留原文" : "");
            return new DebugInfo(t, current, summary, false);
        }
        long time = now();
        if (paused) return new DebugInfo(t, current, "后台翻译已暂停", false);
        if (time < t.cooldown)
            return new DebugInfo(t, current, retry("请求过多（429）", t.cooldown - time), true);
        long draftWait = -1;
        for (Segment part : t.segments) {
            if (part.client != null && (t.active < 0 || !t.pending.get(t.active)
                    || t.active >= part.start && t.active < part.end))
                draftWait = Math.max(draftWait, time - part.waitSince);
            if (part.error.isEmpty()) continue;
            String reason = failureLabel("初翻", part.httpCode);
            if (part.stopped || t.stopped) return new DebugInfo(t, current, reason + "，已停止重试", true);
            if (part.retryAt > time)
                return new DebugInfo(t, current, retry(reason, part.retryAt - time), true);
        }
        if (t.reviewStopped) return new DebugInfo(t, current, t.reviewError + "，已停止精校", true);
        if (!t.reviewError.isEmpty() && time < t.reviewAfter)
            return new DebugInfo(t, current, retry(t.reviewError, t.reviewAfter - time), true);
        if (t.completed == 0 || t.active >= 0 && t.pending.get(t.active))
            return new DebugInfo(t, current, waiting("初翻", draftWait), false);
        if (!t.settings.reviewEnabled)
            return new DebugInfo(t, current, draftWait >= 15000 ? waiting("初翻", draftWait) : "正在翻译后续字幕", false);
        if (t.sparse) {
            String label = t.review == null ? "正在翻译后续字幕" : waiting("全片精校", time - t.reviewWaitSince);
            return new DebugInfo(t, current, label, false);
        }
        if (t.proofCache == null) return new DebugInfo(t, current, "正在读取精校缓存", false);
        String stage = t.reviewLocal ? "局部精校" : "精校";
        long wait = t.review == null ? -1 : time - t.reviewWaitSince;
        if (wait >= 15000 || wait >= 0 && t.reviewed == 0 && t.reviewRows == 0)
            return new DebugInfo(t, current, waiting(t.reviewed == 0 ? "首批" + stage : stage, wait), false);
        if (t.review == null && (t.reviewable.isEmpty() || t.running == PARALLEL) && !t.pending.isEmpty())
            return new DebugInfo(t, current, waiting("初翻", draftWait), false);

        String next = "正在" + stage;
        if (t.review == null && t.reviewed == 0) next = "正在准备" + stage;
        else if (t.review != null && t.attempts[t.reviewIds.nextSetBit(0)] > 0) next = "正在重新" + stage;
        else if (t.active >= 0 && t.approved.get(t.active) && !t.reviewLocal) {
            int last = t.approved.nextClearBit(t.active) - 1;
            long through = t.cues.get(last).speechEndMs;
            if (through - t.lastPosition >= 1000)
                next = "本段已精校到视频 " + mediaTime(through) + " 处";
        }
        // Use observed progress only. Extrapolation from a slow first batch can exceed the video length.
        return new DebugInfo(t, current, next, false);
    }

    private static String failureLabel(String stage, int code) {
        if (code == 401 || code == 403) return "密钥或权限异常（" + code + "）";
        if (code == 429) return "请求过多（429）";
        if (code >= 500) return stage + "服务暂时不可用（" + code + "）";
        return stage + (code == 0 ? "中断" : "请求失败（" + code + "）");
    }

    private static String retry(String reason, long remainingMs) {
        return reason + "，" + ((remainingMs + 999) / 1000) + " 秒后重试";
    }

    static String waiting(String stage, long idleMs) {
        if (idleMs < 0) return "正在准备" + stage;
        return "等待" + stage + "结果" + (idleMs < 1000 ? "" : "，已等 " + idleMs / 1000 + " 秒");
    }

    static String mediaTime(long ms) {
        long total = ms / 1000, seconds = total % 60, minutes = total / 60 % 60;
        return (total >= 3600 ? total / 3600 + ":" : "") + (minutes < 10 ? "0" : "")
                + minutes + ":" + (seconds < 10 ? "0" : "") + seconds;
    }

    static final class DebugInfo {
        final String current, detail;
        final int total, translated, reviewed, processed, changes;
        final boolean warning, reviewEnabled;

        DebugInfo(String current, String detail) {
            this(null, current, detail, false);
        }

        DebugInfo(Track t, String current, String detail, boolean warning) {
            this.current = current + (t == null || t.sourceLabel.isEmpty() ? "" : " · " + t.sourceLabel);
            this.detail = detail;
            this.warning = warning;
            reviewEnabled = t != null && t.settings.reviewEnabled;
            total = t == null ? 0 : t.cues.size();
            translated = t == null ? 0 : t.completed + t.provisional.cardinality();
            reviewed = t == null ? 0 : t.reviewed;
            processed = t == null ? 0 : t.processed();
            changes = t == null || !t.sparse ? -1 : t.changes == null ? 0 : t.changes.count;
        }

        String progress() {
            if (total == 0) return "";
            if (!reviewEnabled) return "已翻译 " + translated + "/" + total + " 条　仅初翻";
            if (changes >= 0) return "已翻译 " + translated + "/" + total + " 条　已核对 "
                    + reviewed + " 条　修订 " + changes + " 条";
            long percent = 100L * reviewed / total;
            return "已翻译 " + translated + "/" + total + " 条　已精校 " + reviewed + " 条"
                    + (percent == 0 ? "" : "（" + percent + "%）");
        }
    }

    synchronized void resume() {
        paused = false;
        syncBackgroundPriority();
    }
    synchronized void pause() { pause(false); }
    synchronized void pause(boolean handoffBackground) {
        paused = true;
        if (track != null) {
            cancelAll(track);
        }
        syncBackgroundPriority();
        if (handoffBackground && track != null && !closed) {
            handoffToBackground(track);
        }
    }

    public synchronized void clear() {
        Track departing = track;
        track = null;
        if (departing != null) {
            cancelAll(departing);
            if (departing.draftRequests + departing.reviewRequests > 0) {
                LOG.info("stage=usage durationMs=" + departing.durationMs + " drafts=" + departing.draftRequests
                        + " reviews=" + departing.reviewRequests + " reviewTargets=" + departing.reviewTargets
                        + " failedRows=" + departing.reviewFailures + " approved=" + departing.reviewed);
            }
        }
        syncBackgroundPriority();
        if (departing != null && !closed) {
            handoffToBackground(departing);
        }
    }

    @Override public synchronized void close() {
        closed = true;
        clear();
        workers.shutdownNow();
        closer.shutdown();
    }

    // Background replay clients may drain a closed session before reusing their request
    // ledger. close() itself stays non-blocking for Android's UI thread.
    boolean awaitStopped(long limit, TimeUnit unit) throws InterruptedException {
        long timeout = unit.toNanos(limit), begin = System.nanoTime();
        return workers.awaitTermination(timeout, TimeUnit.NANOSECONDS)
                && closer.awaitTermination(Math.max(0, timeout - (System.nanoTime()-begin)), TimeUnit.NANOSECONDS);
    }

    private static long now() { return TimeUnit.NANOSECONDS.toMillis(System.nanoTime()); }

    private static final class Segment {
        final int start, end;
        int next, failures, limit, httpCode;
        boolean stopped, local, checklist;
        final BitSet separate = new BitSet();
        long retryAt, waitSince;
        String error = "";
        TranslationService client;

        Segment(int start, int end) {
            this.start = start;
            this.end = end;
            limit = end - start;
        }
    }

    private static final class Track {
        final List<CaptionCue> cues = new ArrayList<>();
        final List<Segment> segments = new ArrayList<>();
        final TranslationSettings settings;
        final boolean enabled, longContext, sparse;
        final String video, title, channel, kind;
        final CaptionPatch.Screens screens = new CaptionPatch.Screens();
        CaptionPatch.Result changes;
        boolean patchCached, patchChecked;
        final long[] prefixEnd, speechMs;
        final long durationMs;
        int draftRequests, reviewRequests, reviewTargets, reviewFailures;
        final String[] translations, reasons;
        final CaptionReview.Group[] proofs;
        final String header, sourceLabel;
        final byte[] attempts;
        final BitSet pending = new BitSet(), provisional = new BitSet();
        final BitSet cached = new BitSet();
        final BitSet reviewable = new BitSet(), proofCached = new BitSet(), approved = new BitSet();
        TranslationService review;
        BitSet reviewIds;
        int reviewed, failures, rejected;
        long reviewAfter, collectUntil, reviewWaitSince;
        int reviewRows;
        int collectFrom = -1;
        boolean reviewStopped, reviewLocal, reviewShown, mergeShown;
        String reviewError = "";
        volatile String glossary;
        final CaptionWindow window;
        CaptionWindow.Line shown;
        final long created = now();
        CaptionCache cache, proofCache;
        CaptionAudit.Trace trace;
        String source;
        int completed, running, tooLong;
        int active = -1, preceding = -1;
        boolean stopped, credentialsRejected, urgent, landing, firstPair;
        float speed = 1;
        long nextStart = created, lastPosition = -1, cooldown, firstDeadline, firstRequest;

        Track(List<CaptionCue> input, TranslationSettings settings, long duration, String title,
              String kind, String video, String channel) {
            this.video = video;
            this.kind = kind;
            this.title = title;
            this.channel = channel;
            // The persisted DashScope and Gemini profiles support structured global review.
            // Retain the grouped wire protocol for legacy, unprofiled compatible clients.
            sparse = settings.reviewEnabled && settings.provider != null;
            sourceLabel = kind != null && kind.startsWith("asr") ? "英文自动识别"
                    : "manual".equals(kind) ? "人工英文字幕" : "";
            String label = title == null ? "" : title.substring(0, Math.min(300, title.length()));
            header = "Video title: " + JSONObject.quote(label)
                    + "\n[ID,startMs,endMs,English,hardBreakBefore,estimatedStart]:\n";
            this.settings = settings;
            enabled = !TranslationSettings.OFF.equals(settings.mode) && settings.isConfigured();
            for (CaptionCue cue : input) {
                if (cue != null && cue.endMs > cue.startMs && cue.text != null && !cue.text.trim().isEmpty()) {
                    cues.add(cue);
                    duration = Math.max(duration, cue.endMs);
                }
            }
            durationMs = duration;
            Collections.sort(cues, (a, b) -> Long.compare(a.startMs, b.startMs));
            window = new CaptionWindow(cues);
            prefixEnd = new long[cues.size()];
            speechMs = new long[cues.size()+1];
            translations = new String[cues.size()];
            proofs = new CaptionReview.Group[cues.size()];
            reasons = new String[cues.size()];
            attempts = new byte[cues.size()];
            long latestEnd = Long.MIN_VALUE;
            int start = 0;
            long textSize = 0;
            for (int i = 0; i < cues.size(); i++) {
                CaptionCue cue = cues.get(i);
                textSize += cue.text.length();
                speechMs[i+1] = speechMs[i] + Math.max(0, cue.endMs - Math.max(cue.startMs, latestEnd));
                latestEnd = Math.max(cue.endMs, latestEnd);
                prefixEnd[i] = latestEnd;
                if (cue.text.length() <= TranslationService.MAX_CUE_CHARS) pending.set(i);
                else tooLong++;
                if (duration > 2 * HALF_HOUR && cue.startMs / HALF_HOUR != cues.get(start).startMs / HALF_HOUR) {
                    segments.add(new Segment(start, i));
                    start = i;
                }
            }
            reviewLocal = longContext = textSize + 40L * cues.size() > MAX_CONTEXT_CHARS;
            // Timestamp columns increase request size but not the amount of speech to translate.
            urgent = textSize + 12L * cues.size() >= 96000;
            if (!cues.isEmpty()) segments.add(new Segment(start, cues.size()));
        }

        synchronized String transcript() {
            if (source == null) source = "Full transcript. " + header + TranslationService.transcript(cues, 0, cues.size());
            return source;
        }

        String excerpt(int start, int end) {
            return "Excerpt. " + header + TranslationService.transcript(cues, start, end);
        }

        boolean awaitFirstPair(long position) {
            // Allow one bounded start in full bilingual mode, only for the first
            // in-flight draft. Video keeps playing. Preview-only mode, seeks,
            // retries, cached text and network reviews receive no extra wait.
            if (!firstPair || active != 0 || !sparse || !TranslationSettings.BILINGUAL.equals(settings.mode)
                    || !pending.get(0) || stopped || credentialsRejected || draftRequests > 1
                    || cache != null && running == 0) return false;
            long opened = firstDeadline - LANDING_MS;
            long due = Math.max(opened,firstRequest) + FIRST_DRAFT_MS;
            if (now() >= Math.min(opened + OPENING_MAX_MS,due)) return false;
            CaptionCue first = cues.get(0);
            long end = cues.size() == 1 ? first.endMs : Math.min(first.endMs, cues.get(1).startMs);
            // Recompute on every tick so a speed change cannot hide a short cue.
            return (end - position) / speed > OPENING_READ_MS;
        }

        int ahead(long position) {
            int first = active >= 0 ? active : preceding + 1;
            if (!approved.get(first)) return 0;
            long remaining = speechMs[approved.nextClearBit(first)] - speechMs[first];
            long elapsed = Math.max(0, position - cues.get(first).startMs);
            return (int) Math.max(0, (remaining - elapsed) / speed);
        }

        int processed() { return reviewed + rejected + tooLong; }

        void approve(CaptionReview.Group group) {
            int start = group.first, end = group.last + 1;
            java.util.Arrays.fill(proofs, start, end, group);
            reviewable.clear(start, end);
            approved.set(start, end);
            reviewed += end - start;
        }

        int firstStartingAfter(long position) {
            int low = 0, high = cues.size();
            while (low < high) {
                int middle = (low + high) >>> 1;
                if (cues.get(middle).startMs <= position) low = middle + 1;
                else high = middle;
            }
            return low;
        }

        void clearPreviews(Segment part) {
            for (int i=provisional.nextSetBit(part.start);i>=0 && i<part.end;i=provisional.nextSetBit(i+1))
                translations[i]=null;
            provisional.clear(part.start,part.end);
        }

        void store(int index, String text) {
            provisional.clear(index);
            translations[index] = text;
            pending.clear(index);
            if (settings.reviewEnabled && !sparse) reviewable.set(index);
            completed++;
        }

        String status() {
            if (TranslationSettings.OFF.equals(settings.mode)) return "";
            if (!enabled) return "设置密钥并选择模型后可翻译英文字幕";
            if (stopped) return "翻译已停止。";
            for (Segment part : segments) {
                if (part.stopped) return "部分字幕暂用原文";
                if (!part.error.isEmpty()) return part.error + " 将自动重试。";
            }
            return pending.isEmpty() && tooLong > 0 ? tooLong + " 条字幕过长，已保留原文" : "";
        }
    }
}
