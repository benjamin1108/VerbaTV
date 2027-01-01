package dev.luma.youtubetv;
import java.util.List;

/** A display line containing whitespace is still part of a WebVTT block. */
public final class WebVttBlockChecks {
    private static void check(boolean condition, String why) {
        if (!condition) throw new AssertionError(why);
    }

    public static void main(String[] args) throws Exception {
        String first = "00:00:01.250 --> 00:00:04.000\n";
        String second = "00:00:04.000 --> 00:00:05.000\nFin.";
        String head = "WEBVTT\n\n";
        for (boolean asr : new boolean[]{false,true}) {
            for (String gap : new String[]{" ", "  ", "\t", "\f", " \t "}) {
                for (String eol : new String[]{"\n", "\r\n", "\r"}) {
                    String text = head + first + gap + "\nTake\n" + gap + "\ntwo\n\n" + second;
                    List<CaptionCue> lines = EnglishCaptions.parse(text.replace("\n", eol), asr);
                    check(lines.size() == 2 && lines.get(0).startMs == 1250 && lines.get(0).endMs == 4000
                        && SpeechCues.clean(lines.get(0).text).equals("Take two")
                        && lines.get(1).text.equals("Fin."), "Whitespace broke a cue. asr=" + asr);
                }
            }
            List<CaptionCue> adjacent = EnglishCaptions.parse(head + first + "Yes.\n" + second, asr);
            check(adjacent.size()==2 && adjacent.get(0).text.equals("Yes."), "Timing line leaked into dialogue");
            List<CaptionCue> separated = EnglishCaptions.parse(head+first+"Yes.\n\nignored\n\n"+second,asr);
            check(separated.size()==2 && separated.get(0).text.equals("Yes."),"A genuinely empty row ends a block");
            List<CaptionCue> invalid = EnglishCaptions.parse(head+"00:60:00.000 --> 01:01:00.000\nNo.\n\n"+second,asr);
            check(invalid.size()==1 && invalid.get(0).text.equals("Fin."),"Invalid minutes accepted");
            check(EnglishCaptions.parse(head+"\u000b00:00.000 --> 00:02.000\nNo.",asr).isEmpty(),"Vertical tab accepted");
            List<CaptionCue> nul=EnglishCaptions.parse(head+first+"a\u0000b",asr);
            check(EnglishCaptions.parse(head + "00:00.000 --> 00:01.000\u0000align:end\nRetained.",asr).size()==1,
                    "An invalid setting cannot invalidate a complete end timestamp");
            check(nul.get(0).text.equals("a\ufffdb"),"Null was not replaced");
            check(EnglishCaptions.parse(head+first+"a\ninvalid-->data\n"+second,asr).size()==2,
                    "Resynchronize at the next valid timing");
        }
        System.out.println("WebVTT whitespace, raw separators, header recovery, NUL, CRLF and invalid clocks passed.");
    }
}
