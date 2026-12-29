package dev.luma.youtubetv;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** Reflow spoken English before translation, so the two languages always share a clock. */
final class SpeechCues {
    private static final int MAX_CHARS = 78, MAX_MS = 6200;
    private static final Pattern SPACE = Pattern.compile("[\\s\\u00a0\\u200b]+");
    private static final Pattern TITLE = Pattern.compile(
            "(?i)(?:[a-z]\\.){1,5}|(?:mr|mrs|ms|dr|prof|sr|jr|st|vs|etc|no|fig|approx|inc)\\.", Pattern.CASE_INSENSITIVE);
    private static final Pattern SOUND = Pattern.compile("^(?:\\[[^\\]]+\\]|\\([^)]*\\)|♪+)$");
    private static final Pattern END = Pattern.compile(".*[.?!…][\\x22’”')\\]]*$");
    private static final String CLAUSE = " and but so because when where while which although yet if then unless as since after before or how ";
    private static final String DANGLING = " a an the that this these those to of for in at on from with your my our is was it would will have has had and or can ";

    private static final class Word {
        final long start, end;
        final String text;
        Word(long start, long end, String text) {
            this.start = start;
            this.end = end;
            this.text = text;
        }
    }

    static EnglishCaptions.Result prepare(EnglishCaptions.Result raw) {
        if (!"asr".equals(raw.kind) || raw.cues.isEmpty()) return raw;
        List<CaptionCue> output = new ArrayList<>();
        ArrayList<Word> sentence = new ArrayList<>();
        String previous = "";
        long lastEnd = -1;
        for (CaptionCue cue : raw.cues) {
            if (Thread.currentThread().isInterrupted()) return raw;
            String text = clean(cue.text);
            if (text.isEmpty()) continue;
            boolean speaker = text.startsWith(">>") || text.startsWith("– ") || text.startsWith("- ");
            boolean sound = SOUND.matcher(text).matches();
            long gap = cue.startMs - lastEnd;
            if (speaker || sound || gap >= 740) flush(sentence, output);
            // VTT and TTML often restate the entire previous window before showing new words.
            if (!speaker && !sound && gap <= 100 && !previous.isEmpty()) {
                String lower = text.toLowerCase(Locale.US);
                String old = previous.toLowerCase(Locale.US);
                if (lower.startsWith(old + " ") && old.contains(" ")) {
                    text = text.substring(previous.length()).trim();
                } else if (cue.text.indexOf('\n') >= 0) {
                    String first = clean(cue.text.substring(0, cue.text.indexOf('\n')));
                    if (!first.isEmpty() && previous.endsWith(first) && text.startsWith(first + " "))
                        text = text.substring(first.length()).trim();
                }
            }
            lastEnd = cue.endMs;
            previous = sound ? "" : text;
            if (text.isEmpty()) continue;
            if (sound) {
                output.add(new CaptionCue(cue.startMs, cue.endMs, text));
                continue;
            }
            // Preserve each timed speech fragment. Interpolate only inside fragments without word times.
            long duration = cue.endMs - cue.startMs;
            int offset = 0;
            String[] pieces = text.split(" ");
            for (int i = 0; i < pieces.length; i++) {
                String token = pieces[i];
                long start = cue.startMs + Math.round(duration * ((double) offset / text.length()));
                offset = Math.min(text.length(), offset + token.length() + 1);
                long end = cue.startMs + Math.round(duration * ((double) offset / text.length()));
                if (token.isEmpty()) continue;
                sentence.add(new Word(start, end, token));
                if ((END.matcher(token).matches() && !TITLE.matcher(token).matches())
                        || sentence.size() >= 120) flush(sentence, output);
            }
        }
        flush(sentence, output);
        return new EnglishCaptions.Result(output, raw.kind, raw.error);
    }

    static String clean(String s) {
        return SPACE.matcher(s).replaceAll(" ").trim()
                .replaceAll(" +([,.:;?!%])", "$1")
                .replaceAll("(?i) (['’](?:s|m|d|t|re|ve|ll)\\b|n['’]t\\b)", "$1");
    }

    // Prefer a complete sentence. For longer speech choose all breaks together so the final
    // caption does not consist of a single stranded word or a fast flash.
    private static void flush(List<Word> words, List<CaptionCue> output) {
        int n = words.size();
        if (n == 0) return;
        int[] next = new int[n];
        double[] cost = new double[n + 1];
        for (int i = n - 1; i >= 0; i--) {
            cost[i] = Double.MAX_VALUE;
            int width = 0;
            for (int j = i; j < n; j++) {
                Word last = words.get(j);
                width += (j == i ? 0 : 1) + last.text.length();
                long duration = last.end - words.get(i).start;
                if (j > i && (width > MAX_CHARS || duration > MAX_MS)) break;
                double score = cost[j + 1] + 100 + Math.pow((MAX_CHARS - width) / 13.0, 2);
                if (duration < 850) score += 50;
                if (j == i) score += 55;
                if (j + 1 < n) {
                    Word following = words.get(j + 1);
                    String after = following.text.toLowerCase(Locale.US);
                    String before = last.text.toLowerCase(Locale.US);
                    if (before.endsWith(",") || before.endsWith(";") || before.endsWith(":")) score -= 38;
                    if (CLAUSE.contains(" " + after + " ")) score -= 21;
                    if (DANGLING.contains(" " + before + " ") || TITLE.matcher(last.text).matches()) score += 45;
                    if (following.start - last.end >= 280) score -= 27;
                }
                if (score < cost[i]) {
                    cost[i] = score;
                    next[i] = j + 1;
                }
            }
        }
        for (int i = 0; i < n; i = next[i]) {
            int to = next[i];
            long start = words.get(i).start, end = words.get(to - 1).end;
            StringBuilder phrase = new StringBuilder();
            for (int j = i; j < to; j++) {
                if (j > i) phrase.append(' ');
                phrase.append(words.get(j).text);
            }
            output.add(new CaptionCue(start, Math.max(start + 1, end), clean(phrase.toString())));
        }
        words.clear();
    }
}
