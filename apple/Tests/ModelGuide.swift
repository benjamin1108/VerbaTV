import Foundation

extension Checks {
    /// Mirror smarttubetv/verba-tests/ModelGuideChecks.java without live API calls.
    static func modelGuide() {
        let qwen = ModelInfo(provider: .beijing, id: "qwen-plus-latest", row: [
            "name": "通义千问 Plus", "provider": "qwen", "capabilities": ["TG"],
            "inference_metadata": ["request_modality": ["Text"], "response_modality": ["Text"]] as JSON,
        ])
        let gemini = ModelInfo(provider: .gemini, id: "gemini-future-001", row: [
            "displayName": "Gemini Future", "supportedGenerationMethods": ["generateContent"],
            "inputTokenLimit": 12345, "outputTokenLimit": 5432, "thinking": true,
        ])
        let unknown = ModelInfo(provider: .singapore, id: "rocket-2035", row: ["id": "rocket-2035"])
        let code = ModelInfo(provider: .beijing, id: "qwen-coder-next", row: ["capabilities": ["TG"]])
        require(qwen.title == "通义千问 Plus" && qwen.family.contains("千问") && qwen.recommended &&
                qwen.details.contains("文本"), "DashScope text metadata")
        require(gemini.title == "Gemini Future" && gemini.family == "Gemini" && gemini.details.contains("12345")
                && gemini.details.contains("5432") && gemini.thinking && gemini.recommended, "Gemini evidence")
        require(!unknown.recommended && unknown.details.contains("未确认") && !unknown.details.contains("免费"), "unknown")
        require(!code.recommended && code.purpose.contains("编程"), "specialist")
        let structured = ModelInfo(provider: .beijing, id: "new-model", row: [
            "features": ["structured-outputs"], "capabilities": ["TG"],
            "model_info": ["context_window": 64000, "max_input_tokens": 62000, "max_output_tokens": 2000] as JSON,
        ])
        require(["支持结构化输出", "62000", "2000", "64000"].allSatisfy { structured.details.contains($0) },
                "structured output evidence")
        let list = [qwen, gemini, unknown, code, structured]
        require(ModelInfo.filter(list, group: "结构化输出", query: "") == [structured], "structured filter")
        require(ModelInfo.filter(list, group: "全部", query: "QWEN plus") == [qwen], "code tokens")
        require(ModelInfo.filter(list, group: "全部", query: "千问") == [qwen, code], "family search")
        require(ModelInfo.filter(list, group: "字幕建议", query: "") == [structured, qwen, gemini], "recommendations")
        require(ModelInfo.filter(list, group: qwen.family, query: "coder") == [code], "family scoped search")
        require(ModelInfo.filter(list, group: "全部", query: "nothing").isEmpty, "empty search")
        require(ModelInfo.custom("new-text-2035.8", provider: .gemini) &&
                !ModelInfo.custom("../bad?key", provider: .gemini) &&
                !ModelInfo.custom("https://example.com", provider: .beijing) &&
                !ModelInfo.custom("two words", provider: .beijing), "model ID only")
        var browser = ModelBrowser(models: list, current: "")
        require(browser.group == "字幕建议" && browser.picked == structured, "structured suggestion first")
        browser.search("qwen_CODER")
        require(browser.group == "全部" && browser.picked == code, "search resets selected group")
        browser.search("")
        browser.move(5)
        require(browser.picked == structured, "clamp at the final row")
        browser.changeGroup(-1)
        require(browser.group == "其他系列", "backward group wrap")
        let current = ModelBrowser(models: list, current: unknown.id)
        require(current.group == "全部" && current.picked == unknown, "persisted selection")
        require(ModelBrowser.windowStart(index: 8, count: 9, rows: 5) == 4, "last five of nine models")
        for rows in [3, 4, 5, 7] {
            for count in 0..<300 {
                var previous = 0
                for i in 0..<max(count, 1) {
                    let start = ModelBrowser.windowStart(index: i, count: count, rows: rows)
                    require(start >= 0 && start <= i && i < start + rows, "focus remains visible")
                    require(start + min(rows, count) <= count, "fill the last window")
                    require(start >= previous && start <= previous + 1, "scroll exactly one row or stay pinned")
                    previous = start
                }
            }
        }
        print("PASS model evidence, recommendations, search, grouping, navigation and custom IDs")
    }
}
