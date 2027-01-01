package dev.luma.youtubetv;
import java.util.List;

public final class AsrVttChecks {
    private static void check(boolean ok, String msg) { if (!ok) throw new AssertionError(msg); }
    public static void main(String[] args) throws Exception {
        String prefix="WEBVTT\nKind: captions\nLanguage: en\n\n";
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
        System.out.println("Timed ASR first line, whitespace, true blank, echo and next cue checks passed.");
    }
}
