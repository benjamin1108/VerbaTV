package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;
import dev.luma.youtubetv.TranslationSettings.Provider;

/** Suggestions are a local shortlist, never a claim about quality, price or verified JSON output. */
final class ModelInfo {
    static final String ALL = "全部", PICKS = "字幕建议";
    final String id, title, family, purpose, details, source;
    final boolean recommended, structured, thinking, multimodal;
    static final String STRUCTURED = "结构化输出", THINKING = "支持思考", MULTI = "多模态输入";
    private final String search;
    private static final Pattern SPECIAL = Pattern.compile("(^|[-_./ ])(coder|code|coding|math|reasoner|r1|mt|translate|translation|ocr|search|research|vision|vl)([-_./ ]|$)");

    static ModelInfo of(Provider provider, String id, JSONObject row) {
        return new ModelInfo(provider, id, row);
    }

    private ModelInfo(Provider provider, String id, JSONObject row) {
        this.id = id;
        boolean google = provider == Provider.GEMINI;
        String vendor = google ? "Google" : field(row, "provider");
        if (vendor.isEmpty()) vendor = field(row, "owned_by");
        source = (provider == null ? "兼容服务" : provider.label) + "  ·  " + (vendor.isEmpty() ? "作者未确认" : vendor);
        String official = field(row, google ? "displayName" : "name");
        title = official.isEmpty() || official.equals(id) ? readable(id) : official;
        String code = id.toLowerCase(Locale.ROOT);
        family = family(code);
        JSONObject meta = row.optJSONObject("inference_metadata");
        boolean generation = google ? contains(row, "supportedGenerationMethods", "generateContent")
                : contains(row, "capabilities", "TG");
        boolean textIn = contains(meta, "request_modality", "Text");
        boolean textOut = contains(meta, "response_modality", "Text") || contains(row, "outputModalities", "TEXT");
        String evidence = textIn && textOut ? "支持文本输入和输出" : generation
                ? (google ? "支持内容生成" : "支持文本生成") : "文本能力未确认";
        java.util.regex.Matcher match = SPECIAL.matcher(code);
        boolean special = match.find();
        String use = generation || textIn && textOut ? (google ? "内容生成" : "文本生成") : "用途未确认";
        if (special) {
            switch (match.group(2)) {
                case "coder": case "code": case "coding": use = "编程"; break;
                case "mt": case "translate": case "translation": use = "翻译"; break;
                case "math": use = "数学"; break;
                case "r1": case "reasoner": use = "推理"; break;
                case "ocr": use = "文字识别"; break;
                case "vl": case "vision": use = "视觉"; break;
                default: use = "搜索研究";
            }
        }
        purpose = special ? use + "类" : use;
        recommended = !special && (textIn && textOut || generation && (!google || code.startsWith("gemini-") || textOut));
        List<String> features = new ArrayList<>();
        features.add(evidence);
        thinking = google && Boolean.TRUE.equals(row.opt("thinking"));
        structured = !google && contains(row,"features","structured-outputs");
        multimodal = textIn && (contains(meta,"request_modality","Image") || contains(meta,"request_modality","Video")
                || contains(meta,"request_modality","Audio"));
        if (thinking) features.add(THINKING);
        if (multimodal) features.add(MULTI);
        if (structured) features.add("支持结构化输出");
        JSONObject limits = google ? row : row.optJSONObject("model_info");
        if (limits != null) {
            long input = limits.optLong(google ? "inputTokenLimit" : "max_input_tokens");
            long output = limits.optLong(google ? "outputTokenLimit" : "max_output_tokens");
            long context = limits.optLong("context_window");
            if (context > 0) features.add("上下文 " + context + " tokens");
            if (input > 0 || output > 0) features.add("输入 " + (input > 0 ? input : "未知") +
                    "  /  输出 " + (output > 0 ? output : "未知") + " tokens");
        }
        if (special) features.add("按型号归类，用途未确认");
        features.add(structured ? "字幕翻译效果未确认" : "字幕翻译与 JSON 输出未确认");
        details = join(features);
        search = normalize(title + " " + id + " " + family + " " + source + " " + purpose + " " + (structured ? STRUCTURED : "") + " " + (thinking ? THINKING : "") + " " + (recommended ? PICKS : ""));
    }

    private static String join(List<String> values) {
        StringBuilder s = new StringBuilder();
        for (String value : values) { if (s.length() != 0) s.append('\n'); s.append(value); }
        return s.toString();
    }

    private static String field(JSONObject row, String field) {
        Object raw = row.opt(field);
        if (!(raw instanceof String)) return "";
        String value = ((String) raw).replaceAll("[\\p{Cc}\\p{Cf}]+", " ").trim();
        return value.length() > 100 ? "" : value;
    }

    private static boolean contains(JSONObject row, String field, String value) {
        JSONArray array = row != null ? row.optJSONArray(field) : null;
        if (array != null) for (int i = 0; i < array.length(); i++)
            if (value.equalsIgnoreCase(array.optString(i))) return true;
        return false;
    }

    private static String readable(String id) {
        StringBuilder name = new StringBuilder();
        for (String part : id.split("[-_ ]+")) {
            if (part.isEmpty()) continue;
            if (name.length() > 0) name.append(' ');
            if ("qwen".equalsIgnoreCase(part)) name.append("通义千问");
            else if ("deepseek".equalsIgnoreCase(part)) name.append("DeepSeek");
            else name.append(Character.toUpperCase(part.charAt(0))).append(part.substring(1));
        }
        return name.length() == 0 ? id : name.toString();
    }

    private static String family(String id) {
        String code = id.substring(id.lastIndexOf('/') + 1);
        if (code.startsWith("qwen") || code.startsWith("qwq")) return "通义千问";
        if (code.startsWith("deepseek")) return "DeepSeek";
        if (code.startsWith("gemini")) return "Gemini";
        if (code.startsWith("gemma")) return "Gemma";
        if (code.startsWith("kimi") || code.startsWith("moonshot")) return "Kimi";
        if (code.startsWith("glm") || code.startsWith("chatglm")) return "GLM";
        if (code.startsWith("llama") || code.startsWith("meta-llama")) return "Llama";
        if (code.startsWith("minimax")) return "MiniMax";
        return "其他系列";
    }

    private static String normalize(String s) { return s.toLowerCase(Locale.ROOT).replaceAll("[\\s_/-]+", " ").trim(); }
    static List<ModelInfo> filter(List<ModelInfo> list, String group, String query) {
        List<ModelInfo> out = new ArrayList<>();
        String[] terms = normalize(query).split(" ");
        outer: for (ModelInfo m : list) {
            if (!ALL.equals(group) && !m.family.equals(group) && !(PICKS.equals(group) && m.recommended)
                    && !(STRUCTURED.equals(group) && m.structured) && !(THINKING.equals(group) && m.thinking)
                    && !(MULTI.equals(group) && m.multimodal)) continue;
            for (String term : terms) if (!m.search.contains(term)) continue outer;
            out.add(m);
        }
        if (PICKS.equals(group)) java.util.Collections.sort(out, (a, b) -> Boolean.compare(b.structured,a.structured));
        return out;
    }

    static boolean custom(String id, Provider provider) {
        return TranslationSettings.validModel(id, provider) && id.matches("[A-Za-z0-9][A-Za-z0-9._:/-]*")
                && !id.contains("..") && !id.contains("//");
    }
}
