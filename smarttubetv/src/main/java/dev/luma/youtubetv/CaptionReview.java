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

/** 精校若合并连续编号，整组共享同一份译文。所有时间取自本地轨道。 */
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
    private static final Pattern HAN = Pattern.compile(CaptionText.HAN_SCRIPT);
    private static final Pattern ENGLISH_PROSE = Pattern.compile("\\b[a-z]{2,}\\s+[a-z]{2,}\\b");
    private static final String[] UNITS = {"GB", "MB", "TB", "Gbps", "Mbps", "GHz", "MHz", "kWh",
            "毫秒", "公里", "公斤", "美元", "欧元", "每月", "每年", "每天", "每秒", "每小时"};
    private static final Pattern EN_UNITS = Pattern.compile("(?i)\\b(?:(?:a|per|each|every) (?:month|year|day|second|hour)"
            + "|daily|monthly|yearly|annually|hourly|dollars?|euros?|milliseconds?|kilometers?|kilograms?)\\b");

    private static boolean chinese(String target) {
        return target.contains("中文") || target.contains("汉语") || target.contains("漢語")
                || target.startsWith("zh") || target.toLowerCase(Locale.US).contains("chinese");
    }

    private static String languageIssue(String draft, String text, String target) {
        if (!chinese(target)) return null;
        if (draft != null && HAN.matcher(draft).find() && !HAN.matcher(text).find()
                && ENGLISH_PROSE.matcher(text).find()) return "language";
        return null;
    }

    static Check check(List<CaptionCue> cues, int id, String draft, String response, String target) {
        Check result = check(cues.get(id), draft, response);
        if (result.text == null) return result;
        String issue = languageIssue(draft, result.text, target);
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

    static final class Group {
        final int first, last;
        final String text;
        final boolean local;

        Group(int first, int last, String text) {
            this(first, last, text, false);
        }

        Group(int first, int last, String text, boolean local) {
            this.local = local;
            this.first = first;
            this.last = last;
            this.text = text;
        }
    }

    static final class Request {
        final String data;
        final BitSet repairs;

        Request(String data, BitSet repairs) {
            this.data = data;
            this.repairs = repairs;
        }
    }

    static Request context(String transcript, List<CaptionCue> cues, String[] drafts, Group[] proofs,
                           String glossary, BitSet ids, float speed, String[] reasons) {
        StringBuilder input = new StringBuilder(transcript).append("\nRecurring terms: ").append(glossary);
        int first = ids.nextSetBit(0);
        input.append("\nRead-only approved translations [first,last,text]:\n");
        for (int i = Math.max(0, first - 8); i < Math.min(cues.size(), ids.length() + 8); i++) {
            Group g = proofs[i];
            if (g != null && g.first == i)
                input.append(new JSONArray().put(g.first).put(g.last).put(g.text)).append('\n');
        }
        // A name or product can recur far outside the neighbouring screens. Supply a bounded
        // number of earlier approved examples, without changing the shared English prefix.
        java.util.Set<String> terms = new java.util.HashSet<>();
        for (int i = first; i >= 0; i = ids.nextSetBit(i + 1)) {
            Matcher matcher = TERMS.matcher(cues.get(i).text);
            while (matcher.find() && terms.size() < 24) terms.add(matcher.group());
        }
        int examples = 0;
        for (int i = 0; i < proofs.length && examples < 6 && !terms.isEmpty(); i++) {
            Group g = proofs[i];
            if (g == null || g.first != i || i >= first - 8 && i < ids.length() + 8) continue;
            boolean relevant = false;
            for (int n = i; n <= g.last; n++) {
                Matcher matcher = TERMS.matcher(cues.get(n).text);
                while (matcher.find()) relevant |= terms.remove(matcher.group());
            }
            if (relevant) {
                input.append(new JSONArray().put(g.first).put(g.last).put(g.text)).append('\n');
                examples++;
            }
        }
        BitSet repairs = new BitSet();
        for (int i = first; i >= 0; i = ids.nextSetBit(i + 1)) {
            if (reasons[i] != null || !numbers(cues.get(i).text).equals(numbers(drafts[i]))) repairs.set(i);
        }
        input.append("Target rows [ID,maxLastID,English,draft,viewingMs,softLength,repairReason]:\n");
        for (int i = first; i >= 0; i = ids.nextSetBit(i + 1)) {
            CaptionCue cue = cues.get(i);
            int ms = Math.round((cue.speechEndMs - cue.startMs) / speed);
            String reason = repairs.get(i) ? (reasons[i] == null ? "draft_numbers" : reasons[i]) : null;
            // Pairwise permissions are insufficient: AB and BC may fit while ABC exceeds the limit.
            int maxLast = i;
            while (reason == null && ids.get(maxLast + 1) && !repairs.get(maxLast + 1)
                    && canMerge(cues, i, maxLast + 1)) maxLast++;
            String source = cue.left == null || reason != null ? cue.text : cue.left.text + " | " + cue.right.text;
            input.append(new JSONArray().put(i).put(maxLast).put(source).put(reason == null ? drafts[i] : null)
                    .put(ms).put(Math.max(2, Math.round(ms * CaptionRhythm.rate(cue.text) / 1000)))
                    .put(reason)).append('\n');
        }
        input.append("Each screen starts at the next uncovered target ID. Choose an inclusive last ID between "
                + "that ID and its maxLastID. Other rows are read-only. Never merge a repair.");
        return new Request(input.toString(), repairs);
    }

    static boolean canMerge(List<CaptionCue> cues, int first, int last) {
        if (first < 0 || last <= first || last >= cues.size()) return false;
        CaptionCue begin = cues.get(first), end = cues.get(last);
        if (end.speechEndMs - begin.startMs > CaptionRhythm.SENTENCE_MS
                || last + 1 < cues.size() && cues.get(last + 1).startMs < end.speechEndMs) return false;
        for (int i = first + 1; i <= last; i++) {
            CaptionCue prev = cues.get(i - 1), next = cues.get(i);
            long gap = next.startMs - prev.speechEndMs;
            if (next.breakBefore || SpeechCues.startsTurn(next.text) || gap < 0 || gap > CaptionRhythm.BRIDGE_MS
                    || next.speechEndMs <= next.startMs || CaptionText.speech(next.text).isEmpty()
                    || SpeechCues.endsSentence(prev.text) && prev.speechEndMs - prev.startMs >= 1200) return false;
        }
        return !CaptionText.speech(begin.text).isEmpty();
    }

    static CaptionCue combined(List<CaptionCue> cues, int first, int last) {
        CaptionCue a = cues.get(first), b = cues.get(last);
        StringBuilder source = new StringBuilder(a.text);
        for (int i = first + 1; i <= last; i++) source.append(' ').append(cues.get(i).text);
        return new CaptionCue(a.startMs, b.speechEndMs, source.toString(), a.sourceFrom, b.sourceTo,
                a.estimated, a.breakBefore, null, null);
    }

    static Check checkGroup(List<CaptionCue> cues, String[] drafts, Group g, String language,
                            float speed, BitSet repairs) {
        if (g.first < 0 || g.last < g.first || g.last >= cues.size()) return new Check(null, "range");
        boolean merged = g.first != g.last;
        int repair = repairs == null ? -1 : repairs.nextSetBit(g.first);
        boolean repairing = repair >= 0 && repair <= g.last;
        if (merged && repairing) return new Check(null, "repair");
        if ((merged || repairing) && ("=".equals(g.text) || g.text.indexOf('|') >= 0))
            return new Check(null, "repair");
        if (!merged) return check(cues, g.first, drafts[g.first], g.text, language);
        if (!canMerge(cues, g.first, g.last)) return new Check(null, "boundary");
        CaptionCue source = combined(cues, g.first, g.last);
        StringBuilder draft = new StringBuilder();
        for (int i = g.first; i <= g.last; i++) {
            if (drafts[i] == null) return new Check(null, "missing");
            if (i > g.first) draft.append(' ');
            draft.append(drafts[i]);
        }
        Check result = check(source, draft.toString(), g.text);
        if (result.text == null) return result;
        String issue = languageIssue(draft.toString(), result.text, language);
        if (issue != null) return new Check(null, issue);
        if (CaptionRhythm.units(g.text) * 1000 * speed > 9 * (source.endMs - source.startMs))
            return new Check(null, "reading_speed");
        return result;
    }

    static boolean carriesNumber(String source) { return !numbers(source).isEmpty(); }

    static boolean missingNegation(String source, String draft) {
        return source != null && draft != null && NEGATIVE.matcher(source).find()
                && HAN.matcher(draft).find() && !NEGATIVE_ZH.matcher(draft).find();
    }

    static String numberHints(String source) {
        return new JSONArray(numbers(source)).toString();
    }

    private static final Pattern ASR_THOUSAND = Pattern.compile("(?i)\\bth000\\b");
    private static final Pattern ZH_NON_NUMERIC = Pattern.compile(
            "一起|一样|一直|一些|一点|一定|一般|一旦|一切|一致|一会儿|唯一|统一|万一|乱七八糟|三番五次|百般|千方百计|十分(?!钟|鐘|之一)");
    private static final Pattern MIXED_NUMBERS = Pattern.compile(
            "(?i)(百分之\\s*)?(?:([-+]?(?:\\d{1,3}(?:,\\d{3})+|\\d+)(?:\\.\\d+)?)"
            + "(?:\\s*(%|percent\\b|thousand\\b|million\\b|billion\\b|[万萬亿億]))?"
            + "|([零〇一二两兩三四五六七八九十百千万萬亿億]+))");

    // A written month is a calendar fact. In Chinese it commonly becomes a digit;
    // compare month, day and year as a unit before checking the remaining quantities.
    private static final Pattern CALENDAR_EN = Pattern.compile(
            "(?i)\\b(?:(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?)?"
            + "(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|"
            + "Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\\b\\.?"
            + "(?:\\s+(?:the\\s+)?(\\d{1,2})(?:st|nd|rd|th)?\\b)?(?:,?\\s+(\\d{4})\\b)?");
    private static final Pattern CALENDAR_PREFIX = Pattern.compile(
            "(?i)\\b(?:in|by|on|of|during|since|before|after|until|through|from|last|this|next|early|mid|late)\\s*$");
    private static final Pattern CALENDAR_ZH = Pattern.compile(
            "(?<!\\d)(?:(\\d{4})\\s*年\\s*)?(1[0-2]|0?[1-9]|十一|十二|[一二三四五六七八九十])\\s*月"
            + "(?:\\s*(\\d{1,2})\\s*[日号號])?");

    static boolean sameNumbers(String source, String draft) {
        if (draft == null) return numbers(source).isEmpty();
        String remEn = source, remZh = draft;
        if (HAN.matcher(draft).find()) {
            Matcher en=CALENDAR_EN.matcher(source);
            Matcher zh=CALENDAR_ZH.matcher(Normalizer.normalize(draft,Normalizer.Form.NFKC));
            StringBuffer a=new StringBuffer(), b=new StringBuffer();
            boolean found=false;
            while (en.find()) {
                String day=en.group(1)!=null ? en.group(1) : en.group(3);
                String year=en.group(4);
                // A bare "may" or "march" can be a verb or name. Require date syntax.
                if (day==null && year==null && !CALENDAR_PREFIX.matcher(
                        source.substring(Math.max(0,en.start()-22),en.start())).find()) continue;
                if (en.group(1)!=null && en.group(3)!=null) return false;
                if (!zh.find()) return false;
                int month=MONTHS.indexOf(en.group(2).substring(0,3).toLowerCase(Locale.US))+1;
                if (month!=monthValue(zh.group(2)) || integer(day)!=integer(zh.group(3))
                        || integer(year)!=integer(zh.group(1))) return false;
                en.appendReplacement(a," ");
                zh.appendReplacement(b," ");
                found=true;
            }
            if (found) {
                if (zh.find()) return false;
                remEn = en.appendTail(a).toString();
                remZh = zh.appendTail(b).toString();
            }
        }
        List<String> enNums = numbers(remEn), zhNums = numbers(remZh);
        if (enNums.equals(zhNums)) return true;
        if (!enNums.isEmpty() && zhNums.size() < enNums.size() && HAN.matcher(remZh).find()) {
            List<String> enWords = englishWordNumbers(remEn);
            return matchesWithChineseNumerals(enNums, enWords, numbersWithChinese(remZh, false))
                    || (enNums.contains("1") || enWords.contains("1"))
                    && matchesWithChineseNumerals(enNums, enWords, numbersWithChinese(remZh, true));
        }
        return false;
    }

    private static final Pattern EN_WORD_NUM = Pattern.compile(
            "(?i)\\b(zero|a|an|one|once|first|two|twice|second|couple|both|three|thrice|third|"
            + "four|fourth|five|fifth|six|sixth|seven|seventh|eight|eighth|nine|ninth|ten|tenth|"
            + "eleven|eleventh|twelve|twelfth|dozen|thirteen|fourteen|fifteen|sixteen|seventeen|"
            + "eighteen|nineteen|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)"
            + "(?:[-\\s]+(?:one|two|three|four|five|six|seven|eight|nine))?|"
            + "hundred|thousand|million|billion)\\b");

    private static String parseEnglishNumberWord(String token) {
        String w = token.toLowerCase(Locale.US).trim();
        if (w.contains("-") || w.contains(" ")) {
            String[] parts = w.split("[-\\s]+");
            if (parts.length == 2) {
                String tens = parseEnglishNumberWord(parts[0]), ones = parseEnglishNumberWord(parts[1]);
                if (tens != null && ones != null)
                    return Integer.toString(Integer.parseInt(tens) + Integer.parseInt(ones));
            }
        }
        switch (w) {
            case "zero": return "0";
            case "a": case "an": case "one": case "once": case "first": return "1";
            case "two": case "twice": case "second": case "couple": case "both": return "2";
            case "three": case "thrice": case "third": return "3";
            case "four": case "fourth": return "4";
            case "five": case "fifth": return "5";
            case "six": case "sixth": return "6";
            case "seven": case "seventh": return "7";
            case "eight": case "eighth": return "8";
            case "nine": case "ninth": return "9";
            case "ten": case "tenth": return "10";
            case "eleven": case "eleventh": return "11";
            case "twelve": case "twelfth": case "dozen": return "12";
            case "thirteen": return "13";
            case "fourteen": return "14";
            case "fifteen": return "15";
            case "sixteen": return "16";
            case "seventeen": return "17";
            case "eighteen": return "18";
            case "nineteen": return "19";
            case "twenty": return "20";
            case "thirty": return "30";
            case "forty": return "40";
            case "fifty": return "50";
            case "sixty": return "60";
            case "seventy": return "70";
            case "eighty": return "80";
            case "ninety": return "90";
            case "hundred": return "100";
            case "thousand": return "1000";
            case "million": return "1000000";
            case "billion": return "1000000000";
            default: return null;
        }
    }

    private static List<String> englishWordNumbers(String source) {
        List<String> out = new ArrayList<>();
        Matcher m = EN_WORD_NUM.matcher(source);
        while (m.find()) {
            String val = parseEnglishNumberWord(m.group(1));
            if (val != null) out.add(val);
        }
        return out;
    }

    private static boolean matchesWithChineseNumerals(List<String> enDigits, List<String> enWords, List<String> zhMixed) {
        if (enDigits.equals(zhMixed)) return true;
        if (zhMixed.size() < enDigits.size()) return false;
        List<String> allowedExtras = new ArrayList<>(enWords);
        int e = 0;
        for (String z : zhMixed) {
            if (e < enDigits.size() && z.equals(enDigits.get(e))) {
                e++;
            } else if (!allowedExtras.remove(z)) {
                return false;
            }
        }
        return e == enDigits.size();
    }

    private static List<String> numbersWithChinese(String text, boolean allowBareOne) {
        String normalized = Normalizer.normalize(text, Normalizer.Form.NFKC).replace('−', '-');
        Matcher date = DATE.matcher(normalized);
        StringBuffer buf = new StringBuffer();
        while (date.find()) {
            int month = MONTHS.indexOf(date.group(1).substring(0,3).toLowerCase(Locale.US)) + 1;
            date.appendReplacement(buf, month + "月" + Integer.parseInt(date.group(2)) + "日");
        }
        String cleaned = ZH_NON_NUMERIC.matcher(date.appendTail(buf).toString()).replaceAll(" ");
        Matcher m = MIXED_NUMBERS.matcher(cleaned);
        List<String> values = new ArrayList<>();
        while (m.find()) {
            boolean pctPrefix = m.group(1) != null;
            if (m.group(2) != null) {
                values.add(scaleNumber(m.group(2).replace(",", ""), m.group(3), pctPrefix));
            } else if (m.group(4) != null) {
                String raw = m.group(4);
                if (!allowBareOne && "一".equals(raw) && !pctPrefix) continue;
                Long parsed = parseChineseInteger(raw);
                if (parsed == null) continue;
                values.add(parsed + (pctPrefix ? "%" : ""));
            }
        }
        return values;
    }

    private static Long parseChineseInteger(String s) {
        long total = 0, section = 0, current = 0;
        boolean seen = false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            int d = "零一二三四五六七八九".indexOf(c);
            if (c == '〇') d = 0;
            else if (c == '两' || c == '兩') d = 2;
            if (d >= 0) {
                current = d;
                seen = true;
                continue;
            }
            long unit = 0;
            if (c == '十') unit = 10;
            else if (c == '百') unit = 100;
            else if (c == '千') unit = 1000;
            else if (c == '万' || c == '萬') {
                section = (section + (current == 0 && !seen ? 1 : current)) * 10000L;
                total += section;
                section = 0;
                current = 0;
                seen = true;
                continue;
            } else if (c == '亿' || c == '億') {
                section = (section + (current == 0 && !seen ? 1 : current)) * 100000000L;
                total += section;
                section = 0;
                current = 0;
                seen = true;
                continue;
            }
            if (unit > 0) {
                long mult = (current == 0 && (i == 0 || c == '十')) ? 1 : current;
                if (mult == 0) mult = 1;
                section += mult * unit;
                current = 0;
                seen = true;
            }
        }
        return seen ? total + section + current : null;
    }

    private static int monthValue(String s) {
        if ("十一".equals(s)) return 11;
        if ("十二".equals(s)) return 12;
        int numeral="一二三四五六七八九十".indexOf(s);
        return numeral<0 ? integer(s) : numeral+1;
    }

    private static int integer(String s) { return s==null ? -1 : Integer.parseInt(s); }

    private static String scaleNumber(String number, String rawSuffix, boolean pctPrefix) {
        String suffix = rawSuffix == null ? "" : rawSuffix.toLowerCase(Locale.US);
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
        if (pctPrefix || suffix.equals("%") || suffix.equals("percent")) number += "%";
        return number;
    }

    private static List<String> numbers(String text) {
        if (text == null || !hasDigits(text)) return java.util.Collections.emptyList();
        String normalized = ASR_THOUSAND.matcher(Normalizer.normalize(text, Normalizer.Form.NFKC).replace('−', '-'))
                .replaceAll("1000");
        Matcher date = DATE.matcher(normalized);
        StringBuffer buf = new StringBuffer();
        while (date.find()) {
            int month = MONTHS.indexOf(date.group(1).substring(0,3).toLowerCase(Locale.US)) + 1;
            date.appendReplacement(buf, month + "月" + Integer.parseInt(date.group(2)) + "日");
        }
        Matcher m = NUMBERS.matcher(date.appendTail(buf));
        List<String> values = new ArrayList<>();
        while (m.find()) {
            values.add(scaleNumber(m.group(2).replace(",", ""), m.group(3), m.group(1) != null));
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
            if (!CaptionQuantities.compatible(cue.left.text,a) || !CaptionQuantities.compatible(cue.right.text,b))
                return new Check(null, "split_numbers");
            candidate = a + "|" + b;
        }
        String plain = candidate.replace("|", "");
        if (!SPEECH.matcher(plain).find() || plain.length() > Math.max(48, draft.length()*2)) return new Check(null, "length");
        if (!CaptionQuantities.compatible(cue.text,plain)) return new Check(null, "numbers");
        if (NEGATIVE.matcher(cue.text).find() && NEGATIVE_ZH.matcher(draft).find()
                && !NEGATIVE_ZH.matcher(plain).find()) return new Check(null, "negation");
        String source = sourceUnits(cue.text), translated = units(plain), original = units(draft);
        // 初翻可能整句错位，哪怕两句都没有数字。只保护英文原文中确实存在的单位。
        boolean aligned = sameNumbers(cue.text,draft);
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
