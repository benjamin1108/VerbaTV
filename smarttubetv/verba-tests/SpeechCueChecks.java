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
        List<CaptionCue> slide = asr(Arrays.asList(
                line(0,2600,"We walked past the red lighthouse on the north shore"),
                line(2600,4000,"the red lighthouse on the north shore before sunset"),
                line(4000,6000,"on the north shore before sunset and went home.")));
        StringBuilder all = new StringBuilder();
        for (CaptionCue cue : slide) all.append(cue.text).append(' ');
        require(all.toString().trim().equals("We walked past the red lighthouse on the north shore before sunset and went home."),
                "Rolling partial suffix repeated in ASR: " + all);
        List<CaptionCue> repeat = asr(Arrays.asList(line(0,1000,"Never give up."),line(1000,2100,"Never give up."),
                line(2100,3200,">> Never give up.")));
        require(repeat.size()==3, "Real repeats and speakers retained");
        List<CaptionCue> shortAsr = asr(Arrays.asList(line(0,2100,"I am ready."),line(2100,2550,"Now.")));
        require(shortAsr.size()==1 && shortAsr.get(0).text.equals("I am ready. Now.") && shortAsr.get(0).endMs==2550,
                "Read short tails with their neighbour without overstaying");
        List<CaptionCue> isolated=asr(Arrays.asList(line(0,600,"Go!"), line(2000,2500,">> Wait!")));
        require(isolated.size()==2 && isolated.get(0).endMs==600, "Never extend into silence");
        List<CaptionCue> wordTimed = new java.util.ArrayList<>();
        long now = 0;
        for(String word : "The red train passed over the old bridge passed over the old bridge this morning.".split(" ")) {
            wordTimed.add(line(now,now+250,word)); now+=250;
        }
        List<CaptionCue> once=asr(wordTimed);
        require(once.size()==1 && once.get(0).text.equals("The red train passed over the old bridge this morning."),
                "Partial rolling window split into timed words");
        List<CaptionCue> intentional = asr(Arrays.asList(line(0,1100,"no no no"),line(1100,2200,"no no no")));
        require(intentional.size()==1 && intentional.get(0).text.equals("no no no no no no"),"Preserve short emphatic repeats");
        System.out.println("ASR grouping, timed speech, speaker breaks, wrapping and manual cues passed.");
    }
}
