package dev.luma.youtubetv;

import java.util.*;
import java.util.concurrent.atomic.AtomicReferenceArray;

public final class CaptionWindowChecks {
    private static void expect(boolean ok, String what) { if (!ok) throw new AssertionError(what); }
    private static List<CaptionCue> cues = new ArrayList<>();
    private static AtomicReferenceArray<String> proof = new AtomicReferenceArray<>(50);
    private static AtomicReferenceArray<CaptionCue> joined = new AtomicReferenceArray<>(50);

    private static CaptionWindow.Line at(CaptionWindow w, long ms, String preview) {
        int i = (int) (ms / 2000);
        return w.at(ms, i, i, preview, proof, joined, false);
    }

    public static void main(String[] args) {
        for (int i=0; i<50; i++) cues.add(new CaptionCue(i*2000,i*2000+2000,"Segment " + i));
        CaptionWindow w = new CaptionWindow(cues);
        for (int i=0;i<14;i++) proof.set(i,"review-"+i);
        expect(at(w,0,"live").text.equals("live"), "28 seconds is not a sufficient lead");
        proof.set(14,"review-14");
        proof.set(15,"review-15");
        for (int i=0;i<100;i++) expect(at(w,1800,"different").text.equals("live"),"No mid-cue flip on completion or pause");
        expect(at(w,2000,"next").text.equals("review-1"), "30 second contiguous lead at boundary");
        for (int i=2;i<=12;i++) expect(at(w,i*2000-1000,"preview").review && at(w,i*2000,"preview").review,
                "Stay with proof while 8s remains");
        at(w,25000,"preview");
        expect(!at(w,26000,"live-13").review, "Low water falls back at boundary");
        proof.set(16,"review-16");
        expect(!at(w,28000,"live-14").review, "Small refill cannot oscillate");
        expect(at(w,70000,"seek").text.equals("seek"), "Uncovered seek uses live translation");
        for (int i=35;i<50;i++) proof.set(i,"review-"+i);
        expect(!at(w,70500,"rewrite").review, "Refill while reading cannot replace the cue");
        expect(!at(w,15000,"rewind").review, "Seek resets the threshold, cannot count past a hole");
        expect(at(w,70000,"rewind").text.equals("review-35"), "Re-entry with sufficient lead");
        CaptionWindow late = new CaptionWindow(cues);
        at(late,42100,"");
        expect(at(late,43400,"late").text.isEmpty(), "No last-second translation flash");
        expect(at(late,44000,"").text.isEmpty() && at(late,44500,"ready").text.equals("ready"), "One early fill");
        expect(at(late,44900,"rewrite").text.equals("ready"), "No second fill");
        CaptionWindow groups = new CaptionWindow(cues);
        proof.set(0,null);
        at(groups,0,"spoken");
        CaptionCue phrase = new CaptionCue(0,4000,"Segment 0 Segment 1");
        joined.set(0, phrase); joined.set(1,phrase);
        proof.set(0,"phrase");proof.set(1,"phrase");
        expect(at(groups,1400,"spoken").cue==cues.get(0), "Source cannot grow while reading");
        expect(at(groups,2000,"second").text.equals("second"), "No replay of earlier words from a trailing group");
        expect(at(groups,4050,"third").cue==cues.get(2), "Advance after merge");
        expect(at(groups,100,"again").cue==phrase && at(groups,2400,"again").cue==phrase, "Merged phrase on rewind");
        CaptionWindow lang = new CaptionWindow(cues);
        expect(at(lang,44000,"autre langue").text.equals("autre langue"),"New track or language starts fresh");
        List<CaptionCue> split = Arrays.asList(new CaptionCue(0,1000,"A"),new CaptionCue(1200,2300,"B"),
                new CaptionCue(5000,6200,"C"));
        CaptionWindow gap = new CaptionWindow(split);
        AtomicReferenceArray<String> translations = new AtomicReferenceArray<>(new String[]{"AB","AB","C"});
        AtomicReferenceArray<CaptionCue> merged = new AtomicReferenceArray<>(3);
        CaptionCue sentence = new CaptionCue(0,2300,"A B");
        merged.set(0,sentence); merged.set(1,sentence);
        expect(gap.at(0,0,0,"A",null,null,false).text.equals("A"),"Start as preview");
        expect(gap.at(1100,-1,0,"",translations,merged,true)==null,"No newly merged replay in gap");
        expect(gap.at(1200,1,1,"B",translations,merged,true).text.equals("B"),"Keep remaining preview");
        expect(gap.at(2300,-1,1,"",translations,merged,true)==null,"Expire at exact boundary");
        expect(gap.at(5000,2,2,"",translations,merged,true).review,"Use completed track for next segment");
        expect(gap.at(1100,-1,0,"",translations,merged,true).cue==sentence, "Seek into cached merge");
        expect(gap.at(1800,1,1,"other",translations,merged,true).cue==sentence, "Hold across gap");
        CaptionWindow wrapped = new CaptionWindow(split);
        String body = "A long source translation that is wrapped by the renderer to fit the screen";
        CaptionWindow.Line saved = wrapped.at(1330,1,1,body,null,null,false);
        expect(wrapped.at(1330,1,1,"different",translations,merged,true)==saved,"No reflow while paused");
        expect(wrapped.at(1500,1,1,"different",translations,merged,true)==saved,"No reflow after resume");
        expect(wrapped.at(2400,-1,1,"",null,null,false)==null,"Never leave stale text in silence");
        CaptionWindow bridge = new CaptionWindow(Arrays.asList(new CaptionCue(0,950,"A"),
                new CaptionCue(1000,2200,"B"), new CaptionCue(2300,3400,"C")));
        CaptionCue ab = new CaptionCue(0,2200,"A B");
        AtomicReferenceArray<CaptionCue> paired = new AtomicReferenceArray<>(new CaptionCue[]{ab, ab, null});
        CaptionWindow.Line both = bridge.at(1800,1,1,"B",translations,paired,true);
        expect(both.cue == ab && both.text.equals("AB"), "Use the merged translation");
        for (long ms : new long[]{2200,2250,2250,2299})
            expect(bridge.at(ms,-1,1,"",translations,paired,true) == both, "Bridge both languages without rewriting");
        expect(bridge.at(2300,2,2,"",translations,paired,true).text.equals("C"), "Advance on time after short gap");
        expect(bridge.at(3400,-1,2,"",translations,paired,true) == null, "Clear immediately at track end");
        CaptionWindow pause = new CaptionWindow(Arrays.asList(new CaptionCue(0, 800, "A"),
                new CaptionCue(961, 1600, "B")));
        pause.at(750,0,0,"A",null,null,false);
        expect(pause.at(800,-1,0,"",null,null,false) == null, "Clear at the start of a real pause");
        CaptionWindow overlap = new CaptionWindow(Arrays.asList(new CaptionCue(0, 2400, "A"),
                new CaptionCue(600, 1600, "B")));
        overlap.at(1500,1,1,"B",null,null,false);
        expect(overlap.at(1600,0,1,"A",null,null,false).text.equals("A"), "Keep a substantial overlap visible");
        System.out.println("Reading stability, preview refill, 30s/8s hysteresis, seek, pause, merge and late-result suppression passed.");
    }
}
