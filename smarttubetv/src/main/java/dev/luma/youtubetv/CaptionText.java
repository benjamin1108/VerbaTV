package dev.luma.youtubetv;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/** Normalize the reading layer without changing the provider evidence or the raw parser. */
final class CaptionText {
    // The ICU parser on older Android accepts the explicit script property.
    static final String HAN_SCRIPT = "\\p{sc=Han}";
    private static final Pattern SOUND = Pattern.compile(
            "(?iu)[\\[(（【〈]\\s*(?:(?:soft|loud|gentle|dramatic|upbeat|instrumental|background|intro|outro|ambient|suspenseful|cheerful|calm|piano|sad|tense|slow|rock|electronic|classical|theme|audience|crowd|people)\\s+)*"
            + "(?:music(?:al)?|applause|laugh(?:s|ter|ing)?|clapping|cheer(?:s|ing)?|inaudible|silence|sighs?|sound effects?|chuckles?|coughs?|gasps?|beep(?:s|ing)?|noise|singing|jingle|intro music|outro music)"
            + "(?:\\s+(?:plays?|playing|starts?|stops?|continues?|fades?(?: out| in)?|ends?|swells?|in the background))?\\s*[.!]?[\\])）】〉]"
            + "|[\\[(（【〈]\\s*(?:背景|轻柔的?|轻快的?|舒缓的?|欢快的?|优美的?|观众|现场|片头|片尾|純|纯)?(?:音乐|音樂|乐曲|配乐|配樂|掌声|掌聲|鼓掌|笑声|笑聲|大笑|欢呼声?|歡呼聲?|静音|无声|音效|听不清|杂音)(?:声|聲|响起|響起|播放中?|渐弱|继续)?\\s*[。！]?[\\])）】〉]");
    private static final Pattern SPACES = Pattern.compile("[\\s\\u00a0\\u200b]+");
    private static final Pattern PUNCTUATION = Pattern.compile("[-–—>\\s.,。…!?！？:：]*");
    private static final Pattern STOP = Pattern.compile("(?<![.。])[.。](?=[’”）\\x22']*$)");
    private static final Pattern INITIALS = Pattern.compile(".*(?:[A-Za-z]\\.){2,}$");

    static String speech(String source) {
        if (source == null || source.isEmpty()) return "";
        boolean clean = true, spoken = false;
        for (int i = 0; i < source.length(); i++) {
            char c = source.charAt(i);
            if ("[(（【〈♪♫".indexOf(c) >= 0 || c < ' ' || c == '\u00a0' || c == '\u200b'
                    || c == ' ' && i > 0 && source.charAt(i-1) == ' ') { clean = false; break; }
            if (Character.isLetterOrDigit(c)) spoken = true;
        }
        if (clean && spoken) return source.trim();
        String text = SOUND.matcher(source).replaceAll(" ").replace('♪', ' ').replace('♫', ' ');
        text = SPACES.matcher(text).replaceAll(" ").trim();
        return PUNCTUATION.matcher(text).matches() ? "" : text;
    }

    static boolean musicOnly(String value) {
        if (value == null || !speech(value).isEmpty()) return false;
        String tag = value.toLowerCase(java.util.Locale.US);
        return tag.contains("music") || tag.contains("音乐") || tag.contains("音樂")
                || tag.contains("配乐") || tag.contains("配樂") || tag.contains("♪") || tag.contains("♫");
    }

    static boolean hasTranslation(String value) {
        if (value == null || value.isEmpty() || value.indexOf('|') >= 0) return false;
        String text = speech(value);
        for (int i=0; i<text.length();) {
            int cp=text.codePointAt(i);
            if (Character.isLetterOrDigit(cp)) return true;
            i+=Character.charCount(cp);
        }
        return false;
    }

    static String display(String source) {
        if (source == null || source.indexOf('\n') < 0) return displayLine(source);
        // CaptionWindow separates simultaneous speakers with a newline. Clean
        // each voice independently without flattening them into one utterance.
        StringBuilder block = new StringBuilder();
        for (String line : source.split("\n")) {
            String shown = displayLine(line);
            if (shown.isEmpty()) continue;
            if (block.length() > 0) block.append('\n');
            block.append(shown);
        }
        return block.toString();
    }

    private static String displayLine(String source) {
        String text = speech(source);
        if (text.isEmpty() || INITIALS.matcher(text).matches()) return text;
        return STOP.matcher(text).replaceFirst("");
    }

    static EnglishCaptions.Result prepare(EnglishCaptions.Result raw) {
        // Keep sound boundaries during ASR grouping so speech on either side of a break isn't joined.
        EnglishCaptions.Result grouped = SpeechCues.prepare(raw);
        List<CaptionCue> lines = new ArrayList<>();
        for (CaptionCue cue : grouped.cues) {
            String spoken = speech(cue.text);
            if (!spoken.isEmpty()) lines.add(new CaptionCue(cue.startMs, cue.endMs, spoken));
        }
        return new EnglishCaptions.Result(lines, raw.kind, raw.error);
    }

    static boolean canJoin(List<CaptionCue> cues, int first, int last) {
        if (first < 0 || last <= first || last >= cues.size() || last - first > 2) return false;
        CaptionCue begin = cues.get(first);
        if (cues.get(last).endMs - begin.startMs > 6800) return false;
        int total = begin.text.length();
        for (int i = first + 1; i <= last; i++) {
            CaptionCue cue = cues.get(i), previous = cues.get(i - 1);
            long gap = cue.startMs - previous.endMs;
            if (gap > 550 || gap < -100 || cue.endMs <= previous.endMs ||
                    SpeechCues.endsSentence(previous.text) || SpeechCues.startsTurn(cue.text)) return false;
            total += cue.text.length() + 1;
        }
        return total <= 82;
    }
}
