package dev.luma.youtubetv;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** 请求按语句编号，返回时按原字幕编号还原；播放器和缓存始终只看原时间轴。 */
final class CaptionPlan {
    private static final Pattern PERCENT = Pattern.compile("(?<![0-9])([+-]?(?:[0-9]+(?:,[0-9]{3})*(?:\\.[0-9]+)?|\\.[0-9]+))\\s*[%％]");
    private static final Pattern MONTH = Pattern.compile("(?i)\\b(?:(?:per|a|each) month|monthly)\\b");
    private static final Pattern YEAR = Pattern.compile("(?i)\\b(?:(?:per|a|each) year|yearly|annual(?:ly)?)\\b");
    private static final Pattern EQUIVALENT = Pattern.compile(
            "(?i)\\b(?:equivale\\w*|equals?\\b|converts?\\b|works? out to|in other words|that is,|i\\.e\\.)");
    private static final Pattern CONVERSION = Pattern.compile("^(?:即(?!使|便|将|刻)|也就是|相当于|相當於|等于|等於|折合|换算|換算)");

    final List<String> rows = new ArrayList<>();
    final int[] limits;
    private final int[] first;
    private final boolean chinese;
    private final String separator;

    CaptionPlan(List<String> sources, int[] joins, String language) {
        chinese = language.endsWith("中文");
        separator = chinese || "日本語".equals(language) ? "。" : ". ";
        int count = sources.size();
        first = new int[count + 1];
        for (int i = 0; i < count; i++) {
            int room = TranslationService.MAX_BATCH_CUES - rows.size() - (count - i - 1);
            rows.addAll(SpeechCues.sentences(sources.get(i), room));
            first[i + 1] = rows.size();
        }
        // 拆句两侧均禁止合并；未拆分的相邻片段仍可按时间合并。
        limits = joins == null ? null : new int[rows.size()];
        if (limits != null) {
            for (int r = 0; r < limits.length; r++) limits[r] = r;
            for (int i = 0; i < count; i++) {
                if (split(i)) continue;
                for (int j = i + 1; j <= joins[i] && !split(j); j++) limits[first[i]] = first[j];
            }
        }
    }

    private boolean split(int i) { return first[i + 1] - first[i] > 1; }

    static boolean needsRefresh(String text) {
        return PERCENT.matcher(text).find() || SpeechCues.sentences(text, 2).size() > 1;
    }

    static int units(String text) {
        return SpeechCues.sentences(text, TranslationService.MAX_BATCH_CUES).size();
    }

    CaptionBatch decode(String response) throws TranslationService.InvalidReply {
        CaptionBatch reply;
        TranslationService.InvalidReply error = null;
        try {
            reply = TranslationService.decodeBatch(response, rows.size(), limits);
        } catch (TranslationService.InvalidReply e) {
            if (e.partial == null) throw e;
            reply = e.partial;
            error = e;
        }
        CaptionBatch out = new CaptionBatch(first.length - 1);
        for (int i = 0; i < out.size();) {
            int start = first[i], width = reply.widths[start];
            if (width < 1 || i + width > out.size())
                throw new TranslationService.InvalidReply("字幕编号不连续", "invalid_span_" + start);
            String text = restore(reply, start, first[i + 1], width);
            if (text == null) {
                if (error == null) error = new TranslationService.InvalidReply("部分字幕需要补译", "fact_mismatch_" + start);
            } else {
                for (int n = 0; n < width; n++) {
                    out.text[i + n] = text;
                    out.widths[i + n] = n == 0 ? width : 0;
                }
            }
            i += width;
        }
        if (error != null) {
            error.partial = out;
            throw error;
        }
        return out;
    }

    private String restore(CaptionBatch reply, int start, int end, int width) {
        StringBuilder result = new StringBuilder();
        for (int r = start; r < end; r++) {
            String translated = reply.get(r);
            if (translated == null) return null;
            String source = rows.get(r);
            for (int j = 1; j < width; j++) source += " " + rows.get(r + j);
            if (chinese && !consistent(source, translated, r > start)) return null;
            if (r > start) {
                char last = result.charAt(result.length() - 1);
                if (",，;；".indexOf(last) >= 0) result.setLength(result.length() - 1);
                if (".。!?！？…".indexOf(last) == -1) result.append(separator);
                else if (separator.endsWith(" ")) result.append(' ');
            }
            result.append(translated);
        }
        return result.toString();
    }

    // 要求显式百分比保持原值。发现冲突走原有局部补译，不自行换算或修改原文。
    private static boolean consistent(String source, String translation, boolean newSentence) {
        Matcher input = PERCENT.matcher(source.replace('−', '-'));
        if (!input.find()) return true;
        Matcher output = PERCENT.matcher(translation.replace('−', '-'));
        do {
            if (!output.find() || value(input).compareTo(value(output)) != 0) return false;
        } while (input.find());
        if (output.find()) return false;
        boolean month = MONTH.matcher(source).find(), year = YEAR.matcher(source).find();
        if (month != year && !translation.contains(month ? "月" : "年")) return false;
        return !newSentence || !CONVERSION.matcher(translation).find() || EQUIVALENT.matcher(source).find();
    }

    private static BigDecimal value(Matcher match) {
        return new BigDecimal(match.group(1).replace(",", ""));
    }
}
