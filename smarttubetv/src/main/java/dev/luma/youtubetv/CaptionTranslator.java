package dev.luma.youtubetv;

import android.content.Context;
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
    private static final int MAX_CONTEXT_CHARS = 512000;
    private static final int REVIEW_BATCH = 24;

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
    private Track track;
    private boolean paused, closed;

    public CaptionTranslator(Context context) { this(new File(context.getCacheDir(), "ai-captions")); }
    CaptionTranslator(File directory) { this.directory = directory; }

    public synchronized void setTrack(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
                                      long durationMs) {
        setTrack(video, kind, cues, settings, durationMs, null);
    }

    synchronized void setTrack(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
                              long durationMs, List<CaptionCue> traceSource) {
        clear();
        if (closed || cues == null || settings == null) return;
        Track t = track = new Track(cues, settings, durationMs);
        if (!t.enabled || t.pending.isEmpty()) return;
        workers.execute(() -> {
            if (traceSource != null) t.trace = CaptionAudit.openTrace();
            CaptionCache cache = CaptionCache.open(directory, video, kind, settings, t.cues);
            String[] saved = cache.read(t.cues.size());
            for (int i = 0; i < saved.length; i++) {
                if (saved[i] != null && CaptionReview.languageIssue(t.cues, i, null, saved[i], settings.targetLanguage) != null)
                    saved[i] = null;
            }
            synchronized (this) {
                if (track != t) return;
                for (int i = 0; i < saved.length; i++) {
                    if (saved[i] != null && t.pending.get(i)) {
                        t.cached.set(i);
                        t.saved.set(i);
                        t.store(i, saved[i]);
                    }
                }
                t.cache = cache;
            }
            CaptionCache proofCache = CaptionCache.open(directory, video, kind, settings, t.cues, true);
            String[] proofs = proofCache.read(saved);
            for (int i = 0; i < proofs.length; i++) {
                if (proofs[i] != null) {
                    CaptionReview.Check result = CaptionReview.check(t.cues, i, saved[i], proofs[i], settings.targetLanguage);
                    proofs[i] = result.text;
                    if (result.text == null) t.reasons[i] = result.reason;
                }
            }
            if (t.trace != null) {
                t.trace.source(settings, traceSource);
                t.trace.cache(settings, t.cues, saved, proofs);
            }
            synchronized (this) {
                if (track != t) return;
                for (int i = 0; i < proofs.length; i++) {
                    if (proofs[i] == null) continue;
                    t.proofCached.set(i);
                    t.proofSaved.set(i);
                    t.approve(i, proofs[i]);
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
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        t.speed = speed > 0 && speed <= 8 ? speed : 1;
        Frame latest = update(positionMs);
        if (t.window.jumped(positionMs) && !t.landing) {
            t.firstDeadline = now() + 150;
            t.landing = true;
            t.shown = null;
        }
        if (t.enabled && t.active >= 0 && now() < t.firstDeadline && t.proofs[t.active] == null
                && (latest.translation.isEmpty() || t.proofCache == null && t.cached.get(t.active))
                && t.cues.get(t.active).endMs - positionMs > 400 && (!t.window.started() || t.landing)) return EMPTY;
        t.landing = false;
        CaptionWindow.Line line = t.window.at(positionMs, t.active, t.preceding, t.translations,
                t.cached, t.proofs, t.proofCached, t.speed, layout);
        t.shown = line;
        return new Frame(line == null ? "" : line.cue.text, line == null ? "" : line.text,
                latest.status, latest.translatedCount, latest.totalCount);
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
            if (t.review != null && !t.reviewIds.get(priority)) cancelReview(t);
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
                scheduleReview(t, priority, positionMs);
            }
        }
        t.lastPosition = positionMs;
        String translated = current < 0 ? null : t.translations[current];
        return new Frame(current < 0 ? "" : t.cues.get(current).text, translated == null ? "" : translated,
                t.status(), t.completed, t.cues.size());
    }

    private void schedule(Track t, int priority, boolean seek) {
        int start = 0;
        while (t.segments.get(start).end <= priority) start++;
        Segment current = t.segments.get(start);
        if (seek && t.pending.get(priority)) {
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
                int limit = Math.min(part.end, first + (seek ? Math.min(4, part.limit) : part.limit));
                if (ids.length() > limit) ids.clear(limit, ids.length());
            } else if (low < first && part.end - first <= REVIEW_BATCH) {
                // 片尾只有少量台词时，避免模型在同一批次里把片头译文串到末尾。仍提供完整上下文。
                ids.clear(0, first);
            }
            TranslationService client = part.client = new TranslationService(t.cues);
            part.next = first;
            t.running++;
            t.draftRequests++;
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
            String source = local ? TranslationService.transcript(t.cues, Math.max(0, first - around),
                    Math.min(t.cues.size(), ids.length() + around)) : t.transcript();
            LOG.info("stage=stream first=" + first + " count=" + ids.cardinality() + " local=" + local + " urgent=" + urgent);
            client.stream(t.settings, source, ids, first, (id, text) -> {
                synchronized (this) {
                    if (track != t || part.client != client) throw new InterruptedIOException();
                    t.store(id, text);
                    if (count[0] == 0) LOG.info("stage=draft firstMs=" + (now() - started) + " urgent=" + urgent);
                    count[0]++;
                    part.next = t.pending.nextSetBit(id + 1);
                    part.failures = 0;
                    part.error = "";
                }
                if (t.cache.append(id, text)) {
                    synchronized (this) { t.saved.set(id); }
                }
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
                part.client = null;
                t.running--;
                if (failure != null) failed(t, part, failure, count[0] > 0, local);
                else if (urgent) t.nextStart = 0;
                retryMs = part.stopped || t.stopped ? 0 : Math.max(0, part.retryAt - now());
            }
        }
        if (t.trace != null) t.trace.batch(t.settings, "draft", client.trace, missing,
                cancelled ? "cancelled" : failure == null ? "" : failure.getClass().getSimpleName(), now() - started, retryMs);
        if (cancelled) return;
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
                part.limit = Math.max(1, part.limit / 2);
            } else if (code < 500 && code != 408) t.stopped = true;
        }
        if (t.stopped) cancelAll(t);
        part.stopped = part.failures >= 5;
        part.retryAt = now() + delay;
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
        if (ids.cardinality() < 3 && t.pending.get(ids.length())) return;
        if (t.started < 0) {
            t.started = time;
            t.baseline = t.processed();
        }
        TranslationService client = t.review = new TranslationService(t.cues);
        t.reviewIds = ids;
        t.running++;
        t.reviewRequests++;
        t.reviewTargets += ids.cardinality();
        t.reviewAfter = time + START_INTERVAL;
        float speed = t.speed;
        workers.execute(() -> review(t, client, ids, speed));
    }

    private void review(Track t, TranslationService client, BitSet ids, float speed) {
        long started = now();
        int first = ids.nextSetBit(0);
        BitSet missing = (BitSet) ids.clone();
        int code = 0;
        long delay = START_INTERVAL;
        String error = "";
        if (t.trace != null) client.trace = new CaptionAudit.Exchange();
        try {
            String data = CaptionReview.context(t.cues, t.translations, t.proofs, t.glossary, ids, speed, t.reasons);
            client.stream(t.settings, data, ids, first, true, (id, text) -> {
                CaptionReview.Check result = CaptionReview.check(t.cues, id, t.translations[id], text, t.settings.targetLanguage);
                if (result.text != null && id > 0 && result.text.length() >= 8
                        && result.text.equals(t.proofs[id-1])
                        && !t.cues.get(id).text.equalsIgnoreCase(t.cues.get(id-1).text))
                    result = new CaptionReview.Check(null, "duplicate");
                if (client.trace != null) client.trace.row(id, t.attempts[id] + 1, text, result.reason, result.text);
                synchronized (this) {
                    if (track != t || client != t.review) throw new InterruptedIOException();
                    if (result.text == null) {
                        t.reasons[id] = result.reason;
                        return;
                    }
                    t.approve(id, result.text);
                    t.lastResult = now();
                    missing.clear(id);
                }
                if (t.proofCache.append(id, result.text, t.translations[id])) {
                    synchronized (this) { t.proofSaved.set(id); }
                }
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
        LOG.info("stage=review first=" + first + " requested=" + ids.cardinality() + " failed=" + missing.cardinality()
                + " result=" + (error.isEmpty() ? "received" : error) + " elapsedMs=" + (now()-started));
    }

    private long finishReview(Track t, BitSet ids, BitSet missing, int code, long delay, String error) {
        t.review = null;
        t.running--;
        t.reviewFailures += missing.cardinality();
        if (code == 429) t.cooldown = Math.max(t.cooldown, now() + delay);
        if (code == 401 || code == 403) t.credentialsRejected = t.reviewStopped = true;
        // 只需补校个别句子时维持正常批次节奏，不把本地拒绝当成服务中断。
        if (missing.isEmpty() || error.isEmpty() || code == 0 && !missing.equals(ids)) {
            t.reviewError = "";
            t.failures = 0;
        } else {
            t.reviewError = code == 0 ? "精校中断" : "精校 " + code;
            if (code != 429 && missing.equals(ids)) t.failures++;
            else t.failures = 0;
            if (t.failures >= 5) t.reviewStopped = true;
            t.reviewAfter = now() + (delay << Math.min(t.failures, 4));
        }
        for (int i = missing.nextSetBit(0); i >= 0; i = missing.nextSetBit(i+1)) {
            if (!t.reviewStopped && code != 429 && ++t.attempts[i] >= 3) {
                t.reviewable.clear(i);
                t.rejected++;
                t.lastResult = now();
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

    // 只读取已显示的行，避免在短空隙或迟到译文被抑制时误报下一行。
    synchronized DebugInfo debugInfo() {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return new DebugInfo("暂无字幕", "", "", false);
        CaptionWindow.Line line = t.shown;
        int processed = t.processed();
        boolean finished = processed == t.cues.size();
        String current = line == null ? "字幕间隙" : "原文";
        if (line != null && !line.text.isEmpty()) {
            String source = line.mixed ? "混合" : line.cached ? "本地缓存" : "在线";
            if (finished) {
                boolean saved = t.saved.nextClearBit(line.index) > line.last
                        && (!line.reviewed || t.proofSaved.nextClearBit(line.index) > line.last);
                source = saved ? "本地缓存" : "内存缓存";
            }
            current = (line.reviewed ? "精校" : "初翻") + " · " + source;
        }
        if (line != null && CaptionRhythm.units(line.text) * 1000 * t.speed > 9 * (line.cue.endMs-line.cue.startMs))
            current += " · 超速";
        if (!t.enabled) return new DebugInfo(current, "", "未启用翻译", false);
        if (t.cache == null && !t.pending.isEmpty()) return new DebugInfo(current, "", "读取缓存", false);
        String percent = (100L * processed / t.cues.size()) + "%";
        if (finished) {
            String detail = "精校 " + t.reviewed + " 句" + (t.rejected > 0 ? " · 初翻 " + t.rejected + " 句" : "")
                    + (t.tooLong > 0 ? " · 原文 " + t.tooLong + " 句" : "");
            return new DebugInfo(current, percent, detail, false);
        }
        long time = now();
        for (Segment part : t.segments) {
            if (part.error.isEmpty()) continue;
            String reason = part.httpCode == 0 ? "中断" : String.valueOf(part.httpCode);
            if (part.stopped || t.stopped) return new DebugInfo(current, percent, reason + " 已停", true);
            if (part.retryAt > time) return new DebugInfo(current, percent,
                    reason + " " + ((part.retryAt - time + 999) / 1000) + "秒重试", true);
        }
        if (t.reviewStopped) return new DebugInfo(current, percent, t.reviewError + " 已停", true);
        if (!t.reviewError.isEmpty() && time < t.reviewAfter)
            return new DebugInfo(current, percent, t.reviewError + " · " + ((t.reviewAfter-time+999)/1000) + "秒重试", true);
        String eta = paused ? "已暂停" : t.started < 0 ? (t.completed == 0 ? "等初翻" : "准备中")
                : time - t.lastResult > 15000 && time - t.started > 15000
                ? "等待返回" : estimate(t.lastResult - t.started, processed - t.baseline,
                        t.cues.size() - processed, time - t.lastResult);
        int seconds = t.ahead(t.lastPosition)/1000;
        return new DebugInfo(current, percent, "前方" + (seconds >= 60 ? seconds/60+"分" : seconds+"秒") + " · " + eta, false);
    }

    static String estimate(long elapsed, int received, int remaining, long idle) {
        if (received < 3 || elapsed < 1000) return "估算中";
        long seconds = (elapsed * remaining / received - idle + 999) / 1000;
        if (seconds <= 0) return "等待返回";
        if (seconds >= 3600) return "约剩" + ((seconds + 59) / 60) + "分";
        return "约剩 " + seconds / 60 + ":" + (seconds % 60 < 10 ? "0" : "") + seconds % 60;
    }

    static final class DebugInfo {
        final String current, percent, detail;
        final boolean warning;
        DebugInfo(String current, String percent, String detail, boolean warning) {
            this.current = current;
            this.percent = percent;
            this.detail = detail;
            this.warning = warning;
        }
    }

    synchronized void resume() { paused = false; }
    synchronized void pause() {
        paused = true;
        if (track != null) {
            track.started = -1;
            cancelAll(track);
        }
    }

    public synchronized void clear() {
        if (track != null) {
            cancelAll(track);
            if (track.draftRequests + track.reviewRequests > 0) {
                LOG.info("stage=usage durationMs=" + track.durationMs + " drafts=" + track.draftRequests
                        + " reviews=" + track.reviewRequests + " reviewTargets=" + track.reviewTargets
                        + " failedRows=" + track.reviewFailures + " approved=" + track.reviewed);
            }
        }
        track = null;
    }

    @Override public synchronized void close() {
        closed = true;
        clear();
        workers.shutdownNow();
        closer.shutdown();
    }

    private static long now() { return TimeUnit.NANOSECONDS.toMillis(System.nanoTime()); }

    private static final class Segment {
        final int start, end;
        int next, failures, limit, httpCode;
        boolean stopped, local;
        long retryAt;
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
        final boolean enabled, longContext;
        final long[] prefixEnd, speechMs;
        final long durationMs;
        int draftRequests, reviewRequests, reviewTargets, reviewFailures;
        final String[] translations, proofs, reasons;
        final byte[] attempts;
        final BitSet pending = new BitSet();
        final BitSet cached = new BitSet();
        final BitSet saved = new BitSet(), proofSaved = new BitSet();
        final BitSet reviewable = new BitSet(), proofCached = new BitSet(), approved = new BitSet();
        TranslationService review;
        BitSet reviewIds;
        int reviewed, failures, rejected;
        long reviewAfter;
        boolean reviewStopped;
        String reviewError = "";
        volatile String glossary;
        final CaptionWindow window;
        CaptionWindow.Line shown;
        int baseline;
        long started = -1, lastResult = -1;
        final long created = now();
        CaptionCache cache, proofCache;
        CaptionAudit.Trace trace;
        String source;
        int completed, running, tooLong;
        int active = -1, preceding = -1;
        boolean stopped, credentialsRejected, urgent, landing;
        float speed = 1;
        long nextStart = created, lastPosition = -1, cooldown, firstDeadline = created + 150;

        Track(List<CaptionCue> input, TranslationSettings settings, long duration) {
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
            proofs = new String[cues.size()];
            reasons = new String[cues.size()];
            attempts = new byte[cues.size()];
            long latestEnd = Long.MIN_VALUE;
            int start = 0, size = 0;
            for (int i = 0; i < cues.size(); i++) {
                CaptionCue cue = cues.get(i);
                size += cue.text.length() + 12;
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
            longContext = size > MAX_CONTEXT_CHARS;
            urgent = size >= 96000;
            if (!cues.isEmpty()) segments.add(new Segment(start, cues.size()));
        }

        synchronized String transcript() {
            if (source == null) source = TranslationService.transcript(cues, 0, cues.size());
            return source;
        }

        int ahead(long position) {
            int first = active >= 0 ? active : preceding + 1;
            if (!approved.get(first)) return 0;
            long remaining = speechMs[approved.nextClearBit(first)] - speechMs[first];
            long elapsed = Math.max(0, position - cues.get(first).startMs);
            return (int) Math.max(0, (remaining - elapsed) / speed);
        }

        int processed() { return reviewed + rejected + tooLong; }

        void approve(int i, String text) {
            proofs[i] = text;
            reviewable.clear(i);
            approved.set(i);
            reviewed++;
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

        void store(int index, String text) {
            translations[index] = text;
            pending.clear(index);
            reviewable.set(index);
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
