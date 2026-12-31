import Foundation

extension Checks {
    static func chapterNavigation() throws {
        var navigation = ChapterNavigation()
        let first = navigation.begin(360, from: 9, duration: 600)!
        let second = navigation.begin(15, from: 10, duration: 600)!
        require(!navigation.finish(first) && navigation.pending == second, "late chapter cannot win")
        require(navigation.finish(second) && navigation.pending == nil, "commit once")
        require(!navigation.finish(second), "ignore duplicate completion")
        let old = navigation.begin(0, from: 12, duration: 100)!
        navigation.cancel()
        require(!navigation.finish(old), "ignore completion after back, manual seek or quality change")
        for value in [-1.0, .infinity, .nan, 100, 101] {
            require(navigation.begin(value, from: 3, duration: 100) == nil, "chapter bounds")
        }
        let chapters = Playback.parseChapters("""
            06:00 Asynchronous tasks
            00:00 Intro
            03:17 Single-threaded code
            06:00 Duplicate
            06:75 Bad seconds
            01:77:09 Bad minutes
            07:00 End
            99:10 Outside duration
            """, duration: 420)
        require(chapters.map(\.time) == [0, 197, 360], "ordered and valid chapters")
        require(Playback.parseChapters("01:02:03 Title").first?.time == 3723, "hour clock")

        func index(_ ticks: [UInt32]) throws -> SegmentIndex {
            var box = Data([0, 0, 0, 0]) + Data("sidx".utf8)
            box += Data(count: 8) + Data([0, 0, 3, 232]) + Data(count: 10) + Data([0, UInt8(ticks.count)])
            for tick in ticks {
                box += Data(count: 4) + withUnsafeBytes(of: tick.bigEndian) { Data($0) } + Data(count: 4)
            }
            return try SegmentIndex(box)
        }
        let video = try index([5_000, 4_000, 1_000])
        let audio = try index([4_990, 5_010])
        require(video.sequence(at: 0) == 1 && video.sequence(at: 5) == 2, "exact boundary")
        require(video.sequence(at: 4.995) == 1 && audio.sequence(at: 4.995) == 2, "distinct clocks")
        require(video.sequence(at: 9.8) == 3 && audio.sequence(at: 9.8) == 2, "last fragments")
        require(video.sequence(at: 10) == nil && audio.sequence(at: -.infinity) == nil, "no past-end fetch")
        print("PASS chapter bounds, unequal audio/video segments and stale seek cancellation")
    }
}

private actor ChapterServer {
    private(set) var count = 0

    func next() throws -> Data {
        count += 1
        switch count {
        case 1:
            let index = Data(count: 4) + Data("sidx".utf8) + Data(count: 8) +
                Data([0,0,0,1]) + Data(count: 10) + Data([0,3])
            let chunk = Data(count: 4) + Data([0,0,0,5]) + Data(count: 4)
            let body = index + chunk + chunk + chunk
            return part(1, 0, body) + part(2, 0, body) + part(1, 1, Data([11])) + part(2, 1, Data([21]))
        case 2: return Data([58, 2, 8, 3])
        case 3: return part(1, 2, Data([12])) + part(2, 2, Data([22]))
        default: throw StreamFault.missing
        }
    }

    private func part(_ tag: Int, _ sequence: Int, _ bytes: Data) -> Data {
        let meta = field(1, tag) + field(3, tag) + field(8, sequence == 0 ? 1 : 0) + field(9, sequence)
        let header = Data([20, UInt8(meta.count)]) + meta
        let content = Data([21, UInt8(bytes.count + 1), UInt8(tag)]) + bytes
        return header + content + Data([22, 1, UInt8(tag)])
    }
}

extension Checks {
    static func chapterRecovery() async throws {
        let video = MediaTrack(["itag": 1, "height": 720, "mimeType": "video/mp4; codecs=\"avc1.example\""])!
        let audio = MediaTrack(["itag": 2, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""])!
        let spec = StreamRequest(video: video, audio: audio, config: Data())
        let server = ChapterServer()
        let store = SegmentStore(spec: spec, url: "https://fixture.googlevideo.com/test?test=1") { _ in
            try await server.next()
        }
        try await store.prepare()
        for _ in 0..<2 {
            do {
                try await store.prepareChapter(at: 12)
                fatalError("refused chapter accepted")
            } catch StreamFault.refused {}
        }
        require(await server.count == 2, "do not retry refused time range")
        require(try await store.deliver("1-1.m4s") == Data([11]), "preserve original buffer")
        async let picture = store.deliver("1-2.m4s")
        async let sound = store.deliver("2-2.m4s")
        let pair = try await (picture, sound)
        require(pair.0 == Data([12]) && pair.1 == Data([22]), "continue original playback")
        try await store.prepareChapter(at: 6)
        require(await server.count == 3, "coalesce tracks and reuse buffered target")
        require(await store.deliveryDenied == false, "refused chapter is not a fatal playback error")
        await store.stop()
        print("PASS refused chapter leaves original stream readable and never repeats the refused request")
    }
}

private actor DelayedMedia {
    private let server = ChapterServer()
    private(set) var count = 0
    private var pending: CheckedContinuation<Data, Error>?
    var awaiting: Bool { pending != nil }

    func fetch() async throws -> Data {
        count += 1
        // The refill policy requires an explicit confirmed session before speculative fetch.
        if count == 1 { return try await Data([58, 2, 8, 1]) + server.next() }
        if count == 2 {
            // Deliberately ignore task cancellation: simulate a late refusal
            // from a request that had crossed a seek boundary.
            return try await withCheckedThrowingContinuation { pending = $0 }
        }
        _ = try await server.next() // discard the canned refusal from ChapterServer
        return try await server.next()
    }

    func release() {
        pending?.resume(returning: Data([58, 2, 8, 3]))
        pending = nil
    }
}

private actor HTTPFixture {
    private(set) var count = 0
    let code: Int
    let delay: Int
    init(_ code: Int, _ delay: Int = 0) {
        self.code = code
        self.delay = delay
    }
    func load() async throws -> Data {
        count += 1
        if count == 1 { throw HTTPFailure(status: code, retry: delay) }
        return try await ChapterServer().next()
    }
}

extension Checks {
    static func bufferRecovery() async throws {
        let video = MediaTrack(["itag": 1, "height": 720, "mimeType": "video/mp4; codecs=\"avc1.example\""])!
        let audio = MediaTrack(["itag": 2, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""])!
        let spec = StreamRequest(video: video, audio: audio, config: Data())
        let url = "https://fixture.googlevideo.com/test?test=1"
        let slow = DelayedMedia()
        let store = SegmentStore(spec: spec, url: url) { _ in try await slow.fetch() }
        try await store.prepare()
        require(await store.contiguous(from: 2) == 3, "only count consecutive cached A/V")
        _ = await store.update(epoch: 0, position: 2, loaded: 3, speed: 1, active: false)
        try await Task.sleep(for: .milliseconds(50))
        require(await slow.count == 1, "paused player does not prefetch")
        _ = await store.update(epoch: 0, position: 2, loaded: 3, speed: 1, active: true)
        for _ in 0..<100 {
            if await slow.awaiting { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        require(await slow.awaiting, "low water initiates next batch")
        await store.reposition(2, to: 6)
        require(await store.update(epoch: 1, position: 0, loaded: 0, speed: 1, active: true) == nil,
                "a late tick cannot move the store back")
        try await store.prepareChapter(at: 6)
        await slow.release()
        try await Task.sleep(for: .milliseconds(50))
        require(await store.canAdapt, "cancelled refusal cannot poison the new position")
        require(await store.contiguous(from: 0) == 10, "coalesced A/V survived late delivery")
        await store.stop()
        require(await store.contiguous(from: 0) == 0, "stop drains retained data")
        for (code, delay, expected) in [(503,0,2), (403,0,1), (429,0,1), (503,4,1)] {
            let server = HTTPFixture(code,delay)
            let source = SegmentStore(spec: spec, url: url) { _ in try await server.load() }
            do {
                try await source.prepare()
                require(expected == 2, "unexpected recovery")
            } catch let error as HTTPFailure {
                require(expected == 1 && code == error.status, "unexpected HTTP failure")
            }
            require(await server.count == expected, "limited HTTP retry policy")
            await source.stop()
        }
        print("PASS paused refill, late cancellation, seek epochs and limited transport retry")
    }
}

private actor ParallelFragments {
    private(set) var active = 0
    private(set) var peak = 0
    private(set) var calls = 0
    private let policy: Int
    init(policy: Int) { self.policy = policy }
    func receive(_ request: URLRequest) async throws -> Data {
        calls += 1
        if calls == 1 {
            return try await Data([58,2,8,1]) + ChapterServer().next()
        }
        let state = try Fields(request.httpBody!).data[1]!
        let time = try Fields(state).number[28]!
        let n = time / 5000 + 1
        guard n == 2 || n == 3 else { throw StreamFault.missing }
        active += 1
        peak = max(active,peak)
        defer { active -= 1 }
        // Return the later segment first to exercise the in-order commit boundary.
        try await Task.sleep(for: .milliseconds(n == 2 ? 70 : 20))
        func fragment(_ tag: Int) -> Data {
            let meta = field(1,tag) + field(3,tag) + field(9,n)
            let header = Data([20,UInt8(meta.count)]) + meta
            return header + Data([21,2,UInt8(tag),UInt8(tag*10+n),22,1,UInt8(tag)])
        }
        return Data([58,2,8,UInt8(policy)]) + fragment(1) + fragment(2)
    }
}

extension Checks {
    static func parallelFragments() async throws {
        let video = MediaTrack(["itag":1,"height":720,"bitrate":3_000_000,"mimeType":"video/mp4; codecs=\"avc1.example\""])!
        let audio = MediaTrack(["itag":2,"mimeType":"audio/mp4; codecs=\"mp4a.40.2\""])!
        for policy in [1,2,3] {
            let origin = ParallelFragments(policy: policy)
            let store = SegmentStore(spec: StreamRequest(video:video, audio:audio, config:Data([1])),
                                     url:"https://fixture.googlevideo.com/sabr") { try await origin.receive($0) }
            await store.configureConcurrency(2)
            try await store.prepare()
            _ = await store.update(epoch:0,position:1,loaded:0,speed:1,active:true)
            for _ in 0..<120 {
                try await Task.sleep(for:.milliseconds(10))
                if await origin.calls == 3 && store.meter.read().active == 0 {
                    if policy == 1, await store.contiguous(from:1) == 14 { break }
                    if store.meter.read().fallbacks == 1 { break }
                }
            }
            require(await origin.peak == 2 && store.meter.read().peak == 2, "two confirmed fragment lanes")
            if policy == 1 {
                require(await store.contiguous(from:1) == 14, "out of order refills must cover both tracks")
                require(try await store.deliver("1-2.m4s") == Data([12]), "cached first video segment")
                require(try await store.deliver("2-3.m4s") == Data([23]), "cached last audio segment")
            } else {
                require(await store.contiguous(from:1) == 4, "unconfirmed data stays out of cache")
                require(store.meter.read().limit == 1, "serialize after policy change")
                _ = await store.update(epoch:0,position:2,loaded:0,speed:1,active:true)
                try await Task.sleep(for:.milliseconds(100))
            }
            require(await origin.calls == 3, "no redundant or refused requests")
            await store.stop()
        }
        print("PASS confirmed SABR concurrent fetch, ordered A/V cache, pending and refusal guards")
    }
}
