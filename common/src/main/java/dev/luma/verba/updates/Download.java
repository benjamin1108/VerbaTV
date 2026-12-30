package dev.luma.verba.updates;

import java.io.Closeable;
import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.net.URL;
import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import javax.net.ssl.SSLException;

/** One transfer at a time per cache. Only a checked, complete byte range can be resumed. */
final class Download {
    static final int LANES = 4;
    private static final int BLOCK = 2 * 1024 * 1024;
    private static final int ATTEMPTS = 3;
    private final ReleaseInfo release;
    private final Network network;
    private final int block, lanes, backoffMs;
    private final URL origin;
    private final CountDownLatch redirectReady = new CountDownLatch(1);
    private volatile URL resolved;
    private DownloadStore store;
    private Meter meter;

    interface Network {
        Reply get(URL url, int start, int end, int lane, Cancel token) throws IOException;
    }

    static final class Reply implements Closeable {
        final URL url;
        final int code;
        final long length;
        final String range, encoding;
        final InputStream body;
        final Runnable close;
        Reply(URL url, int code, long length, String range, String encoding, InputStream body, Runnable close) {
            this.url = url;
            this.code = code;
            this.length = length;
            this.range = range;
            this.encoding = encoding;
            this.body = body;
            this.close = close;
        }
        @Override public void close() { close.run(); }
    }

    interface Progress { void update(Status status); }

    static final class Status {
        final int bytes, total, retries, saved;
        final long bytesPerSec;
        final boolean verifying;
        Status(int bytes, int total, int retries, int saved, long rate, boolean verifying) {
            this.bytes = bytes;
            this.total = total;
            this.retries = retries;
            this.saved = saved;
            this.bytesPerSec = rate;
            this.verifying = verifying;
        }
    }

    Download(ReleaseInfo info) throws IOException {
        this(info, GitHubHttp.INSTANCE, BLOCK, LANES, 400);
    }

    Download(ReleaseInfo info, Network network, int block, int lanes, int backoffMs) throws IOException {
        if (block <= 0 || lanes < 1 || lanes > LANES) throw new IllegalArgumentException();
        release = info;
        this.network = network;
        this.block = block;
        this.lanes = lanes;
        this.backoffMs = backoffMs;
        origin = new URL(ReleaseInfo.ROOT + "download/v" + info.version + "/" + info.asset);
        resolved = origin;
    }

    File fetch(File cache, Cancel token, Progress progress) throws IOException {
        token.check();
        store = new DownloadStore(cache, release, block);
        boolean[] complete = store.load();
        meter = new Meter(progress, complete);
        int first = 0;
        while (first < complete.length && complete[first]) first++;
        if (first < complete.length) {
            try {
                // Resolve GitHub's signed redirect once. On a fresh file a small first request
                // also lets a server without Range support send the entire APK in one GET.
                if (first == 0) {
                    if (!transfer(0, 0, true, token)) {
                        complete[0] = true;
                        remaining(complete, token);
                    }
                } else {
                    // Resume directly in the workers. A large first missing block may be slow.
                    remaining(complete, token);
                }
            } catch (SingleStream fallback) {
                token.check();
                store.reset();
                meter.reset();
                resolved = origin;
                transfer(-1, 0, true, token);
            }
        }
        token.check();
        meter.report(true, true);
        try {
            release.verify(store.part, token);
        } catch (UpdateError corrupt) {
            store.clear();
            throw corrupt;
        }
        token.check();
        return store.part;
    }

    private void remaining(boolean[] complete, Cancel parent) throws IOException {
        int count = 0;
        for (boolean done : complete) if (!done) count++;
        if (count == 0) return;
        int workers = Math.min(lanes, count);
        Cancel group = new Cancel();
        Runnable abort = group::cancel;
        parent.add(abort);
        AtomicInteger next = new AtomicInteger();
        AtomicReference<IOException> failure = new AtomicReference<>();
        CountDownLatch joined = new CountDownLatch(workers);
        for (int i = 0; i < workers; i++) {
            int lane = i;
            new Thread(() -> {
                try {
                    // Only lane zero resolves the signed URL. As soon as its headers are
                    // validated, the other lanes can read without waiting for its body.
                    if (lane != 0) {
                        try { redirectReady.await(); }
                        catch (InterruptedException e) {
                            Thread.currentThread().interrupt();
                            throw new java.io.InterruptedIOException();
                        }
                    }
                    group.check();
                    int index;
                    while ((index = next.getAndIncrement()) < complete.length) {
                        if (!complete[index]) transfer(index, lane, false, group);
                    }
                } catch (IOException | RuntimeException problem) {
                    IOException error = problem instanceof IOException ? (IOException) problem : new IOException(problem);
                    if (failure.compareAndSet(null, error)) group.cancel();
                } finally {
                    if (lane == 0) redirectReady.countDown(); // also release waiters on failure
                    joined.countDown();
                }
            }, "VerbaRange-" + i).start();
        }
        // Don't reset, reuse or verify a file that still has a live writer.
        boolean interrupted = false;
        for (;;) {
            try { joined.await(); break; }
            catch (InterruptedException cancelled) { interrupted = true; group.cancel(); }
        }
        parent.remove(abort);
        if (interrupted) Thread.currentThread().interrupt();
        parent.check();
        if (failure.get() != null) throw failure.get();
    }

    private static final class SingleStream extends IOException {}

    private boolean transfer(int index, int lane, boolean alone, Cancel token) throws IOException {
        int start = index < 0 ? -1 : store.start(index);
        int end = index < 0 ? -1 : store.end(index);
        for (int attempt = 0; ; attempt++) {
            token.check();
            URL url = attempt == 0 ? resolved : origin;
            try (Reply r = network.get(url, start, end, lane, token)) {
                token.check();
                if (!ReleaseInfo.trusted(r.url)) throw new UpdateError("无效的更新来源");
                if (index >= 0 && (r.code == 416 || (r.code == 200 && !alone))) throw new SingleStream();
                if (r.code == 200) {
                    validate(r, null, release.size);
                    if (index >= 0) {
                        // Once a full response replaces a partial file, none of the old
                        // offsets are valid, even if the full response breaks mid-body.
                        index = start = end = -1;
                        store.reset();
                        meter.reset();
                    }
                    write(r.body, -1, 0, release.size, token);
                    return true;
                }
                if (index >= 0 && r.code == 206) {
                    validate(r, "bytes " + start + "-" + end + "/" + release.size, end - start + 1);
                    resolved = r.url;
                    redirectReady.countDown();
                    write(r.body, index, start, end - start + 1, token);
                    return false;
                }
                // Obtain a fresh signed redirect on retry. Never retry a denial at the origin.
                boolean expired = (r.code == 401 || r.code == 403) && url != origin;
                boolean temporary = r.code == 408 || r.code == 500 || r.code == 502 || r.code == 503 || r.code == 504;
                if ((!expired && !temporary) || attempt == ATTEMPTS - 1) throw UpdateError.http(r.code);
            } catch (UpdateError | SSLException | SingleStream permanent) {
                throw permanent;
            } catch (IOException failure) {
                token.check();
                if (attempt == ATTEMPTS - 1) throw failure;
            }
            meter.retry(index);
            token.pause(backoffMs * (attempt + 1L));
        }
    }

    private static void validate(Reply reply, String expected, int bytes) throws IOException {
        if ((reply.length >= 0 && reply.length != bytes) || !"identity".equalsIgnoreCase(reply.encoding) ||
                (expected == null ? reply.range != null : !expected.equals(reply.range))) {
            throw new UpdateError("服务器返回的文件范围或大小不匹配，已停止下载");
        }
    }

    private void write(InputStream in, int index, int start, int bytes, Cancel token) throws IOException {
        byte[] buf = new byte[65536];
        int received = 0;
        try (RandomAccessFile file = new RandomAccessFile(store.part, "rw")) {
            file.seek(start);
            while (received < bytes) {
                token.check();
                int n = in.read(buf, 0, Math.min(buf.length, bytes - received));
                if (n < 0) throw new EOFException();
                token.check();
                file.write(buf, 0, n);
                received += n;
                meter.add(index, received, n);
            }
            if (in.read() != -1) throw new UpdateError("下载内容超过声明的大小");
            token.check();
            file.getFD().sync();
        }
        store.commit(index);
    }

    private final class Meter {
        private final Progress progress;
        private final int[] counts;
        private int saved, bytes, retries;
        private long last, transferred, rate;
        private long since = System.nanoTime();

        Meter(Progress progress, boolean[] done) {
            this.progress = progress;
            counts = new int[done.length];
            for (int i = 0; i < done.length; i++) if (done[i]) saved += counts[i] = store.bytes(i);
            bytes = saved;
            report(true, false);
        }

        synchronized void reset() {
            Arrays.fill(counts, 0);
            saved = bytes = 0;
            transferred = rate = 0;
            since = System.nanoTime();
            report(true, false);
        }

        synchronized void add(int index, int received, int n) {
            int slot = Math.max(0, index);
            bytes += received - counts[slot];
            counts[slot] = received;
            transferred += n;
            report(false, false);
        }

        synchronized void retry(int index) {
            retries++;
            int slot = Math.max(0, index);
            bytes -= counts[slot];
            counts[slot] = 0;
            report(true, false);
        }

        synchronized void report(boolean force, boolean verifying) {
            long now = System.nanoTime();
            if (!force && now - last < 300_000_000L) return;
            long ms = (now - since) / 1_000_000;
            if (ms >= 600) {
                long sample = transferred * 1000 / ms;
                rate = rate == 0 ? sample : (rate * 2 + sample) / 3;
                transferred = 0;
                since = now;
            }
            last = now;
            progress.update(new Status(bytes, release.size, retries, saved, rate, verifying));
        }
    }
}
