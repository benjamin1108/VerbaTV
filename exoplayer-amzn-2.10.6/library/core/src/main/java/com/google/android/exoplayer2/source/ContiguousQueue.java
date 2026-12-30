package com.google.android.exoplayer2.source;

/** Incremental PTS scan over a sample ring. Called under SampleMetadataQueue's lock. */
public final class ContiguousQueue {
  private int first, next;
  private long end;

  public void reset() {
    next = 0;
  }

  public long endUs(long[] pts, int head, int base, int read, int length) {
    if (read == length) return Long.MIN_VALUE;
    int start = base + read;
    if (start < first || start >= next || next > base + length) {
      first = start;
      next = start;
      end = Long.MIN_VALUE;
    }
    while (next < base + length) {
      int i = head + (next - base);
      long t = pts[i < pts.length ? i : i - pts.length];
      // Accommodate B-frame reordering and packet jitter. An unread discontinuity
      // bounds the current island until the renderer crosses it or a seek resets it.
      if (end != Long.MIN_VALUE && t - end > 500_000) break;
      end = Math.max(end, t);
      next++;
    }
    return end;
  }
}
