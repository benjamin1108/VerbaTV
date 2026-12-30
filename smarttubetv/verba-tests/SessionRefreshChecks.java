package dev.luma.youtubetv;

import com.google.android.exoplayer2.source.sabr.PendingSessionRefresh;
import com.google.android.exoplayer2.source.sabr.parser.parts.PoTokenStatusSabrPart.PoTokenStatus;

public final class SessionRefreshChecks {
    private static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    public static void main(String[] args) {
        PendingSessionRefresh gate = new PendingSessionRefresh();
        for (PoTokenStatus status : new PoTokenStatus[] {PoTokenStatus.OK,
                PoTokenStatus.INVALID, PoTokenStatus.MISSING, PoTokenStatus.NOT_REQUIRED}) {
            check(!gate.request(status, true, false, 0, () -> {throw new AssertionError();}));
        }
        int[] calls = {0};
        PendingSessionRefresh.Request normal = () -> { calls[0]++; return true; };
        check(!gate.request(PoTokenStatus.PENDING, false, false, 0, normal));
        check(!gate.request(PoTokenStatus.PENDING, true, true, 0, normal));
        check(!gate.request(PoTokenStatus.PENDING, true, false, 1500, normal));
        check(gate.request(PoTokenStatus.PENDING, true, false, 0, normal));
        check(!gate.request(PoTokenStatus.PENDING, true, false, 0, normal));
        check(calls[0] == 1);
        PendingSessionRefresh unavailable = new PendingSessionRefresh();
        check(!unavailable.request(PoTokenStatus.PENDING_MISSING, true, false, 0, () -> false));
        check(!unavailable.request(PoTokenStatus.PENDING, true, false, 0, normal));
        check(calls[0] == 1);
        System.out.println("SessionRefreshChecks passed");
    }
}
