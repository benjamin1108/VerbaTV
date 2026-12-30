package dev.luma.youtubetv;

import com.google.android.exoplayer2.source.ContiguousQueue;

public final class ContiguousQueueChecks {
    private static void check(long expected, long actual) {
        if (expected != actual) throw new AssertionError("Expected " + expected + ", got " + actual);
    }
    public static void main(String[] args) {
        ContiguousQueue q = new ContiguousQueue();
        long[] pts = {300000, 200000, 1400000, 1500000, 0, 100000};
        check(Long.MIN_VALUE, q.endUs(pts, 4, 20, 0, 0));
        check(100000, q.endUs(pts, 4, 20, 0, 2));
        check(300000, q.endUs(pts, 4, 20, 0, 6));
        check(300000, q.endUs(pts, 5, 21, 1, 5));
        check(1500000, q.endUs(pts, 5, 21, 3, 5));
        check(300000, q.endUs(pts, 4, 20, 0, 6));
        q.reset();
        pts[2] = 400000;
        pts[3] = 500000;
        check(500000, q.endUs(pts, 4, 20, 0, 6));
        check(Long.MIN_VALUE, q.endUs(pts, 4, 20, 6, 6));
        System.out.println("ContiguousQueueChecks passed");
    }
}
