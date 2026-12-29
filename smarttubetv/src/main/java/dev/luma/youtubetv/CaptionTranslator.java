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

    /** Call with the player's media clock, also while paused so finished results become visible. */
    public synchronized Frame update(long positionMs) {
        Track t = track;
        if (t == null || t.cues.isEmpty()) return EMPTY;
        int following = t.firstStartingAfter(positionMs);
        int current = following - 1;
        while (current >= 0 && t.prefixEnd[current] > positionMs
                && t.cues.get(current).endMs <= positionMs) current--;
        if (current >= 0 && t.cues.get(current).endMs <= positionMs) current = -1;
        int priority = current < 0 ? following : current;
        if (priority >= t.cues.size()) priority = 0;

        if (t.ready && !t.pending.isEmpty() && !t.stopped) {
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
        if (first < 0) first = t.pending.nextSetBit(0);
        List<Integer> indices = new ArrayList<>();
        List<String> source = new ArrayList<>();
        int chars = 0;
        // Translate the currently visible line and a little context first. Larger batches fill the rest.
        int size = urgent ? Math.min(3, t.batchSize) : t.batchSize;
        for (int i = first; i >= 0 && source.size() < size; i = t.pending.nextSetBit(i + 1)) {
            String text = t.cues.get(i).text;
            if (chars + text.length() > TranslationService.MAX_BATCH_CHARS) break;
            indices.add(i);
            source.add(text);
            chars += text.length();
        }
        t.flight = indices;
        TranslationService client = t.client;
        worker.execute(() -> {
            List<String> translated;
            try {
                translated = client.translateBatch(t.settings, source);
            } catch (IOException failure) {
                synchronized (this) {
                    if (track == t && t.flight == indices) t.failed(failure);
                }
                return;
            }
            t.cache.append(indices, translated);
            synchronized (this) {
                if (track != t || t.flight != indices) return;
                for (int i = 0; i < indices.size(); i++) t.store(indices.get(i), translated.get(i));
                t.flight = null;
                t.failures = 0;
                t.error = "";
                t.retryAt = 0;
            }
        });
    }

    public synchronized void clear() {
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
        TranslationService client = new TranslationService();
        CaptionCache cache;
        List<Integer> flight;
        int completed, failures, tooLong;
        int batchSize = TranslationService.MAX_BATCH_CUES;
        boolean ready, stopped, replaying;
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
            translations[index] = text;
            pending.clear(index);
            completed++;
        }

        void failed(IOException failure) {
            flight = null;
            failures++;
            long delay = 2000L << Math.min(failures - 1, 5);
            if (failure instanceof TranslationSettings.AccountChanged) {
                stopped = true;
            } else if (failure instanceof TranslationService.HttpError) {
                TranslationService.HttpError http = (TranslationService.HttpError) failure;
                if (http.statusCode == 429) delay = Math.max(30000L, http.retryAfterSeconds * 1000L);
                else if (http.statusCode < 500 && http.statusCode != 408) stopped = true;
            } else {
                batchSize = Math.max(1, batchSize / 2);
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
