package dev.luma.youtubetv;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.Random;

// Compile beside the Android originals to produce the reference transcript.
// The only input is this deterministic, synthetic dialogue.
public class AndroidReference {
    private static String encode(String s) {
        return Base64.getEncoder().encodeToString(s.getBytes(StandardCharsets.UTF_8));
    }

    public static void main(String[] args) {
        boolean timing = args.length > 0 && args[0].equals("timing");
        String[] snippets = {
            "Dr. Chu", "left the office.", "Good morning!", "at", "[Music]", "I wonder",
            "no one was ready", "to go", "and so", "what if", "the train", "Is that true?",
            ">> We met", "U.S.", "the first", "while listening,", "a long time ago",
            "(two hours later)", "we 're", "ready.", "At 3.30", "a.m.", "the island",
            "人民。", "[掌声]", "I am still here", "I am still here\nnow.", "– Alice",
            "♪", "all of the houses beyond the hill", "continued walking slowly into the distance"
        };
        int[] gaps = {-100, 0, 50, 101, 280, 550, 551, 739, 740, 1000};
        Random random = new Random(3402504);
        for (int n = 0; n < 120; n++) {
            String kind = n % 5 == 0 ? "manual" : "asr";
            List<CaptionCue> lines = new ArrayList<>();
            StringBuilder row = new StringBuilder(kind);
            long at = 100;
            for (int i = 0; i < 18; i++) {
                long end = at + 200 + random.nextInt(1800);
                String s = snippets[random.nextInt(snippets.length)];
                lines.add(new CaptionCue(at, end, s));
                row.append('\t').append(at).append(',').append(end).append(',').append(encode(s));
                at = end + gaps[random.nextInt(gaps.length)];
            }
            row.append("\t=>");
            EnglishCaptions.Result raw = new EnglishCaptions.Result(lines, kind, "");
            EnglishCaptions.Result grouped = timing ? CaptionRhythm.prepare(raw) : CaptionText.prepare(raw);
            for (int i = 0; i < grouped.cues.size(); i++) {
                CaptionCue cue = grouped.cues.get(i);
                row.append('\t').append(cue.startMs).append(',').append(cue.endMs).append(',')
                   .append(encode(cue.text)).append(',').append(encode(CaptionText.display(cue.text))).append(',')
                   .append((timing ? CaptionReview.canMerge(grouped.cues, i, i+1) : CaptionText.canJoin(grouped.cues, i, i+1)) ? 1 : 0)
                   .append((timing ? CaptionReview.canMerge(grouped.cues, i, i+2) : CaptionText.canJoin(grouped.cues, i, i+2)) ? 1 : 0);
                if (timing) {
                    row.append(',').append(cue.sourceFrom).append(',').append(cue.sourceTo)
                       .append(',').append(cue.estimated ? 1 : 0).append(cue.breakBefore ? 1 : 0)
                       .append(',').append(cue.speechEndMs).append(',').append(cue.right == null ? -1 : cue.right.startMs);
                }
            }
            System.out.println(row);
        }
    }
}
