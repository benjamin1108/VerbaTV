package com.google.android.exoplayer2;

/** Refill decisions in media time. Transport cursors and sample timestamps are distinct. */
public final class PlayableBuffer {
  private PlayableBuffer() {}

  public static long refillUs(long minUs, long maxUs, boolean onDemand) {
    // Unknown or volatile link. Leave only a scheduling margin below the ceiling.
    // The per-player plan can add a small amount of hysteresis for a stable link.
    if (!onDemand || minUs >= 30_000_000L) return minUs;
    return Math.max(minUs, maxUs - 100_000L);
  }

  public static long positionUs(boolean estimated, long seekUs, long completedUs, long queuedUs) {
    long sampleEndUs = Math.max(seekUs, queuedUs);
    return estimated ? sampleEndUs : Math.max(sampleEndUs, completedUs);
  }
}
