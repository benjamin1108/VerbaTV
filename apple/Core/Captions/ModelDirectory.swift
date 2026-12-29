import Foundation

enum ModelDirectory {
    struct Entry {
        let id: String
        let row: JSON
    }

    static func validKey(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 4096 && value.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func valid(_ id: String, _ provider: Provider) -> Bool {
        guard !id.isEmpty, id.utf16.count <= 256, !id.matchesPattern(#"\p{Cc}"#) else { return false }
        return provider != .gemini || id.matchesPattern(#"^[a-zA-Z0-9][a-zA-Z0-9._-]*$"#)
    }
    static func authorized(_ url: String, profile: Profile, payload: JSON? = nil) throws -> URLRequest {
        guard validKey(profile.key) else {
            throw VerbaError("请填写有效的 API 密钥。")
        }
        var request = try Transport.request(url, body: payload)
        guard request.url?.host == URL(string: profile.provider.base)?.host, request.url?.port == nil else {
            throw VerbaError("凭证与服务地址不匹配。")
        }
        if profile.provider == .gemini {
            request.setValue(profile.key, forHTTPHeaderField: "x-goog-api-key")
        } else {
            request.setValue("Bearer " + profile.key, forHTTPHeaderField: "Authorization")
        }
        if payload == nil { request.timeoutInterval = 10 }
        return request
    }

    static func fetch(_ p: Profile) async throws -> [String] {
        try await catalog(p).map(\.id)
    }

    static func catalog(_ p: Profile) async throws -> [Entry] {
        let gemini = p.provider == .gemini
        let root = p.provider.base
        let host = URL(string: root)!.host!
        return try await catalog(p) { page, token in
            var url = "https://\(host)/api/v1/models?capabilities=TG&page_size=50&page_no=\(page)"
            if gemini {
                let value = token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                url = root + "/models?pageSize=100" + (value.isEmpty ? "" : "&pageToken=" + value)
            }
            do { return try await Transport.fetch(authorized(url, profile: p), limit: 1 << 20).json } catch let e
                as HTTPFailure where !gemini && page == 1 && [404, 405].contains(e.status)
            {
                return try await Transport.fetch(authorized(root + "/models", profile: p), limit: 1 << 20).json
            }
        }
    }

    static func list(_ p: Profile, load: (Int, String) async throws -> JSON) async throws -> [String] {
        try await catalog(p, load: load).map(\.id)
    }

    static func catalog(_ p: Profile, load: (Int, String) async throws -> JSON) async throws -> [Entry] {
        let exclude = #"(?i)(^|[-_.])(embeddings?|rerank|asr|tts|audio|speech|realtime|image|video|live)([-_.]|$)"#
        var token = ""
        var seen = Set<String>()
        var read = 0
        var ordered = [Entry]()
        var dates = [String: String]()
        func add(_ value: String, _ date: String, _ row: JSON) {
            let id = value.trimmed
            if dates[id] == nil, valid(id, p.provider) {
                ordered.append(Entry(id: id, row: row))
                dates[id] = date
            }
        }
        func text(_ row: JSON, _ key: String, _ type: String) -> Bool {
            (row[key] as? [String])?.contains { $0.lowercased() == type.lowercased() } == true
        }
        func sorted() throws -> [Entry] {
            guard !ordered.isEmpty else { throw VerbaError("当前密钥没有可用于字幕的文本模型。") }
            return ordered.sorted { a, b in
                if a.id == p.model || b.id == p.model { return a.id != b.id && a.id == p.model }
                return dates[a.id]! > dates[b.id]!
            }
        }
        for page in 1...64 {
            try Task.checkCancellation()
            let root = try await load(page, token)
            if p.provider == .gemini {
                guard let rows = root["models"] as? [JSON] else { break }
                for row in rows
                where text(row, "supportedGenerationMethods", "generateContent")
                    && row.str("name").hasPrefix("models/")
                {
                    let id = String(row.str("name").dropFirst(7))
                    if row["outputModalities"] == nil
                        ? !id.matchesPattern(exclude) : text(row, "outputModalities", "text")
                    {
                        add(id, "", row)
                    }
                }
                token = root.str("nextPageToken")
                if token.isEmpty { return try sorted() }
                if token.count > 8192 || !seen.insert(token).inserted { break }
            } else if let rows = root["data"] as? [JSON] {
                for row in rows where !row.str("id").matchesPattern(exclude) {
                    let created = row.num("created")
                    add(row.str("id"), created > 0 ? String(format: "%019lld", created) : "", row)
                }
                return try sorted()
            } else {
                let output = root.object("output")
                guard root["success"] as? Bool != false, output["total"] != nil,
                    output["page_no"] == nil || output.num("page_no") == page,
                    let rows = output["models"] as? [JSON]
                else { break }
                for row in rows {
                    if row["capabilities"] != nil && !text(row, "capabilities", "TG") { continue }
                    let meta = row.object("inference_metadata")
                    if ["request_modality", "response_modality"].contains(where: {
                        meta[$0] != nil && !text(meta, $0, "text")
                    }) {
                        continue
                    }
                    add(row.str("model"), row.str("published_time"), row)
                }
                read += rows.count
                if read >= output.num("total") { return try sorted() }
                if rows.isEmpty { break }
            }
        }
        throw VerbaError("模型列表分页异常，请稍后重试。")
    }
}
