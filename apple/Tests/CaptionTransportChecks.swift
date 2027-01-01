import Foundation

/// No endpoint leaves this session. Exercises 0.3.14 SSE streaming draft + sparse whole-track CaptionPatch.
private final class SubtitleResponses: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var total = 0
    static var requests: Int { lock.withLock { total } }
    static func resetCount() { lock.withLock { total = 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private static func readBody(_ request: URLRequest) -> String {
        if let data = request.httpBody { return data.string }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var out = Data()
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buf.deallocate() }
        while stream.hasBytesAvailable {
            let n = stream.read(buf, maxLength: 4096)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out.string
    }

    private static func extractVersion(_ text: String) -> String {
        let pattern = #"version:\s*([0-9a-f]{12})|终审版本\s+([0-9a-f]{12})"#
        let ns = text as NSString
        guard let exp = try? NSRegularExpression(pattern: pattern),
              let hit = exp.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return ""
        }
        if hit.range(at: 1).location != NSNotFound { return ns.substring(with: hit.range(at: 1)) }
        if hit.range(at: 2).location != NSNotFound { return ns.substring(with: hit.range(at: 2)) }
        return ""
    }

    override func startLoading() {
        _ = Self.lock.withLock { Self.total += 1; return Self.total }
        let url = request.url!
        let bodyText = Self.readBody(request)
        let bodyJson = Data(bodyText.utf8).json
        let gemini = url.absoluteString.contains("streamGenerateContent?alt=sse")
        let userText: String
        let sysText: String
        if gemini {
            userText = ((bodyJson["contents"] as? [JSON])?.first?["parts"] as? [JSON])?.first?.str("text") ?? ""
            sysText = (bodyJson.object("systemInstruction")["parts"] as? [JSON])?.first?.str("text") ?? ""
        } else {
            let msgs = bodyJson["messages"] as? [JSON] ?? []
            sysText = msgs.first?.str("content") ?? ""
            userText = msgs.last?.str("content") ?? ""
        }

        let ver = Self.extractVersion(userText)
        let parts: [String]
        if sysText == CaptionRepairs.audit {
            parts = [#"{"version":""# + ver + #"","issues":[[1,"meaning"]]}"#]
        } else if sysText == CaptionRepairs.correct {
            parts = [#"{"version":""# + ver + #"","replacements":[[1,"校"# , #"对"]]}"#]
        } else if sysText == CaptionChoices.check {
            parts = [#"{"version":""# + ver + #"","choices":[[0,"use"]]}"#]
        } else if userText.contains("Checklist [ID,end words]:") {
            parts = [#"{"cues":[[0,"Here.","这"#, #"里"],[1,"Next.","第二句"]]}"#]
        } else {
            parts = [#"{"cues":[[0,"这"#, #"里"],[1,"第二句"]]}"#]
        }

        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                   headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        for (idx, part) in parts.enumerated() {
            let lastChunk = idx == parts.count - 1
            let event: JSON
            if gemini {
                var cand: JSON = ["content": ["parts": [["text": part]]]]
                if lastChunk { cand["finishReason"] = "STOP" }
                event = ["candidates": [cand]]
            } else {
                var choice: JSON = ["delta": ["content": part]]
                if lastChunk { choice["finish_reason"] = "stop" }
                event = ["choices": [choice]]
            }
            let line = "data: " + (try! event.data().string) + "\n\n"
            client?.urlProtocol(self, didLoad: Data(line.utf8))
        }
        client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension Checks {
    @MainActor static func captionTransport() async throws {
        SubtitleResponses.resetCount()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SubtitleResponses.self]
        let session = URLSession(configuration: config)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("verba-transport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            session.invalidateAndCancel()
            TranslationQueue.shared.reset()
            try? FileManager.default.removeItem(at: dir)
        }
        let track = [Cue(0, 1900, "Here."), Cue(2000, 3800, "Next.")]
        let video = UUID().uuidString
        var profile = Profile(owner: UUID().uuidString)
        profile.key = "test-only"
        profile.model = "fixture"
        let draftLog = DraftJournal(video, "en/asr", profile, track, directory: dir)
        func waitFor(_ test: () -> Bool) async throws {
            for _ in 0..<250 {
                if test() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            fatalError("fixture stream timeout")
        }
        let off = CaptionClock(track, session: session, cacheDirectory: dir)
        await off.begin(video, kind: "en/asr", p: profile)
        _ = off.read(0)
        try await waitFor {
            off.debugInfo().detail == "全片初翻完成" && FileManager.default.fileExists(atPath: draftLog.url.path)
        }
        require(off.read(2000).1 == "第二句" && off.debugInfo().progress == "已翻译 2/2 条　仅初翻", "draft-only delivery")
        require(SubtitleResponses.requests == 1 && TranslationQueue.shared.queuedCount == 0, "no patch requests when off")
        off.leave()

        profile.reviewEnabled = true
        let on = CaptionClock(track, session: session, cacheDirectory: dir)
        await on.begin(video, kind: "en/asr", p: profile)
        _ = on.read(0)
        try await waitFor { on.debugInfo().detail == "全片精校完成" }
        require(on.read(2000).1 == "校对" && SubtitleResponses.requests == 4,
                "warm draft reused + 3-step sparse patch (audit, correct, choices)")
        on.leave()

        // Re-opening with reviewEnabled = true hits warm PatchStore with 0 extra network requests!
        let warmReview = CaptionClock(track, session: session, cacheDirectory: dir)
        await warmReview.begin(video, kind: "en/asr", p: profile)
        require(warmReview.read(2000).1 == "校对" && SubtitleResponses.requests == 4, "warm patch store hit")
        warmReview.leave()

        profile.reviewEnabled = false
        let replay = CaptionClock(track, session: session, cacheDirectory: dir)
        await replay.begin(video, kind: "en/asr", p: profile)
        require(replay.read(2000).1 == "第二句" && SubtitleResponses.requests == 4, "ignore warm patch when disabled")
        replay.leave()

        profile.provider = .gemini
        profile.key = "test-only"
        profile.model = "gemini-fixture"
        let svc = CaptionService(cues: track, recovering: false)
        var got = [Int: String]()
        try await svc.streamDrafts(profile, source: "Full transcript", targets: IndexSet([0, 1]), first: 0, session: session) { id, text in
            got[id] = text
        }
        require([got[0], got[1]] == ["这里", "第二句"], "Gemini SSE anchored draft transcript")
        print("PASS mock URLSession SSE for both providers, cold off, 0.3.14 sparse patch, warm cache and opt-out")
    }
}
