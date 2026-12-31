package dev.luma.youtubetv;

import java.util.Arrays;
import java.util.BitSet;
import java.util.List;

public final class CaptionWindowChecks {
    private static void expect(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

    private static final class Fixture {
        final CaptionWindow window;
        final String[] drafts;
        final CaptionReview.Group[] proofs;
        Fixture(List<CaptionCue> cues) {
            window = new CaptionWindow(cues);
            drafts = new String[cues.size()];
            proofs = new CaptionReview.Group[cues.size()];
        }
        CaptionWindow.Line at(long ms, int i, int preceding, String text) {
            if (i >= 0) drafts[i] = text.isEmpty() ? null : text;
            return window.at(ms, i, preceding, drafts, new BitSet(), proofs, new BitSet(), 1, null);
        }
    }

    public static void main(String[] args) {
        Fixture window = new Fixture(Arrays.asList(new CaptionCue(0, 2000, "A"),
                new CaptionCue(2100, 4100, "B"), new CaptionCue(4261, 6300, "C")));
        expect(window.at(0, 0, 0, "").text.isEmpty(), "Original first");
        CaptionWindow.Line ready = window.at(500, 0, 0, "译文");
        expect(ready.text.isEmpty(), "Freeze original even when draft arrives early");
        window.proofs[0] = new CaptionReview.Group(0,0,"精校");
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
        Fixture overlap = new Fixture(Arrays.asList(new CaptionCue(0, 2400, "A"),
                new CaptionCue(600, 1600, "B")));
        overlap.at(600, 1, 1, "B");
        expect(overlap.at(1600, 0, 1, "A").text.equals("A"), "Keep a substantial overlap visible");
        System.out.println("Pause, short gaps, seek, overlap and late translation suppression passed.");
    }
}
