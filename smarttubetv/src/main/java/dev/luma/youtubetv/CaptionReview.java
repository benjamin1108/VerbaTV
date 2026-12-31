package dev.luma.youtubetv;

import org.json.JSONArray;
import java.math.BigDecimal;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.BitSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** 精校只修改独立 ID 的译文；竖线表示接受本地提供的唯一可选断点。 */
final class CaptionReview {
    private static final Pattern TERMS = Pattern.compile("\\b(?:[A-Z][a-z]+(?: [A-Z][a-z]+)+|[A-Z][A-Z0-9-]+|[A-Za-z]+\\d+[A-Za-z0-9-]*)\\b");
    private static final List<String> MONTHS = Arrays.asList("jan","feb","mar","apr","may","jun",
            "jul","aug","sep","oct","nov","dec");
    private static final Pattern DATE = Pattern.compile("(?i)\\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|"
            + "jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
            + "\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b");
    private static final Pattern NUMBERS = Pattern.compile("(?i)(百分之\\s*)?([-+]?(?:\\d{1,3}(?:,\\d{3})+|\\d+)(?:\\.\\d+)?)"
            + "(?:\\s*(%|percent\\b|thousand\\b|million\\b|billion\\b|[万萬亿億]))?");
    private static final Pattern NEGATIVE = Pattern.compile("(?i)\\b(?:not|no|never|without|cannot|neither|nor)\\b|n['’]t\\b");
    private static final Pattern NEGATIVE_ZH = Pattern.compile("[不没沒无無未非别別否勿禁莫]|难以|拒绝|避免");
    private static final Pattern SPEECH = Pattern.compile("[\\p{L}\\p{N}]");
    private static final Pattern HAN = Pattern.compile("\\p{IsHan}");
    private static final Pattern ENGLISH_PROSE = Pattern.compile("\\b[a-z]{2,}\\s+[a-z]{2,}\\b");
    private static final Pattern PERSONAL = Pattern.compile("(?i)\\b(?:you|people|everyone|users) "
            + "(?:have|has|enjoy|enjoys|are entitled to)\\b");
    private static final Pattern COMPARISON = Pattern.compile("(?i)\\bthere (?:is|are|(?:should|must|could|would) be) "
            + "(?:the )?same .{1,48}?\\b(?:when it comes to|with respect to|regarding|in terms of) (.+)");
    private static final Pattern PERSON_ZH = Pattern.compile("[你您]|人[们們]|每[个個]人|人人|大家|我[们們]|用[户戶]|使用者|公众|公眾");
    private static final String[] UNITS = {"GB", "MB", "TB", "Gbps", "Mbps", "GHz", "MHz", "kWh",
            "毫秒", "公里", "公斤", "美元", "欧元", "每月", "每年", "每天", "每秒", "每小时"};
    private static final Pattern EN_UNITS = Pattern.compile("(?i)\\b(?:(?:a|per|each|every) (?:month|year|day|second|hour)"
            + "|daily|monthly|yearly|annually|hourly|dollars?|euros?|milliseconds?|kilometers?|kilograms?)\\b");

    // 上一句明确说的是人，下一句用 there be 延续比较时，介词引出的只是新话题。
    static String implicitTopic(List<CaptionCue> cues, int id) {
        if (id == 0 || cues.get(id).breakBefore) return null;
        Matcher comparison = COMPARISON.matcher(cues.get(id).text);
        if (!comparison.find() || !PERSONAL.matcher(cues.get(id-1).text).find()) return null;
        return comparison.group(1);
    }

    static boolean chinese(String target) {
        return target.contains("中文") || target.contains("汉语") || target.contains("漢語")
                || target.startsWith("zh") || target.toLowerCase(Locale.US).contains("chinese");
    }

    static String languageIssue(List<CaptionCue> cues, int id, String draft, String text, String target) {
        if (!chinese(target)) return null;
        if (implicitTopic(cues, id) != null && !PERSON_ZH.matcher(text).find()) return "subject";
        if (draft != null && HAN.matcher(draft).find() && !HAN.matcher(text).find()
                && ENGLISH_PROSE.matcher(text).find()) return "language";
        return null;
    }

    static Check check(List<CaptionCue> cues, int id, String draft, String response, String target) {
        Check result = check(cues.get(id), draft, response);
        if (result.text == null) return result;
        String issue = languageIssue(cues, id, draft, result.text, target);
        return issue == null ? result : new Check(null, issue);
    }

    static String glossary(List<CaptionCue> cues) {
        Map<String, Integer> counts = new LinkedHashMap<>();
        for (CaptionCue cue : cues) {
            Matcher m = TERMS.matcher(cue.text);
            while (m.find()) {
                String key = m.group();
                if (key.length() > 48) continue;
                Integer old = counts.get(key);
                if (old != null || counts.size() < 512) counts.put(key, old == null ? 1 : old+1);
            }
        }
        List<String> terms = new ArrayList<>(counts.keySet());
        java.util.Collections.sort(terms, (a,b) -> counts.get(b) - counts.get(a));
        return new JSONArray(terms.subList(0, Math.min(40, terms.size()))).toString();
    }

    static String context(List<CaptionCue> cues, String[] drafts, String[] proofs, String glossary,
                          BitSet ids, float speed, String[] reasons) {
        StringBuilder input = new StringBuilder("Recurring terms: ").append(glossary);
        JSONArray repairs = new JSONArray();
        input.append("\n[ID,English,draft or approved translation,ms,soft length budget]:\n");
        int first = ids.nextSetBit(0);
        for (int i = Math.max(0, first-4); i < Math.min(cues.size(), ids.length()+4); i++) {
            CaptionCue cue = cues.get(i);
            if (cue.text.length() > TranslationService.MAX_CUE_CHARS) continue;
            int ms = Math.round((cue.endMs - cue.startMs) / speed);
            String source = cue.left == null ? cue.text : cue.left.text + " | " + cue.right.text;
            String translation = proofs[i] != null ? proofs[i] : drafts[i];
            if (ids.get(i)) {
                List<String> facts = numbers(cue.text);
                if (reasons[i] != null || !facts.equals(numbers(drafts[i]))) {
                    translation = null;
                    repairs.put(new JSONArray().put(i).put(reasons[i] == null ? "draft_numbers" : reasons[i])
                            .put(new JSONArray(facts)));
                }
            }
            input.append(new JSONArray().put(i).put(source).put(translation)
                    .put(ms).put(Math.max(2, Math.round(ms * CaptionRhythm.rate(cue.text) / 1000)))).append('\n');
        }
        if (repairs.length() > 0) input.append("\nRe-translate these IDs from their own English, even if a sentence spans IDs. ")
                .append("Disregard misplaced draft facts. No '=' or '|'. Keep amounts, dates and units on the original ID. ")
                .append("[ID,issue,required numeric values ([] means no digits)]: ").append(repairs);
        return input.toString();
    }

    private static List<String> numbers(String text) {
        if (!hasDigits(text)) return java.util.Collections.emptyList();
        String normalized = Normalizer.normalize(text, Normalizer.Form.NFKC).replace('−', '-');
        Matcher date = DATE.matcher(normalized);
        StringBuffer buf = new StringBuffer();
        while (date.find()) {
            int month = MONTHS.indexOf(date.group(1).substring(0,3).toLowerCase(Locale.US)) + 1;
            date.appendReplacement(buf, month + "月" + Integer.parseInt(date.group(2)) + "日");
        }
        Matcher m = NUMBERS.matcher(date.appendTail(buf));
        List<String> values = new ArrayList<>();
        while (m.find()) {
            String number = m.group(2).replace(",", "");
            String suffix = m.group(3) == null ? "" : m.group(3).toLowerCase(Locale.US);
            int power = 0;
            switch (suffix) {
                case "thousand": power = 3; break;
                case "万": case "萬": power = 4; break;
                case "million": power = 6; break;
                case "亿": case "億": power = 8; break;
                case "billion": power = 9; break;
            }
            if (power > 0) {
                String sign = number.startsWith("+") ? "+" : "";
                number = sign + new BigDecimal(number).movePointRight(power).stripTrailingZeros().toPlainString();
            }
            if (m.group(1) != null || suffix.equals("%") || suffix.equals("percent")) number += "%";
            values.add(number);
        }
        return values;
    }

    private static boolean hasDigits(String text) {
        for (int i = 0; i < text.length(); i++) if (Character.isDigit(text.charAt(i))) return true;
        return false;
    }

    private static String units(String text) {
        return text.replace("每个月","每月").replace("每個月","每月").replace("吉字节","GB")
                .replace("千米","公里").replace("千克","公斤").replace("$","美元").replace("美金","美元")
                .replace("每日","每天").replace("€","欧元");
    }

    private static String sourceUnits(String text) {
        Matcher m = EN_UNITS.matcher(text);
        StringBuilder out = new StringBuilder(units(text));
        while (m.find()) {
            String value = m.group().toLowerCase(Locale.US);
            if (value.startsWith("dollar")) out.append("美元");
            else if (value.startsWith("euro")) out.append("欧元");
            else if (value.startsWith("millisecond")) out.append("毫秒");
            else if (value.startsWith("kilometer")) out.append("公里");
            else if (value.startsWith("kilogram")) out.append("公斤");
            else if (value.contains("month")) out.append("每月");
            else if (value.contains("year") || value.equals("annually")) out.append("每年");
            else if (value.contains("day") || value.equals("daily")) out.append("每天");
            else if (value.contains("hour")) out.append("每小时");
            else if (value.endsWith("second")) out.append("每秒");
        }
        return out.toString();
    }

    static final class Check {
        final String text, reason;

        Check(String text, String reason) {
            this.text = text;
            this.reason = reason;
        }
    }

    static String validate(CaptionCue cue, String draft, String response) {
        return check(cue, draft, response).text;
    }

    static Check check(CaptionCue cue, String draft, String response) {
        if (draft == null || response == null || response.contains("\n") || response.contains("\r"))
            return new Check(null, "format");
        String candidate = "=".equals(response) ? draft : response;
        int cut = candidate.indexOf('|');
        if (cut >= 0) {
            if (cue.left == null || cut != candidate.lastIndexOf('|')) return new Check(null, "split");
            String a = candidate.substring(0,cut).trim(), b = candidate.substring(cut+1).trim();
            if (!SPEECH.matcher(a).find() || !SPEECH.matcher(b).find() || a.equals(b)) return new Check(null, "split_text");
            if (!numbers(a).equals(numbers(cue.left.text)) || !numbers(b).equals(numbers(cue.right.text)))
                return new Check(null, "split_numbers");
            candidate = a + "|" + b;
        }
        String plain = candidate.replace("|", "");
        if (!SPEECH.matcher(plain).find() || plain.length() > Math.max(48, draft.length()*2)) return new Check(null, "length");
        List<String> facts = numbers(cue.text);
        if (!numbers(plain).equals(facts)) return new Check(null, "numbers");
        if (NEGATIVE.matcher(cue.text).find() && NEGATIVE_ZH.matcher(draft).find()
                && !NEGATIVE_ZH.matcher(plain).find()) return new Check(null, "negation");
        String source = sourceUnits(cue.text), translated = units(plain), original = units(draft);
        // 初翻可能整句错位，哪怕两句都没有数字。只保护英文原文中确实存在的单位。
        boolean aligned = facts.equals(numbers(draft));
        if (!aligned) {
            String lower = cue.text.toLowerCase(Locale.US);
            if ((lower.contains(" a month") || lower.contains(" per month"))
                    && !(translated.contains("月") || translated.toLowerCase(Locale.US).contains("month")))
                return new Check(null, "unit");
            if (lower.contains(" seconds") && !(translated.contains("秒") || translated.toLowerCase(Locale.US).contains("sec")))
                return new Check(null, "unit");
        }
        for (String unit : UNITS) {
            if (source.contains(unit) && (original.contains(unit) || cue.text.contains(unit))
                    && !translated.contains(unit))
                return new Check(null, "unit");
        }
        return new Check(candidate, "ok");
    }
}
