import Foundation

/// Both providers may split a row in the middle of a string, escape or number.
struct CaptionStream {
    let batch: TranslationBatch
    let language: String
    private var bytes = Data()
    private var depth = 0, rowStart = 0
    private var quoted = false, escaped = false
    private var next: Int
    private var issue: String?
    private(set) var result: [Phrase?]

    init(_ batch: TranslationBatch, language: String) {
        self.batch = batch
        self.language = language
        next = batch.first
        result = Array(repeating: nil, count: batch.count)
    }

    static func content(_ reply: JSON) throws -> String {
        if let candidate = reply.rows("candidates").first {
            if let finish = candidate["finishReason"] as? String, finish != "STOP" { throw InvalidReply("gemini_finish_not_stop") }
            return candidate.object("content").rows("parts").filter { $0["thought"] as? Bool != true }.map { $0.str("text") }.joined()
        }
        if let choice = reply.rows("choices").first {
            let finish = choice.str("finish_reason")
            if finish == "length" || finish == "content_filter" { throw InvalidReply("finish_" + finish) }
            return choice.object("delta").str("content") + choice.object("message").str("content")
        }
        if reply["usage"] != nil || reply["usageMetadata"] != nil { return "" }
        throw InvalidReply("provider_envelope")
    }

    mutating func append(_ fragment: String) throws -> [(Int, [Phrase])] {
        var output = [(Int, [Phrase])]()
        for ch in fragment.utf8 {
            bytes.append(ch)
            guard bytes.count <= 512 * 1024 else { throw InvalidReply("response_too_large") }
            if escaped { escaped = false; continue }
            if quoted && ch == 92 { escaped = true; continue }
            if ch == 34 { quoted.toggle(); continue }
            if quoted { continue }
            if ch == 91 {
                depth += 1
                if depth == 1 {
                    let prefix = bytes.string.replacingPattern(#"\s+"#)
                    guard prefix == #"{"cues":["# else { throw InvalidReply("invalid_json") }
                }
                if depth == 2 { rowStart = bytes.count - 1 }
                if depth > 2 { throw InvalidReply("invalid_span") }
            } else if ch == 93 {
                depth -= 1
                guard depth >= 0 else { throw InvalidReply("invalid_json") }
                if depth != 1 { continue }
                guard let row = try? JSONSerialization.jsonObject(with: bytes[rowStart...]) as? [Any],
                      let id = row.first as? Int, batch.targets.contains(id) else { throw InvalidReply("invalid_id") }
                if id < next {
                    issue = "duplicate_id"
                    var head = id - batch.first
                    while head > 0 && result[head]?.width == 0 { head -= 1 }
                    for i in head..<(head + (result[head]?.width ?? 1)) { result[i] = nil }
                    continue
                }
                if id > next { issue = issue ?? "missing_id"; next = id }
                do {
                    let phrases = try batch.validate(row, expected: next, language: language)
                    for (offset, line) in phrases.enumerated() { result[next-batch.first+offset] = line }
                    output.append((next, phrases))
                    next += phrases.count
                } catch let error as InvalidReply {
                    if issue == nil { issue = error.reason }
                    next += 1
                }
            }
        }
        return output
    }

    func finish() throws -> [Phrase?] {
        guard depth == 0, !quoted, bytes.json["cues"] is [[Any]], !result.contains(nil), issue == nil else {
            throw InvalidReply(issue ?? "incomplete", result)
        }
        return result
    }
}

extension TranslationBatch {
    func decode(_ reply: JSON, language: String = "简体中文") throws -> [Phrase?] {
        var stream = CaptionStream(self, language: language)
        _ = try stream.append(CaptionStream.content(reply))
        return try stream.finish()
    }

    func translate(_ p: Profile, session: URLSession, deliver: @escaping @MainActor (Int, [Phrase]) -> Void) async throws -> [Phrase?] {
        guard p.configured, ModelDirectory.valid(p.model, p.provider) else { throw VerbaError("请选择翻译模型。") }
        let endpoint = p.provider.base + (p.provider == .gemini
            ? "/models/" + p.model + ":streamGenerateContent?alt=sse" : "/chat/completions")
        var req = try ModelDirectory.authorized(endpoint, profile: p, payload: payload(p))
        req.timeoutInterval = 90
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        try Task.checkCancellation()
        var stream = CaptionStream(self, language: p.language)
        let started = Date()
        var status = 0
        do {
            let (bytes, response) = try await session.bytes(for: req)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { throw VerbaError("无效的服务器响应。") }
            status = http.statusCode
            guard (200..<300).contains(status) else {
                throw HTTPFailure(status: status, retry: Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0)
            }
            var total = 0, plain = "", events = false
            for try await line in bytes.lines {
                try Task.checkCancellation()
                total += line.utf8.count
                guard total <= 8 * 1024 * 1024 else { throw InvalidReply("response_too_large") }
                if line.hasPrefix(":") || line.hasPrefix("event:") || line.hasPrefix("id:") { continue }
                guard line.hasPrefix("data:") else { if !events { plain += line }; continue }
                events = true
                let data = String(line.dropFirst(5)).trimmed
                if data == "[DONE]" { break }
                if data.isEmpty { continue }
                let fragment = try CaptionStream.content(Data(data.utf8).json)
                for (id, phrases) in try stream.append(fragment) { await deliver(id, phrases) }
            }
            if !events { return try decode(Data(plain.utf8).json, language: p.language) }
            return try stream.finish()
        } catch {
            try Task.checkCancellation()
            let reason = (error as? InvalidReply)?.reason ?? (status > 0 ? "http_\(status)" : "transport")
            // Keep diagnostics bounded. Never persist the full transcript or authentication headers.
            await CaptionDisk.shared.issue(p, batch: self, request: Data(), reply: Data(), status: status,
                reason: reason, elapsed: Int(-started.timeIntervalSinceNow * 1000))
            if error is InvalidReply && stream.result.contains(where: { $0 != nil }) {
                throw InvalidReply(reason, stream.result)
            }
            throw error
        }
    }
}
