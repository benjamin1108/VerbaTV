package dev.luma.youtubetv;

import android.content.Context;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/** Translates one English track in the background. Playback only reads already-timed cues. */
public final class CaptionTranslator implements AutoCloseable {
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
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final File directory;
    private Track track;
    private CaptionRefiner.Job review;
    private String video, kind;
    private long reviewStarted;
    private boolean announced;

    synchronized void resumeReview() {
        if (track == null || !track.enabled || track.cues.isEmpty()) return;
        if (review != null && !review.cancelled) return;
        reviewStarted = now();
        review = CaptionRefiner.SHARED.focus(directory, video, kind, track.cues, track.settings);
    }

    synchronized void leaveReview() {
        CaptionRefiner.SHARED.leave(review);
        review = null;
    }

    synchronized String persistentNotice() {
        if (track == null || (review != null && review.complete)) return "";
        if (track.credentialsRejected) return "请检查 AI 字幕的账号与密钥";
        return track.stopped ? "部分字幕暂用原文" : "";
    }

    synchronized boolean takeCompletion() {
        if (review == null || !review.complete || review.fromDisk || announced) return false;
        announced = true;
        return true;
    }
    private boolean closed;

    public CaptionTranslator(Context context) {
        this(new File(context.getCacheDir(), "ai-captions"));
    }

    CaptionTranslator(File directory) {
        this.directory = directory;
    }

    public synchronized void setTrack(String videoId, String trackId, List<CaptionCue> cues,
                                      TranslationSettings settings) {
        clear();
        if (closed || cues == null || settings == null) return;
        Track next = new Track(cues, settings);
        video = videoId;
        kind = trackId;
        announced = false;
        track = next;
        if (!next.enabled || next.pending.isEmpty()) return;
        worker.execute(() -> {
            synchronized (this) {
                if (track != next) return;
            }
            CaptionCache cache = CaptionCache.open(directory, videoId, trackId, settings, next.cues);
            String[] saved = cache.read(next.cues.size());
            synchronized (this) {
                if (track != next) return;
                next.cache = cache;
                for (int i = 0; i < saved.length; i++) {
                    if (saved[i] != null && next.pending.get(i)) next.store(i, saved[i]);
                }
                next.replaying = next.completed > 0;
                next.ready = true;
            }
        });
    }

    // update() drives preview and cache work. Only displayAt() publishes a choice to the player.
    synchronized Frame displayAt(long positionMs) {
        Frame latest = update(positionMs);
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        CaptionRefiner.Job job = review;
        int i = t.active;
        // Give asynchronously loaded local caches one tick before committing the first on-screen cue.
        if (job != null && !job.loaded && !job.cancelled && now() - reviewStarted < 150
                && i >= 0 && t.cues.get(i).endMs - positionMs > 400 && !t.window.started()) return EMPTY;
        CaptionWindow.Line line = t.window.at(positionMs, i, t.preceding,
                i < 0 ? null : t.translations[i], job == null ? null : job.lines,
                job == null ? null : job.joined, job != null && job.complete);
        return new Frame(line == null ? "" : line.cue.text, line == null ? "" : line.text,
                latest.status, latest.translatedCount, latest.totalCount);
    }

    synchronized boolean usingReview() { return track != null && track.window.reviewing(); }
    synchronized long bufferedSpeech() { return track == null ? 0 : track.window.buffered(); }

    /** Call with the player's media clock, also while paused so finished results become visible. */
    public synchronized Frame update(long positionMs) {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        int following = t.firstStartingAfter(positionMs);
        int current = following - 1;
        while (current >= 0 && t.prefixEnd[current] > positionMs
                && t.cues.get(current).endMs <= positionMs) current--;
        if (current >= 0 && t.cues.get(current).endMs <= positionMs) current = -1;
        t.active = current;
        t.preceding = following - 1;
        int priority = current < 0 ? following : current;
        if (priority >= t.cues.size()) priority = 0;

        CaptionRefiner.Job job = review;
        if (job != null) {
            job.position = priority;
            if (job.complete) {
                // Keep both lines on the very same interval, including short gaps between words.
                int index = current >= 0 ? current : following - 1;
                CaptionCue joined = index < 0 ? null : job.joined.get(index);
                if (joined != null && positionMs >= joined.startMs && positionMs < joined.endMs) {
                    return new Frame(joined.text, job.lines.get(index), "", t.cues.size(), t.cues.size());
                }
                return new Frame(current < 0 ? "" : t.cues.get(current).text,
                        current < 0 ? "" : job.lines.get(current), "", t.cues.size(), t.cues.size());
            }
            // Partial proof belongs to the review buffer, never to the preview slots.
        }
        boolean canPreview = job == null || ((job.loaded || job.cancelled || now() - reviewStarted > 300)
                && !CaptionRefiner.SHARED.throttled());
        // Skip redundant preview calls deep inside a contiguous refined stretch. Resume lookahead
        // before reaching the low water mark, and immediately on any uncovered seek.
        if (job != null && t.window.reviewing() && t.window.buffered() > 16000
                && job.lines.get(priority) != null && Math.abs(t.lastPosition - positionMs) < 1500) canPreview = false;
        if (canPreview && t.ready && !t.pending.isEmpty() && !t.stopped) {
            boolean seek = t.lastPosition >= 0 && Math.abs(positionMs - t.lastPosition) > 5000;
            // Don't let a replay of translated lines schedule unrelated work elsewhere.
            // Keep a completed response from an already running request, and resume on a miss.
            if (seek || (current >= 0 && current < t.lastVisible && positionMs < t.lastPosition)) t.replaying = true;
            if (t.pending.get(priority) && current >= 0) t.replaying = false;
            if (seek && t.flight != null && t.pending.get(priority) && !t.flight.contains(priority)) {
                t.client.close();
                t.client = new TranslationService();
                t.flight = null;
            }
            if (!t.replaying && t.flight == null && now() >= t.retryAt) schedule(t, priority, t.completed == 0 || seek);
        }
        if (current >= 0) t.lastVisible = current;
        t.lastPosition = positionMs;
        String source = current < 0 ? "" : t.cues.get(current).text;
        String translated = current < 0 ? null : t.translations[current];
        return new Frame(source, translated == null ? "" : translated, t.status(), t.completed, t.cues.size());
    }

    /** Builds one batch forward from the playhead, then covers earlier cues once the end is reached. */
    private void schedule(Track t, int priority, boolean urgent) {
        int first = t.pending.nextSetBit(priority);
        if (review != null && (first < 0 || first >= priority + 4)) return;
        if (first < 0) first = t.pending.nextSetBit(0);
        List<Integer> indices = new ArrayList<>();
        List<String> source = new ArrayList<>();
        int chars = 0, units = 0;
        // Translate the currently visible line and a little context first. Larger batches fill the rest.
        int size = urgent ? Math.min(3, t.batchSize) : t.batchSize;
        for (int i = first; i >= 0 && source.size() < size; i = t.pending.nextSetBit(i + 1)) {
            if ((review != null && i >= priority + 8) || i > first + indices.size()) break;
            String text = t.cues.get(i).text;
            units += CaptionPlan.units(text);
            if (units > TranslationService.MAX_BATCH_CUES || chars + text.length() > TranslationService.MAX_BATCH_CHARS) break;
            indices.add(i);
            source.add(text);
            chars += text.length();
        }
        t.flight = indices;
        TranslationService client = t.client;
        worker.execute(() -> {
            List<String> translated;
            long started = now();
            try {
                int start = indices.get(0), end = start + indices.size();
                translated = client.translate(t.settings, source, TranslationService.context(t.cues, start - 2, start),
                        TranslationService.context(t.cues, end, end + 2), null, false);
            } catch (IOException failure) {
                List<String> valid = failure instanceof TranslationService.InvalidReply
                        ? ((TranslationService.InvalidReply) failure).partial : null;
                if (valid != null) t.cache.append(indices, valid);
                synchronized (this) {
                    if (track != t || t.flight != indices) return;
                    CaptionRefiner.logFailure("preview", failure, indices.size(), now() - started);
                    if (valid != null) {
                        for (int i = 0; i < indices.size(); i++) {
                            if (valid.get(i) != null) t.store(indices.get(i), valid.get(i));
                        }
                    }
                    if (review != null) CaptionRefiner.SHARED.throttle(failure);
                    t.failed(failure);
                }
                return;
            }
            t.cache.append(indices, translated);
            synchronized (this) {
                if (track != t || t.flight != indices) return;
                for (int i = 0; i < indices.size(); i++) t.store(indices.get(i), translated.get(i));
                t.flight = null;
                t.batchSize = Math.min(TranslationService.MAX_BATCH_CUES, t.batchSize + 2);
                t.failures = 0;
                t.error = "";
                t.retryAt = 0;
            }
        });
    }

    public synchronized void clear() {
        leaveReview();
        if (track != null) track.client.close();
        track = null;
    }

    @Override public synchronized void close() {
        closed = true;
        clear();
        worker.shutdownNow();
    }

    private static long now() { return TimeUnit.NANOSECONDS.toMillis(System.nanoTime()); }

    private static final class Track {
        final List<CaptionCue> cues = new ArrayList<>();
        final TranslationSettings settings;
        final boolean enabled;
        final long[] prefixEnd;
        final String[] translations;
        final BitSet pending = new BitSet();
        final BitSet singleRetry = new BitSet();
        TranslationService client = new TranslationService();
        CaptionCache cache;
        List<Integer> flight;
        int completed, failures, tooLong;
        int active = -1, preceding = -1;
        final CaptionWindow window;
        int batchSize = TranslationService.MAX_BATCH_CUES;
        boolean ready, stopped, replaying, credentialsRejected;
        int lastVisible = -1;
        long retryAt, lastPosition = -1;
        String error = "";

        Track(List<CaptionCue> input, TranslationSettings settings) {
            this.settings = settings;
            this.enabled = !TranslationSettings.OFF.equals(settings.mode) && settings.isConfigured();
            for (CaptionCue cue : input) {
                if (cue != null && cue.endMs > cue.startMs && cue.text != null && !cue.text.trim().isEmpty()) {
                    cues.add(cue);
                }
            }
            Collections.sort(cues, (a, b) -> Long.compare(a.startMs, b.startMs));
            window = new CaptionWindow(cues);
            prefixEnd = new long[cues.size()];
            translations = new String[cues.size()];
            long latestEnd = Long.MIN_VALUE;
            for (int i = 0; i < cues.size(); i++) {
                CaptionCue cue = cues.get(i);
                latestEnd = Math.max(cue.endMs, latestEnd);
                prefixEnd[i] = latestEnd;
                if (cue.text.length() <= TranslationService.MAX_CUE_CHARS) pending.set(i);
                else tooLong++;
            }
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
            if (!pending.get(index)) return;
            translations[index] = text;
            pending.clear(index);
            completed++;
        }

        void failed(IOException failure) {
            if (failure instanceof TranslationService.InvalidReply && flight.size() == 1) {
                int index = flight.get(0);
                if (singleRetry.get(index)) {
                    // One permanently malformed cue must not block the rest of the track.
                    // Leave it out of the cache so a later proof or session can fill it.
                    pending.clear(index);
                } else {
                    singleRetry.set(index);
                }
            }
            flight = null;
            failures++;
            long delay = 2000L << Math.min(failures - 1, 5);
            if (failure instanceof TranslationSettings.AccountChanged) {
                stopped = credentialsRejected = true;
            } else if (failure instanceof TranslationService.HttpError) {
                TranslationService.HttpError http = (TranslationService.HttpError) failure;
                credentialsRejected = http.statusCode == 401 || http.statusCode == 403;
                if (http.statusCode == 429) delay = Math.max(30000L, http.retryAfterSeconds * 1000L);
                else if (http.statusCode < 500 && http.statusCode != 408) stopped = true;
            } else {
                batchSize = Math.max(1, batchSize / 2);
                if (failure instanceof TranslationService.InvalidReply) {
                    batchSize = failures == 1 ? Math.min(2, batchSize) : 1;
                    delay = 450L << Math.min(4, failures - 1);
                }
            }
            stopped |= failures >= 5;
            retryAt = now() + delay;
            error = failure.getMessage();
        }

        String status() {
            if (TranslationSettings.OFF.equals(settings.mode)) return "";
            if (!enabled) return "设置密钥并选择模型后可翻译英文字幕";
            if (!error.isEmpty()) return error + (stopped ? " 可手动重试。" : " 将自动重试。");
            if (pending.isEmpty() && tooLong > 0) return tooLong + " 条字幕过长，已保留原文";
            return "";
        }
    }
}
