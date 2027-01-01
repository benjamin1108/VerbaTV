import Foundation

/// Immutable, synthetic UMP replies. No account, network, AVPlayer, or device runs.
private actor VerificationService {
    static let pending = Data([58, 2, 8, 2])
    static let required = Data([58, 2, 8, 3])
    static let accepted = Data([58, 2, 8, 1])
    private var replies: [Data]
    private(set) var count = 0
    private(set) var renewals = 0
    private(set) var carriedSession = false
    private(set) var replacedOnce = false

    init(_ responses: [Data]) { replies = responses }

    func respond(_ request: URLRequest) throws -> Data {
        count += 1
        guard !replies.isEmpty, let body = request.httpBody,
              request.value(forHTTPHeaderField: "Authorization") == nil,
              request.value(forHTTPHeaderField: "Cookie") == nil else { throw StreamFault.invalidHost }
        let parsed = try Fields(body)
        let session = try Fields(parsed.data[19] ?? Data())
        if session.data[3] == Data([7]) && session.data[5] != nil { carriedSession = true }
        if request.url?.path == "/renewed" && parsed.data[5] == Data([9]) && session.data[3] == nil &&
            session.data[5] == nil { replacedOnce = true }
        return replies.removeFirst()
    }

    func renew() -> PlaybackRenewal.Session {
        renewals += 1
        return .init(endpoint: URL(string: "https://fixture.googlevideo.com/renewed")!, configuration: Data([9]))
    }

    static func message(_ id: UInt8, _ payload: Data) -> Data {
        Data([id, UInt8(payload.count)]) + payload
    }

    static func fragment(_ tag: Int, _ seq: Int, _ bytes: Data) -> Data {
        let meta = field(1, tag) + field(3, tag) + field(8, seq == 0 ? 1 : 0) + field(9, seq)
        return message(20, meta) + message(21, Data([UInt8(tag)]) + bytes) + message(22, Data([UInt8(tag)]))
    }

    static var first: Data {
        let header = Data(count: 4) + Data("sidx".utf8) + Data(count: 8) + Data([0,0,0,1])
        let table = Data(count: 10) + Data([0,3])
        let sample = Data(count: 4) + Data([0,0,0,5]) + Data(count: 4)
        let index = header + table + sample + sample + sample
        return fragment(1, 0, index) + fragment(2, 0, index) + media(1)
    }

    static func media(_ sequence: Int) -> Data {
        fragment(1, sequence, Data([11])) + fragment(2, sequence, Data([22]))
    }
}

extension Checks {
    static func verification() async throws {
        typealias Source = VerificationService
        let video: JSON = ["itag": 1, "height": 720, "mimeType": "video/mp4; codecs=\"avc1.example\""]
        let audio: JSON = ["itag": 2, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""]
        let spec = StreamRequest(video: MediaTrack(video)!, audio: MediaTrack(audio)!, config: Data([1]))
        let endpoint = "https://fixture.googlevideo.com/session"
        func store(_ source: Source) -> SegmentStore {
            let renew = PlaybackRenewal { await source.renew() }
            return SegmentStore(spec: spec, url: endpoint, renewal: renew) { try await source.respond($0) }
        }
        func failed(_ operation: () async throws -> Void) async -> StreamFault? {
            do { try await operation() } catch { return error as? StreamFault }
            return nil
        }

        typealias Verdict = PlaybackVerification.Result
        let body = spec.encode(position: 99, cookie: Data([7]), context: field(5, Data([1])))
        let attached = StreamRequest.proofAttached(in: body)
        require(attached == false, "server context and playback cookie do not prove player verification")
        require(StreamRequest.proofAttached(in: Data([255])) == nil, "malformed request is not a missing proof")
        require([1, 2, 3].map { Verdict(status: $0, attached: attached) } == [.notRequired, .pendingMissing, .missing],
                "Android verification results with no attached proof")
        require([1, 2, 3].map { Verdict(status: $0, attached: true) } == [.ok, .pending, .invalid],
                "Android verification results when a proof is present")
        require(Verdict(status: 1, attached: nil) == .unknown, "do not infer attachment from OK")

        var policy = PlaybackVerification()
        func observe(_ status: Int?, media: Bool = false, initialization: Bool = false) -> PlaybackVerification.Decision {
            policy.complete(status: status, maximumRetries: nil, initialization: initialization,
                            hasMedia: media, canRenew: true, backoff: false)
        }
        require(observe(2, initialization: true) == .accept, "initialization never consumes a missing media turn")
        require(observe(nil) == .wait(milliseconds: 250), "pending survives absent status")
        require(observe(2, media: true) == .accept && policy.consecutiveEmpty == 0, "data resets the empty streak")
        require(observe(2) == .wait(milliseconds: 250), "first empty media response")
        require(observe(1) == .accept && !policy.pending, "OK clears the pending state")
        require(observe(2) == .wait(milliseconds: 250), "pending again after OK")
        require(observe(2, media: true) == .accept, "successful media interrupts the streak")
        require(observe(2) == .wait(milliseconds: 250), "a fresh streak has its own observations")
        require(observe(2) == .wait(milliseconds: 500), "two consecutive empty replies")
        require(observe(2) == .renew, "only the third consecutive empty reply authorizes one same-client renewal")
        require(observe(3) == .stop && policy.blocked, "explicit validation request blocks renewal")

        let first = Source.pending + Source.first
        let pending = Source.pending
        let required = Source.required
        let policyUpdate = Source.message(35, field(7, Data([7]))) +
            Source.message(57, field(1, 5) + field(2, 1) + field(3, Data([1])) + field(4, 1) + field(5, 1))
        let redirect = Source.message(43, field(1, endpoint + "?redirect=1"))
        let backoff = Source.message(35, field(4, 61_000))
        // A redirect isn't a media turn. Its verification policy still
        // constrains the destination, including a zero retry allowance.
        let noRetry = Source.message(58, field(1, 2) + field(2, 0))
        let unknown = Source.message(58, field(1, 0))
        for (name, policyReply, finalReply) in [("redirect", noRetry + redirect, pending),
                                                 ("unknown", noRetry + redirect, unknown),
                                                 ("same batch", redirect, noRetry + unknown)] {
            let blocked = Source([Source.first, policyReply, finalReply, Source.accepted + Source.media(2)])
            let stream = store(blocked)
            try await stream.prepare()
            let fault = await failed { _ = try await stream.deliver("1-2.m4s") }
            require(fault == .verificationPending, "zero verification budget survives " + name)
            require(await blocked.count == 3, "no extra read after " + name)
            await stream.stop()
        }
        print("PASS redirect and unknown status preserve server verification limits")

        let throttle = Source([redirect + policyUpdate, first + backoff])
        let slow = store(throttle)
        try await slow.prepare()
        require(await throttle.carriedSession, "policy update and redirect in the same batch")
        require(await slow.waitingForServer, "backoff applies to next read")
        require(try await slow.deliver("1-1.m4s") == Data([11]), "backoff does not discard media")
        let waiter = Task { try await slow.deliver("1-2.m4s") }
        await slow.stop()
        do { _ = try await waiter.value; fatalError("stopped task delivered a segment") } catch is CancellationError {}
        require(await throttle.count == 2, "cancelled server pause cannot start another request")

        let service = Source([first + policyUpdate, pending, pending, pending,
                              Source.accepted + Source.media(2), pending])
        let player = store(service)
        try await player.prepare()
        async let sound = player.deliver("2-2.m4s")
        async let picture = player.deliver("1-2.m4s")
        let pair = try await (picture, sound)
        require(pair.0 == Data([11]) && pair.1 == Data([22]), "coalesced delivery after pending renewal")
        require(await service.renewals == 1, "one shared renewal")
        require(await service.replacedOnce, "new config, no previous session data")
        let switchID = UUID()
        guard let grant = await player.beginHandoff(switchID) else { fatalError("handoff after renewal") }
        require(grant.endpoint.path == "/renewed" && grant.binding(spec)?.config == Data([9]),
                "quality handoff takes the current endpoint and configuration together")
        require(await player.acceptsHandoff(switchID, session: grant), "current offer can be committed")
        let stale = PlaybackRenewal.Session(endpoint: URL(string: endpoint)!, configuration: spec.config)
        require(await !player.acceptsHandoff(switchID, session: stale), "stale offer cannot replace current playback")
        var removedVideo = grant
        removedVideo.videoFormats = []
        require(removedVideo.binding(spec) == nil, "removed format is not replayed after renewal")
        await player.endHandoff(switchID)
        require(await !player.acceptsHandoff(switchID, session: grant), "no commit after the switch ends")
        let declinedID = UUID()
        require(await player.beginHandoff(declinedID) != nil, "acquire handoff for refusal test")
        await player.declineHandoff(declinedID)
        await player.endHandoff(declinedID)
        require(await player.beginHandoff(UUID()) == nil, "no repeated automatic switch after a refusal")
        print("PASS quality handoff stays on the renewed media session and stops on refusal")
        require(try await player.deliver("2-1.m4s") == Data([22]), "compatible buffered data retained")
        let again = await failed { _ = try await player.deliver("2-3.m4s") }
        require(again == .verificationPending, "no endless session refresh")
        require(await service.count == 6, "one request after renewed delivery")
        await player.stop()
        print("PASS pending media, paced renewal, dual-track coalescing, backoff and redirect isolation")

        for (last, expected) in [(required, StreamFault.refused), (Data([46,0]) + required, .refused),
                                 (pending + backoff, .verificationPending),
                                 (Source.message(58, field(1, 2) + field(2, 0)), .verificationPending)] {
            let blocked = Source([first, last])
            let failedStore = store(blocked)
            try await failedStore.prepare()
            for id in ["1-2.m4s", "2-2.m4s", "1-3.m4s"] {
                let result = await failed { _ = try await failedStore.deliver(id) }
                require(result == expected, "keep service verdict on all future delivery requests")
            }
            require(await blocked.count == 2, "no probing after denial or retry limit")
            require(await blocked.renewals == 0, "never renew on explicit verification or backoff")
            await failedStore.stop()
        }
        let seek = Source([first, required, Source.media(2)])
        let seeking = store(seek)
        try await seeking.prepare()
        let denied = await failed { try await seeking.prepareChapter(at: 12) }
        require(denied == .refused, "chapter must not be committed")
        require(try await seeking.deliver("1-2.m4s") == Data([11]), "unaffected position remains available")
        require(await seek.renewals == 0, "chapter lookahead cannot renew the session")
        await seeking.stop()

        // A look-ahead has no right to renew a pending session. Neither
        // should it consume the foreground player's chance to receive media.
        for allowed in [true, false] {
            let wait = allowed ? pending : Source.message(58, field(1, 2) + field(2, 0))
            let source = Source([first, wait, Source.accepted + Source.media(2)])
            let player = store(source)
            try await player.prepare()
            for _ in 0..<2 {
                let skipped = await failed { try await player.prepareChapter(at: 6) }
                require(skipped == .verificationPending, "no repeated speculative requests")
            }
            require(await source.count == 2, "pending lookahead is isolated")
            let data = try? await player.deliver("1-2.m4s")
            require(allowed ? data == Data([11]) : data == nil,
                    "ordinary delivery can consume a pending range only with a remaining budget")
            require(await source.count == (allowed ? 3 : 2), "no probe when pending carries zero retries")
            require(await source.renewals == 0, "no premature renewal for a speculative miss")
            await player.stop()
        }
        let limited = Source([first, Source.message(58, field(1, 2) + field(2, 1)), pending])
        let restricted = store(limited)
        try await restricted.prepare()
        _ = await failed { try await restricted.prepareChapter(at: 6) }
        let stopped = await failed { _ = try await restricted.deliver("1-2.m4s") }
        require(stopped == .verificationPending, "remaining attempt is charged to foreground demand")
        require(await limited.count == 3, "one permitted read, no extra renewal")
        await restricted.stop()
        print("PASS pending chapter does not permanently withhold authorized foreground media")

        func candidate(_ audioRow: JSON, live: Bool = false) throws -> Movie {
            let values: JSON = ["adaptiveFormats": [video, audioRow], "serverAbrStreamingUrl": endpoint]
            let config = ["videoPlaybackUstreamerConfig": "CQ=="]
            let details: JSON = ["videoId": "example", "lengthSeconds": "15", "isLive": live]
            return try Movie(["playabilityStatus": ["status": "OK"], "streamingData": values,
                              "videoDetails": details, "playerConfig": ["mediaCommonConfig": ["mediaUstreamerRequestConfig": config]]])
        }
        let next = try candidate(audio)
        require(next.compatibleSession(videoID: "example", duration: "15", spec: spec) != nil, "same content and tracks")
        require(next.compatibleSession(videoID: "other", duration: "15", spec: spec) == nil, "different content rejected")
        require(next.compatibleSession(videoID: "example", duration: "16", spec: spec) == nil, "changed duration rejected")
        let language = try candidate(audio.merging(["audioTrack": ["id": "other"]]) { _, b in b })
        require(language.compatibleSession(videoID: "example", duration: "15", spec: spec) == nil, "changed audio rejected")
        let live = try candidate(audio, live: true)
        require(live.renewal(for: spec, service: YouTube()) == nil, "no VOD policy on live")
        print("PASS isolated VOD session constraints, chapter denial, retry limit and unchanged media identity")
    }
}
