package dev.luma.youtubetv;

import com.google.android.exoplayer2.VodRefill;

public final class AdaptiveRefillChecks {
    private static final long MB = 1024 * 1024;
    private static final long LOW = 8_000_000, HIGH = 16_000_000;
    private static void require(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
    private static long trigger(VodRefill controller) {
        return controller.plan().triggerUs(LOW, HIGH, 1f, 32 * MB, 4 * MB);
    }
    private static void healthy(VodRefill v) {
        v.sample(false, 300, 1000000, 2000000, 128 * MB);
        v.sample(true, 110, 150000, 128000, 128 * MB);
    }
    public static void main(String[] args) {
        VodRefill v = new VodRefill();
        require(trigger(v) > 15_000_000, "avoid waiting on startup");
        healthy(v);
        long stable = trigger(v);
        require(stable >= 15_000_000 && stable < HIGH, "stable link tops up near high water");
        v.sample(true, 7200, 120000, 128000, 128 * MB);
        require(trigger(v) > stable, "late audio first byte advances refill");
        healthy(v);
        require(trigger(v) > stable, "single fast request must not erase a long tail");
        for (int i = 0; i < 12; i++) healthy(v);
        require(trigger(v) == stable, "expire old latency");
        v.sample(false, 300, 6000, 2000000, 128 * MB);
        require(trigger(v) > stable, "delivery rate below selected rate");
        require(v.plan().triggerUs(LOW, HIGH, 1f, 32 * MB, 32 * MB) == LOW, "no extra refill at byte cap");
        require(v.plan().triggerUs(LOW, HIGH, 1f, 32 * MB, 32 * MB - 65536) == LOW, "reserve a batch");
        v.sample(false, 5500, 1500000, 2000000, 0);
        require(trigger(v) == LOW, "heap pressure disables speculation");
        require(v.plan().full(16_000_000, HIGH), "stop appending behind a discontinuity at the high watermark");
        require(!v.plan().full(12_000_000, HIGH), "room before the high watermark");
        v.reset();
        require(v.plan().tailMs == 0, "reset after seek");
        healthy(v);
        v.error();
        require(trigger(v) > stable, "retry risk");
        require(v.plan().triggerUs(5_000_000, 5_000_000, 1f, 32 * MB, 0) == 5_000_000, "explicit low profile");
        require(new VodRefill().plan().tailMs == 0, "independent players");
        v.sample(false, 1000, MB, 80_000_000, 320 * MB);
        require(v.plan().budget(32 << 20, 512 * MB) == 128 * MB, "UHD cap");
        require(v.plan().budget(32 << 20, 256 * MB) == 64 * MB, "small heap");
        require(v.plan().budget(8 << 20, 512 * MB) == 8 * MB, "explicit low memory");
        v.sample(true, 1000, MB, 128000, 0);
        require(v.plan().budget(32 << 20, 512 * MB) == 32 * MB, "heap pressure");
        v.reset();
        require(v.plan().budget(32 << 20, 512 * MB) == 32 * MB, "clear UHD budget on seek");
        System.out.println("AdaptiveRefillChecks passed");
    }
}
