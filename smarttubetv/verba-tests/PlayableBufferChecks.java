package dev.luma.youtubetv;

import com.google.android.exoplayer2.PlayableBuffer;

/** Values in us. Replays the Android 9 DASH fault and variable SABR requests. */
public final class PlayableBufferChecks {
    private static int failures;

    private static void check(boolean ok, String label) {
        if (!ok) {
            System.err.println("FAIL " + label);
            failures++;
        }
    }

    public static void main(String[] args) {
        long low = PlayableBuffer.refillUs(8_000_000, 16_000_000, true);
        // Three 5 s segments. Each takes 7.15 s; allow 0.25 s extra scheduling per response.
        long remaining = low - 10_000;
        for (int i = 0; i < 3; i++) {
            remaining -= 7_400_000;
            check(remaining > 0, "stall before segment " + (i + 5));
            remaining += 5_000_000;
        }
        check(low < 16_000_000, "leave hysteresis");
        check(PlayableBuffer.refillUs(8_000_000, 16_000_000, false) == 8_000_000, "live");
        for (int seconds : new int[] {5, 30, 50}) {
            long same = seconds * 1_000_000L;
            check(PlayableBuffer.refillUs(same, same, true) == same, "fixed " + seconds);
        }
        check(PlayableBuffer.refillUs(50_000_000, 100_000_000, true) == 50_000_000, "highest");
        // The old request predicted 427.560. The last frame was actually 426.059.
        check(PlayableBuffer.positionUs(true, 355077000, 427560000, 426059000) == 426059000, "short response");
        check(PlayableBuffer.positionUs(true, 355077000, 375709000, 379513000) == 379513000, "long response");
        check(PlayableBuffer.positionUs(true, 355077000, 5000000, 364398000) == 364398000, "seek");
        check(PlayableBuffer.positionUs(true, 55000000, 60000000, Long.MIN_VALUE) == 55000000, "empty after seek");
        check(PlayableBuffer.positionUs(true, 0, 10000000, 4999000) == 4999000, "duplicate");
        check(PlayableBuffer.positionUs(false, 0, 10000000, 4999000) == 10000000, "indexed or live");
        check(PlayableBuffer.positionUs(true, 0, 10000000, 0) == 0, "no samples");
        if (failures > 0) throw new AssertionError(failures + " failed");
        System.out.println("PlayableBufferChecks passed");
    }
}
