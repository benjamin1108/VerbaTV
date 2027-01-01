package dev.luma.youtubetv;

import java.io.IOException;
import java.util.Arrays;
import java.util.BitSet;
import java.util.List;

/** Runs unchanged on a host JVM or alongside the app dex on an offline Android test device. */
public final class CaptionRuntimeChecks {
    public static void main(String[] args) throws Exception {
        List<CaptionCue> rows = Arrays.asList(new CaptionCue(0,2000,"We explain, then explain"),
                new CaptionCue(2000,4000,"it later."));
        String[] zh = {"我们先解释一次，稍后","再解释一遍"};
        BitSet ids = new BitSet();
        ids.set(0,2);
        // Exercise class initialization on the target runtime. Android 9's ICU
        // parser and the desktop JDK disagree on some script property spellings.
        DraftRepair repair = new DraftRepair(rows,ids);
        repair.add(0,zh[0]);
        repair.add(1,zh[1]);
        if (CaptionReview.check(rows,0,zh[0],"good morning","简体中文").text != null)
            throw new AssertionError("English rewrite accepted for Chinese");
        if (CaptionReview.check(rows,0,"𠀀","good morning","简体中文").text != null)
            throw new AssertionError("Supplementary Han script was missed");
        CaptionPatch plan = CaptionPatch.create(rows,zh,"简体中文",null,null);
        String proposal = "{\"version\":\""+plan.version+"\",\"edits\":[[0,\"alignment\",\"我们先解释一次，然后解释\"]]}";
        try {
            plan.validate(proposal);
            throw new AssertionError("Extra repetition accepted");
        } catch (IOException expected) {
            if (!"echo".equals(expected.getMessage())) throw expected;
        }
        List<CaptionCue> active=new java.util.ArrayList<>();
        for(int i=0;i<22;i++)active.add(new CaptionCue(i*2200,i*2200+2100,"Continue."));
        BitSet remaining=new BitSet();
        remaining.set(0,active.size());
        BitSet delivered=new BitSet();
        DraftSequence receipt=new DraftSequence(active,remaining,0,(i,s)->delivered.set(i),null);
        for(int i=0;i<19;i++)receipt.accept(i,"第一段对白",i==10);
        receipt.finish(true);
        if(delivered.cardinality()!=11 || remaining.cardinality()!=11 || remaining.nextSetBit(0)!=11)
            throw new AssertionError("Unbound tail should stay out of the journal");
        if (!CaptionQuantities.compatible("2 kg with 15 kilometers","15公里及2公斤")
                || CaptionQuantities.compatible("2 kg with 15 kilometers","2公里及15公斤"))
            throw new AssertionError("Measured quantity changed units");
        System.out.println("Runtime Han script, language, repetition, measurements and early completion checks passed.");
    }
}
