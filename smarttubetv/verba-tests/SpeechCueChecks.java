package dev.luma.youtubetv;

import java.util.Arrays;
import java.util.List;

public final class SpeechCueChecks {
    private static void require(boolean condition, String what) {
        if (!condition) throw new AssertionError(what);
    }

    private static CaptionCue line(long start, long end, String s) {
        return new CaptionCue(start, end, s);
    }

    private static List<CaptionCue> asr(List<CaptionCue> items) {
        return SpeechCues.prepare(new EnglishCaptions.Result(items, "asr", "")).cues;
    }

    public static void main(String[] args) throws Exception {
        List<CaptionCue> input = Arrays.asList(line(100, 1000, "When Dr. Lee"), line(1000, 2200, "arrived,\nI was"),
                line(2200, 3000, "already there."), line(3000, 5800, "What happened? We left."),
                line(6900, 7600, "[Music]"), line(8000, 9500, "a moment"), line(11100, 12600, "later"));
        List<CaptionCue> phrases = asr(input);
        require(phrases.size() == 6, "Sentence, pause and sound boundaries");
        CaptionCue first = phrases.get(0);
        require(first.text.equals("When Dr. Lee arrived, I was already there.") &&
                first.startMs == 100 && first.endMs == 3000, "Merge across events without splitting titles");
        require(phrases.get(1).text.equals("What happened?") && phrases.get(2).text.equals("We left.")
                && phrases.get(1).endMs == phrases.get(2).startMs, "Separate sentences inside an event");
        EnglishCaptions.Result manual = new EnglishCaptions.Result(input, "manual", "");
        require(SpeechCues.prepare(manual) == manual, "Authored tracks retain their timings");
        List<CaptionCue> rolling = asr(Arrays.asList(line(0, 1200, "We will"),
                line(1200, 2100, "We will\nfinish"), line(2100, 2700, "it .")));
        require(rolling.size() == 1 && rolling.get(0).text.equals("We will finish it."), "Rolling window and punctuation");
        List<CaptionCue> vtt = asr(EnglishCaptions.parse("WEBVTT\n\n00:00.000 --> 00:05.000\n"
                + "I am here.<00:02.120><c> Are</c> you?\n", true));
        require(vtt.size() == 2 && vtt.get(0).endMs == 2120 && vtt.get(1).startMs == 2120, "VTT word timing");
        List<CaptionCue> json = asr(EnglishCaptions.parse("{'events':[{'tStartMs':100,'dDurationMs':5200,"
                + "'segs':[{'utf8':'It works.'},{'utf8':' How?','tOffsetMs':2910}]}]}", true));
        require(json.size() == 2 && json.get(1).startMs == 3010, "JSON3 word timing");
        String text = "When the audience arrived at the lighthouse the sky had cleared, but the boat was still too far from shore to be seen.";
        List<CaptionCue> longSentence = asr(Arrays.asList(line(0, 8900, text)));
        StringBuilder rebuilt = new StringBuilder();
        for (CaptionCue p : longSentence) {
            require(p.text.length() <= 78 && p.endMs > p.startMs && p.endMs - p.startMs <= 6200, "Readable timed lines");
            rebuilt.append(p.text).append(' ');
        }
        require(rebuilt.toString().trim().equals(text), "Splitting must not lose words");
        System.out.println("ASR grouping, timed speech, speaker breaks, wrapping and manual cues passed.");
    }
}
