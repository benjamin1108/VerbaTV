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
        clear();
        if (closed || cues == null || settings == null) return;
        Track t = track = new Track(cues, settings, durationMs);
        if (!t.enabled || t.pending.isEmpty()) return;
        workers.execute(() -> {
            CaptionCache cache = CaptionCache.open(directory, video, kind, settings, t.cues);
            String[] saved = cache.read(t.cues.size());
            int size = 0;
            for (CaptionCue cue : t.cues) {
                size += cue.text.length() + 12;
                if (size > MAX_CONTEXT_CHARS) break;
            }
            String source = size > MAX_CONTEXT_CHARS ? null : TranslationService.transcript(t.cues, 0, t.cues.size());
            synchronized (this) {
                if (track != t) return;
                for (int i = 0; i < saved.length; i++) {
                    if (saved[i] != null && t.pending.get(i)) {
                        t.cached.set(i);
                        t.store(i, saved[i]);
                    }
                }
                t.source = source;
                t.cache = cache;
            }
        });
    }

    synchronized Frame displayAt(long positionMs) {
        Frame latest = update(positionMs);
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        if (t.enabled && t.cache == null && now() - t.created < 150 && t.active >= 0
                && t.cues.get(t.active).endMs - positionMs > 400 && !t.window.started()) return EMPTY;
        CaptionWindow.Line line = t.window.at(positionMs, t.active, t.preceding, latest.translation);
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
        if (!paused && t.cache != null && !t.pending.isEmpty() && !t.stopped) {
            int priority = current >= 0 ? current : following < t.cues.size() ? following : 0;
            boolean seek = t.lastPosition >= 0 && Math.abs(positionMs - t.lastPosition) > 5000;
            if (t.settings.superseded()) pause();
            else if (seek || now() >= t.nextStart) schedule(t, priority, seek);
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
        if (time < t.nextStart || t.running >= PARALLEL) return;
        for (int n = 0; n < t.segments.size(); n++) {
            Segment part = t.segments.get((start + n) % t.segments.size());
            if (part.client != null || part.stopped || time < part.retryAt) continue;
            int low = t.pending.nextSetBit(part.start);
            if (low < 0 || low >= part.end) continue;
            int from = part == current ? t.pending.nextSetBit(priority) : low;
            int first = from < 0 || from >= part.end ? low : from;
            BitSet ids = (BitSet) t.pending.clone();
            ids.clear(0, part.start);
            if (ids.length() > part.end) ids.clear(part.end, ids.length());
            // 只有服务明确拒绝长上下文时，才缩短请求，并在目标两侧保留相邻对白。
            boolean local = t.source == null || part.local;
            if (local) {
                ids.clear(0, first);
                int limit = Math.min(part.end, first + part.limit);
                if (ids.length() > limit) ids.clear(limit, ids.length());
            }
            TranslationService client = part.client = new TranslationService();
            if (t.started < 0) {
                t.started = time;
                t.baseline = t.completed;
            }
            part.next = first;
            t.running++;
            t.nextStart = time + START_INTERVAL;
            workers.execute(() -> translate(t, part, client, ids, first, local));
            return;
        }
    }

    private void translate(Track t, Segment part, TranslationService client, BitSet ids, int first, boolean local) {
        long started = now();
        int[] count = {0};
        IOException failure = null;
        try {
            String source = local ? TranslationService.transcript(t.cues, Math.max(0, first - 12),
                    Math.min(t.cues.size(), ids.length() + 12)) : t.source;
            LOG.info("stage=stream first=" + first + " count=" + ids.cardinality() + " local=" + local);
            client.stream(t.settings, source, ids, first, (id, text) -> {
                synchronized (this) {
                    if (track != t || part.client != client) throw new InterruptedIOException();
                    t.store(id, text);
                    t.lastResult = now();
                    count[0]++;
                    part.next = t.pending.nextSetBit(id + 1);
                    part.failures = 0;
                    part.error = "";
                }
                t.cache.append(id, text);
            });
        } catch (IOException e) {
            failure = e;
        } catch (RuntimeException unexpected) {
            failure = new IOException("字幕服务暂不可用。");
        }
        synchronized (this) {
            if (track != t || part.client != client) return;
            part.client = null;
            t.running--;
            if (failure != null) failed(t, part, failure, count[0] > 0, local);
        }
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
        if (progress) return;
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
                t.nextStart = Math.max(t.nextStart, now() + delay);
            } else if ((code == 400 || code == 413) && (!local || part.limit > 1)) {
                part.local = true;
                part.limit = Math.max(1, part.limit / 2);
            } else if (code < 500 && code != 408) t.stopped = true;
        }
        if (t.stopped) cancelAll(t);
        part.stopped = part.failures >= 5;
        part.retryAt = now() + delay;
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
    }

    // 只读取已显示的行，避免在短空隙或迟到译文被抑制时误报下一行。
    synchronized DebugInfo debugInfo() {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return new DebugInfo("暂无字幕", "", "", false);
        CaptionWindow.Line line = t.shown;
        String current = line == null ? "字幕间隙" : line.text.isEmpty() ? "原文"
                : "单轮译文 · " + (t.cached.get(line.index) ? "本地缓存" : "在线");
        if (t.cache == null && !t.pending.isEmpty()) return new DebugInfo(current, "", "读取缓存", false);
        String percent = (100L * t.completed / t.cues.size()) + "%";
        if (t.pending.isEmpty()) return new DebugInfo(current, percent,
                t.tooLong == 0 ? "完成" : t.tooLong + "句原文", t.tooLong > 0);
        long time = now();
        for (Segment part : t.segments) {
            if (part.error.isEmpty()) continue;
            String reason = part.httpCode == 0 ? "中断" : String.valueOf(part.httpCode);
            if (part.stopped || t.stopped) return new DebugInfo(current, percent, reason + " 已停", true);
            if (part.retryAt > time) return new DebugInfo(current, percent,
                    reason + " " + ((part.retryAt - time + 999) / 1000) + "秒重试", true);
        }
        String eta = paused ? "已暂停" : time - t.lastResult > 15000 && t.started >= 0 && time - t.started > 15000
                ? "等待返回" : estimate(t.lastResult - t.started, t.completed - t.baseline,
                        t.cues.size() - t.completed - t.tooLong, time - t.lastResult);
        return new DebugInfo(current, percent, eta, false);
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
        if (track != null) cancelAll(track);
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
        final boolean enabled;
        final long[] prefixEnd;
        final String[] translations;
        final BitSet pending = new BitSet();
        final BitSet cached = new BitSet();
        final CaptionWindow window;
        CaptionWindow.Line shown;
        int baseline;
        long started = -1, lastResult = -1;
        final long created = now();
        CaptionCache cache;
        String source;
        int completed, running, tooLong;
        int active = -1, preceding = -1;
        boolean stopped, credentialsRejected;
        long nextStart = created, lastPosition = -1;

        Track(List<CaptionCue> input, TranslationSettings settings, long duration) {
            this.settings = settings;
            enabled = !TranslationSettings.OFF.equals(settings.mode) && settings.isConfigured();
            for (CaptionCue cue : input) {
                if (cue != null && cue.endMs > cue.startMs && cue.text != null && !cue.text.trim().isEmpty()) {
                    cues.add(cue);
                    duration = Math.max(duration, cue.endMs);
                }
            }
            Collections.sort(cues, (a, b) -> Long.compare(a.startMs, b.startMs));
            window = new CaptionWindow(cues);
            prefixEnd = new long[cues.size()];
            translations = new String[cues.size()];
            long latestEnd = Long.MIN_VALUE;
            int start = 0;
            for (int i = 0; i < cues.size(); i++) {
                CaptionCue cue = cues.get(i);
                latestEnd = Math.max(cue.endMs, latestEnd);
                prefixEnd[i] = latestEnd;
                if (cue.text.length() <= TranslationService.MAX_CUE_CHARS) pending.set(i);
                else tooLong++;
                if (duration > 2 * HALF_HOUR && cue.startMs / HALF_HOUR != cues.get(start).startMs / HALF_HOUR) {
                    segments.add(new Segment(start, i));
                    start = i;
                }
            }
            if (!cues.isEmpty()) segments.add(new Segment(start, cues.size()));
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
