import Foundation

/// Catalog fields are evidence. A family or specialist inferred from an ID
/// never certifies translation quality, cost or a particular output format.
struct ModelInfo: Identifiable, Equatable {
    static let all = "全部", picks = "字幕建议", structuredGroup = "结构化输出"
    static let thinkingGroup = "支持思考", multiGroup = "多模态输入"
    let id: String
    let title: String
    let family: String
    let purpose: String
    let details: String
    let source: String
    let recommended: Bool
    let structured: Bool
    let thinking: Bool
    let multimodal: Bool
    private let search: String

    static func build(_ rows: [ModelDirectory.Entry], for provider: Provider) async -> [Self] {
        rows.map { Self(provider: provider, id: $0.id, row: $0.row) }
    }

    init(provider: Provider, id: String, row: JSON) {
        self.id = id
        let google = provider == .gemini
        let author = google ? "Google" : Self.field(row, "provider")
        let vendor = author.isEmpty ? Self.field(row, "owned_by") : author
        source = provider.label + "  ·  " + (vendor.isEmpty ? "作者未确认" : vendor)
        let official = Self.field(row, google ? "displayName" : "name")
        title = official.isEmpty || official == id ? Self.readable(id) : official
        let code = id.lowercased()
        family = Self.family(code)
        let meta = row.object("inference_metadata")
        let generation = google
            ? Self.contains(row, "supportedGenerationMethods", "generateContent")
            : Self.contains(row, "capabilities", "TG")
        let textIn = Self.contains(meta, "request_modality", "Text")
        let textOut = Self.contains(meta, "response_modality", "Text") || Self.contains(row, "outputModalities", "TEXT")
        let evidence = textIn && textOut ? "支持文本输入和输出"
            : generation ? (google ? "支持内容生成" : "支持文本生成") : "文本能力未确认"
        let specialty = Self.specialty(code)
        let general = generation || (textIn && textOut) ? (google ? "内容生成" : "文本生成") : "用途未确认"
        purpose = specialty.map { $0 + "类" } ?? general
        recommended = specialty == nil && ((textIn && textOut) || (generation && (!google || code.hasPrefix("gemini-") || textOut)))
        thinking = google && (row["thinking"] as? Bool == true)
        structured = !google && Self.contains(row, "features", "structured-outputs")
        multimodal = textIn && ["Image", "Video", "Audio"].contains { Self.contains(meta, "request_modality", $0) }
        var facts = [evidence]
        if thinking { facts.append(Self.thinkingGroup) }
        if multimodal { facts.append(Self.multiGroup) }
        if structured { facts.append("支持结构化输出") }
        let limits = google ? row : row.object("model_info")
        let input = limits.num(google ? "inputTokenLimit" : "max_input_tokens")
        let output = limits.num(google ? "outputTokenLimit" : "max_output_tokens")
        let context = limits.num("context_window")
        if context > 0 { facts.append("上下文 \(context) tokens") }
        if input > 0 || output > 0 {
            facts.append("输入 \(input > 0 ? String(input) : "未知")  /  输出 \(output > 0 ? String(output) : "未知") tokens")
        }
        if specialty != nil { facts.append("按型号归类，用途未确认") }
        facts.append(structured ? "字幕翻译效果未确认" : "字幕翻译与 JSON 输出未确认")
        details = facts.joined(separator: "\n")
        let terms = [title, id, family, source, purpose, structured ? Self.structuredGroup : "",
                     thinking ? Self.thinkingGroup : "", recommended ? Self.picks : ""]
        search = Self.normalized(terms.joined(separator: " "))
    }

    private static func field(_ row: JSON, _ key: String) -> String {
        let value = row.str(key).replacingPattern(#"[\p{Cc}\p{Cf}]+"#, " ").trimmed
        return value.utf16.count > 100 ? "" : value
    }

    private static func contains(_ row: JSON, _ key: String, _ word: String) -> Bool {
        (row[key] as? [Any])?.contains { ($0 as? String)?.lowercased() == word.lowercased() } == true
    }

    private static func readable(_ code: String) -> String {
        let words = code.split(whereSeparator: { "-_ ".contains($0) }).map { part -> String in
            switch part.lowercased() {
            case "qwen": return "通义千问"
            case "deepseek": return "DeepSeek"
            default: return part.prefix(1).uppercased() + part.dropFirst()
            }
        }
        return words.isEmpty ? code : words.joined(separator: " ")
    }

    private static func family(_ id: String) -> String {
        let code = id.components(separatedBy: "/").last ?? id
        let list = [
            ("通义千问", ["qwen","qwq"]), ("DeepSeek", ["deepseek"]), ("Gemini", ["gemini"]), ("Gemma", ["gemma"]),
            ("Kimi", ["kimi","moonshot"]), ("GLM", ["glm","chatglm"]), ("Llama", ["llama","meta-llama"]),
            ("MiniMax", ["minimax"]),
        ]
        return list.first { $0.1.contains(where: code.hasPrefix) }?.0 ?? "其他系列"
    }

    private static func specialty(_ id: String) -> String? {
        for token in id.split(whereSeparator: { "-_./ ".contains($0) }) {
            switch token {
            case "coder", "code", "coding": return "编程"
            case "mt", "translate", "translation": return "翻译"
            case "math": return "数学"
            case "r1", "reasoner": return "推理"
            case "ocr": return "文字识别"
            case "vision", "vl": return "视觉"
            case "search", "research": return "搜索研究"
            default: continue
            }
        }
        return nil
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().replacingPattern(#"[\s_/-]+"#, " ").trimmed
    }

    func belongs(to group: String) -> Bool {
        group == Self.all || group == family || (group == Self.picks && recommended)
            || (group == Self.structuredGroup && structured) || (group == Self.thinkingGroup && thinking)
            || (group == Self.multiGroup && multimodal)
    }

    static func filter(_ list: [Self], group: String, query: String) -> [Self] {
        let words = normalized(query).split(separator: " ").map(String.init)
        let result = list.filter { item in
            item.belongs(to: group) && words.allSatisfy { item.search.contains($0) }
        }
        if group == picks { return result.filter(\.structured) + result.filter { !$0.structured } }
        return result
    }

    static func custom(_ id: String, provider: Provider) -> Bool {
        ModelDirectory.valid(id, provider) && id.matchesPattern(#"^[A-Za-z0-9][A-Za-z0-9._:/-]*$"#)
            && !id.contains("..") && !id.contains("//")
    }
}

/// Both device layouts keep their selection separate from the saved model.
struct ModelBrowser {
    let models: [ModelInfo]
    let current: String
    private(set) var groups: [String] = [ModelInfo.all]
    private(set) var category = 0
    private(set) var query = ""
    private(set) var index = 0
    private(set) var visible = [ModelInfo]()
    var group: String { groups[category] }
    var picked: ModelInfo? { visible.indices.contains(index) ? visible[index] : nil }
    static let rows = 5
    var first: Int { Self.windowStart(index: index, count: visible.count, rows: Self.rows) }

    // Android ModelWindow.first (0.3.6). Scroll one row at a time and keep the last window full.
    static func windowStart(index: Int, count: Int, rows: Int) -> Int {
        max(0, min(index - rows / 2, count - rows))
    }

    init(models: [ModelInfo], current: String) {
        self.models = models
        self.current = current
        for name in [ModelInfo.picks, ModelInfo.structuredGroup, ModelInfo.thinkingGroup, ModelInfo.multiGroup] {
            if models.contains(where: { $0.belongs(to: name) }) { groups.append(name) }
        }
        for item in models where !groups.contains(item.family) { groups.append(item.family) }
        if current.isEmpty, groups.contains(ModelInfo.picks) { category = 1 }
        update()
        index = visible.firstIndex { $0.id == current } ?? 0
    }

    mutating func changeGroup(_ position: Int) {
        category = (position % groups.count + groups.count) % groups.count
        update()
    }

    mutating func search(_ phrase: String) {
        var valid = phrase.trimmed
        if valid.utf16.count > 96 {
            valid = String(valid.prefix(96))
            while valid.utf16.count > 96 { valid.removeLast() }
        }
        query = valid
        category = 0
        update()
    }

    mutating func move(_ step: Int) { index = max(0, min(visible.count - 1, index + step)) }

    private mutating func update() {
        visible = ModelInfo.filter(models, group: group, query: query)
        index = 0
    }
}
