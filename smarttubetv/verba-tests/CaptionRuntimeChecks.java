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
        System.out.println("Runtime Han script, translation language and repeated predicate checks passed.");
    }
}
