package com.google.android.exoplayer2.source.sabr;

import com.google.android.exoplayer2.source.sabr.parser.parts.PoTokenStatusSabrPart.PoTokenStatus;

/** One ordinary session renewal per track, only while the server reports pending verification. */
public final class PendingSessionRefresh {
    public interface Request {
        boolean refresh();
    }

    private boolean attempted;

    public boolean request(PoTokenStatus status, boolean canRestart, boolean live, int backoffMs, Request normal) {
        if (attempted || !canRestart || live || backoffMs > 0) return false;
        if (status != PoTokenStatus.PENDING && status != PoTokenStatus.PENDING_MISSING) return false;
        attempted = true;
        return normal.refresh();
    }
}
