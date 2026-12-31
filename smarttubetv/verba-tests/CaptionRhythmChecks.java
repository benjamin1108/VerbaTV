package dev.luma.youtubetv;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.BitSet;
import java.util.List;
import java.util.UUID;

public final class CaptionRhythmChecks {
    private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

    private static List<CaptionCue> prepare(String kind, CaptionCue... cues) {
        return CaptionRhythm.prepare(new EnglishCaptions.Result(Arrays.asList(cues), kind, "")).cues;
    }

    private static void segmentation() throws Exception {
        String[] words = {"After sunset,", "the lighthouse", "shines", "a white light.",
                "Every", "ten seconds,", "the beam", "sweeps across the bay."};
        List<CaptionCue> raw = new ArrayList<>();
        for (int i = 0; i < words.length; i++) raw.add(new CaptionCue(i*800, (i+1)*800, words[i]));
        List<CaptionCue> lines = CaptionRhythm.prepare(new EnglishCaptions.Result(raw, "manual", "")).cues;
        check(lines.size() == 2 && lines.get(0).endMs == 3200 && lines.get(1).startMs == 3200
                && lines.get(1).endMs == 6400 && lines.get(1).sourceFrom == 4 && lines.get(1).sourceTo == 7,
                "Eight 0.8s fragments should become two 3.2s screens");
        String text = "When the tide goes out, we'll set off, follow the coast north and reach the lighthouse before dark.";
        lines = prepare("manual", new CaptionCue(0,7200,text));
        StringBuilder rebuilt = new StringBuilder();
        long end = 0;
        for (CaptionCue c : lines) {
            check(c.startMs == end && c.endMs - c.startMs <= 4200 && c.endMs - c.startMs >= 1200, "Balanced cuts");
            end = c.endMs;
            rebuilt.append(c.text).append(' ');
        }
        check(end == 7200 && rebuilt.toString().trim().equals(text) && lines.get(1).estimated, "Preserve entire phrase");
        System.out.println("Eight 800ms fragments -> two 3200ms screens; 7200ms sentence -> " + lines.size() + " screens.");
        lines = prepare("manual", new CaptionCue(0,400,"No"), new CaptionCue(400,1100,">> Ask again"),
                new CaptionCue(1100,1200,"[Music]"), new CaptionCue(1200,2200,"later"),
                new CaptionCue(2200,3200,"(two hours later)"));
        check(lines.size() == 3 && lines.get(2).breakBefore && lines.get(2).text.contains("hours"), "Turn, sound and text");
        check(prepare("asr", new CaptionCue(0,200,"No"), new CaptionCue(200,2000,"one is there.")).size() == 1,
                "A timed word is not a standalone reply");
        List<CaptionCue> timed = EnglishCaptions.parse("WEBVTT\n\n00:00.000 --> 00:05.000\n"
                + "I am here.<00:02.120><c> Are</c> you?\n", true);
        lines = CaptionRhythm.prepare(new EnglishCaptions.Result(timed, "asr", "")).cues;
        check(lines.size() == 2 && lines.get(1).startMs == 2120 && !lines.get(1).estimated, "VTT anchor");
        timed = EnglishCaptions.parse("{'events':[{'tStartMs':100,'dDurationMs':5200,"
                + "'segs':[{'utf8':'It works.'},{'utf8':' How?','tOffsetMs':2910}]}]}", true);
        lines = CaptionRhythm.prepare(new EnglishCaptions.Result(timed, "asr", "")).cues;
        check(lines.size() == 2 && lines.get(1).startMs == 3010 && !lines.get(1).estimated, "JSON3 anchor");
    }

    private static void playback() {
        List<CaptionCue> lines = prepare("manual", new CaptionCue(0,3200,"When we arrive, we will rest."),
                new CaptionCue(3300,5400,"Then go home."));
        CaptionCue first = lines.get(0);
        check(first.left != null && first.left.text.equals("When we arrive,"), "Clause cut");
        String[] drafts = {"到了就休息","然后回家"};
        CaptionReview.Group[] proofs = {new CaptionReview.Group(0,0,"到达之后|我们休息"),
                new CaptionReview.Group(1,1,"然后回家")};
        BitSet local = new BitSet();
        for (float speed : new float[] {1, 1.5f, 2}) {
            CaptionWindow w = new CaptionWindow(lines);
            CaptionRhythm.Layout narrow = (en, zh) -> en.contains(", ") ? 350 : 0;
            CaptionWindow.Line a = w.at(0,0,0,drafts,local,proofs,local,speed,narrow);
            check(a.text.equals("到达之后") && a.cue == first.left, "Aligned bilingual split");
            check(w.at(900,0,0,drafts,local,proofs,local,speed,null) == a, "Layout change cannot rewrite a screen");
            CaptionWindow.Line b = w.at(first.right.startMs,0,0,drafts,local,proofs,local,speed,null);
            check(b.text.equals("我们休息") && b.cue == first.right, "No replay of left half");
            w.at(2900,0,0,drafts,local,proofs,local,speed,null);
            check(w.at(3200,-1,0,drafts,local,proofs,local,speed,null) == b, "Bridge a sentence gap");
            check(w.at(3300,1,1,drafts,local,proofs,local,speed,null).index == 1, "On-time handoff");
            check(w.at(3000,0,0,drafts,local,proofs,local,speed,null) == null, "Suppress flash on landing");
        }
        CaptionWindow w = new CaptionWindow(Arrays.asList(new CaptionCue(0,1100,"A"),new CaptionCue(1100,2700,"B")));
        CaptionReview.Group[] late = {null,null};
        drafts[1] = null;
        CaptionWindow.Line a = w.at(0,0,0,drafts,local,late,local,1,null);
        drafts[1] = "乙初稿";
        late[0] = new CaptionReview.Group(0,0,"甲");
        late[1] = new CaptionReview.Group(1,1,"乙");
        check(w.at(1000,0,0,drafts,local,late,local,1,null) == a, "Do not revise a draft in place");
        check(w.at(1100,1,1,drafts,local,late,local,1,null).text.equals("乙"), "Do not replay A");
        check(w.at(0,0,0,drafts,local,late,local,1,null).text.equals("甲乙"), "Rewind plans both again");
    }

    private static void rollups() throws Exception {
        List<CaptionCue> raw = Arrays.asList(new CaptionCue(0, 10, "We finished"),
                new CaptionCue(10, 1500, "work."), new CaptionCue(1500, 1700, "We"),
                new CaptionCue(1700, 1900, "can"), new CaptionCue(1900, 1910, "work. We can"),
                new CaptionCue(1910, 3300, "go home."));
        EnglishCaptions.Result result = CaptionRhythm.prepare(new EnglishCaptions.Result(raw,"asr",""));
        check(result.removedRollups == 1 && !result.cacheKind().equals("asr") && result.cues.size() == 2
                && result.cues.get(0).text.equals("We finished work.")
                && result.cues.get(1).text.equals("We can go home.") && result.cues.get(1).startMs == 1500
                && result.cues.get(1).endMs == 3300, "Remove only the repeated window, preserve first window and timing");
        check(CaptionRhythm.prepare(new EnglishCaptions.Result(raw,"manual","")).cacheKind().equals("manual"),
                "Do not remove manual cues");
        for (CaptionCue second : new CaptionCue[]{new CaptionCue(1000,2000,"Go now."),
                new CaptionCue(1250,1260,"Go now."), new CaptionCue(1000,1010,"Go later.")}) {
            result = CaptionRhythm.prepare(new EnglishCaptions.Result(Arrays.asList(
                    new CaptionCue(0,1000,"Go now."), second), "asr", ""));
            check(result.removedRollups == 0 && result.cues.size() == 2 && result.cacheKind().equals("asr"),
                    "Keep real repetitions and new material");
        }
        String statement = "I think we should have the same choice when it comes to choosing our own tools.";
        check(prepare("asr",new CaptionCue(0,4480,statement)).size() == 1
                && prepare("asr",new CaptionCue(0,5200,statement)).size() == 2, "Whole short thought, long thought split");
        BitSet targets = new BitSet();
        targets.set(0);
        List<String> replies = new ArrayList<>();
        TranslationService.Rows rows = new TranslationService.Rows(targets, (id, text) -> replies.add(text), null,
                Arrays.asList(new CaptionCue(0,2000,"We finished work.")));
        rows.feed("[[0,\"can go\",\"错行\"],[0,\"finished work.\",\"完成了\"]]");
        check(replies.equals(Arrays.asList("完成了")), "An incorrect source anchor must not consume the ID");
    }

    private static void review(File cache) {
        CaptionCue c = new CaptionCue(0, 2400, "It does not cost 5 GB.");
        String draft = "不需要5 GB";
        check(draft.equals(CaptionReview.validate(c,draft,"=")), "Approve draft");
        for (String invalid : new String[]{"需要5 GB","不需要6 GB","不需要5 MB","不需要|5 GB"})
            check(CaptionReview.validate(c,draft,invalid) == null, "Reject " + invalid);
        CaptionCue claim = new CaptionCue(0,2400,"I think they did a terrible job.");
        check(CaptionReview.validate(claim,"每天更新。","我觉得他们做得很糟。") != null
                && CaptionReview.validate(claim,"初稿","。") == null, "Repair shifted units and reject punctuation alone");
        List<CaptionCue> pair = Arrays.asList(new CaptionCue(0,2000,"You have a choice of textbooks."),
                new CaptionCue(2000,5400,"I think there should be the same choice when it comes to software."));
        String shifted = "我认为软件也应该有同样的选择权。";
        check(CaptionReview.check(pair,1,shifted,"同样也该有选择软件的自由。","简体中文").text != null
                && CaptionReview.check(pair,1,shifted,"我认为你也应该能自由选择软件。","简体中文").text != null,
                "Allow natural translations with and without an explicit pronoun");
        check(CaptionReview.check(pair,1,shifted,"Il faut le même choix pour les logiciels.","French").text != null,
                "Chinese subject checks must not affect other languages");
        check("language".equals(CaptionReview.check(pair,0,"你能选择教材。","You have a choice of textbooks.","中文").reason)
                && CaptionReview.check(pair,0,"桌面版","Claude Desktop","中文").text != null,
                "English prose cannot replace Chinese; keep product names");
        TranslationSettings s = TranslationSettings.defaults();
        List<CaptionCue> cues = Arrays.asList(c);
        CaptionCache.open(cache,"video","en",s,cues,true).appendProof(new CaptionReview.Group(0,0,draft), new String[]{draft});
        check(CaptionCache.open(cache,"video","en",s,cues,true).readProofs(new String[]{"改变初稿"}).isEmpty(),
                "Changed draft invalidates proof");
        check(CaptionCache.open(cache,"video","en",s,cues).read(1)[0] == null, "Proof must not overwrite draft");
    }

    private static void equivalentFacts() {
        String[][] examples = {
                {"Growth was 5 percent.", "增长了5%"},
                {"Growth was 5 %.", "增长了5％"},
                {"It rose by 12.5%.", "增长了百分之12.5"},
                {"We need 1,000,000 units.", "需要1000000件"},
                {"It uses 5 GB.", "需要5吉字节"},
                {"It costs 5 dollars.", "花费５美元"},
                {"Reached 5 million users.", "达到了500万用户"},
                {"December 15th to December 27th.", "12月15日到12月27日"},
                {"The numbers are 1,2.", "数字是1、2"}
        };
        int rejected = 0;
        for (String[] example : examples) {
            CaptionCue c = new CaptionCue(0, 2400, example[0]);
            if (!example[1].equals(CaptionReview.validate(c, example[1], "="))) rejected++;
        }
        check(rejected == 0, "Equivalent facts rejected: " + rejected + "/" + examples.length);
        CaptionCue monthly = new CaptionCue(0, 2400, "Growth is 5 percent per month.");
        check(CaptionReview.validate(monthly, "每月增长5%", "每个月增长5％") != null, "Equivalent period");
        for (String bad : new String[]{"每月增长5","每月增长50%","每年增长5%","每月增长-5%","每月增长5%到6%"})
            check(CaptionReview.validate(monthly, "每月增长5%", bad) == null, "Changed facts: " + bad);
        check(CaptionReview.validate(new CaptionCue(0, 2000, "It costs 1,2."), "1、2", "12") == null,
                "A comma between two numbers is not a thousands separator");
        check(CaptionReview.validate(new CaptionCue(0, 2000, "It uses 5 GB."), "5 GB", "5吉比特") == null,
                "Bits and bytes are different");
        check(CaptionReview.validate(new CaptionCue(0, 2000, "5 million."), "500万","50万") == null
                && CaptionReview.validate(new CaptionCue(0, 2000, "December 15th."), "12月15日","11月15日") == null,
                "Reject changed magnitude and month");
        CaptionCue usage = new CaptionCue(0, 2000, "$1,000 of API usage");
        check(CaptionReview.validate(usage,"每月20美元","价值1000美元的API用量") != null
                && CaptionReview.validate(usage,"每月20美元","每月20美元") == null, "Repair misplaced amount");
    }

    public static void main(String[] args) throws Exception {
        segmentation();
        rollups();
        playback();
        review(new File(args[0], "rhythm-" + UUID.randomUUID()));
        equivalentFacts();
        System.out.println("Timing, aligned splits, transitions, validation and cache isolation passed.");
    }
}
