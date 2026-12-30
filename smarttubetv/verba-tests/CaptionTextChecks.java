package dev.luma.youtubetv;

import java.util.Arrays;
import java.util.List;
import org.json.JSONArray;

public final class CaptionTextChecks {
    private static void check(boolean ok, String msg) {
        if (!ok) throw new AssertionError(msg);
    }

    public static void main(String[] args) throws Exception {
        for (String noise : new String[]{"[Music]", "（音乐）", "(Background music)", "[Applause]",
                "【掌聲】", "♪ ♪", "[soft music playing]", "[音乐响起]", ">> [Music]"}) {
            check(CaptionText.display(noise).isEmpty(), "Noise marker " + noise);
        }
        check("Hello there".equals(CaptionText.display("[Music] Hello there.")), "Keep mixed speech");
        check("先走了".equals(CaptionText.display("先走了。")), "Chinese full stop");
        for (String text : new String[]{"你在吗？", "小心！", "真的……", "Wait...", "U.S.", "I (really) like it", "3.14",
                "I study music", "「请坐」", "He said (in 2020) hello"}) {
            check(CaptionText.display(text).equals(text), "Meaningful punctuation or parenthesis " + text);
        }
        List<CaptionCue> spoken = Arrays.asList(new CaptionCue(0,600,"[Music]"),
                new CaptionCue(600,2100,"This is (really) nice."), new CaptionCue(2100,3000,"[Applause]"));
        for (String kind : new String[]{"manual","asr"}) {
            List<CaptionCue> output = CaptionText.prepare(new EnglishCaptions.Result(spoken, kind, "")).cues;
            check(output.size() == 1 && output.get(0).startMs == 600 && output.get(0).endMs == 2100 &&
                    output.get(0).text.equals("This is (really) nice."), "Only spoken cues reach the model");
        }
        List<CaptionCue> turn = Arrays.asList(new CaptionCue(0,1300,"One"),new CaptionCue(1300,2600,">> Two"));
        check(!CaptionText.canJoin(turn,0,1), "Speaker change");
        List<CaptionCue> manual = Arrays.asList(new CaptionCue(0, 1350, "It starts"),
                new CaptionCue(1400, 1700, "now."), new CaptionCue(1700, 2100, ">> Yes!"),
                new CaptionCue(2750, 3000, "Wait."), new CaptionCue(3000, 3150, "[Music]"),
                new CaptionCue(3150, 4400, "Go ahead."));
        List<CaptionCue> readable = CaptionText.prepare(new EnglishCaptions.Result(manual, "manual", "")).cues;
        check(readable.size() == 4 && readable.get(0).text.equals("It starts now.")
                && readable.get(0).startMs == 0 && readable.get(0).endMs == 1700,
                "Read a very brief manual fragment with its neighbour");
        check(readable.get(1).text.equals(">> Yes!") && readable.get(2).text.equals("Wait.")
                && readable.get(3).startMs == 3150, "Respect speaker changes, pauses and music");
        for (String speaker : new String[]{"Ada: Yes", "HOST: Yes", "— Yes", ">> Yes"}) {
            List<CaptionCue> exchange = Arrays.asList(new CaptionCue(0, 1250, "Ready?"),
                    new CaptionCue(1250, 1600, speaker), new CaptionCue(1600, 1750, "♪ ♪"));
            List<CaptionCue> dialogue = CaptionText.prepare(new EnglishCaptions.Result(exchange, "manual", "")).cues;
            check(dialogue.size() == 2 && dialogue.get(1).endMs == 1600 && !CaptionText.canJoin(dialogue, 0, 1),
                    "Neither cleanup nor review may merge speaker labels or music: " + speaker);
        }
        for (String invalid : new String[]{"[{ids:[0,1],text:'拒绝'}]", "[{ids:[0,2],text:'拒绝'}]",
                "[{ids:[1,0],text:'拒绝'}]", "[{id:0,text:'one'},{id:0,text:'two'}]"}) {
            try { CaptionBatch.decode(new JSONArray(invalid), 2, new int[]{0,1}); throw new AssertionError("Unsafe join"); }
            catch (TranslationService.InvalidReply expected) { check(!expected.reason.isEmpty(), "Missing error reason"); }
        }
        try {
            CaptionBatch.decode(new JSONArray("[{ids:[0,1],text:'早安'},{id:1,text:'冲突'},{id:2,text:'再见'}]"),
                    3, new int[]{1,1,2});
            throw new AssertionError("Duplicate in joined phrase");
        } catch (TranslationService.InvalidReply issue) {
            check(issue.partial != null && issue.partial.get(0) == null && issue.partial.get(1) == null
                    && "再见".equals(issue.partial.get(2)) && CaptionBatch.width(issue.partial, 0) == 1,
                    "Retry overlapping phrases without discarding a valid sibling");
        }
        System.out.println("Dialogue-only filtering, punctuation, valid parentheses and unsafe group rejection passed.");
    }
}
