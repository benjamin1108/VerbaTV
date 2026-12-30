package com.google.android.exoplayer2.source.sabr;

import android.net.Uri;
import androidx.annotation.Nullable;
import com.google.android.exoplayer2.C;
import com.google.android.exoplayer2.Format;
import com.google.android.exoplayer2.PlaybackTrace;
import com.google.android.exoplayer2.extractor.DefaultExtractorInput;
import com.google.android.exoplayer2.source.sabr.manifest.SabrManifest;
import com.google.android.exoplayer2.source.sabr.parser.SabrStream;
import com.google.android.exoplayer2.source.sabr.parser.misc.Utils;
import com.google.android.exoplayer2.source.sabr.parser.ump.UMPDecoder;
import com.google.android.exoplayer2.source.sabr.parser.ump.UMPPart;
import com.google.android.exoplayer2.source.sabr.parser.ump.UMPPartId;
import com.google.android.exoplayer2.source.sabr.protos.videostreaming.MediaHeader;
import com.google.android.exoplayer2.source.sabr.protos.videostreaming.NextRequestPolicy;
import com.google.android.exoplayer2.source.sabr.protos.videostreaming.VideoPlaybackAbrRequest;
import com.google.android.exoplayer2.upstream.DataSink;
import com.google.android.exoplayer2.upstream.DataSource;
import com.google.android.exoplayer2.upstream.DataSpec;
import com.google.android.exoplayer2.upstream.TeeDataSource;
import com.google.android.exoplayer2.upstream.TransferListener;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Future;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** 仅点播视频。以实际分片头驱动流水线，只有播放线程可以提交 SABR 会话状态。 */
final class SabrVodPrefetcher implements SabrStream.VodListener {
    private static final ThreadPoolExecutor POOL = new ThreadPoolExecutor(0, 8, 10, TimeUnit.SECONDS,
            new SynchronousQueue<>(), task -> {
                Thread thread = new Thread(task, "VerbaVod");
                thread.setDaemon(true);
                return thread;
            });
    private final DataSource.Factory factory;
    private final TransferListener listener;
    private final int requested;
    private final Map<Long, Fetch> pending = new HashMap<>();
    private SabrManifest manifest;
    private VideoPlaybackAbrRequest template;
    private DataSpec spec;
    private int itag, session, lanes;
    private long bufferedDurationUs;
    private Fetch reading;

    SabrVodPrefetcher(DataSource.Factory factory, @Nullable TransferListener listener, int requested) {
        this.factory = factory;
        this.listener = listener;
        this.requested = requested;
    }

    static int connections(int requested, int bitrate) {
        if (requested != 0) return Math.max(1, Math.min(8, requested));
        return bitrate >= 40_000_000 ? 5 : bitrate >= 12_000_000 ? 3 : bitrate >= 3_000_000 ? 2 : 1;
    }

    synchronized void setBufferedDurationUs(long durationUs) {
        bufferedDurationUs = durationUs;
    }

    // 缓存短时优先当前分片。只限制新增请求，不丢弃已经下载的分片。
    static int activeLimit(int lanes, long bufferedUs) {
        if (bufferedUs < 5_000_000) return Math.min(lanes, 3);
        if (bufferedUs < 11_000_000) return Math.min(lanes, 5);
        return lanes;
    }

    synchronized DataSource select(SabrStream stream, SabrManifest manifest, int itag, Format format,
                                  int session, DataSpec spec, DataSource fallback) {
        int lanes = connections(requested, format.bitrate);
        if (this.manifest != manifest || this.session != session || this.itag != itag || this.spec == null
                || !android.text.TextUtils.equals(this.spec.uri.getHost(), spec.uri.getHost())) clear();
        if (lanes <= 1 || stream.getBackoffTimeMs() > 0 || spec.httpBody == null || manifest.isLive()) {
            clear();
            stream.removeVodListener(this);
            return fallback;
        }
        try {
            template = VideoPlaybackAbrRequest.parseFrom(spec.httpBody);
        } catch (IOException e) {
            clear();
            stream.removeVodListener(this);
            return fallback;
        }
        this.manifest = manifest;
        this.itag = itag;
        this.session = session;
        this.spec = spec;
        this.lanes = lanes;
        stream.setVodListener(this);
        MediaHeader last = stream.getInitializedFormat(itag);
        long seq = last != null && last.hasSequenceNumber() ? last.getSequenceNumber() + 1L : -1;
        reading = pending.remove(seq);
        boolean hit = reading != null && reading.ready();
        if (PlaybackTrace.ENABLED) PlaybackTrace.event("vod=" + (hit ? 1 : 0) + " lanes=" + lanes
                + " activeLimit=" + activeLimit(lanes, bufferedDurationUs)
                + " seq=" + seq + " pending=" + pending.size() + " cached=" + (hit ? reading.pipe.bytes : 0));
        if (hit) return new Reader(reading, fallback);
        if (reading != null) reading.cancel();
        reading = null;
        dropPending();
        return fallback;
    }

    @Override
    public synchronized boolean hasNext(long sequence) {
        Fetch fetch = pending.get(sequence);
        return fetch != null && fetch.ready();
    }

    @Override
    public synchronized void onHeader(MediaHeader raw) {
        MediaHeader header = normalize(raw);
        if (header == null || header.getFormatId().getItag() != itag) return;
        // 前台已经读过的序号无需再下载。只从连续且已验证的响应头向前扩展。
        while (hasNext(header.getSequenceNumber() + 1L)) {
            header = pending.get(header.getSequenceNumber() + 1L).header;
        }
        schedule(header);
    }

    static @Nullable MediaHeader normalize(MediaHeader header) {
        if (header.getIsInitSeg() || !header.hasSequenceNumber() || !header.hasFormatId()) return null;
        if ((!header.hasStartMs() || !header.hasDurationMs()) && header.getTimeRange().getTimescale() > 0) {
            int scale = header.getTimeRange().getTimescale();
            MediaHeader.Builder builder = header.toBuilder();
            if (!header.hasStartMs() && header.getTimeRange().hasStartTicks()) {
                builder.setStartMs(Utils.ticksToMs(header.getTimeRange().getStartTicks(), scale));
            }
            if (!header.hasDurationMs() && header.getTimeRange().hasDurationTicks()) {
                builder.setDurationMs(Utils.ticksToMs(header.getTimeRange().getDurationTicks(), scale));
            }
            header = builder.build();
        }
        return header.hasStartMs() && header.getStartMs() >= 0 && header.getDurationMs() > 0 ? header : null;
    }

    private void schedule(MediaHeader last) {
        long next = last.getSequenceNumber() + 1L;
        if (template == null || pending.size() >= activeLimit(lanes, bufferedDurationUs) - 1 || pending.containsKey(next)
                || manifest.getSessionId() != session || manifest.isSessionRefreshPending()) return;
        long start = last.getStartMs() + last.getDurationMs();
        if (manifest.durationMs > 0 && start >= manifest.durationMs - 1) return;
        Uri uri = Uri.parse(manifest.getRequestUrl(C.TRACK_TYPE_VIDEO));
        if (!android.text.TextUtils.equals(spec.uri.getHost(), uri.getHost())) return;
        DataSpec request = new DataSpec(uri, DataSpec.HTTP_METHOD_POST,
                manifest.createVodRequestAfter(template, last).toByteArray(), 0, 0, C.LENGTH_UNSET,
                spec.key, DataSpec.FLAG_MEDIA_AT_LINE_SPEED, spec.httpRequestHeaders);
        Fetch fetch = new Fetch();
        pending.put(next, fetch);
        try {
            fetch.task = POOL.submit(() -> load(fetch, request, last));
        } catch (RejectedExecutionException busy) {
            pending.remove(next);
        }
    }

    private void load(Fetch fetch, DataSpec request, MediaHeader last) {
        DataSource source = null;
        try {
            if (fetch.pipe.cancelled) return;
            source = new TeeDataSource(factory.createDataSource(), fetch.pipe);
            if (listener != null) source.addTransferListener(listener);
            source.open(request);
            DefaultExtractorInput input = new DefaultExtractorInput(source, 0, C.LENGTH_UNSET);
            UMPDecoder decoder = new UMPDecoder();
            UMPPart part;
            while (!Thread.currentThread().isInterrupted() && (part = decoder.decode(input)) != null) {
                if (part.partId == UMPPartId.NEXT_REQUEST_POLICY) {
                    if (NextRequestPolicy.parseFrom(part.toStream()).getBackoffTimeMs() > 0) {
                        throw new IOException("Retry on foreground after backoff");
                    }
                } else if (part.partId == UMPPartId.MEDIA_HEADER) {
                    MediaHeader raw = MediaHeader.parseFrom(part.toStream());
                    if (raw.getIsInitSeg()) continue;
                    MediaHeader header = normalize(raw);
                    if (!follows(last, header)) throw new IOException("Unexpected segment");
                    synchronized (this) {
                        if (pending.get(last.getSequenceNumber() + 1L) != fetch) return;
                        fetch.header = header;
                        schedule(header);
                    }
                } else {
                    if (part.partId == UMPPartId.SABR_ERROR || part.partId == UMPPartId.SABR_REDIRECT
                            || part.partId == UMPPartId.SABR_SEEK || part.partId == UMPPartId.RELOAD_PLAYER_RESPONSE) {
                        throw new IOException("Retry on foreground");
                    }
                    part.skip();
                    if (part.partId == UMPPartId.MEDIA_END && fetch.header != null) {
                        fetch.pipe.finish();
                        return;
                    }
                }
            }
            throw new IOException("Incomplete segment");
        } catch (IOException | RuntimeException e) {
            fetch.pipe.failed = true;
            if (PlaybackTrace.ENABLED && !fetch.pipe.cancelled) PlaybackTrace.event("vodError=1 seq="
                    + (last.getSequenceNumber() + 1) + " bytes=" + fetch.pipe.bytes);
        } finally {
            if (source != null) {
                try { source.close(); } catch (IOException ignored) {}
            }
        }
    }

    static boolean follows(MediaHeader last, @Nullable MediaHeader next) {
        return next != null && last.getFormatId().equals(next.getFormatId())
                && next.getSequenceNumber() == last.getSequenceNumber() + 1L
                && Math.abs(next.getStartMs() - last.getStartMs() - last.getDurationMs()) <= 2;
    }

    private void dropPending() {
        for (Fetch fetch : pending.values()) fetch.cancel();
        pending.clear();
    }

    synchronized void clear() {
        template = null;
        spec = null;
        if (reading != null) reading.cancel();
        reading = null;
        dropPending();
    }

    private final class Fetch {
        final Pipe pipe = new Pipe((int) Math.min(24L << 20, Runtime.getRuntime().maxMemory() / 6 / lanes));
        MediaHeader header;
        Future<?> task;

        boolean ready() { return header != null && !pipe.failed && !pipe.cancelled; }

        void cancel() {
            pipe.cancelled = true;
            task.cancel(true);
            pipe.pages.clear();
        }
    }

    // 固定大小的页按需分配。读端追上下载进度时等待下一页，不等整个分片。
    static final class Pipe implements DataSink {
        static final int PAGE = 64 * 1024;
        final ArrayBlockingQueue<byte[]> pages;
        volatile boolean failed, cancelled;
        volatile long bytes;
        private byte[] page = new byte[PAGE];
        private int used;

        Pipe(int budget) { pages = new ArrayBlockingQueue<>(Math.max(1, budget / PAGE)); }

        @Override public void open(DataSpec spec) {}
        @Override public void close() {}

        private void send(byte[] data) throws IOException {
            try {
                if (cancelled || !pages.offer(data, 20, TimeUnit.SECONDS)) throw new InterruptedIOException();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new InterruptedIOException();
            }
        }

        @Override public void write(byte[] data, int offset, int length) throws IOException {
            while (length > 0) {
                int count = Math.min(length, PAGE - used);
                System.arraycopy(data, offset, page, used, count);
                used += count;
                offset += count;
                length -= count;
                bytes += count;
                if (used == PAGE) {
                    send(page);
                    page = new byte[PAGE];
                    used = 0;
                }
            }
        }

        void finish() throws IOException {
            if (used > 0) send(Arrays.copyOf(page, used));
            send(new byte[0]);
        }

        byte[] take() throws IOException {
            try {
                for (int i = 0; i < 100 && !cancelled && !failed; i++) {
                    byte[] next = pages.poll(100, TimeUnit.MILLISECONDS);
                    if (next != null) return next;
                }
                throw new IOException("Prefetch interrupted");
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new InterruptedIOException();
            }
        }
    }

    private static final class Reader implements DataSource {
        private final Fetch fetch;
        private final DataSource upstream;
        private byte[] page;
        private int position;
        private Uri uri;
        private boolean retry;

        Reader(Fetch fetch, DataSource upstream) {
            this.fetch = fetch;
            this.upstream = upstream;
        }

        @Override public void addTransferListener(TransferListener listener) { upstream.addTransferListener(listener); }
        @Override public Uri getUri() { return retry ? upstream.getUri() : uri; }

        @Override public long open(DataSpec request) throws IOException {
            retry = uri != null || !fetch.ready() || request.position != 0;
            uri = request.uri;
            return retry ? upstream.open(request) : C.LENGTH_UNSET;
        }

        @Override public int read(byte[] buffer, int offset, int length) throws IOException {
            if (retry) return upstream.read(buffer, offset, length);
            if (length == 0) return 0;
            if (page == null || (position == page.length && position > 0)) {
                page = fetch.pipe.take();
                position = 0;
            }
            if (page.length == 0) return C.RESULT_END_OF_INPUT;
            int n = Math.min(length, page.length - position);
            System.arraycopy(page, position, buffer, offset, n);
            position += n;
            return n;
        }

        @Override public void close() throws IOException {
            fetch.cancel();
            page = null;
            if (retry) upstream.close();
        }
    }
}
