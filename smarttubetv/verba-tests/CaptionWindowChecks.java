package dev.luma.youtubetv;

import java.util.Arrays;

public final class CaptionWindowChecks {
    private static void expect(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

    public static void main(String[] args) {
        CaptionWindow window = new CaptionWindow(Arrays.asList(new CaptionCue(0, 2000, "A"),
                new CaptionCue(2100, 4100, "B"), new CaptionCue(4261, 6300, "C")));
        expect(window.at(0, 0, 0, "").text.isEmpty(), "Original first");
        CaptionWindow.Line ready = window.at(500, 0, 0, "译文");
        expect("译文".equals(ready.text), "One early fill");
        for (int i = 0; i < 5000; i++) expect(window.at(500, 0, 0, "改写") == ready, "Stable during pause");
        window.at(1800, 0, 0, "改写");
        expect(window.at(2000, -1, 0, "") == ready, "Bridge short silence");
        CaptionWindow.Line second = window.at(2100, 1, 1, "");
        expect(window.at(2050, -1, 0, "") == second, "Small clock wobble at boundary");
        expect(window.at(3500, 1, 1, "太迟") == second, "No last-second flash");
        expect(window.at(4100, -1, 1, "") == null, "Clear at 161ms pause");
        expect("C".equals(window.at(4261, 2, 2, "C").text), "Advance on time");
        expect(window.at(6300, -1, 2, "") == null, "Clear at track end");
        expect("缓存".equals(window.at(2200, 1, 1, "缓存").text), "Rewind can use cache");
        CaptionWindow overlap = new CaptionWindow(Arrays.asList(new CaptionCue(0, 2400, "A"),
                new CaptionCue(600, 1600, "B")));
        overlap.at(1500, 1, 1, "B");
        expect(overlap.at(1600, 0, 1, "A").text.equals("A"), "Keep a substantial overlap visible");
        System.out.println("Pause, short gaps, seek, overlap and late translation suppression passed.");
    }
}
