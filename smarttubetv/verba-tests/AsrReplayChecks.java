package dev.luma.youtubetv;

import java.util.Arrays;
import java.util.List;
import java.util.stream.Collectors;

/** Automatic windows can carry a non-speech event across a sentence boundary. */
public final class AsrReplayChecks {
    static CaptionCue c(int start,int end,String text){return new CaptionCue(start,end,text);}
    static EnglishCaptions.Result prepare(String kind, CaptionCue... source) {
        return CaptionRhythm.prepare(new EnglishCaptions.Result(Arrays.asList(source),kind,""));
    }
    static String words(EnglishCaptions.Result result) {
        return result.cues.stream().map(x -> x.text).collect(Collectors.joining(" "));
    }
    static void expect(EnglishCaptions.Result result,String target) {
        if(!words(result).equals(target)) throw new AssertionError(target+" != "+words(result));
    }
    static void check(boolean value,String message){if(!value)throw new AssertionError(message);}
    public static void main(String[] args)throws Exception{
        EnglishCaptions.Result echo=prepare("asr",c(0,390,"Ask"),c(390,740,"our"),c(740,1360,"editor"),
                c(1360,1770,"Lee"),c(1770,2140,"[music]"),c(2140,2360,"to"),c(2360,2700,"review"),
                c(2700,2810,"the"),c(2810,2820,"editor Lee [music] to review the"),c(2820,3220,"proof."));
        expect(echo,"Ask our editor Lee to review the proof.");
        check(echo.removedRollups==1,"one proven replay");
        check(echo.cues.get(0).endMs==1770 && echo.cues.get(1).startMs==2140 && echo.cues.get(1).breakBefore,
                "Sound remains a display boundary");
        check(echo.cues.get(1).sourceFrom==5 && echo.cues.get(1).sourceTo==9,"retain original anchor IDs");
        expect(prepare("asr",c(0,710,"All"),c(710,1200,"set."),c(1200,1450,"[applause]"),
                c(1450,1460,"set. [applause]"),c(1460,2280,"Go!")),"All set. Go!");
        expect(prepare("asr",c(0,350,"[music]"),c(350,900,"Done."),c(900,1060,"Now"),c(1060,1210,"we"),
                c(1210,1220,"[music] Done. Now we"),c(1220,2080,"go.")),"Done. Now we go.");
        expect(prepare("asr",c(0,1200,"Welcome home."),c(1200,1550,"[music]"),c(1550,2410,"Welcome home.")),
                "Welcome home. Welcome home.");
        expect(prepare("asr",c(0,750,"Go!"),c(750,850,"[music]"),c(850,1450,"Go! [music]"),c(1450,1720,"Go!")),
                "Go! Go! Go!");
        expect(prepare("asr",c(0,900,"No no."),c(900,1060,"[music]"),c(1060,1070,"No no. [music] yes.")),
                "No no. No no. yes.");
        expect(prepare("asr",c(0,1000,"Only once."),c(1000,1500,"[music]"),c(2400,2410,"Only once. [music]")),
                "Only once. Only once.");
        expect(prepare("manual",c(0,1010,"Now go."),c(1010,1020,"Now go.")),"Now go. Now go.");
        expect(prepare("asr",c(0,700,"A line"),c(700,760,"[music]"),c(760,770,">> A line [music]")),
                "A line >> A line");
        expect(prepare("asr",c(0,1000,"Yes, yes."),c(1300,2500,"Yes, yes.")),"Yes, yes. Yes, yes.");
        // The same five words have independent timestamps in both cycles.
        String emphasis="please listen to me carefully please listen to me carefully now.";
        String[] parts=emphasis.split(" ");
        CaptionCue[] timed=new CaptionCue[parts.length];
        for(int i=0;i<parts.length;i++)timed[i]=c(260*i,260*(i+1),parts[i]);
        expect(prepare("asr",timed),emphasis);
        expect(prepare("asr",c(0,700,"We can"),c(700,1800,"We can do this.")),"We can We can do this.");
        expect(prepare("asr",c(0,750,"You heard me say it"),c(750,1850,"heard me say it twice.")),
                "You heard me say it heard me say it twice.");
        expect(prepare("asr",c(0,700,"Go now"),c(700,710,"Go now please.")),"Go now Go now please.");
        expect(prepare("asr",c(0,700,"Wait here."),c(700,710,">> Wait here.")),"Wait here. >> Wait here.");
        System.out.println("ASR replay through sound events, source anchors, distinct turns and emphatic speech passed.");
    }
}
