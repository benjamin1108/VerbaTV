package dev.luma.youtubetv;
import java.util.*;
import org.json.*;
import static dev.luma.youtubetv.AsrReplayChecks.*;

public final class TrackOriginChecks {
    private static final String HEADER="WEBVTT\n\n";
    private static final String ROLL=HEADER+"00:00.000 --> 00:02.000\n \nKeep<00:00.850> going.\n\n"
            +"00:02.000 --> 00:02.010\nKeep going.\n \n\n00:02.010 --> 00:04.000\nKeep going.\nTurn back.\n";
    private static final String ALL="Keep going. Keep going. Keep going. Turn back.";
    private static final String SAME=HEADER+"00:00.500 --> 00:01.200\n<v A>Go now.\n\n"
            +"00:00.500 --> 00:01.900\n<v B>Go now.\n\n00:01.500 --> 00:02.100\nGo now.\n";
    static EnglishCaptions.Result load(String kind, String id, String source) throws Exception {
        JSONObject track=new JSONObject().put("languageCode","en").put("kind",kind).put("vssId",id)
                .put("baseUrl","https://www.youtube.com/api/timedtext?lang=en&fmt=vtt");
        return EnglishCaptions.loadTracks(new JSONArray().put(track),u->source);
    }
    static EnglishCaptions.Result play(String kind,String id,String input) throws Exception {
        return CaptionRhythm.prepare(load(kind,id,input));
    }
    public static void main(String[]args) throws Exception {
        for(String[] meta:new String[][]{{"manual",".en"},{"",""},{"manual","a.en"},{"other","a.en"},
                {"translation","a.en"},{"asr",".en"},{"","a.en-otherlanguage"},{null,".en"}}) {
            String kind=meta[0],vss=meta[1];
            EnglishCaptions.Result raw=load(kind,vss,SAME);
            check(raw.cues.size()==3,"Independent simultaneous captions lost: "+kind+"/"+vss);
            check(raw.cues.get(0).startMs==500 && raw.cues.get(1).startMs==500
                    && raw.cues.get(0).endMs==1200 && raw.cues.get(1).endMs==1900,"Lost authored spans");
            expect(CaptionRhythm.prepare(raw),"Go now. Go now. Go now.");
            EnglishCaptions.Result r=play(kind,vss,ROLL);
            check(r.removedRollups==0,"No permission to remove words: "+kind+"/"+vss);
            expect(r,ALL);
        }
        for(String[] meta:new String[][]{{"asr","a.en"},{"ASR",""},{"","a.en"}}) {
            EnglishCaptions.Result track=play(meta[0],meta[1],ROLL);
            expect(track,"Keep going. Turn back.");
            check(track.removedRollups==1,"Known native ASR with complete update");
        }
        String independent=HEADER+"00:00.000 --> 00:02.000\nKeep going.\n\n"
                +"00:02.000 --> 00:02.010\nKeep going.\n\n00:02.010 --> 00:03.000\nTurn back.\n";
        expect(play("asr","a.en",independent),"Keep going. Keep going. Turn back.");
        String speakers=HEADER+"00:00.000 --> 00:02.000\n<v Ada>Keep going.\n\n"
                +"00:02.000 --> 00:04.000\n<v Bob>Keep going.\nTurn<00:02.650> back.\n";
        expect(play("asr","a.en",speakers),"Keep going. Keep going. Turn back.");
        String ordinary=speakers.replace("<v Ada>","").replace("<v Bob>","").replace("<00:02.650>","");
        expect(play("asr","a.en",ordinary),"Keep going. Keep going. Turn back.");
        EnglishCaptions.Result verifiedTranslation=new EnglishCaptions.Result(
                EnglishCaptions.parse(ROLL,true),"asr-translated","");
        expect(CaptionRhythm.prepare(verifiedTranslation),"Keep going. Turn back.");
        expect(CaptionRhythm.prepare(new EnglishCaptions.Result(EnglishCaptions.parse(ordinary,true),
                "asr-translated","")),"Keep going. Keep going. Turn back.");
        String emphatic="we can solve it together we can solve it together now.";
        EnglishCaptions.Result repeated=load("asr","a.en",HEADER+"00:00.000 --> 00:05.000\n"+emphatic+"\n");
        expect(CaptionRhythm.prepare(repeated),emphatic);
        expect(SpeechCues.prepare(repeated),emphatic);
        String independentJson=AsrOverlapChecks.json(AsrOverlapChecks.row(0,4,"0:Hold on."),
                AsrOverlapChecks.row(0,5,"0:Hold on."));
        expect(play("asr","a.en",independentJson),"Hold on. Hold on.");
        for(String kind:new String[]{"translated","unknown","timed","manual",null}) {
            EnglishCaptions.Result timed=new EnglishCaptions.Result(EnglishCaptions.parse(ROLL,false),kind,"");
            expect(CaptionRhythm.prepare(timed),ALL);
        }
        // Estimated word positions of an ordinary translation must not run past
        // the next independently timed event or make its actual start go backwards.
        for(String kind:new String[]{"manual","translated","unknown"}) {
            List<CaptionCue> timed=Arrays.asList(c(100,6100,"They have started. Let us begin."),
                    c(2500,4600,"Let us begin."), c(4600,6600,"Let us begin."));
            EnglishCaptions.Result x=CaptionRhythm.prepare(new EnglishCaptions.Result(timed,kind,""));
            expect(x,"They have started. Let us begin. Let us begin. Let us begin.");
            check(x.cues.size()==3&&x.cues.get(0).startMs==100&&x.cues.get(0).speechEndMs==6100
                    &&x.cues.get(1).startMs==2500,"Reordered estimated anchors on overlapping "+kind);
        }
        EnglishCaptions.Result pair=CaptionRhythm.prepare(load("manual",".en",SAME));
        CaptionWindow screen=new CaptionWindow(pair.cues);
        String[] drafts={"快走","快走","快走"};
        BitSet cache=new BitSet();
        CaptionReview.Group[] proofs=new CaptionReview.Group[3];
        CaptionWindow.Line first=screen.at(500,1,1,drafts,cache,proofs,cache,1,null);
        check(first.index==0&&first.last==1&&first.cue.text.equals("Go now.\nGo now.")
                &&first.text.equals("快走\n快走")&&first.cue.endMs==1200,"One simultaneous voice hidden");
        check(CaptionText.display(first.cue.text).equals("Go now\nGo now")
                &&CaptionText.display(first.text).equals("快走\n快走"),"Renderer collapsed separate speakers");
        check(screen.at(1100,1,1,drafts,cache,proofs,cache,1,null)==first,"Simultaneous speakers flicker");
        check(screen.at(1200,1,1,drafts,cache,proofs,cache,1,null).text.equals("快走"),
                "Expired speaker still visible");
        // No simulation of automatic translations by substituting a translated URL.
        JSONObject translated=new JSONObject().put("languageCode","en").put("kind","asr").put("vssId","a.es")
                .put("baseUrl","https://www.youtube.com/api/timedtext?lang=es&tlang=en");
        check(EnglishCaptions.loadTracks(new JSONArray().put(translated),u->{throw new AssertionError("translated URL");})
                .cues.isEmpty(),"Foreign auto-translation excluded from original track selection");
        System.out.println("Track metadata, simultaneous speech, emphasis, conflicting provenance and real updates passed.");
    }
}
