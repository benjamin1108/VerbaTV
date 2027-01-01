package dev.luma.youtubetv;

import android.content.Context;
import java.io.File;
import java.io.IOException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.Deque;
import java.util.Iterator;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.logging.Logger;

/**
 * Cross-video background review queue (at most {@link #MAX_TASKS} videos).
 * Foreground playback always preempts background work so the current video's
 * streaming drafts and review never wait behind previous videos.
 */
final class CaptionReviewQueue implements AutoCloseable {
    private static final Logger LOG = Logger.getLogger("VerbaCaptions");
    static final int MAX_TASKS = 5;
    private static final int DRAFT_CHUNK = 96;
    private static CaptionReviewQueue sharedInstance;

    static final class Job {
        final String video, kind, title, channel;
        final List<CaptionCue> cues;
        final TranslationSettings settings;

        Job(String video, String kind, List<CaptionCue> cues, TranslationSettings settings,
            String title, String channel) {
            this.video = video;
            this.kind = kind;
            this.cues = new ArrayList<>(cues);
            this.settings = settings;
            this.title = title;
            this.channel = channel;
        }

        boolean sameTarget(String accountId, String videoId, String trackKind) {
            String myAccount = settings.accountId == null ? "" : settings.accountId;
            String otherAccount = accountId == null ? "" : accountId;
            return myAccount.equals(otherAccount) && video.equals(videoId) && kind.equals(trackKind);
        }

        boolean invalid() {
            if (!settings.reviewEnabled || settings.provider == null || !settings.isConfigured()
                    || TranslationSettings.OFF.equals(settings.mode) || settings.superseded()) {
                return true;
            }
            try {
                settings.requireCurrent();
                return false;
            } catch (IOException changed) {
                return true;
            }
        }
    }

    static synchronized CaptionReviewQueue shared(Context context) {
        if (sharedInstance == null) {
            sharedInstance = new CaptionReviewQueue(new File(context.getApplicationContext().getCacheDir(), "ai-captions"));
        }
        return sharedInstance;
    }

    private final File directory;
    private final Deque<Job> pending = new ArrayDeque<>();
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final ExecutorService closer = Executors.newSingleThreadExecutor();
    private Job activeJob;
    private TranslationService activeClient;
    private volatile boolean preempted;
    private String foregroundVideo = "";
    private String foregroundAccount = "";
    private boolean foregroundBusy;
    private boolean closed;
    private int completedCount, evictedCount, preemptedCount;

    CaptionReviewQueue(File directory) {
        this.directory = directory;
    }

    synchronized void setForegroundState(String accountId, String videoId, boolean busy) {
        if (closed) return;
        foregroundAccount = accountId == null ? "" : accountId;
        foregroundVideo = videoId == null ? "" : videoId;
        foregroundBusy = busy;
        pruneInvalidLocked();
        // Remove the foreground video from background pending tasks so foreground owns it directly.
        for (Iterator<Job> it = pending.iterator(); it.hasNext();) {
            Job job = it.next();
            if (job.sameTarget(foregroundAccount, foregroundVideo, job.kind)
                    && job.video.equals(foregroundVideo)) {
                it.remove();
            }
        }
        if (activeJob != null) {
            boolean sameAsForeground = activeJob.video.equals(foregroundVideo)
                    && (activeJob.settings.accountId == null ? "" : activeJob.settings.accountId).equals(foregroundAccount);
            if (sameAsForeground || foregroundBusy) {
                preemptActiveLocked(!sameAsForeground);
            }
        } else if (!foregroundBusy && !pending.isEmpty()) {
            scheduleNextLocked();
        }
    }

    synchronized void enqueue(Job job) {
        if (closed || job == null || job.cues.isEmpty() || job.invalid()) return;
        for (CaptionCue c : job.cues) {
            if (c.text.length() > TranslationService.MAX_CUE_CHARS) return;
        }
        pruneInvalidLocked();
        String jobAcc = job.settings.accountId == null ? "" : job.settings.accountId;
        if (foregroundBusy && job.video.equals(foregroundVideo) && jobAcc.equals(foregroundAccount)) return;
        if (activeJob != null && activeJob.sameTarget(job.settings.accountId, job.video, job.kind)) return;
        for (Iterator<Job> it = pending.iterator(); it.hasNext();) {
            Job existing = it.next();
            if (existing.sameTarget(job.settings.accountId, job.video, job.kind)) {
                it.remove();
            }
        }
        // Total cross-video tasks (running + queued) must never exceed MAX_TASKS (5).
        int capacityForPending = activeJob != null ? MAX_TASKS - 1 : MAX_TASKS;
        while (pending.size() >= capacityForPending && !pending.isEmpty()) {
            pending.removeLast();
            evictedCount++;
        }
        if (capacityForPending == 0 && activeJob != null) {
            // Active takes 1 slot and MAX_TASKS >= 1, so capacityForPending >= 4 in normal operation.
            return;
        }
        // Newest departed video sits at the head so recently opened videos finish first.
        pending.addFirst(job);
        if (!foregroundBusy && activeJob == null) {
            scheduleNextLocked();
        }
    }

    synchronized void onAccountOrSettingsChanged() {
        pruneInvalidLocked();
        if (activeJob != null && activeJob.invalid()) {
            preemptActiveLocked(false);
        }
    }

    private void pruneInvalidLocked() {
        for (Iterator<Job> it = pending.iterator(); it.hasNext();) {
            if (it.next().invalid()) it.remove();
        }
    }

    private void preemptActiveLocked(boolean requeue) {
        if (activeJob == null) return;
        Job job = activeJob;
        TranslationService client = activeClient;
        activeJob = null;
        activeClient = null;
        preempted = true;
        preemptedCount++;
        if (requeue && !job.invalid()) {
            for (Iterator<Job> it = pending.iterator(); it.hasNext();) {
                Job existing = it.next();
                if (existing.sameTarget(job.settings.accountId, job.video, job.kind)) it.remove();
            }
            while (pending.size() >= MAX_TASKS) {
                pending.removeLast();
                evictedCount++;
            }
            pending.addFirst(job);
        }
        if (client != null) {
            client.cancel(closer);
        }
    }

    private void scheduleNextLocked() {
        pruneInvalidLocked();
        if (closed || foregroundBusy || activeJob != null || pending.isEmpty()) return;
        Job nextJob = pending.removeFirst();
        activeJob = nextJob;
        preempted = false;
        worker.execute(() -> runJob(nextJob));
    }

    private boolean shouldStop(Job job) {
        synchronized (this) {
            return closed || activeJob != job || foregroundBusy || job.invalid();
        }
    }

    private TranslationService bindClient(Job job, TranslationService client) {
        synchronized (this) {
            if (closed || activeJob != job || foregroundBusy) {
                client.cancel(closer);
                return null;
            }
            activeClient = client;
            return client;
        }
    }

    private void runJob(Job job) {
        boolean finished = false;
        try {
            if (shouldStop(job)) return;
            CaptionCache draftCache = CaptionCache.open(directory, job.video, job.kind, job.settings, job.cues);
            String[] drafts = draftCache.read(job.cues.size());
            BitSet missing = new BitSet();
            for (int i = 0; i < drafts.length; i++) {
                if (drafts[i] == null) missing.set(i);
            }
            boolean checklist = false;
            int guard = 0;
            while (!missing.isEmpty() && guard++ < job.cues.size() + 8) {
                if (shouldStop(job)) return;
                int first = missing.nextSetBit(0);
                BitSet batch = new BitSet();
                int limit = checklist ? DraftSequence.CHECKLIST_SIZE : DRAFT_CHUNK;
                for (int i = first; i >= 0 && batch.cardinality() < limit; i = missing.nextSetBit(i + 1)) {
                    batch.set(i);
                }
                TranslationService client = bindClient(job, new TranslationService(job.cues, checklist));
                if (client == null) return;
                String source = checklist
                        ? "Excerpt. Video title: " + org.json.JSONObject.quote(job.title == null ? "" : job.title)
                                + "\n[ID,startMs,endMs,English,hardBreakBefore,estimatedStart]:\n"
                                + TranslationService.transcript(job.cues, Math.max(0, first - 12),
                                        Math.min(job.cues.size(), batch.length() + 12))
                        : "Full transcript. Video title: " + org.json.JSONObject.quote(job.title == null ? "" : job.title)
                                + "\n[ID,startMs,endMs,English,hardBreakBefore,estimatedStart]:\n"
                                + TranslationService.transcript(job.cues, 0, job.cues.size());
                int[] savedInBatch = {0};
                try {
                    client.stream(job.settings, source, batch, first, (id, text) -> {
                        if (shouldStop(job)) throw new java.io.InterruptedIOException();
                        drafts[id] = text;
                        draftCache.append(id, text);
                        missing.clear(id);
                        savedInBatch[0]++;
                    });
                } catch (TranslationService.IncompleteReply partial) {
                    if (shouldStop(job)) return;
                    if (client.needsDraftChecklist || savedInBatch[0] == 0) checklist = true;
                    continue;
                }
                if (client.needsDraftChecklist) checklist = true;
            }
            if (!missing.isEmpty() || shouldStop(job)) return;
            CaptionPatch plan = CaptionPatch.create(job.cues, drafts, job.settings.targetLanguage, job.title, job.channel);
            CaptionPatchStore store = new CaptionPatchStore(directory, job.video, job.kind, job.settings, plan);
            if (store.load() != null) {
                finished = true;
                return;
            }
            TranslationService reviewClient = bindClient(job, new TranslationService());
            if (reviewClient == null) return;
            CaptionPatch.Result result = reviewClient.patch(job.settings, plan);
            if (shouldStop(job)) return;
            job.settings.requireCurrent();
            if (store.save(result)) {
                finished = true;
                LOG.info("stage=bg-patch video=" + job.video + " count=" + job.cues.size() + " changes=" + result.count);
            }
        } catch (Exception ignored) {
            // Failures in background tasks stay silent and leave existing draft cache intact.
        } finally {
            synchronized (this) {
                if (activeJob == job) {
                    activeClient = null;
                    activeJob = null;
                    if (finished) completedCount++;
                }
                if (!closed && !foregroundBusy && activeJob == null && !pending.isEmpty()) {
                    scheduleNextLocked();
                }
            }
        }
    }

    synchronized int queuedCount() {
        return pending.size() + (activeJob != null ? 1 : 0);
    }

    synchronized int completedCount() { return completedCount; }
    synchronized int evictedCount() { return evictedCount; }
    synchronized int preemptedCount() { return preemptedCount; }

    @Override
    public void close() {
        synchronized (this) {
            closed = true;
            pending.clear();
            if (activeClient != null) activeClient.cancel(closer);
            activeJob = null;
        }
        worker.shutdownNow();
        closer.shutdown();
    }

    boolean awaitStopped(long timeout, TimeUnit unit) throws InterruptedException {
        long nanos = unit.toNanos(timeout), start = System.nanoTime();
        return worker.awaitTermination(nanos, TimeUnit.NANOSECONDS)
                && closer.awaitTermination(Math.max(0L, nanos - (System.nanoTime() - start)), TimeUnit.NANOSECONDS);
    }
}
