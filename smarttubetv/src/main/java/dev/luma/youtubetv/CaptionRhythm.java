package dev.luma.youtubetv;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;

/** 先按发言时间选初翻单元。精校只能在这些单元及其已知的内部断点上重排。 */
final class CaptionRhythm {
    static final int MAX_MS = 4200, BRIDGE_MS = 160;
    static final int SENTENCE_MS = 4500, OVERFLOW_PENALTY = 160;
    private static final Set<String> BOUND = words("a an the to of for from with and or but if as at by in on is was are were "
            + "my our your their this that will have has can not no never mr. ms. mrs. dr. prof. $ € £ ¥ + -");
    private static final Set<String> CLAUSE = words("and or so but if because when which while then before after although unless");
    private static final Pattern MODAL = Pattern.compile(
            "(?i).*\\b(?:can|could|may|might|shall|should|will|would|must|ought)(?:n['’]t| not)?$");
    private static final Set<String> ANSWER = words("yes no okay ok yeah nope right sure thanks");
    private static final Pattern TECH = Pattern.compile("\\d|[A-Z]{2,}|[%％]");
    private static final Pattern UNIT = Pattern.compile("(?i)[kmgpt]?[bhw]z?|[kmgpt]?bps|[kmgpt]?b|[kcm]?m|ms|s|kg|%|percent|dollars?|million|billion|seconds?|minutes?|hours?|days?|years?|degrees?");

    interface Layout {
        double penalty(String source, String translation);
    }

    private static Set<String> words(String text) {
        return new HashSet<>(Arrays.asList(text.split(" ")));
    }

    private static boolean answer(String text) {
        return text.length() <= 6 && ANSWER.contains(text.toLowerCase(Locale.US));
    }

    static EnglishCaptions.Result prepare(EnglishCaptions.Result raw) {
        EnglishCaptions.Result anchors = SpeechCues.anchors(raw);
        List<CaptionCue> words = anchors.cues;
        List<CaptionCue> out = new ArrayList<>();
        boolean asr = raw.rollingSource(), manual = !asr, hard = true;
        int start = 0;
        for (int i = 0; i < words.size(); i++) {
            CaptionCue word = words.get(i);
            boolean sound = word.sourceFrom < 0;
            boolean stop = sound || i > start && boundary(words.get(i-1), word, raw.cues, manual);
            if (stop || i > start && SpeechCues.endsSentence(words.get(i-1).text)) {
                segment(words, start, i, out, hard, asr);
                start = sound ? i + 1 : i;
                hard = stop;
            }
            if (Thread.currentThread().isInterrupted()) return raw;
        }
        segment(words, start, words.size(), out, hard, asr);
        if (asr) restoreBriefUtterances(out, raw.cues);
        // 短句只借用紧邻的空余时间，明显停顿仍保留至少 200 ms，不越过音效或说话人。
        for (int i = 0; i + 1 < out.size(); i++) {
            CaptionCue line = out.get(i), following = out.get(i+1);
            long gap = following.startMs - line.endMs;
            if (gap <= 0 || line.endMs - line.startMs >= 1200 || following.sourceFrom > line.sourceTo+1
                    || SpeechCues.startsTurn(following.text)) continue;
            long spare = gap <= BRIDGE_MS ? gap : Math.min(450, gap - 200);
            long end = Math.min(line.startMs + 1200, line.endMs + spare);
            if (end > line.endMs) out.set(i, new CaptionCue(line.startMs, end, line.text, line.sourceFrom,
                    line.sourceTo, line.estimated, line.breakBefore, line.left, line.right, line.speechEndMs));
        }
        if (asr) {
            for (int i=1;i<out.size();i++) {
                if (inlineMusic(out.get(i-1),out.get(i),raw.cues)) out.set(i,out.get(i).withInlineMusic());
            }
        }
        return new EnglishCaptions.Result(out, raw.kind, raw.error, anchors.removedRollups);
    }

    // A timed background annotation can bisect a short clause. Permit a
    // single stable screen only with word timing or a verified carry across
    // the annotation. Never rewrite the source, a draft or a review boundary.
    private static boolean inlineMusic(CaptionCue a, CaptionCue b, List<CaptionCue> raw) {
        if (!b.breakBefore || a.estimated || b.estimated || a.sourceTo < 0
                || b.sourceFrom <= a.sourceTo+1 || b.sourceFrom > a.sourceTo+3 || b.sourceFrom >= raw.size()
                || b.startMs <= a.speechEndMs || b.startMs-a.speechEndMs >= 740
                || b.endMs - a.startMs > SENTENCE_MS
                || Math.min(a.speechEndMs-a.startMs,b.speechEndMs-b.startMs) >= 1000
                || SpeechCues.endsSentence(a.text) || SpeechCues.startsTurn(b.text)
                || b.text.isEmpty() || !Character.isLowerCase(b.text.codePointAt(0))
                || answer(b.text.replaceFirst("[.!?…]+$", ""))) return false;
        boolean carry = false;
        CaptionCue music = null;
        long at = a.speechEndMs;
        for (int k = a.sourceTo+1; k<b.sourceFrom; k++) {
            CaptionCue event = raw.get(k);
            if (event.startMs != at || event.endMs <= at) return false;
            at = event.endMs;
            if (event.carriedWindow) carry = true;
            else if (music == null && CaptionText.musicOnly(event.text)) music = event;
            else return false;
        }
        return at == b.startMs && music != null && (carry || music.interiorWord && raw.get(b.sourceFrom).interiorWord);
    }

    // A timed effect embedded in a single utterance can strand a word for less than one
    // render tick. Only reunite the two fragments when the provider actually repeats the
    // entire utterance in one proven hold. Preserve every raw event and both outer times.
    private static void restoreBriefUtterances(List<CaptionCue> out, List<CaptionCue> raw) {
        int write = 0;
        for (int index=0; index<out.size(); index++) {
            CaptionCue b = out.get(index);
            CaptionCue a = write > 0 ? out.get(write-1) : null;
            // The distance between consecutive ASR word starts can include a long pause.
            // A one-word tail that already exceeds a whole screen cannot fit the ordinary
            // planner. Keep it with its phrase without inventing a word end in the silence.
            if (a != null && attachesTail(a,b,raw)) {
                out.set(write-1, new CaptionCue(a.startMs,b.endMs,SpeechCues.clean(a.text+" "+b.text),
                        a.sourceFrom,b.sourceTo,a.estimated,a.breakBefore,null,null,b.speechEndMs));
                continue;
            }
            if (a != null && a.speechEndMs - a.startMs < 600 && b.speechEndMs - a.startMs <= MAX_MS
                    && a.text.length() + 1 + b.text.length() <= 78
                    && a.sourceTo + 2 == b.sourceFrom && b.sourceTo + 1 < raw.size()
                    && !SpeechCues.endsSentence(a.text) && !SpeechCues.startsTurn(b.text)) {
                CaptionCue mark = raw.get(a.sourceTo+1), hold = raw.get(b.sourceTo+1);
                if (hold.carriedWindow && hold.startMs == b.speechEndMs && mark.startMs == a.speechEndMs
                        && mark.endMs == b.startMs && mark.endMs-mark.startMs < 740
                        && CaptionText.speech(mark.text).isEmpty()
                        && SpeechCues.clean(hold.text).equals(SpeechCues.clean(a.text+" "+mark.text+" "+b.text))) {
                    out.set(write-1, new CaptionCue(a.startMs,b.endMs,SpeechCues.clean(a.text+" "+b.text),
                            a.sourceFrom,b.sourceTo,a.estimated,a.breakBefore,null,null,b.speechEndMs));
                    continue;
                }
            }
            out.set(write++, b);
        }
        out.subList(write, out.size()).clear();
    }

    private static boolean attachesTail(CaptionCue a, CaptionCue b, List<CaptionCue> raw) {
        if (b.speechEndMs - b.startMs <= MAX_MS || b.estimated || b.breakBefore || b.sourceFrom!=b.sourceTo
                || a.sourceTo+1 != b.sourceFrom || !raw.get(b.sourceFrom).interiorWord
                || a.speechEndMs != b.startMs || a.speechEndMs-a.startMs > MAX_MS || a.text.indexOf(' ') < 0
                || b.text.indexOf(' ') >= 0 || a.text.length()+b.text.length()+1 > 78
                || SpeechCues.endsSentence(a.text) || SpeechCues.startsTurn(b.text)) return false;
        String word = b.text.toLowerCase(Locale.US).replaceAll("[^a-z0-9]","");
        if (word.isEmpty() || answer(word) || CLAUSE.contains(word)) return false;
        // A modal followed by an auxiliary can end an elliptical comparison. In
        // contrast, an article or preposition normally belongs to the following clause.
        return !BOUND.contains(word) || "have".equals(word) && MODAL.matcher(a.text).matches();
    }

    private static boolean boundary(CaptionCue a, CaptionCue b, List<CaptionCue> raw, boolean manual) {
        if (a.sourceFrom == b.sourceFrom) return false;
        if (manual && (a.breakBefore || b.breakBefore)) return true;
        long gap = b.startMs - a.endMs;
        String next = raw.get(b.sourceFrom).text;
        // 自动轨常跨多个事件才说完一个短语。句内衔接沿用 ASR 的停顿界限，句间补白仍限 160 ms。
        return gap >= (manual ? BRIDGE_MS+1 : 740) || gap < (manual ? 0 : -100)
                || b.endMs <= a.startMs || SpeechCues.startsTurn(next)
                || manual && (answer(next) || answer(raw.get(a.sourceFrom).text));
    }

    private static int cut(CaptionCue a, CaptionCue b) {
        String before = a.text, after = b.text;
        String lower = before.toLowerCase(Locale.US);
        int end = before.length()-1;
        if (end > 0 && (before.endsWith(",") || before.endsWith("."))) end--;
        if (BOUND.contains(lower) || lower.endsWith("n't") || lower.endsWith("n’t")
                || after.startsWith("'") || after.startsWith("’")
                || ",.:;!?%".indexOf(after.charAt(0)) >= 0
                || Character.isDigit(before.charAt(end)) && UNIT.matcher(after).matches()
                || Character.isUpperCase(before.charAt(0)) && Character.isUpperCase(after.charAt(0))
                && !before.endsWith(",")) return 1000;
        if (before.endsWith(",") || before.endsWith(";") || before.endsWith(":")) return -12;
        if (CLAUSE.contains(after.toLowerCase(Locale.US))) return -8;
        return b.estimated ? 10 : 0;
    }

    private static double durationCost(double ms) {
        double deviation = (ms - 2650) / 490;
        return 8 + deviation * deviation + (ms < 1200 ? 65 : ms < 1800 ? 8 : ms > 3500 ? 5 : 0);
    }

    // 代价从后往前算，避免贪心拼出一个读不完的短尾。只检查 4.2 秒内的合法断点。
    private static void segment(List<CaptionCue> words, int from, int end, List<CaptionCue> out, boolean hard, boolean asr) {
        int n = end - from;
        if (n <= 0) return;
        int[] next = new int[n], cuts = new int[n+1];
        double[] costs = new double[n+1];
        // 已有完整句尾的短句按整句翻译。保留内部双语断点，但不把多句合成一屏。
        boolean whole = SpeechCues.endsSentence(words.get(end-1).text)
                && words.get(end-1).endMs - words.get(from).startMs <= SENTENCE_MS;
        for (int i = n-1; i >= 0; i--) {
            CaptionCue first = words.get(from+i);
            if (i > 0) cuts[i] = cut(words.get(from+i-1), first);
            costs[i] = Double.MAX_VALUE;
            int width = -1;
            for (int j = i; j < n; j++) {
                CaptionCue last = words.get(from+j);
                width += 1 + last.text.length();
                long ms = last.endMs - first.startMs;
                if (j > i && (ms > MAX_MS || width > 78 && cuts[j] < 1000 || width > 140)
                        && !(whole && i == 0 && width <= 90)) break;
                double cost = costs[j+1] + durationCost(ms) + cuts[j+1] + Math.max(0, width - 55);
                // ASR can assign the pause after a phrase to the final word. Its long duration
                // alone is not a reason to strand it. The segment has already been split at turns.
                if (asr && i > 0 && i == j && j == n - 1
                        && first.startMs - words.get(from+i-1).endMs <= BRIDGE_MS) cost += 100;
                if (cost < costs[i] || whole && i == 0 && j == n-1 && width <= 90) {
                    costs[i] = cost;
                    next[i] = j+1;
                }
            }
        }
        for (int i = 0; i < n; i = next[i]) {
            int stop = next[i], split = -1;
            long start = words.get(from+i).startMs, finish = words.get(from+stop-1).endMs;
            double best = Double.MAX_VALUE;
            for (int k = i+1; k < stop; k++) {
                if (asr && k == stop - 1) continue;
                long at = words.get(from+k).startMs;
                long gap = at - words.get(from+k-1).endMs;
                if (gap < 0 || gap > BRIDGE_MS) continue;
                if (at-start < 1000 || finish-at < 1000 || cuts[k] >= 1000) continue;
                double cost = cuts[k] + Math.abs(at-start - (finish-at)) / 100.0;
                if (cost < best) { best = cost; split = k; }
            }
            CaptionCue left = null, right = null;
            if (split >= 0) {
                left = phrase(words, from+i, from+split, hard && i == 0, null, null);
                right = phrase(words, from+split, from+stop, false, null, null);
                if (left.text.isEmpty() || right.text.isEmpty()) left = right = null;
            }
            CaptionCue cue = phrase(words, from+i, from+stop, hard && i == 0, left, right);
            if (!cue.text.isEmpty()) out.add(cue);
        }
    }

    private static CaptionCue phrase(List<CaptionCue> words, int from, int to, boolean boundary,
                                     CaptionCue left, CaptionCue right) {
        CaptionCue first = words.get(from), last = words.get(to-1);
        StringBuilder text = new StringBuilder();
        for (int i = from; i < to; i++) text.append(' ').append(words.get(i).text);
        return new CaptionCue(first.startMs, Math.max(first.startMs + 1, last.endMs),
                CaptionText.speech(SpeechCues.clean(text.toString())), first.sourceFrom, last.sourceTo,
                first.estimated, boundary, left, right);
    }

    static double units(String text) {
        int half = 0;
        for (int i = 0; i < text.length();) {
            int c = text.codePointAt(i);
            i += Character.charCount(c);
            if (!Character.isWhitespace(c) && c != '|') half += c < 128 ? 1 : 2;
        }
        return half * .5;
    }

    static double rate(String text) { return TECH.matcher(text).find() ? 5.5 : 6.5; }

    static String join(String a, String b) {
        if (a.isEmpty() || b.isEmpty()) return a + b;
        return a + (Character.isLetterOrDigit(a.charAt(a.length()-1)) && a.charAt(a.length()-1) < 128
                && Character.isLetterOrDigit(b.charAt(0)) && b.charAt(0) < 128 ? " " : "") + b;
    }

    // 仅处理接下来约 12 秒、已有中英对齐关系的单元；没有对齐信息的译文绝不按字数切。
    static CaptionWindow.Line plan(List<CaptionWindow.Line> parts, long position, float speed, Layout layout) {
        int n = parts.size();
        double[] costs = new double[n+1];
        CaptionWindow.Line selected = null;
        for (int i = n-1; i >= 0; i--) {
            costs[i] = Double.MAX_VALUE;
            CaptionWindow.Line line = parts.get(i);
            for (int j = i; j < n; j++) {
                if (j > i) {
                    CaptionWindow.Line other = parts.get(j);
                    long gap = other.cue.startMs - line.cue.endMs;
                    boolean inline = other.cue.inlineMusicBefore && j == i+1;
                    if (gap < 0 || !inline && (other.cue.breakBefore || gap > BRIDGE_MS)
                            || SpeechCues.endsSentence(line.cue.text)
                            || other.cue.endMs - line.cue.startMs > (inline ? SENTENCE_MS : MAX_MS)) break;
                    line = line.combine(other);
                    if (inline && layout != null && layout.penalty(line.cue.text,line.text) >= OVERFLOW_PENALTY) break;
                }
                double ms = Math.max(1, line.cue.endMs - Math.max(position, line.cue.startMs)) / speed;
                double cps = units(line.text) * 1000 / ms;
                double cost = costs[j+1] + durationCost(ms) + Math.pow(Math.max(0, cps - rate(line.text)), 2)
                        + (cps > 9 ? 30 : 0) + (layout == null ? 0 : layout.penalty(line.cue.text, line.text));
                if (j+1 < n && parts.get(j).last == parts.get(j+1).index) cost += 4;
                if (cost < costs[i]) {
                    costs[i] = cost;
                    if (i == 0) selected = line;
                }
            }
        }
        return selected;
    }
}
