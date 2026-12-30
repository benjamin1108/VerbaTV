package com.google.android.exoplayer2;

/**
 * One instance per player. The analytics thread records completed batches and publishes
 * a small immutable snapshot. No IO, allocation or locks in the playback loop.
 */
public final class VodRefill {
  private static final int HISTORY = 8;
  private final Track audio = new Track();
  private final Track video = new Track();
  private volatile Plan plan = Plan.EMPTY;
  private int recovery;
  private int videoBitrate;

  public void reset() {
    audio.reset();
    video.reset();
    recovery = 0;
    videoBitrate = 0;
    plan = Plan.EMPTY;
  }

  public void error() {
    recovery = HISTORY;
    publish(plan.heapRoom);
  }

  public void sample(boolean isAudio, long elapsedMs, long bytes, int bitrate, long heapRoom) {
    if (elapsedMs < 0 || bytes <= 0) return;
    if (!isAudio) videoBitrate = bitrate;
    (isAudio ? audio : video).add(Math.max(1, elapsedMs), bytes, bitrate);
    if (recovery > 0) recovery--;
    publish(heapRoom);
  }

  public Plan plan() {
    return plan;
  }

  private void publish(long heapRoom) {
    plan = new Plan(Math.max(audio.tail, video.tail), Math.min(audio.capacity, video.capacity),
        audio.peak + video.peak, heapRoom, recovery > 0, videoBitrate);
  }

  private static final class Track {
    final long[] duration = new long[HISTORY];
    final long[] size = new long[HISTORY];
    final double[] ratio = new double[HISTORY];
    int count, index;
    long peak, tail;
    double capacity = Double.POSITIVE_INFINITY;

    void reset() {
      count = index = 0;
      peak = tail = 0;
      capacity = Double.POSITIVE_INFINITY;
    }

    void add(long elapsedMs, long bytes, int bitrate) {
      duration[index] = elapsedMs;
      size[index] = bytes;
      // Includes the first-byte wait, unlike a transfer-only bandwidth estimate.
      ratio[index] = bitrate > 0 ? (bytes * 8000.0 / elapsedMs) / bitrate : 1.0;
      count = Math.min(HISTORY, count + 1);
      index = (index + 1) % HISTORY;
      peak = tail = 0;
      capacity = Double.POSITIVE_INFINITY;
      for (int i = 0; i < count; i++) {
        tail = Math.max(tail, duration[i]);
        peak = Math.max(peak, size[i]);
        capacity = Math.min(capacity, ratio[i]);
      }
    }
  }

  public static final class Plan {
    static final Plan EMPTY = new Plan(0, 0, 0, Long.MAX_VALUE, false, 0);
    public final long tailMs;
    public final double capacity;
    public final long batchBytes;
    public final long heapRoom;
    public final boolean recovering;
    private final int videoBitrate;

    private Plan(long tailMs, double capacity, long batchBytes, long heapRoom, boolean recovering, int videoBitrate) {
      this.tailMs = tailMs;
      this.capacity = capacity;
      this.batchBytes = batchBytes;
      this.heapRoom = heapRoom;
      this.recovering = recovering;
      this.videoBitrate = videoBitrate;
    }

    public int budget(int base, long maxHeap) {
      if (videoBitrate < 12_000_000 || base < (32 << 20)) return base;
      // 按 20 秒码率预留空间，同时给解码器和并发请求留出余量。
      long target = Math.min(videoBitrate * 20L / 8, Math.min(128L << 20, maxHeap / 4));
      return (int) Math.max(base, Math.min(target, heapRoom));
    }

    /** Data after a discontinuity takes space even though it cannot extend playable time. */
    public boolean full(long queuedUs, long highUs) {
      return queuedUs >= highUs;
    }

    public long triggerUs(long lowUs, long highUs, float speed, long budget, long allocated) {
      // Never advance a load if there isn't room for the observed audio + video burst.
      // Normal load control still handles essential refill, startup and byte limits.
      long available = Math.min(budget - allocated, heapRoom);
      if (available < Math.max(65536L, batchBytes)) return lowUs;
      // Stable links get at most 1 s hysteresis. A slow lane, a retry or an unknown
      // link brings that down to a single 100 ms scheduling margin.
      double spare = Math.max(0, Math.min(1, capacity / Math.max(1f, speed) - 1));
      double latencyRoom = Math.max(0, 1 - tailMs / 2500.0);
      long slackUs = recovering ? 0 : (long) (900_000 * spare * latencyRoom);
      return Math.max(lowUs, PlayableBuffer.refillUs(lowUs, highUs, true) - slackUs);
    }
  }
}
