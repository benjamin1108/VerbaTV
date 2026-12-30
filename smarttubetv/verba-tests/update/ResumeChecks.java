package dev.luma.verba.updates;

import java.io.*;
import java.net.URL;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/** A slow first outstanding block must not serialize all other work after a restart. */
public final class ResumeChecks {
    private static final int BLOCK = DownloadChecks.BLOCK;
    private static final byte[] DATA = DownloadChecks.DATA;
    private static final class SlowFirst implements Download.Network {
        final CountDownLatch started = new CountDownLatch(4);
        final AtomicInteger origin = new AtomicInteger(), count = new AtomicInteger();
        @Override public Download.Reply get(URL url, int start, int end, int lane, Cancel token) throws IOException {
            if (url.getHost().equals("github.com")) origin.incrementAndGet();
            count.incrementAndGet();
            DownloadChecks.require(start >= BLOCK, "requested an already completed block");
            started.countDown();
            int size = end - start + 1;
            InputStream stream = new FilterInputStream(new ByteArrayInputStream(DATA, start, size)) {
                @Override public int read(byte[] bytes, int offset, int length) throws IOException {
                    if (start == BLOCK) {
                        try {
                            DownloadChecks.require(started.await(1200, TimeUnit.MILLISECONDS),
                                    "resumption waited for a whole slow block before starting the other lanes");
                        } catch (InterruptedException ex) { throw new InterruptedIOException(); }
                    }
                    return super.read(bytes, offset, length);
                }
            };
            return new Download.Reply(new URL("https://release-assets.githubusercontent.com/download"),206,size,
                    "bytes " + start + "-" + end + "/" + DATA.length, "identity", stream, () -> {});
        }
    }

    public static void main(String[] args) throws Exception {
        ReleaseInfo r = DownloadChecks.info(2509, DATA);
        File dir = DownloadChecks.temp();
        DownloadChecks.rejects(() -> DownloadChecks.run(new DownloadChecks.Fake("interrupt"),
                dir, r, new Cancel(), new ArrayList<>()), "interrupted first session");
        SlowFirst net = new SlowFirst();
        File file = new Download(r, net, BLOCK, 4, 1).fetch(dir, new Cancel(), status -> {});
        DownloadChecks.require(Arrays.equals(DATA, Files.readAllBytes(file.toPath())), "resumed file");
        DownloadChecks.require(net.count.get() == 11 && net.origin.get() == 1, "redundant origin requests");
        System.out.println("Restart after one block overlaps remaining reads after validated headers, one origin request.");
    }
}
