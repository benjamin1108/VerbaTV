import Foundation

/// Milliseconds mirror the two observed request boundaries. The contents are
/// entirely synthetic, including the status packets, indexes and track IDs.
private actor ContinuitySource {
    static let pending = Data([58, 2, 8, 2])
    static let accepted = Data([58, 2, 8, 1])
    static let denied = Data([58, 2, 8, 3])
    private var replies: [Data]
    private let blocked: Int?
    private let refusalOnCancel: Int?
    private(set) var cancelled = 0
    private(set) var positions = [Int]()
    private(set) var selectedWithoutRanges = false

    init(_ replies: [Data], blocked: Int? = nil, refusalOnCancel: Int? = nil) {
        self.refusalOnCancel = refusalOnCancel
        self.replies = replies
        self.blocked = blocked
    }

    static func part(_ tag: Int, _ sequence: Int, _ data: Data, nested: Bool = false) -> Data {
        let format = nested ? field(13, field(1, tag)) : field(3, tag)
        let header = field(1, tag) + format + field(8, sequence == 0 ? 1 : 0) + field(9, sequence)
        let bytes = Data([20, UInt8(header.count)]) + header
        let payload = Data([21, UInt8(data.count + 1), UInt8(tag)]) + data
        return bytes + payload + Data([22, 1, UInt8(tag)])
    }

    static func media(_ tag: Int, _ seq: Int) -> Data {
        part(tag, seq, Data([UInt8(tag * 10 + seq)]))
    }

    static func initial() -> Data {
        func index(_ durations: [UInt32]) -> Data {
            var data = Data(count: 4) + Data("sidx".utf8) + Data(count: 8)
            data += Data([0,0,3,232]) + Data(count: 10) + Data([0,UInt8(durations.count)])
            for n in durations {
                data += Data(count: 4) + withUnsafeBytes(of: n.bigEndian) { Data($0) } + Data(count: 4)
            }
            return data
        }
        let video = index([10_000,54_631,5_005,127_727,5_005,5_005])
        let audio = index([9_990,50_010,10_000,125_000,10_000,2_373])
        return part(1, 0, video) + part(2, 0, audio) + media(1, 1) + media(2, 1)
    }

    nonisolated func store() -> SegmentStore {
        let video = MediaTrack(["itag": 1, "height": 1080, "mimeType": "video/mp4; codecs=\"avc1.test\""])!
        let audio = MediaTrack(["itag": 2, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""])!
        let spec = StreamRequest(video: video, audio: audio, config: Data([1]))
        return SegmentStore(spec: spec, url: "https://fixture.googlevideo.com/stream") {
            try await self.reply($0)
        }
    }

    private func reply(_ request: URLRequest) async throws -> Data {
        let wire = try Fields(request.httpBody ?? Data())
        let state = try Fields(wire.data[1] ?? Data())
        if wire.data[2] != nil && wire.data[3] == nil { selectedWithoutRanges = true }
        positions.append(state.number[28] ?? -1)
        guard !replies.isEmpty else { throw StreamFault.missing }
        let reply = replies.removeFirst()
        if positions.count == blocked {
            do { try await Task.sleep(for: .milliseconds(450)) }
            catch {
                cancelled += 1
                // Model a real HTTP response captured by RangeSession before
                // its completion callback runs on a cancelled reader.
                if let status = refusalOnCancel { throw HTTPFailure(status: status) }
                throw error
            }
        }
        return reply
    }

    func waitForFetch() async throws {
        for _ in 0..<500 {
            if positions.count > 1 { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw URLError(.timedOut)
    }
}

extension Checks {
    static func cancellationWithDenial() async throws {
        typealias S = ContinuitySource
        for status in [403, 401] {
            let initial = S.pending + S.initial()
            let unexpected = S.media(1, 2) + S.media(2, 2) + S.media(2, 3)
            let source = S([initial, Data(), unexpected], blocked: 2, refusalOnCancel: status)
            let store = source.store()
            try await store.prepare()
            let obsolete = Task { try await store.prepareChapter(at: 11) }
            try await source.waitForFetch()
            obsolete.cancel()
            do { try await obsolete.value; throw VerbaError("obsolete seek committed") }
            catch is CancellationError {}
            let received: Int?
            do { _ = try await store.deliver("1-2.m4s"); received = nil }
            catch let failure as HTTPFailure { received = failure.status }
            let count = await source.positions.count
            await store.stop()
            guard received == status, count == 2 else {
                throw VerbaError("Cancelled seek lost HTTP \(status), requests including init = \(count)")
            }
        }
        print("PASS cancelled seek retains a received 401/403 without reloading the refused fragment")
    }

    static func continuity() async throws {
        typealias S = ContinuitySource
        let first = S.pending + S.initial()
        let second = S.pending + S.media(1, 2) + S.media(2, 2) + S.media(2, 3)
        let linear = S([first, second, S.denied])
        let player = linear.store()
        try await player.prepare()
        try await player.prepareChapter(at: 9.995)
        require(try await player.deliver("2-2.m4s") == Data([22]), "unequal clocks use audio 2 with video 1")
        do { _ = try await player.deliver("1-3.m4s"); fatalError("accepted denied continuation") }
        catch StreamFault.refused {}
        let times = await linear.positions
        require(times.count == 3 && abs(times[2] - 64_681) <= 1, "linear decline after usable pending media")
        require(await player.deliveryFailure(at: 64.542) as? StreamFault == .refused, "keep explicit verdict")
        await player.stop()

        let distant = S([first, S.denied, second])
        let jumping = distant.store()
        try await jumping.prepare()
        do { try await jumping.prepareChapter(at: 198); fatalError("accepted denied chapter") }
        catch StreamFault.refused {}
        let requests = await distant.positions
        require(requests.count == 2 && abs(requests[1] - 197_413) <= 1, "separate chapter boundary")
        require(await distant.selectedWithoutRanges, "selected formats survive an empty target buffer")
        require(try await jumping.deliver("1-2.m4s") == Data([12]), "chapter refusal preserves original span")
        await jumping.stop()
        print("PASS synthetic pending to required at 64.681 and 197.413, selected tracks on a cold seek")

        let stalled = S([first, second, S.denied])
        let edge = stalled.store()
        try await edge.prepare()
        _ = try await edge.deliver("1-2.m4s")
        do { try await edge.prepareChapter(at: 65); fatalError("accepted denied edge") }
        catch StreamFault.refused {}
        require(await edge.deliveryFailure(at: 64.542) == nil, "no failure on a speculative miss")
        _ = try? await edge.deliver("1-3.m4s")
        require(await edge.deliveryFailure(at: 64.542) as? StreamFault == .refused,
                "AVPlayer can stall just before the denied fragment, never restart as a generic timeout")
        require(await edge.deliveryFailure(at: 54) == nil, "do not blame an unrelated position")
        require(await stalled.positions.count == 3, "never re-fetch a refused chapter")
        await edge.stop()

        let blocked = S([first, S.denied, second], blocked: 2)
        let store = blocked.store()
        try await store.prepare()
        let old = Task { try await store.prepareChapter(at: 198) }
        try await blocked.waitForFetch()
        old.cancel()
        do { try await old.value; fatalError("committed obsolete chapter") }
        catch is CancellationError {}
        require(await blocked.cancelled == 1, "release cancelled SABR seek transport")
        require(try await store.deliver("2-2.m4s") == Data([22]), "current media survives a cancelled seek")
        await store.stop()

        try await cancellationWithDenial()
        let shared = S([first, second], blocked: 2)
        let coalesced = shared.store()
        try await coalesced.prepare()
        let speculative = Task { try await coalesced.prepareChapter(at: 11) }
        try await shared.waitForFetch()
        async let actual = coalesced.deliver("1-2.m4s")
        try await Task.sleep(for: .milliseconds(50))
        speculative.cancel()
        do { try await speculative.value; fatalError("cancelled seek won") } catch is CancellationError {}
        let bytes = try await actual
        let count = await shared.positions.count
        let cancellations = await shared.cancelled
        require(bytes == Data([12]) && count == 2 && cancellations == 0, "player keeps shared transfer")
        await coalesced.stop()

        let nested = S.part(1, 2, Data([12]), nested: true)
        require(StreamResponse.mediaByteCount(in: S.denied) == 0, "control-only envelope")
        require(StreamResponse.mediaByteCount(in: nested + S.denied + nested) == 2,
                "count payload on both sides of a refusal, not header IDs")
        require(StreamResponse.mediaByteCount(in: S.denied + Data([21, 8, 1])) == nil,
                "ambiguous refusal payload remains unknown")
        do { _ = try StreamResponse(S.denied + nested); fatalError("used denied bytes") }
        catch StreamFault.refused {}
        let media = try StreamResponse(nested)
        require(media.parts.first?.track == 1, "honor nested media format IDs")
        let invalid = field(1, 1) + field(3, 1) + field(13, field(1, 2)) + field(9, 1)
        let mismatch = Data([20, UInt8(invalid.count)]) + invalid
        do { _ = try StreamResponse(mismatch); fatalError("crossed media identities") } catch StreamFault.truncated {}
        do { _ = try StreamResponse(mismatch + S.denied); fatalError("missed denial") } catch StreamFault.refused {}
        print("PASS exact denial at the previous decode edge, cancelled SABR seek and nested track metadata")
    }

    static func resumeAndRefill() async throws {
        typealias S = ContinuitySource
        let first = S.pending + S.initial()
        let recovered = S([first, S.pending + S.media(1, 5), S.pending + S.media(2, 5)])
        let resume = recovered.store()
        try await resume.prepare(resume: 198)
        let picture = try await resume.deliver("1-5.m4s")
        let sound = try await resume.deliver("2-5.m4s")
        let count = await recovered.positions.count
        require(picture == Data([15]) && sound == Data([25]) && count == 3,
                "resume waits for both distinct track intervals and reuses them")
        await resume.stop()
        let rejected = S([first, S.denied])
        let refused = rejected.store()
        do { try await refused.prepare(resume: 198); fatalError("attached a denied bookmark") }
        catch StreamFault.refused {}
        require(await rejected.positions.count == 2, "no fallback or retry on refused resume")
        await refused.stop()
        print("PASS dual-track resume preflight, one-track responses and refused bookmark isolation")

        let verified = S.accepted + S.initial()
        let second = S.accepted + S.media(1, 2) + S.media(2, 2)
        let ready = S([verified, second])
        let store = ready.store()
        try await store.prepare()
        let shorter = await store.updateBuffer(position: 1, loaded: 2, active: true)
        require(abs(shorter - 8.99) < 0.001, "shorter track determines reserve")
        try await ready.waitForFetch()
        let next = try await store.deliver("2-2.m4s")
        let filled = await store.updateBuffer(position: 1, loaded: 2, active: true)
        require(next == Data([22]) && abs(filled - 59) < 0.001, "prefetch refills the first gap")
        require(await ready.positions == [0, 10_040], "the earlier audio edge, not the video sequence")
        await store.stop()
        for packet in [first, S.initial(), verified + Data([35, 2, 32, 100])] {
            let noFill = S([packet, second])
            let player = noFill.store()
            try await player.prepare()
            await player.updateBuffer(position: 1, loaded: 0, active: true)
            try await Task.sleep(for: .milliseconds(20))
            require(await noFill.positions.count == 1, "no speculative transfer on pending, unknown or backoff")
            await player.stop()
        }
        let pause = S([verified, second], blocked: 2)
        let paused = pause.store()
        try await paused.prepare()
        await paused.updateBuffer(position: 1, loaded: 0, active: true)
        try await pause.waitForFetch()
        await paused.updateBuffer(position: 1, loaded: 0, active: false)
        for _ in 0..<100 {
            if await pause.cancelled > 0 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        require(await pause.cancelled == 1, "pause cancels speculative traffic")
        await paused.stop()
        let rejectedFill = S([verified, S.denied])
        let last = rejectedFill.store()
        try await last.prepare()
        await last.updateBuffer(position: 1, loaded: 0, active: true)
        try await rejectedFill.waitForFetch()
        do { _ = try await last.deliver("2-2.m4s"); fatalError("ignored refusal") }
        catch StreamFault.refused {}
        do { _ = try await last.deliver("1-2.m4s"); fatalError("other track retried refusal") }
        catch StreamFault.refused {}
        require(try await last.deliver("1-1.m4s") == Data([11]), "retain original after refill refusal")
        await last.updateBuffer(position: 1, loaded: 0, active: true)
        require(await rejectedFill.positions.count == 2, "refill cannot retry after explicit refusal")
        await last.stop()
        print("PASS shorter-track reserve, confirmed-session gating, pause, backoff and refusal")
    }
}
