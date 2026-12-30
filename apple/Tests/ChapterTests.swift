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
