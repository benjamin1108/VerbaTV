import Foundation

/// No endpoint leaves this session. Split one JSON row across multiple server-sent events.
private final class SubtitleResponses: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var total = 0
    static var requests: Int { lock.withLock { total } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let n = Self.lock.withLock { Self.total += 1; return Self.total }
        let url = request.url!
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"text/event-stream"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        let gemini = url.absoluteString.contains("streamGenerateContent?alt=sse")
        let parts = n == 2 ? [#"{"cues":[[0,0,"="],"#, #"[1,1,"校对"]]}"#] : [#"{"cues":[[0,"这"#, #"里"],[1,"第二句"]]}"#]
        for part in parts {
            let event: JSON = gemini ? ["candidates":[["content":["parts":[["text":part]]]]]]
                                     : ["choices":[["delta":["content":part]]]]
            let line = "data: " + (try! event.data().string) + "\n\n"
            client?.urlProtocol(self, didLoad: Data(line.utf8))
        }
        client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension Checks {
    @MainActor static func captionTransport() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SubtitleResponses.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); TranslationQueue.shared.reset() }
        let track = [Cue(0,1900,"Here."), Cue(2000,3800,"Next.")]
        let video = UUID().uuidString
        var profile = Profile(owner: UUID().uuidString)
        profile.key = "test-only"
        profile.model = "fixture"
        let log = Journal(video, "en/asr", profile, track, review: false)
        let review = Journal(video, "en/asr", profile, track, review: true)
        defer { for file in [log, review] { try? FileManager.default.removeItem(at: file.url) } }
        func waitFor(_ test: () -> Bool) async throws {
            for _ in 0..<250 {
                if test() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            fatalError("fixture stream timeout")
        }
        let off = CaptionClock(track, session: session)
        await off.begin(video, kind: "en/asr", p: profile)
        _ = off.read(0)
        try await waitFor { off.debugInfo().detail == "全片初翻完成" && FileManager.default.fileExists(atPath: log.url.path) }
        require(off.read(2000).1 == "第二句" && off.debugInfo().progress == "已翻译 2/2 条　仅初翻", "draft-only delivery")
        require(SubtitleResponses.requests == 1 && TranslationQueue.shared.jobs.isEmpty, "no proof requests or jobs")
        off.leave()
        profile.reviewEnabled = true
        let on = CaptionClock(track, session: session)
        await on.begin(video, kind: "en/asr", p: profile)
        try await waitFor { TranslationQueue.shared.jobs.first?.journal != nil }
        TranslationQueue.shared.jobs[0].ready = .distantPast
        try await waitFor { on.debugInfo().detail == "全片精校完成" && FileManager.default.fileExists(atPath: review.url.path) }
        require(on.read(2000).1 == "校对" && SubtitleResponses.requests == 2, "proof only on opt-in")
        on.leave()
        profile.reviewEnabled = false
        let replay = CaptionClock(track, session: session)
        await replay.begin(video, kind: "en/asr", p: profile)
        require(replay.read(2000).1 == "第二句" && SubtitleResponses.requests == 2, "ignore warm proof when disabled")
        replay.leave()
        profile.provider = .gemini
        profile.key = "test-only"
        profile.model = "gemini-fixture"
        let batch = TranslationBatch(cues: track, first: 0, count: 2, review: false)
        let other = try await batch.translate(profile, session: session) { _,_ in }
        require(other.compactMap { $0?.text } == ["这里","第二句"], "Gemini SSE transcript")
        print("PASS mock URLSession SSE for both providers, cold off, opt-in, warm off and request counts 1/2/2")
    }
}
