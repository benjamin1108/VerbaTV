package dev.luma.youtubetv;

import java.io.File;
import java.io.IOException;
import java.net.SocketTimeoutException;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.Iterator;
import java.util.LinkedList;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReferenceArray;
import java.util.logging.Logger;

/** One proofreader for the whole process, separate from the latency-sensitive preview.
 * No Activity, player, View, or signed video URL is retained by a job. */
final class CaptionRefiner {
    static final int LIMIT = 5;
    static final long KEEP_AFTER_MS = 15000, HISTORY_MS = 10 * 60_000L;
    private static final Logger LOG = Logger.getLogger("VerbaCaptions");
    static final CaptionRefiner SHARED = new CaptionRefiner();
    private final LinkedList<Job> queue = new LinkedList<>();
    private final ScheduledExecutorService worker = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "VerbaProofreader");
        t.setDaemon(true);
        return t;
    });
    private boolean running;
    private Job foreground;
    private long cooldown;

    static long now() { return TimeUnit.NANOSECONDS.toMillis(System.nanoTime()); }

    static final class Job {
        final File directory;
        final String video, kind;
        final List<CaptionCue> cues;
        final TranslationSettings settings;
        final AtomicReferenceArray<String> lines;
        final AtomicReferenceArray<CaptionCue> joined;
        final BitSet pending = new BitSet();
        final byte[] attempts;
        volatile boolean complete, cancelled, fromDisk, loaded;
        volatile int position;
        private CaptionCache cache;
        private long entered, expires, readyAt;
        private int batch = 8, remaining, failures, separateBatches;
        private boolean retained;

        Job(File directory, String video, String kind, List<CaptionCue> cues, TranslationSettings settings) {
            this.directory = directory;
            this.video = video;
            this.kind = kind;
            this.cues = cues;
            this.settings = settings;
            lines = new AtomicReferenceArray<>(cues.size());
            joined = new AtomicReferenceArray<>(cues.size());
            attempts = new byte[cues.size()];
            remaining = cues.size();
            for (int i = 0; i < cues.size(); i++) {
                if (cues.get(i).text.length() <= TranslationService.MAX_CUE_CHARS) pending.set(i);
            }
        }

        private boolean sameConfig(TranslationSettings s) {
            return Objects.equals(s.accountId, settings.accountId) && s.endpoint.equals(settings.endpoint)
                    && s.apiKey.equals(settings.apiKey) && s.model.equals(settings.model)
                    && s.targetLanguage.equals(settings.targetLanguage);
        }

        private void save(int index, String text) {
            if (text == null || !pending.get(index)) return;
            lines.set(index, text);
            pending.clear(index);
            remaining--;
        }

        private void group(int start, int width) {
            if (width < 2) return;
            int end = start + width - 1;
            StringBuilder sentence = new StringBuilder(cues.get(start).text);
            for (int i = start + 1; i <= end; i++) sentence.append(' ').append(cues.get(i).text);
            CaptionCue phrase = new CaptionCue(cues.get(start).startMs, cues.get(end).endMs,
                    SpeechCues.clean(sentence.toString()));
            for (int i = start; i <= end; i++) joined.set(i, phrase);
        }

        private void restore() {
            cache = CaptionCache.open(directory, video, kind + "/proof-v2", settings, cues);
            String[] result = cache.read(cues.size());
            for (int i = 0; i < result.length; i++) {
                group(i, cache.width(i));
                save(i, result[i]);
            }
            fromDisk = remaining == 0;
            complete = fromDisk;
            loaded = true;
            readyAt = entered + 2200; // Give the first preview and media segments priority.
        }

        private void step() {
            if (cache == null) { restore(); return; }
            int first = pending.nextSetBit(Math.max(0, position));
            if (first < 0) first = pending.nextSetBit(0);
            if (first < 0) return;
            List<Integer> indices = new ArrayList<>();
            List<String> source = new ArrayList<>();
            int chars = 0, units = 0;
            // Contiguous runs make context meaningful. Missing entries become smaller repair jobs.
            for (int i = first; pending.get(i) && indices.size() < batch; i++) {
                String line = cues.get(i).text;
                units += CaptionPlan.units(line);
                if (units > TranslationService.MAX_BATCH_CUES || chars + line.length() > TranslationService.MAX_BATCH_CHARS) break;
                indices.add(i);
                source.add(line);
                chars += line.length();
            }
            long started = now();
            try (TranslationService client = new TranslationService()) {
                if (cancelled) return;
                int end = first + source.size();
                List<String> result = client.translate(settings, source, TranslationService.context(cues, first - 2, first),
                        TranslationService.context(cues, end, end + 2),
                        separateBatches > 0 ? null : CaptionBatch.limits(cues, first, indices.size()), true);
                if (cancelled) return;
                if (separateBatches > 0) separateBatches--;
                accept(indices, result);
                failures = 0;
                batch = Math.min(8, batch + 2);
            } catch (IOException e) {
                if (cancelled) return;
                logFailure("review", e, indices.size(), now() - started);
                if (e instanceof TranslationService.InvalidReply) {
                    TranslationService.InvalidReply invalid = (TranslationService.InvalidReply) e;
                    if (invalid.reason.startsWith("unsafe_merge") || invalid.reason.startsWith("invalid_span")
                            || invalid.reason.startsWith("non_adjacent")) separateBatches = 4;
                    List<String> partial = invalid.partial;
                    if (partial != null) accept(indices, partial);
                    batch = Math.max(1, indices.size() / 2);
                    if (indices.size() == 1 && ++attempts[first] >= 2) pending.clear(first);
                    readyAt = now() + 600;
                } else if (permanent(e)) {
                    cancelled = true;
                } else {
                    batch = Math.max(1, batch / 2);
                    readyAt = now() + (2000L << Math.min(5, failures));
                    SHARED.throttle(e);
                }
                if (++failures >= 6) cancelled = true;
            }
        }

        private void accept(List<Integer> indices, List<String> result) {
            cache.append(indices, result);
            for (int i = 0; i < indices.size(); i++) {
                group(indices.get(i), CaptionBatch.width(result, i));
                save(indices.get(i), result.get(i));
            }
            // One volatile publication after all slots are written. A skipped line prevents the swap.
            if (remaining == 0) complete = true;
        }
    }

    static boolean permanent(IOException e) {
        if (e instanceof TranslationSettings.AccountChanged) return true;
        if (!(e instanceof TranslationService.HttpError)) return false;
        int code = ((TranslationService.HttpError) e).statusCode;
        return code < 500 && code != 429 && code != 408;
    }

    static void logFailure(String stage, IOException error, int count, long ms) {
        String type = error instanceof TranslationService.HttpError ? "http_" + ((TranslationService.HttpError) error).statusCode
                : error instanceof TranslationService.InvalidReply ? ((TranslationService.InvalidReply) error).reason
                : error instanceof SocketTimeoutException ? "timeout"
                : error instanceof TranslationSettings.AccountChanged ? "account_changed" : "transport";
        LOG.info("stage=" + stage + " failure=" + type + " cues=" + count + " elapsedMs=" + ms);
    }

    synchronized void throttle(IOException e) {
        if (e instanceof TranslationService.HttpError && ((TranslationService.HttpError)e).statusCode == 429) {
            cooldown = Math.max(cooldown, now() + Math.max(30000L,
                    1000L * ((TranslationService.HttpError)e).retryAfterSeconds));
        }
    }

    synchronized boolean throttled() { return now() < cooldown; }

    synchronized Job focus(File dir, String video, String kind, List<CaptionCue> cues, TranslationSettings settings) {
        long time = now();
        Job job = null;
        for (Iterator<Job> it = queue.iterator(); it.hasNext();) {
            Job old = it.next();
            if (!old.sameConfig(settings) || old.cancelled || old.expires <= time) {
                old.cancelled = true;
                it.remove();
            } else if (old.video.equals(video)) {
                it.remove();
                // A newly loaded track can differ. Re-read its matching lines on the worker.
                if (old.kind.equals(kind) && old.cues == cues) job = old;
                else old.cancelled = true;
            }
        }
        if (foreground != null && foreground != job) leave(foreground);
        if (job == null) job = new Job(dir, video, kind, cues, settings);
        foreground = job;
        job.entered = time;
        job.expires = Long.MAX_VALUE;
        queue.addFirst(job);
        while (queue.size() > LIMIT) queue.removeLast().cancelled = true;
        if (!running) {
            running = true;
            worker.execute(this::pump);
        }
        return job;
    }

    void leave(Job job) { leave(job, now()); }

    synchronized void leave(Job job, long time) {
        if (job == null || foreground != job) return;
        foreground = null;
        job.retained |= time - job.entered >= KEEP_AFTER_MS;
        job.expires = time + HISTORY_MS;
        if (!job.retained || job.complete) {
            queue.remove(job);
            job.cancelled = !job.complete;
        }
    }

    synchronized void reset() {
        for (Job job : queue) job.cancelled = true;
        foreground = null;
        cooldown = 0;
        queue.clear();
    }

    synchronized int size() { return queue.size(); }

    private void pump() {
        Job next = null;
        synchronized (this) {
            long time = now();
            for (Iterator<Job> it = queue.iterator(); it.hasNext();) {
                Job job = it.next();
                if (job.cancelled || job.expires <= time || job.complete || job.pending.isEmpty()) {
                    it.remove();
                    if (job == foreground) foreground = null;
                    continue;
                }
                if (job.cache == null || (time >= cooldown && time >= job.readyAt)) { next = job; break; }
                // Leave bandwidth for the newly opened video during its first seconds.
                if (job == foreground && time < job.entered + 2200) break;
            }
            if (queue.isEmpty()) { running = false; return; }
        }
        if (next != null) {
            try { next.step(); }
            catch (RuntimeException unexpected) {
                next.cancelled = true;
                LOG.warning("stage=review failure=local");
            }
        }
        // Re-evaluate recency after *every* batch, even if the last job still has hours left.
        worker.schedule(this::pump, next == null ? 250 : 80, TimeUnit.MILLISECONDS);
    }
}
