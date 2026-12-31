package dev.luma.youtubetv;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.BitSet;
import java.util.List;
import java.util.UUID;

public final class CaptionGroupChecks {
    private static final BitSet EMPTY = new BitSet();
    private static final String[] DRAFTS = {"嗯", "问题解决了", "继续吧"};
    private static final CaptionReview.Group JOIN = new CaptionReview.Group(0, 1, "嗯，问题解决了。");
    private static final CaptionReview.Group NEXT = new CaptionReview.Group(2, 2, "接着来。");

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }

    private static List<CaptionCue> cues() {
        return CaptionRhythm.prepare(new EnglishCaptions.Result(Arrays.asList(
                new CaptionCue(10000,10350,"Well."), new CaptionCue(10350,12600,"We fixed it."),
                new CaptionCue(12600,14500,"Let's continue.")), "manual", "")).cues;
    }

    private static void protocol() throws Exception {
        BitSet wanted = new BitSet();
        wanted.set(0,3);
        wanted.set(4,6);
        List<String> lines = new ArrayList<>();
        TranslationService.Rows rows = new TranslationService.Rows(wanted,
                (a,b,text) -> lines.add(a+"-"+b+text), null);
        String bad = "[[0,3,\"越界\"],[0,0.5,\"非整数\"],[0,\"旧协议\"],[0,1,\"合并\"]";
        for (int i = 0; i < bad.length(); i++) rows.feed(bad.substring(i,i+1));
        check(lines.equals(Arrays.asList("0-1合并")), "Emit an intact group before stream completion");
        rows.feed(",[1,2,\"重叠\"],[2,1,\"倒序\"],[2,4,\"跨空洞\"],[2,2,\"单句\"],[4,5,\"未完成");
        check(lines.equals(Arrays.asList("0-1合并","2-2单句")) && rows.missing.cardinality()==2
                && rows.missing.get(4) && rows.missing.get(5), "Keep incomplete and invalid groups pending");
        rows.feed("\"]]}");
        check(rows.missing.isEmpty() && lines.size()==3, "Resume a split row");
        String plain = CaptionPrompts.instructions("简体中文",false,false);
        String anchored = CaptionPrompts.instructions("简体中文",false,true);
        check(!plain.contains("end words") && anchored.contains("end words") && !anchored.contains("[0,\"translation\"]")
                && CaptionPrompts.instructions("French",true,false).contains("French"), "Single protocol and target language");
        BitSet pair = new BitSet();
        pair.set(0,2);
        List<CaptionCue> cues = cues();
        TranslationService.Rows shortRows = new TranslationService.Rows(pair, (i,v) -> lines.add(v),null,cues);
        shortRows.feed("[[0,\"漏锚点\"],[1,\"it.\",\"错锚点\"],[0,\"Well.\",\"嗯\"]]");
        check(shortRows.missing.cardinality()==1 && shortRows.missing.get(1), "Short drafts require the exact end words");
        String[] reasons = {null,"duplicate",null};
        CaptionReview.Request request = CaptionReview.context(TranslationService.transcript(cues,0,3),cues,
                DRAFTS,new CaptionReview.Group[3],"[]",pair,2,reasons);
        check(request.repairs.get(1) && !request.data.contains(DRAFTS[1]) && request.data.contains("1125"),
                "Repairs hide drafts, target times reflect speed");
        check(CaptionReview.checkGroup(cues,DRAFTS,new CaptionReview.Group(1,1,"="),"简体中文",1,request.repairs).text == null
                && CaptionReview.checkGroup(cues,DRAFTS,JOIN,"简体中文",1,request.repairs).text == null,
                "No approval by reference or merging on repair");
    }

    private static void terminology() {
        List<CaptionCue> track = new ArrayList<>();
        CaptionReview.Group[] proofs = new CaptionReview.Group[30];
        String[] drafts = new String[30];
        for (int i = 0; i < 30; i++) {
            track.add(new CaptionCue(i*2000, i*2000+2000, i==0 || i==29 ? "The GPU is busy." : "Another point."));
            drafts[i] = "正在运行";
        }
        proofs[0] = new CaptionReview.Group(0,0,"图形处理器正忙。");
        proofs[1] = new CaptionReview.Group(1,1,"无关内容");
        BitSet target = new BitSet();
        target.set(29);
        String input = CaptionReview.context(TranslationService.transcript(track,0,30), track,drafts,proofs,
                CaptionReview.glossary(track),target,1,new String[30]).data;
        check(input.contains(proofs[0].text) && !input.contains(proofs[1].text),
                "A distant approved translation is available for a recurring term");
    }

    private static void asrTail() {
        // The final word includes several seconds of silence in this speech track.
        List<CaptionCue> raw = new ArrayList<>();
        String[] tokens = {"when","the","screen","goes","dark","how","do","we","reset","it"};
        for (int i=0; i<tokens.length; i++) {
            long start = 10000 + 360*i;
            raw.add(new CaptionCue(start, i==tokens.length-1 ? 16540 : start+360, tokens[i]));
        }
        List<CaptionCue> track = CaptionRhythm.prepare(new EnglishCaptions.Result(raw,"asr","")).cues;
        check(track.size()==2 && track.get(1).text.contains(" ") && track.get(0).startMs==10000
                && track.get(1).endMs==16540 && track.get(1).startMs==track.get(0).endMs
                && track.get(1).startMs % 360 == 10000 % 360 && track.get(1).endMs-track.get(1).startMs<=4200
                && (track.get(0).text+" "+track.get(1).text).equals(String.join(" ",tokens)),
                "An ASR tail should not leave a single trailing word on its own screen: "+track.get(track.size()-1).text);
        check(track.get(1).right==null || track.get(1).right.text.contains(" "),
                "Optional split must not reintroduce a one-word ASR tail");
        raw.set(tokens.length-1,new CaptionCue(13240,16540,">> Done."));
        List<CaptionCue> turn = CaptionRhythm.prepare(new EnglishCaptions.Result(raw,"asr","")).cues;
        check(turn.get(turn.size()-1).breakBefore && turn.get(turn.size()-1).startMs==13240,
                "A new speaker's one-word answer remains independent");
    }

    private static void validation() {
        List<CaptionCue> track = cues();
        check(track.size()==3 && CaptionReview.checkGroup(track,DRAFTS,JOIN,"简体中文",1,EMPTY).text != null,
                "A short discourse marker can attach across punctuation");
        for (String text : new String[]{"=","一|二","错加99美元","这句合并字幕用太多汉字来表达同样的意思以至于根本就读不完"})
            check(CaptionReview.checkGroup(track,DRAFTS,new CaptionReview.Group(0,1,text),"简体中文",1,EMPTY).text == null,
                    "Invalid group " + text);
        for (CaptionCue end : Arrays.asList(new CaptionCue(10350,12500,">> You did."),
                new CaptionCue(10350,12500,"[Music]"), new CaptionCue(10350,14501,"Quite a long speech."),
                new CaptionCue(10511,12500,"A pause."), new CaptionCue(10349,12000,"Overlap"),
                new CaptionCue(10350,12500,"After sound",2,2,false,true,null,null)))
            check(!CaptionReview.canMerge(Arrays.asList(track.get(0),end),0,1), "Boundary " + end.text);
        check(!CaptionReview.canMerge(track,1,2), "Do not combine independent full sentences");
        List<CaptionCue> chain = Arrays.asList(new CaptionCue(0,1600,"I thought"),
                new CaptionCue(1600,3200,"we had already"),new CaptionCue(3200,4800,"finished."));
        BitSet targets = new BitSet();
        targets.set(0,3);
        String request = CaptionReview.context("", chain, DRAFTS, new CaptionReview.Group[3],
                "[]", targets, 1, new String[3]).data;
        check(request.contains("[0,1,\"I thought\"") && request.contains("[1,2,\"we had already\"")
                && !CaptionReview.canMerge(chain,0,2),"AB and BC fit but a 4.8 s ABC must not be offered");
        List<CaptionCue> borrowed = CaptionRhythm.prepare(new EnglishCaptions.Result(Arrays.asList(
                new CaptionCue(0,350,"Well."), new CaptionCue(350,900,"Go."),new CaptionCue(2000,3000,"Next.")),
                "manual","")).cues;
        check(borrowed.get(1).endMs > 900 && CaptionReview.combined(borrowed,0,1).endMs == 900,
                "Padding on the last member must not extend merged speech");
    }

    private static CaptionWindow.Line at(CaptionWindow w,long t,int i,CaptionReview.Group[] proofs) {
        return w.at(t,i,i,DRAFTS,EMPTY,proofs,EMPTY,1,null);
    }

    private static void handoff() {
        CaptionWindow w = new CaptionWindow(cues());
        CaptionReview.Group[] groups = {null,null,NEXT};
        CaptionWindow.Line first = at(w,10000,0,groups);
        groups[0] = groups[1] = JOIN;
        check(at(w,10000,0,groups)==first && at(w,10349,0,groups)==first, "Freeze paused and active screens");
        check(at(w,10350,1,groups).text.equals(DRAFTS[1]), "Do not replay A at B after late AB");
        at(w,11500,1,groups);
        check(at(w,12600,2,groups).text.equals(NEXT.text), "Switch at the next common boundary");
        CaptionWindow.Line line = at(w,10000,0,groups);
        check(line.reviewed && line.index==0 && line.last==1 && line.text.equals(JOIN.text)
                && line.cue.text.equals("Well. We fixed it.") && line.cue.startMs==10000 && line.cue.endMs==12600,
                "Rewind reuses a bilingual group on the original clock");
        check(at(w,10350,1,groups)==line, "Stay on group across member boundaries");
        List<CaptionCue> tiny = Arrays.asList(new CaptionCue(10000,10010,"I"),new CaptionCue(10010,12600,"agree."));
        CaptionWindow fast = new CaptionWindow(tiny);
        at(fast,9990,-1,groups);
        check(at(fast,10090,1,groups).text.equals(JOIN.text),"A 100 ms tick may skip the first 10 ms member");
        check(at(new CaptionWindow(cues()),12500,1,groups)==null,"Avoid late 100 ms seek flash");
        check(!new CaptionWindow(cues()).at(10000,0,0,DRAFTS,EMPTY,groups,EMPTY,1,(en,zh) -> 200).reviewed,
                "Overflow falls back without forcing an oversized group");
    }

    private static void cache(File directory) {
        List<CaptionCue> track = cues();
        CaptionCache journal = CaptionCache.open(directory,"v","en",TranslationSettings.defaults(),track,true);
        check(journal.appendProof(JOIN,DRAFTS) && journal.readProofs(DRAFTS).size()==1, "Journal round trip");
        check(journal.appendProof(new CaptionReview.Group(2,2,"继续。",true),DRAFTS)
                && journal.readProofs(DRAFTS).get(1).local,"Keep local-only provenance after restart");
        String[] changed = DRAFTS.clone();
        changed[1] = "不同的后半句";
        check(journal.readProofs(changed).size()==1 && journal.readProofs(changed).get(0).first==2,
                "Any changed member invalidates the whole group, but leaves independent records");
        List<CaptionCue> shifted = new ArrayList<>(track);
        shifted.set(1,new CaptionCue(10351,12600,track.get(1).text));
        check(CaptionCache.open(directory,"v","en",TranslationSettings.defaults(),shifted,true).readProofs(DRAFTS).isEmpty(),
                "Do not apply old groups to new timing");
    }

    public static void main(String[] args) throws Exception {
        protocol();
        terminology();
        asrTail();
        validation();
        handoff();
        cache(new File(args[0],"groups-"+UUID.randomUUID()));
        System.out.println("Group streaming, boundaries, timing, handoff and journal checks passed.");
    }
}
