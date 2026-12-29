package dev.luma.youtubetv;

import java.util.*;
import org.json.JSONObject;
import static dev.luma.youtubetv.TranslationSettings.Provider.*;

public final class ModelGuideChecks {
    private static void check(boolean value, String message) { if (!value) throw new AssertionError(message); }
    public static void main(String[] args) throws Exception {
        ModelInfo q = ModelInfo.of(DASHSCOPE_CN, "qwen-plus-latest", new JSONObject(
                "{name:'通义千问 Plus',provider:'qwen',capabilities:['TG'],inference_metadata:{request_modality:['Text'],response_modality:['Text']}}"));
        ModelInfo g = ModelInfo.of(GEMINI, "gemini-future-001", new JSONObject(
                "{displayName:'Gemini Future',supportedGenerationMethods:['generateContent'],inputTokenLimit:12345,outputTokenLimit:5432,thinking:true}"));
        ModelInfo u = ModelInfo.of(DASHSCOPE_INTL, "rocket-2035", new JSONObject("{id:'rocket-2035'}"));
        ModelInfo c = ModelInfo.of(DASHSCOPE_CN, "qwen-coder-next", new JSONObject("{capabilities:['TG']}"));
        check(q.title.equals("通义千问 Plus") && q.family.contains("千问") && q.recommended && q.details.contains("文本"), "Official DashScope text metadata");
        check(g.title.equals("Gemini Future") && g.family.contains("Gemini") && g.details.contains("12345") &&
                g.details.contains("5432") && g.details.contains("思考") && g.recommended, "Official Gemini data");
        check(!u.recommended && u.details.contains("未确认") && !u.details.contains("免费"), "Unknown metadata stays unknown");
        check(!c.recommended && c.purpose.contains("编程"), "Code models separately discoverable");
        ModelInfo explicit = ModelInfo.of(DASHSCOPE_CN, "new-model", new JSONObject(
                "{features:['structured-outputs'],model_info:{context_window:64000,max_input_tokens:62000,max_output_tokens:2000},capabilities:['TG']}"));
        check(explicit.details.contains("支持结构化输出") && explicit.details.contains("62000")
                && explicit.details.contains("2000") && explicit.details.contains("64000"), "DashScope metadata and limits");
        check(ModelInfo.filter(Collections.singletonList(explicit), "结构化输出", "").size()==1,
                "Group by catalog features only");
        List<ModelInfo> models = Arrays.asList(q, g, u, c);
        check(ModelInfo.filter(models, "全部", "QWEN plus").equals(Collections.singletonList(q)), "Code token search");
        check(ModelInfo.filter(models, "全部", "千问").size()==2, "Chinese family search");
        check(ModelInfo.filter(models, "字幕建议", "").equals(Arrays.asList(q,g)), "Recommendation filter");
        check(ModelInfo.filter(models, q.family, "coder").equals(Collections.singletonList(c)), "Search in family");
        check(ModelInfo.filter(models, "全部", "nothing").isEmpty(), "Empty search");
        check(ModelInfo.custom("new-text-2035.8", GEMINI) && !ModelInfo.custom("../bad?key", GEMINI)
                && !ModelInfo.custom("https://example.com", DASHSCOPE_CN) && !ModelInfo.custom("two words", DASHSCOPE_CN), "Manual ID only");
        System.out.println("Grounded model metadata, grouping, search, recommendations and custom IDs passed.");
    }
}
