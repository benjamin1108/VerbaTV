package dev.luma.youtubetv;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** Reflow spoken English before translation, so the two languages always share a clock. */
final class SpeechCues {
    private static final int MAX_CHARS = 78, MAX_MS = 6200;
    private static final Pattern SPACE = Pattern.compile("[\\s\\u00a0\\u200b]+");
    private static final Pattern PUNCT = Pattern.compile(" +([,.:;?!%])");
    private static final Pattern CONTRACTION = Pattern.compile("(?i) (['’](?:s|m|d|t|re|ve|ll)\\b|n['’]t\\b)");
    private static final Pattern TITLE = Pattern.compile(
            "(?i)(?:[a-z]\\.){1,5}|(?:mr|mrs|ms|dr|prof|sr|jr|st|vs|etc|no|fig|approx|inc)\\.", Pattern.CASE_INSENSITIVE);
    private static final Pattern SOUND = Pattern.compile("^(?:\\[[^\\]]+\\]|\\([^)]*\\)|♪+)$");
    private static final Pattern TURN = Pattern.compile("^(?:>>|[-–—]\\s|[A-Z][\\w.'-]*(?: [A-Z][\\w.'-]*){0,2}:\\s)");
    private static final Pattern END = Pattern.compile(".*[.?!…][\\x22’”')\\]]*$");
    private static final Pattern BOUNDARY = Pattern.compile("(?<=[.?!])\\s+(?=[A-Z0-9\\x22‘“])");
    private static final String CLAUSE = " and but so because when where while which although yet if then unless as since after before or how ";
    private static final String DANGLING = " a an the that this these those to of for in at on from with your my our is was it would will have has had and or can ";

    private static final class Word {
        final long start, end;
        final String text;
        final int origin;
        final boolean estimated;
        Word(long start, long end, String text, int origin, boolean estimated) {
            this.start = start;
            this.end = end;
            this.text = text;
            this.origin = origin;
            this.estimated = estimated;
        }
    }

    static EnglishCaptions.Result prepare(EnglishCaptions.Result raw) {
        return prepare(raw, false);
    }

    // 播放路径在滚动去重之后、旧分句之前取出锚点，保留 JSON3 / VTT 的实测时间。
    static EnglishCaptions.Result anchors(EnglishCaptions.Result raw) {
        return prepare(raw, true);
    }

    // 自动字幕的极短回显可能横跨句号；只认紧邻、逐字相同且从词首开始的完整尾串。
    private static boolean repeatsTail(StringBuilder recent, String text) {
        int start = recent.length() - text.length();
        if (start < 0 || start > 0 && recent.charAt(start-1) != ' ') return false;
        for (int i = 0; i < text.length(); i++)
            if (recent.charAt(start+i) != text.charAt(i)) return false;
        return true;
    }

    // One VTT window may include more than one speaker. Validate against contiguous
    // timed source events without removing the turn boundaries in the speech buffer.
    private static boolean coversTurns(List<CaptionCue> raw, int index, String text) {
        long next = raw.get(index).startMs;
        int remaining = text.length();
        for (int i = index-1; i >= 0 && remaining > 0; i--) {
            CaptionCue previous = raw.get(i);
            if (previous.endMs != next || previous.startMs >= next) return false;
            String part = clean(previous.text);
            int offset = remaining-part.length();
            if (part.isEmpty() || offset < 0 || !text.regionMatches(offset,part,0,part.length())) return false;
            if (offset == 0) return true;
            if (text.charAt(offset-1) != ' ') return false;
            next = previous.startMs;
            remaining = offset-1;
        }
        return false;
    }

    private static EnglishCaptions.Result prepare(EnglishCaptions.Result raw, boolean anchors) {
        if (!anchors && "manual".equals(raw.kind)) {
            // 人工字幕不重新断句，只把不足 600 ms 的碎片与紧邻的同一段对白一起读。
            List<CaptionCue> lines = readable(raw.cues, 600);
            return lines.size() == raw.cues.size() ? raw : new EnglishCaptions.Result(lines, raw.kind, raw.error);
        }
        boolean asr = raw.rollingSource();
        if ((!asr && !anchors) || raw.cues.isEmpty()) return raw;
        // Legacy rolling-fragment callers do not carry a file envelope. Do not
        // run their compatibility rules on parsed captions or the player timeline.
        boolean fragments = asr && !anchors;
        if (fragments) {
            for (CaptionCue event : raw.cues) {
                if (event.event != CaptionCue.Event.FRAGMENT) { fragments = false; break; }
            }
        }
        List<CaptionCue> output = new ArrayList<>();
        ArrayList<Word> sentence = new ArrayList<>();
        String previous = "";
        StringBuilder recent = new StringBuilder();
        int removed = 0;
        long lastEnd = -1;
        for (int origin = 0; origin < raw.cues.size(); origin++) {
            CaptionCue cue = raw.cues.get(origin);
            if (Thread.currentThread().isInterrupted()) return raw;
            String text = clean(cue.text);
            if (text.isEmpty()) continue;
            String fullWindow = text;
            boolean speaker = startsTurn(text);
            boolean sound = "[(♪".indexOf(text.charAt(0)) >= 0 && SOUND.matcher(text).matches()
                    && (!anchors || CaptionText.speech(text).isEmpty());
            long gap = cue.startMs - lastEnd;
            if (asr) {
                // A sound still separates screens, but belongs to the raw rolling window.
                // Keep it for exact comparison only. A later timed repetition is real speech.
                if (gap < -100 || gap > 100) recent.setLength(0);
                // Inspect a repeated turn label before resetting the speaker boundary. Only
                // the parser can prove the previous body, blank hold and next header agree.
                boolean hold = cue.event == CaptionCue.Event.HOLD || cue.carriedWindow;
                if (!sound && cue.endMs > cue.startMs && cue.endMs - cue.startMs <= 80
                        && (!speaker || cue.carriedWindow) && (cue.carriedWindow || text.indexOf(' ') > 0)
                        && (hold || cue.event == CaptionCue.Event.FRAGMENT && origin >= 2
                        && !clean(raw.cues.get(origin-1).text).equals(text) && coversTurns(raw.cues,origin,text))
                        && (repeatsTail(recent, text) || cue.carriedWindow && coversTurns(raw.cues, origin, text))) {
                    removed++;
                    continue;
                }
                if (speaker) recent.setLength(0);
            }
            if (speaker || sound || gap >= 740) flush(sentence, output, anchors, fragments);
            // Only the legacy, untimed reflow API guesses sliding windows from prose.
            // Playback has word anchors. Text overlap alone cannot disprove a spoken repetition.
            if (fragments && !speaker && !sound
                    && gap >= 0 && gap <= 100 && !previous.isEmpty()) {
                String lower = text.toLowerCase(Locale.US);
                String old = previous.toLowerCase(Locale.US);
                int overlap = previous.length() >= 7 && text.length() >= 9 ? partialOverlap(previous, text) : 0;
                if (lower.startsWith(old + " ") && old.contains(" ")) {
                    text = text.substring(previous.length()).trim();
                } else if (overlap > 0) {
                    text = text.substring(overlap);
                } else if (cue.text.indexOf('\n') >= 0) {
                    String first = clean(cue.text.substring(0, cue.text.indexOf('\n')));
                    if (!first.isEmpty() && previous.endsWith(first) && text.startsWith(first + " "))
                        text = text.substring(first.length()).trim();
                }
            }
            lastEnd = cue.endMs;
            previous = sound ? "" : fullWindow;
            if (text.isEmpty()) continue;
            if (asr) {
                recent.append(' ').append(text);
                if (recent.length() > 512) recent.delete(0, recent.length() - 256);
            }
            if (sound) {
                output.add(new CaptionCue(cue.startMs, cue.endMs, text));
                continue;
            }
            // A timestamp on a following authored event outranks interpolation. Keep
            // the original interval as one unit, including overlapping speaker turns.
            if (anchors && !asr && ((origin+1 < raw.cues.size() && raw.cues.get(origin+1).startMs < cue.endMs)
                    || (origin > 0 && raw.cues.get(origin-1).endMs > cue.startMs))) {
                output.add(new CaptionCue(cue.startMs,cue.endMs,text,origin,origin,false,true,null,null));
                continue;
            }
            // Preserve each timed speech fragment. Interpolate only inside fragments without word times.
            long duration = cue.endMs - cue.startMs;
            int offset = 0;
            String[] pieces = text.split(" ");
            // A silent turn glyph is attached to the first spoken word. Assigning a
            // share of a long hold to the glyph would delay the first readable frame.
            boolean turnGlyph = anchors && speaker && pieces.length > 1 &&
                    (pieces[0].equals(">>") || pieces[0].length()==1 && "-–—".contains(pieces[0]));
            int first = turnGlyph ? 1 : 0;
            int letters = text.length() - (turnGlyph ? pieces[0].length()+1 : 0);
            for (int i = first; i < pieces.length; i++) {
                String token = pieces[i];
                long start = cue.startMs + Math.round(duration * ((double) offset / letters));
                offset = Math.min(letters, offset + token.length() + 1);
                long end = cue.startMs + Math.round(duration * ((double) offset / letters));
                if (turnGlyph && i==first) token=pieces[0]+" "+token;
                if (token.isEmpty()) continue;
                if (anchors && !asr) {
                    output.add(new CaptionCue(start, end, token, origin, origin, i != first, false, null, null));
                    continue;
                }
                sentence.add(new Word(start, end, token, origin, i != first));
                if (endsSentence(token) || sentence.size() >= 120) flush(sentence, output, anchors, fragments);
            }
        }
        flush(sentence, output, anchors, fragments);
        return new EnglishCaptions.Result(anchors ? output : readable(output, 950), raw.kind, raw.error, removed);
    }

    // Some ASR windows slide by a few words. Compare against the entire prior window,
    // not just its novel suffix. Require several exact words and new material.
    private static int partialOverlap(String previous, String next) {
        if (END.matcher(previous).matches()) return 0;
        String[] old = previous.split(" "), words = next.split(" ");
        int limit = Math.min(Math.min(old.length, words.length - 1), 32);
        outer: for (int n = limit; n >= 4; n--) {
            int offset = 0;
            for (int k = 0; k < n; k++) {
                if (!words[k].equalsIgnoreCase(old[old.length - n + k])) continue outer;
                offset += words[k].length() + 1;
            }
            return offset;
        }
        return 0;
    }

    // Older rolling-fragment feeds can deliver one fragment per word.
    private static void dedupeWords(List<Word> words) {
        for (int i = 5; i + 5 < words.size(); i++) {
            if (words.get(i).start - words.get(i-1).end > 100) continue;
            int limit = Math.min(24, Math.min(i, words.size() - i - 1));
            outer: for (int n = limit; n >= 5; n--) {
                for (int k = 0; k < n; k++)
                    if (!words.get(i-n+k).text.equalsIgnoreCase(words.get(i+k).text)) continue outer;
                // Don't compress short emphatic repetitions such as "no no no".
                java.util.Set<String> unique = new java.util.HashSet<>();
                for (int k = 0; k < n; k++) unique.add(words.get(i+k).text.toLowerCase(Locale.US));
                if (unique.size() < 4 || i == n || words.get(i).origin == words.get(i-1).origin) continue;
                words.subList(i, i+n).clear();
                i--;
                break;
            }
        }
    }

    static boolean startsTurn(String text) {
        return !text.isEmpty() && (">-–—".indexOf(text.charAt(0)) >= 0 || text.indexOf(':') >= 0)
                && TURN.matcher(text).lookingAt();
    }

    static boolean endsSentence(String text) {
        if (text.isEmpty() || ".?!…\"’”')]".indexOf(text.charAt(text.length()-1)) < 0) return false;
        String word = text.substring(text.lastIndexOf(' ') + 1);
        return END.matcher(word).matches() && !TITLE.matcher(word).matches();
    }

    // 仅分割翻译单元，保留人工字幕的原始时间和整行英文。
    static List<String> sentences(String text, int limit) {
        List<String> parts = new ArrayList<>();
        java.util.regex.Matcher boundary = BOUNDARY.matcher(text);
        int start = 0;
        while (parts.size() + 1 < limit && boundary.find()) {
            String part = text.substring(start, boundary.start());
            if (!endsSentence(part)) continue;
            parts.add(part);
            start = boundary.end();
        }
        parts.add(text.substring(start));
        return parts;
    }

    private static List<CaptionCue> readable(List<CaptionCue> input, int shortMs) {
        List<CaptionCue> result = new ArrayList<>();
        for (CaptionCue next : input) {
            if (!result.isEmpty()) {
                int last = result.size()-1;
                CaptionCue prev = result.get(last);
                long gap = next.startMs - prev.endMs;
                if (gap >= 0 && gap <= 160 && next.endMs - prev.startMs <= 4500
                        && (next.endMs - next.startMs < shortMs || prev.endMs - prev.startMs < shortMs)
                        && prev.text.length() + 1 + next.text.length() <= MAX_CHARS
                        && !SOUND.matcher(prev.text).matches() && !SOUND.matcher(next.text).matches()
                        && !startsTurn(next.text) && !CaptionText.speech(prev.text).isEmpty()
                        && !CaptionText.speech(next.text).isEmpty()) {
                    result.set(last, new CaptionCue(prev.startMs, next.endMs, prev.text + " " + next.text));
                    continue;
                }
            }
            result.add(next);
        }
        return result;
    }

    static String clean(String s) {
        // 常见的英文词组已经分好空格，避免在电视上给每个词组运行三次正则替换。
        boolean normalized = true;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c < ' ' || c == '\u00a0' || c == '\u200b' || i > 0 && s.charAt(i-1) == ' '
                    && (" ,.:;?!%'’".indexOf(c) >= 0 || (c == 'n' || c == 'N') && i+1 < s.length()
                    && "'’".indexOf(s.charAt(i+1)) >= 0)) {
                normalized = false;
                break;
            }
        }
        if (normalized) return s.trim();
        String text = SPACE.matcher(s).replaceAll(" ").trim();
        return CONTRACTION.matcher(PUNCT.matcher(text).replaceAll("$1")).replaceAll("$1");
    }

    // Prefer a complete sentence. For longer speech choose all breaks together so the final
    // caption does not consist of a single stranded word or a fast flash.
    private static void flush(List<Word> words, List<CaptionCue> output, boolean anchors, boolean fragments) {
        if (fragments) dedupeWords(words);
        int n = words.size();
        if (n == 0) return;
        if (anchors) {
            for (Word word : words) {
                output.add(new CaptionCue(word.start, word.end, word.text, word.origin, word.origin,
                        word.estimated, false, null, null));
            }
            words.clear();
            return;
        }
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
                if (duration < 1100) score += 130;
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
