package dev.luma.youtubetv;

import com.google.android.exoplayer2.util.ShieldVideoFormats;

public final class ShieldChecks {
    private static void check(boolean actual, boolean wanted) {
        if (actual != wanted) throw new AssertionError("Unexpected SHIELD track selection");
    }
    public static void main(String[] args) {
        String vp9 = "video/x-vnd.on2.vp9";
        check(ShieldVideoFormats.reject("mdarcy", vp9, "vp9.2", "337"), true);
        check(ShieldVideoFormats.reject("mdarcy", vp9, null, "330"), true);
        check(ShieldVideoFormats.reject("mdarcy", vp9, "vp09.02.51.10", "track"), true);
        check(ShieldVideoFormats.reject("mdarcy", vp9, "vp09.00.51.08", "315"), false);
        check(ShieldVideoFormats.reject("mdarcy", vp9, "vp9", "313"), false);
        check(ShieldVideoFormats.reject("mdarcy", "video/avc", "avc1.64002a", "137"), false);
        check(ShieldVideoFormats.reject("mdarcy", "audio/opus", "opus", "251"), false);
        check(ShieldVideoFormats.reject("emu64a", vp9, "vp9.2", "337"), false);
        System.out.println("SHIELD HDR exclusion, SDR, audio and non-SHIELD checks passed.");
    }
}
