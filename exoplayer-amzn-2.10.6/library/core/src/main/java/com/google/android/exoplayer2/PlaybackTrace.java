package com.google.android.exoplayer2;

import android.os.SystemClock;
import android.util.Log;

/** Opt-in numeric diagnostics. Never include media identifiers, URLs, headers or exception messages. */
public final class PlaybackTrace {
  private static final String TAG = "VerbaFlow";
  public static final boolean ENABLED = Log.isLoggable(TAG, Log.DEBUG);
  private long lastMs = -1000;
  private int lastFlag = -1;

  public boolean due(int flag) {
    if (!ENABLED) return false;
    long now = SystemClock.elapsedRealtime();
    if (now - lastMs < 1000 && lastFlag == flag) return false;
    lastMs = now;
    lastFlag = flag;
    return true;
  }

  public static void event(String fields) {
    if (ENABLED) Log.i(TAG, "ms=" + SystemClock.elapsedRealtime() + " " + fields);
  }
}
