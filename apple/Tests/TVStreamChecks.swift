import Foundation

// No network, account or real media. The actor injects a synthetic 3-fragment
// response for each track. Every miss after the scripted response is observable.
private actor TVSegmentSource {
    private let failure: Data?
    private let http: Int?
    private(set) var count = 0

    init(_ failure: Data? = nil, http: Int? = nil) {
        self.failure = failure
        self.http = http
    }

    static func part(_ track: Int, _ index: Int, _ data: Data) -> Data {
        let meta = field(1, track) + field(3, track) + field(8, index == 0 ? 1 : 0) + field(9, index)
        let header = Data([20, UInt8(meta.count)]) + meta
        let content = Data([21, UInt8(data.count + 1), UInt8(track)]) + data
        return header + content + Data([22, 1, UInt8(track)])
    }

    func next() throws -> Data {
        count += 1
        if count == 1 {
            let index = Data(count: 4) + Data("sidx".utf8) + Data(count: 8)
                + Data([0, 0, 0, 1]) + Data(count: 10) + Data([0, 3])
            let segment = Data(count: 4) + Data([0, 0, 0, 5]) + Data(count: 4)
            let box = index + segment + segment + segment
            return Self.part(1, 0, box) + Self.part(2, 0, box)
                + Self.part(1, 1, Data([11])) + Self.part(2, 1, Data([21]))
        }
        if count == 2 {
            if let http { throw HTTPFailure(status: http) }
            if let failure { return failure }
        }
        return Self.part(1, 2, Data([12])) + Self.part(2, 2, Data([22]))
    }
}

private actor TVPendingIndex {
    private(set) var count = 0
    func next() -> Data {
        count += 1
        let index = Data(count: 4) + Data("sidx".utf8) + Data(count: 8) +
            Data([0, 0, 0, 1]) + Data(count: 10) + Data([0, 1])
        let box = index + Data(count: 4) + Data([0, 0, 0, 5]) + Data(count: 4)
        return Data([58, 2, 8, 2]) + TVSegmentSource.part(1, 0, box) + TVSegmentSource.part(2, 0, box)
    }
}

extension Checks {
    static func tvStreamFaults() async throws {
        let video = MediaTrack(["itag": 1, "height": 720, "mimeType": "video/mp4; codecs=\"avc1.test\""])!
        let audio = MediaTrack(["itag": 2, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""])!
        let spec = StreamRequest(video: video, audio: audio, config: Data())
        let required = Data([58, 2, 8, 3])
        let pending = Data([58, 2, 8, 2])
        let packet = field(3, field(1, 503))
        let generic = Data([44, UInt8(packet.count)]) + packet

        func store(_ source: TVSegmentSource) -> SegmentStore {
            SegmentStore(spec: spec, url: "https://fixture.googlevideo.com/test?s=0") { _ in
                try await source.next()
            }
        }
        func cause(_ operation: () async throws -> Void) async -> Error? {
            do { try await operation(); return nil }
            catch { return error }
        }

        let genericError = await cause { _ = try StreamResponse(generic) }
        require(genericError as? StreamFault == .sabrError, "44 is a protocol error, not an account or client denial")
        let verification = await cause { _ = try StreamResponse(required) }
        require(verification as? StreamFault == .refused && verification?.localizedDescription.contains("权限") == false,
                "58 status 3 means client verification, not account permissions")
        let waiting = await cause { _ = try StreamResponse(pending) }
        require(waiting as? StreamFault == .verificationPending, "pending without media is distinct from denial")
        let early = try StreamResponse(pending + TVSegmentSource.part(1, 1, Data([11])))
        require(early.parts.count == 1, "pending with usable media must be preserved")
        let indexes = pending + TVSegmentSource.part(1, 0, Data([1])) + TVSegmentSource.part(2, 0, Data([2]))
        let indexParts = try? StreamResponse(indexes)
        require(indexParts?.parts.count == 2, "pending must not discard valid track headers")
        func servicePacket(_ type: String) -> Data {
            let payload = field(1, type) + field(2, 2)
            return Data([44, UInt8(payload.count)]) + payload
        }
        for (name, kind) in [("sabr.malformed_config", StreamFault.invalidConfig),
                             ("sabr.no_available_formats", .missing), ("sabr.no_video_selected", .missing),
                             ("sabr.other", .sabrError), ("sabr.malformed_config_extra", .sabrError)] {
            let result = await cause { _ = try StreamResponse(servicePacket(name)) }
            require(result as? StreamFault == kind, "allowlist protocol types and never infer expiry from action")
        }
        for first in [servicePacket("sabr.malformed_config"), generic, Data([46, 0])] {
            let result = await cause { _ = try StreamResponse(first + required) }
            require(result as? StreamFault == .refused, "verification overrides reload or protocol errors")
        }
        let expired = await cause { _ = try StreamResponse(Data([46, 0])) }
        require(expired as? StreamFault == .expired, "response reload is not a rejection")
        let truncated = await cause { _ = try StreamResponse(Data([58, 2, 8])) }
        require(truncated as? StreamFault == .truncated, "malformed framing is not denial")

        for response in [generic, required] {
            let source = TVSegmentSource(response)
            let media = store(source)
            try await media.prepare()
            let expected: StreamFault = response == generic ? .sabrError : .refused
            let preflight = await cause { try await media.prepareChapter(at: 12) }
            require(preflight as? StreamFault == expected, "chapter retains typed error")
            require(await media.deliveryFailure(at: 12) == nil, "speculative failure alone must not fail AVPlayer")
            for part in ["1-3.m4s", "2-3.m4s", "1-3.m4s"] {
                let error = await cause { _ = try await media.deliver(part) }
                require(error as? StreamFault == expected, "duplicate delivery retains original error")
            }
            require(await source.count == 2, "do not fetch rejected chapter twice")
            require(await media.deliveryDenied == false, "re-reading rejected chapter must not poison unrelated fragments")
            require(await media.deliveryFailure(at: 12) as? StreamFault == expected, "identify the failing range")
            require(await media.deliveryFailure(at: 6) == nil, "a different clock position is not the failing range")
            let next = try? await media.deliver("1-2.m4s")
            require(next == Data([12]), "playback advances after rejected chapter was re-requested")
            await media.stop()
        }

        for status in [0, 401, 403] {
            let source = TVSegmentSource(required, http: status == 0 ? nil : status)
            let media = store(source)
            try await media.prepare()
            for part in ["1-2.m4s", "2-2.m4s", "1-3.m4s"] {
                let error = await cause { _ = try await media.deliver(part) }
                require(status == 0 ? error as? StreamFault == .refused : (error as? HTTPFailure)?.status == status,
                        "foreground verification or HTTP authorization stops further requests")
            }
            require(await source.count == 2, "no repeated session denial")
            require(try await media.deliver("1-1.m4s") == Data([11]), "keep valid cached media")
            await media.stop()
        }

        for response in [required, pending, servicePacket("sabr.malformed_config")] {
            let source = TVSegmentSource(response)
            let media = store(source)
            try await media.prepare()
            async let picture = try? media.deliver("1-2.m4s")
            async let sound = try? media.deliver("2-2.m4s")
            let pair = await (picture, sound)
            require(pair.0 == nil && pair.1 == nil, "concurrent tracks see the same session outcome")
            require(await source.count == 2, "single request when fetching concurrent tracks")
            await media.stop()
        }

        let source = TVSegmentSource(generic)
        let media = store(source)
        try await media.prepare()
        let read = await cause { _ = try await media.deliver("1-3.m4s") }
        require(read as? StreamFault == .sabrError, "delivery 44 stays a protocol error")
        require(await media.deliveryDenied == false, "44 does not block the session")
        let other = try? await media.deliver("1-2.m4s")
        require(other == Data([12]), "44 is not a denial of unrelated fragments")
        await media.stop()
        let headers = TVPendingIndex()
        let indexed = SegmentStore(spec: spec, url: "https://fixture.googlevideo.com/test?s=0") { _ in
            await headers.next()
        }
        try await indexed.prepare()
        require(try await indexed.deliver("1.m3u8").string.contains("1-1.m4s"), "initialize while verification is pending")
        let noMedia = await cause { _ = try await indexed.deliver("1-1.m4s") }
        require(noMedia as? StreamFault == .verificationPending, "repeated index without media stays pending")
        let noAudio = await cause { _ = try await indexed.deliver("2-1.m4s") }
        require(noAudio as? StreamFault == .verificationPending, "pending applies to both tracks")
        require(await headers.count == 2, "do not retry index-only responses at alternate offsets")
        await indexed.stop()

        for status in [429, 503] {
            let source = TVSegmentSource(http: status)
            let media = store(source)
            try await media.prepare()
            for _ in 0..<3 {
                let problem = await cause { _ = try await media.deliver("1-3.m4s") }
                require((problem as? HTTPFailure)?.status == status, "HTTP classification is stable during backoff")
            }
            require(await source.count == 2, "do not repeat throttled requests")
            require(try await media.deliver("1-1.m4s") == Data([11]), "cached fragment remains available during backoff")
            if status == 503 {
                require(try await media.deliver("2-2.m4s") == Data([22]), "temporary service failure stays range-scoped")
            }
            await media.stop()
        }
        print("PASS TV SABR faults, session limits and chapter isolation across AVPlayer delivery")
    }
}
