import Foundation
import JavaScriptCore

/// Resolves the active YouTube TV player script's signatureTimestamp and
/// transforms media URL throttle (`n`) and cipher (`s`) parameters locally.
/// No account credentials, cookies, video IDs or media URLs are ever cached.
actor TVPlayerChallenge {
    struct Prepared: @unchecked Sendable {
        let playerPath: String
        let signatureTimestamp: Int
        fileprivate let preprocessed: String
        private let lock = NSLock()
        private let context: JSContext

        init(playerPath: String, signatureTimestamp: Int, playerSource: String) throws {
            guard signatureTimestamp > 0 else { throw VerbaError("未能读取播放脚本时间戳。") }
            let ctx = try Self.makeBaseContext()
            var jsError: String?
            ctx.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "JS error" }
            ctx.setObject(playerSource, forKeyedSubscript: "webPlayerSource" as NSString)
            _ = ctx.evaluateScript(#"""
                var webPreprocessedPlayer = "";
                (function() {
                    var out = jsc({ type: "player", player: webPlayerSource, requests: [], output_preprocessed: true });
                    if (out && out.type === "result" && out.preprocessed_player) {
                        webPreprocessedPlayer = out.preprocessed_player;
                    }
                })();
            """#)
            ctx.setObject(nil, forKeyedSubscript: "webPlayerSource" as NSString)
            let extracted = ctx.objectForKeyedSubscript("webPreprocessedPlayer")?.toString() ?? ""
            guard jsError == nil, !extracted.isEmpty else {
                throw VerbaError("未能初始化播放参数解析器。")
            }
            try Self.installSolver(on: ctx)
            self.playerPath = playerPath
            self.signatureTimestamp = signatureTimestamp
            self.preprocessed = extracted
            self.context = ctx
            try verifySelfTest()
        }

        init(playerPath: String, signatureTimestamp: Int, preprocessed: String) throws {
            guard signatureTimestamp > 0, !preprocessed.isEmpty else {
                throw VerbaError("播放脚本缓存无效。")
            }
            let ctx = try Self.makeBaseContext()
            ctx.setObject(preprocessed, forKeyedSubscript: "webPreprocessedPlayer" as NSString)
            try Self.installSolver(on: ctx)
            self.playerPath = playerPath
            self.signatureTimestamp = signatureTimestamp
            self.preprocessed = preprocessed
            self.context = ctx
            try verifySelfTest()
        }

        private static func loadSolverBundle() throws -> String {
            var candidates = [Bundle.main.bundleURL.appendingPathComponent("yt-solver.txt")]
            if let bundled = Bundle.main.url(forResource: "yt-solver", withExtension: "txt") {
                candidates.append(bundled)
            }
            #if os(macOS)
            candidates.append(
                URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .appendingPathComponent("yt-solver.txt"))
            #endif
            for url in candidates {
                if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                    return text
                }
            }
            throw VerbaError("缺少播放脚本解析组件。")
        }

        private static func makeBaseContext() throws -> JSContext {
            guard let ctx = JSContext() else { throw VerbaError("无法创建脚本运行环境。") }
            var jsError: String?
            ctx.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "JS error" }
            let bundle = try loadSolverBundle()
            _ = ctx.evaluateScript(bundle)
            guard jsError == nil else { throw VerbaError("加载播放脚本解析组件失败。") }
            return ctx
        }

        private static func installSolver(on ctx: JSContext) throws {
            var jsError: String?
            ctx.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "JS error" }
            _ = ctx.evaluateScript(#"""
                var webSolverFactory = new Function('_result', webPreprocessedPlayer);
                var webSolveBatch = function(nList, sList) {
                    var solvers = { n: null, sig: null };
                    webSolverFactory(solvers);
                    var nOut = {};
                    var sOut = {};
                    if (nList.length > 0) {
                        if (!solvers.n) return "";
                        for (var i = 0; i < nList.length; i++) {
                            nOut[nList[i]] = "" + solvers.n(nList[i]);
                        }
                    }
                    if (sList.length > 0) {
                        if (!solvers.sig) return "";
                        for (var j = 0; j < sList.length; j++) {
                            sOut[sList[j]] = "" + solvers.sig(sList[j]);
                        }
                    }
                    return JSON.stringify({ n: nOut, sig: sOut });
                };
            """#)
            ctx.setObject(nil, forKeyedSubscript: "webPreprocessedPlayer" as NSString)
            guard jsError == nil else { throw VerbaError("编译播放参数解析器失败。") }
        }

        private func verifySelfTest() throws {
            let probe = "5cNpZqIJ7ixNqU68Y7S"
            let solved = try solve(n: [probe], sig: [])
            guard let value = solved.n[probe], !value.isEmpty, value != probe else {
                throw VerbaError("播放参数解析自检未通过。")
            }
        }

        func solve(n: [String], sig: [String]) throws -> (n: [String: String], sig: [String: String]) {
            if n.isEmpty && sig.isEmpty { return ([:], [:]) }
            lock.lock()
            defer { lock.unlock() }
            var jsError: String?
            context.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "JS error" }
            guard let fn = context.objectForKeyedSubscript("webSolveBatch"),
                  let raw = fn.call(withArguments: [n, sig])?.toString(),
                  jsError == nil, !raw.isEmpty,
                  let data = raw.data(using: .utf8) else {
                throw VerbaError("解析媒体访问参数失败。")
            }
            let parsed = data.json
            let nMap = (parsed["n"] as? [String: String]) ?? [:]
            let sMap = (parsed["sig"] as? [String: String]) ?? [:]
            return (nMap, sMap)
        }

        func decipher(_ root: JSON) throws -> JSON {
            guard var streams = root["streamingData"] as? JSON, !streams.isEmpty else { return root }
            var uniqueN = Set<String>()
            var uniqueS = Set<String>()

            func inspectFormat(_ row: JSON) {
                guard Self.isUnencrypted(row), let parsed = Self.parseFormatURL(row) else { return }
                if !parsed.s.isEmpty { uniqueS.insert(parsed.s) }
                if !parsed.n.isEmpty { uniqueN.insert(parsed.n) }
            }

            let adaptive = streams.rows("adaptiveFormats")
            let regular = streams.rows("formats")
            adaptive.forEach(inspectFormat)
            regular.forEach(inspectFormat)
            let sabrRaw = streams.str("serverAbrStreamingUrl")
            if let sabrN = Self.queryValue("n", in: sabrRaw), !sabrN.isEmpty {
                uniqueN.insert(sabrN)
            }

            let hasCipherRows = (adaptive + regular).contains {
                Self.isUnencrypted($0) && (!$0.str("signatureCipher").isEmpty || !$0.str("cipher").isEmpty)
            }
            guard !uniqueN.isEmpty || !uniqueS.isEmpty || hasCipherRows else { return root }
            let solved = try solve(n: Array(uniqueN), sig: Array(uniqueS))

            func rewriteRow(_ row: JSON) -> JSON {
                guard Self.isUnencrypted(row), let parsed = Self.parseFormatURL(row) else { return row }
                var updated = row
                updated.removeValue(forKey: "signatureCipher")
                updated.removeValue(forKey: "cipher")
                guard var comps = URLComponents(string: parsed.base) else {
                    updated.removeValue(forKey: "url")
                    return updated
                }
                var items = comps.queryItems ?? []
                if !parsed.s.isEmpty {
                    guard let sig = solved.sig[parsed.s], !sig.isEmpty else {
                        updated.removeValue(forKey: "url")
                        return updated
                    }
                    items.removeAll { $0.name == parsed.sp }
                    items.append(URLQueryItem(name: parsed.sp, value: sig))
                }
                if !parsed.n.isEmpty {
                    guard let nextN = solved.n[parsed.n], !nextN.isEmpty else {
                        updated.removeValue(forKey: "url")
                        return updated
                    }
                    for i in items.indices where items[i].name == "n" {
                        items[i].value = nextN
                    }
                }
                comps.queryItems = items
                if let text = comps.string, IndexedMedia.mediaURL(text) != nil {
                    updated["url"] = text
                } else {
                    updated.removeValue(forKey: "url")
                }
                return updated
            }

            if !adaptive.isEmpty { streams["adaptiveFormats"] = adaptive.map(rewriteRow) }
            if !regular.isEmpty { streams["formats"] = regular.map(rewriteRow) }
            if !sabrRaw.isEmpty, let sabrN = Self.queryValue("n", in: sabrRaw), !sabrN.isEmpty {
                if let nextN = solved.n[sabrN], !nextN.isEmpty,
                   var comps = URLComponents(string: sabrRaw) {
                    var items = comps.queryItems ?? []
                    for i in items.indices where items[i].name == "n" { items[i].value = nextN }
                    comps.queryItems = items
                    if let text = comps.string, IndexedMedia.mediaURL(text) != nil {
                        streams["serverAbrStreamingUrl"] = text
                    } else {
                        streams.removeValue(forKey: "serverAbrStreamingUrl")
                    }
                } else {
                    streams.removeValue(forKey: "serverAbrStreamingUrl")
                }
            }
            var output = root
            output["streamingData"] = streams
            return output
        }

        private static func isUnencrypted(_ row: JSON) -> Bool {
            let blocked = ["drmFamily", "drmTrackType", "contentProtection", "encryptionScheme"]
            guard blocked.allSatisfy({ row[$0] == nil }),
                  row["isEncrypted"] as? Bool != true, row["isDrm"] as? Bool != true else { return false }
            for key in ["drmFamilies", "licenseInfos"] {
                if let value = row[key], (value as? [Any])?.isEmpty != true { return false }
            }
            return true
        }

        private static func parseFormatURL(_ row: JSON) -> (base: String, s: String, sp: String, n: String)? {
            let direct = row.str("url")
            if !direct.isEmpty {
                return (direct, "", "sig", queryValue("n", in: direct) ?? "")
            }
            let cipher = row.str("signatureCipher").isEmpty ? row.str("cipher") : row.str("signatureCipher")
            guard !cipher.isEmpty else { return nil }
            var wrapper = URLComponents()
            wrapper.percentEncodedQuery = cipher
            let items = wrapper.queryItems ?? []
            let base = items.first(where: { $0.name == "url" })?.value ?? ""
            guard !base.isEmpty else { return nil }
            let s = items.first(where: { $0.name == "s" })?.value ?? ""
            let sp = items.first(where: { $0.name == "sp" })?.value ?? "sig"
            return (base, s, sp.isEmpty ? "sig" : sp, queryValue("n", in: base) ?? "")
        }

        private static func queryValue(_ name: String, in raw: String) -> String? {
            guard !raw.isEmpty, let comps = URLComponents(string: raw) else { return nil }
            return comps.queryItems?.first(where: { $0.name == name })?.value
        }
    }

    private struct DiskEntry: Codable {
        let playerPath: String
        let signatureTimestamp: Int
        let preprocessed: String
    }

    static let shared = TVPlayerChallenge()
    private let fetch: @Sendable (URLRequest) async throws -> Data
    private let cacheURL: URL?
    private var current: Prepared?
    private var expires: Date = .distantPast
    private var inflight: Task<Prepared, Error>?

    init(cacheURL: URL? = URL.cachesDirectory.appendingPathComponent("verba-tv-player-js-v1.json"),
         fetch: @escaping @Sendable (URLRequest) async throws -> Data = {
             try await Transport.fetch($0, limit: 16 * 1024 * 1024)
         }) {
        self.cacheURL = cacheURL
        self.fetch = fetch
    }

    func prepared() async throws -> Prepared {
        if let current, Date() < expires { return current }
        if let inflight { return try await inflight.value }
        let job = Task<Prepared, Error> { try await loadFresh() }
        inflight = job
        defer { inflight = nil }
        let value = try await job.value
        current = value
        expires = Date().addingTimeInterval(1800)
        return value
    }

    func invalidate() {
        current = nil
        expires = .distantPast
    }

    private func loadFresh() async throws -> Prepared {
        var pageReq = try Transport.request("https://www.youtube.com/tv", agent: YouTube.tvAgent)
        pageReq.httpShouldHandleCookies = false
        pageReq.cachePolicy = .reloadIgnoringLocalCacheData
        let html = String(decoding: try await fetch(pageReq), as: UTF8.self)
        let extracted = Self.firstMatch(#""player_url":"(.*?)""#, in: html)?
            .replacingOccurrences(of: #"\/"#, with: "/")
            .replacingOccurrences(of: "-tcl", with: "") ?? ""
        guard extracted.matchesPattern(#"^/s/player/[A-Za-z0-9._-]+/[A-Za-z0-9._/-]+\.js$"#) else {
            throw VerbaError("未能读取 YouTube TV 播放器配置。")
        }
        if let cacheURL,
           let bytes = try? Data(contentsOf: cacheURL),
           let disk = try? JSONDecoder().decode(DiskEntry.self, from: bytes),
           disk.playerPath == extracted,
           let cached = try? Prepared(playerPath: disk.playerPath,
                                      signatureTimestamp: disk.signatureTimestamp,
                                      preprocessed: disk.preprocessed) {
            return cached
        }
        var jsReq = try Transport.request("https://www.youtube.com" + extracted, agent: YouTube.tvAgent)
        jsReq.httpShouldHandleCookies = false
        jsReq.cachePolicy = .reloadIgnoringLocalCacheData
        let source = String(decoding: try await fetch(jsReq), as: UTF8.self)
        guard let rawSTS = Self.firstMatch(#"signatureTimestamp:(\d+)"#, in: source),
              let sts = Int(rawSTS), sts > 0 else {
            throw VerbaError("未能识别播放器签名时间戳。")
        }
        let compiled = try Prepared(playerPath: extracted, signatureTimestamp: sts, playerSource: source)
        if let cacheURL,
           let encoded = try? JSONEncoder().encode(
               DiskEntry(playerPath: extracted, signatureTimestamp: sts, preprocessed: compiled.preprocessed)) {
            try? encoded.write(to: cacheURL, options: .atomic)
        }
        return compiled
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
