package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.util.AbstractList;
import java.util.Arrays;
import java.util.List;

/** A merged phrase covers a contiguous run. Each row carries the same text, while
 * width is N at its start and zero for the other members. */
final class CaptionBatch extends AbstractList<String> {
    final String[] text;
    final int[] widths;

    CaptionBatch(int size) {
        text = new String[size];
        widths = new int[size];
        Arrays.fill(widths, 1);
    }
    @Override public int size() { return text.length; }
    @Override public String get(int i) { return text[i]; }

    static int width(List<String> data, int i) {
        return data instanceof CaptionBatch ? ((CaptionBatch) data).widths[i] : 1;
    }

    static int[] limits(List<CaptionCue> cues, int start, int count) {
        int[] limits = new int[count];
        for (int i = 0; i < count; i++) {
            int last = i;
            while (last + 1 < count && CaptionText.canJoin(cues, start + i, start + last + 1)) last++;
            limits[i] = last;
        }
        return limits;
    }

    static CaptionBatch decode(JSONArray cues, int count, int[] limits) throws TranslationService.InvalidReply {
        CaptionBatch out = new CaptionBatch(count);
        boolean[] seen = new boolean[count];
        StringBuilder faults = new StringBuilder();
        for (int row = 0; row < cues.length(); row++) {
            JSONObject cue = cues.optJSONObject(row);
            if (cue == null) throw error("not_an_object_row_" + row);
            JSONArray ids = cue.optJSONArray("ids");
            if (cue.has("ids") && (ids == null || cue.has("id"))) throw error("ambiguous_ids_row_" + row);
            if (ids == null) ids = new JSONArray().put(cue.opt("id"));
            if (ids.length() < 1 || ids.length() > 3) throw error("invalid_span_row_" + row);
            int first = -1;
            for (int j = 0; j < ids.length(); j++) {
                Object id = ids.opt(j);
                if (!(id instanceof Integer)) throw error("non_integer_id_row_" + row);
                int index = (Integer) id;
                if (index < 0 || index >= count) throw error("id_out_of_range_" + index);
                if (j == 0) first = index;
                if (index != first + j) throw error("non_adjacent_ids_row_" + row);
            }
            int last = first + ids.length() - 1;
            if (first != last && (limits == null || last > limits[first])) throw error("unsafe_merge_" + first + "_" + last);
            String line = cue.opt("text") instanceof String ? CaptionText.speech(cue.optString("text")) : "";
            boolean valid = !line.isEmpty() && line.length() <= TranslationService.MAX_CUE_CHARS * 3;
            if (!valid) faults.append(line.isEmpty() ? "empty_" : "oversized_").append(first).append(' ');
            // If two phrases overlap, neither has an unambiguous time range. Keep unrelated rows.
            for (int i = first; i <= last; i++) {
                if (!seen[i]) continue;
                faults.append("duplicate_id_").append(i).append(' ');
                valid = false;
                int start = i;
                while (start > 0 && out.widths[start] == 0) start--;
                int end = start + out.widths[start];
                Arrays.fill(out.text, start, end, null);
                Arrays.fill(out.widths, start, end, 1);
            }
            for (int i = first; i <= last; i++) {
                seen[i] = true;
                if (valid) {
                    out.text[i] = line;
                    out.widths[i] = i == first ? ids.length() : 0;
                }
            }
        }
        for (int i = 0; i < count; i++) if (!seen[i]) faults.append("missing_").append(i).append(' ');
        if (faults.length() > 0) {
            TranslationService.InvalidReply issue = error(faults.toString().trim());
            if (count > 0 && seen[0]) issue.partial = out;
            throw issue;
        }
        return out;
    }

    private static TranslationService.InvalidReply error(String reason) {
        return new TranslationService.InvalidReply("部分字幕需要补译", reason);
    }
}
