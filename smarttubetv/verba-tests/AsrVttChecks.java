package dev.luma.youtubetv;
import java.util.List;

public final class AsrVttChecks {
    private static void check(boolean ok, String msg) { if (!ok) throw new AssertionError(msg); }
    private static EnglishCaptions.Result newTrack(String input) throws Exception {
        return CaptionRhythm.prepare(new EnglishCaptions.Result(EnglishCaptions.parse(input,true),"asr",""));
    }
    private static CaptionWindow.Line screen(EnglishCaptions.Result track, boolean complete, boolean cramped) {
        java.util.BitSet found = new java.util.BitSet();
        String[] text = new String[track.cues.size()];
        text[0]="他们的猜想";if(complete)text[1]="得到证实";
        CaptionWindow w=new CaptionWindow(track.cues);
        CaptionReview.Group[] proofs=new CaptionReview.Group[text.length];
        CaptionWindow.Line entered=w.at(1030,0,0,text,found,proofs,found,1,
                (en,zh)->cramped&&en.length()>20?CaptionRhythm.OVERFLOW_PENALTY:0);
        if(entered.last==1) {
            text[1]="换个说法";
            check(w.at(1290,0,0,text,found,proofs,found,1,null)==entered,"replaced during speech");
            check(w.at(1490,-1,0,text,found,proofs,found,1,null)==entered,"artificial gap");
            check(w.at(2410,1,1,text,found,proofs,found,1,null)==entered,"delayed rewrite");
        }
        return entered;
    }

    private static void effectBoundary(String prefix)throws Exception {
        String mark="00:00:01.000 --> 00:00:01.950\n \nTheir theory<00:00:01.340> [music]\n\n"
                +"00:00:01.950 --> 00:00:01.960\nTheir theory [music]\n \n\n"
                +"00:00:01.960 --> 00:00:03.060\nTheir theory [music]\nwas confirmed.\n";
        EnglishCaptions.Result captions=newTrack(prefix+mark);
        check(captions.cues.size()==2&&captions.cues.get(0).endMs==1340&&captions.cues.get(1).startMs==1960
                &&captions.cues.get(1).breakBefore,"provider anchors and sound boundary remain separate");
        CaptionWindow.Line paired=screen(captions,true,false);
        check(paired.last==1&&paired.cue.endMs==3060&&paired.cue.text.equals("Their theory was confirmed.")
                &&paired.text.equals("他们的猜想得到证实"),"short caption blinked before the inline effect");
        check(screen(captions,false,false).last==0,"invented translation for following clause");
        check(screen(captions,true,true).last==0,"layout must fit");
        for(String fixture:new String[]{mark.replace("was confirmed.",">> was confirmed."),
                mark.replace("Their theory","Their theory."),mark.replace("[music]","[silence]"),
                mark.replace("was confirmed.","yes!"),mark.replace("01.950","02.260").replace("01.960","02.270")}) {
            check(screen(newTrack(prefix+fixture),true,false).last==0,"crossed a real boundary: "+fixture);
        }
        String ordinary="00:00:01.000 --> 00:00:01.340\nTheir theory\n\n"
                +"00:00:01.340 --> 00:00:01.960\n[music]\n\n00:00:01.960 --> 00:00:03.060\nwas confirmed.\n";
        for(String kind:new String[]{"manual","unknown","translated","asr"}){
            EnglishCaptions.Result r=CaptionRhythm.prepare(new EnglishCaptions.Result(
                    EnglishCaptions.parse(prefix+ordinary,kind.equals("asr")),kind,""));
            check(screen(r,true,false).last==0,"standalone effect on "+kind);
        }
    }

    public static void main(String[] args) throws Exception {
        String prefix="WEBVTT\nKind: captions\nLanguage: en\n\n";
        effectBoundary(prefix);
        String intro="00:00:01.080 --> 00:00:03.470 align:start position:0%\n";
        String line="Just<00:00:01.360><c> last</c><00:00:01.720><c> week,</c>\n\n";
        String roll="00:00:03.470 --> 00:00:03.480\nJust last week,\n \n\n"
            +"00:00:03.480 --> 00:00:05.870\nJust last week,\nwe<00:00:04.050><c> met.</c>\n";
        for (String filler : new String[]{" \n","  \n","\t\n"," \n \n"}) {
            List<CaptionCue> parsed=EnglishCaptions.parse(prefix+intro+filler+line+roll,true);
            check(parsed.get(0).startMs==1080 && parsed.get(0).text.equals("Just"),
                    "ASR leading space discarded first timed row, got "+parsed.get(0).startMs);
            check(parsed.get(1).startMs==1360 && parsed.get(2).startMs==1720, "lost embedded word timestamps");
            EnglishCaptions.Result result=CaptionRhythm.prepare(new EnglishCaptions.Result(parsed,"asr",""));
            AsrReplayChecks.expect(result,"Just last week, we met.");
            check(result.cues.get(0).startMs==1080 && result.cues.get(result.cues.size()-1).endMs==5870,"shifted real clock");
        }
        String two=prefix+intro+"Yes.\n \n00:00:05.000 --> 00:00:06.000\nNo.";
        List<CaptionCue> parsed=EnglishCaptions.parse(two,true);
        check(parsed.size()==2 && parsed.get(1).startMs==5000,"whitespace separator swallowed next timestamp");
        check(EnglishCaptions.parse(prefix+intro+"\n"+roll,true).get(0).startMs==3470,"empty line must end block");
        check(EnglishCaptions.parse(prefix+intro+line,false).size()==1,"manual track kept intact");
        for(String timing:new String[]{"00:00:03.470","00:00:06.070"}){
            String text=prefix+intro+"I know\n\n"+timing+" --> 00:00:08.000\n"
                    +"I<00:00:06.400><c> know</c>\nmore.\n";
            List<CaptionCue> actual=EnglishCaptions.parse(text,true);
            check(actual.size()>=3 && actual.get(1).text.equals("I") && actual.get(2).startMs==6400,
                    "independently timed repetition mistaken for a header");
        }
        String pause=prefix+intro+"I know\n\n00:00:07.000 --> 00:00:09.000\nI know\nmore.\n";
        check(EnglishCaptions.parse(pause,true).get(1).text.contains("I know"),"non-contiguous reprise missing");
        String word = "00:00:01.000 --> 00:00:02.000\nFinished.\n\n";
        String still = "00:00:02.000 --> 00:00:02.010\nFinished.\n \n\n";
        String newRow = "00:00:02.010 --> 00:00:04.000\nFinished.\nAny questions?\n";
        List<CaptionCue> events=EnglishCaptions.parse(prefix+word+still+newRow,true);
        check(events.size()==3,"retain all source events and IDs");
        EnglishCaptions.Result clean=CaptionRhythm.prepare(new EnglishCaptions.Result(events,"asr",""));
        AsrReplayChecks.expect(clean,"Finished. Any questions?");
        check(clean.removedRollups==1 && clean.cues.get(1).sourceFrom==2,"only a proven one-word echo is removed");
        AsrReplayChecks.expect(newTrack(prefix+word+still+"00:00:02.010 --> 00:00:04.000\nAny questions?"),
                "Finished. Finished. Any questions?");
        AsrReplayChecks.expect(newTrack(prefix+word+still.replace("Finished.","Wait!")+newRow.replace("Finished.","Wait!")),
                "Finished. Wait! Any questions?");
        AsrReplayChecks.expect(newTrack(prefix+word+still.replace("02.010","02.510")+newRow.replace("02.010","02.510")),
                "Finished. Finished. Any questions?");
        AsrReplayChecks.expect(newTrack(prefix+word+still+newRow.replace("02.010","02.900")),
                "Finished. Finished. Finished. Any questions?");
        // A speaker label on a carried screen is not proof of a second speaker.
        String turn="00:00:02.000 --> 00:00:03.000\n "
                +"\n&gt;&gt; Is<00:00:02.330><c> that</c><00:00:02.670><c> our</c>\n\n";
        String hold="00:00:03.000 --> 00:00:03.010\n&gt;&gt; Is that our\n \n\n";
        String more="00:00:03.010 --> 00:00:05.000\n&gt;&gt; Is that our\ntrain?\n";
        EnglishCaptions.Result carriedTurn=newTrack(prefix+turn+hold+more);
        AsrReplayChecks.expect(carriedTurn,">> Is that our train?");
        check(carriedTurn.removedRollups==1,"speaker window retained as speech");
        AsrReplayChecks.expect(newTrack(prefix+turn+hold.replace("03.010","03.550")+more.replace("03.010","03.550")),
                ">> Is that our >> Is that our train?");
        AsrReplayChecks.expect(newTrack(prefix+turn+hold.replace("our","your")+more.replace("our","your")),
                ">> Is that our >> Is that your train?");
        AsrReplayChecks.expect(newTrack(prefix+turn+hold+"00:00:03.010 --> 00:00:05.000\ntrain?\n"),
                ">> Is that our >> Is that our train?");
        // A mixing mark within one rolling utterance must not turn its first word into a flash.
        String body="00:00:01.000 --> 00:00:02.130\n \n"
                +"&gt;&gt; Carry<00:00:01.075><c> [applause]</c><00:00:01.420><c> on.</c>\n\n";
        String screen="00:00:02.130 --> 00:00:02.140\n&gt;&gt; Carry [applause] on.\n \n\n"
                +"00:00:02.140 --> 00:00:04.000\n&gt;&gt; Carry [applause] on.\nKeep going.";
        List<CaptionCue> raw=EnglishCaptions.parse(prefix+body+screen,true);
        check(raw.get(1).text.equals("[applause]"),"lost sound event in the source");
        EnglishCaptions.Result shortTurn=newTrack(prefix+body+screen);
        check(shortTurn.cues.size()==2 && shortTurn.cues.get(0).text.equals(">> Carry on.")
                && shortTurn.cues.get(0).startMs==1000 && shortTurn.cues.get(0).endMs==2130,
                "75 ms flash inside one confirmed utterance");
        check(newTrack(prefix+body).cues.size()==2,"no evidence of one shared utterance");
        check(newTrack(prefix+(body+screen).replace("Carry","Stop.")).cues.size()==3,
                "don't cross a complete sentence");
        check(newTrack(prefix+(body+screen).replace(" on."," &gt;&gt; on.")).cues.size()==3,
                "don't cross a change of speaker");
        check(newTrack(prefix+(body+screen).replace("01.420","02.050")).cues.size()==3,
                "don't merge over a long non-speech interval");
        System.out.println("Timed ASR first line, whitespace, true blank, echo and next cue checks passed.");
    }
}
