import Foundation

/// A byte-addressed synthetic fMP4. The two tracks deliberately use different time bases,
/// a gap after the index, and unequal fragment lengths. Nothing is fetched from the network.
private struct IndexedFixture: Sendable {
    let audio: Bool
    let header: Data
    let index: Data
    let fragments: [Data]
    let payload: Data

    static func be<N: FixedWidthInteger>(_ value: N) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    static func box(_ type: String, _ data: Data) -> Data {
        be(UInt32(data.count + 8)) + Data(type.utf8) + data
    }

    init(audio: Bool = false, version: UInt8 = 0, offset: UInt64 = 7, mutated: (inout Data) -> Void = { _ in }) {
        self.audio = audio
        header = Self.box("ftyp", Data("iso6....".utf8)) + Self.box("moov", Self.box("mvex", Data()))
        fragments = [3, 11].map { size in
            Self.box("moof", Self.box("mfhd", Data(count: 8))) + Self.box("mdat", Data(repeating: 13, count: size))
        }
        var body = Data([version, 0, 0, 0]) + Self.be(UInt32(1)) + Self.be(UInt32(audio ? 48000 : 1000))
        if version == 1 {
            body += Self.be(UInt64(1) << 34) + Self.be(offset)
        } else {
            body += Self.be(UInt32(0)) + Self.be(UInt32(truncatingIfNeeded: offset))
        }
        body += Self.be(UInt32(2))
        for (fragment, ticks) in zip(fragments, audio ? [239520, 240480] : [5000, 5000]) {
            body += Self.be(UInt32(fragment.count)) + Self.be(UInt32(ticks)) + Self.be(UInt32(0x90000000))
        }
        var bytes = Self.box("sidx", body)
        mutated(&bytes)
        index = bytes
        payload = header + index + Data(count: 7) + fragments[0] + fragments[1]
    }

    var row: JSON {
        [
            "url": audio ? "https://fixture.googlevideo.com/audio" : "https://fixture.googlevideo.com/video",
            "mimeType": audio ? "audio/mp4; codecs=\"mp4a.40.2\"" : "video/mp4; codecs=\"avc1.4D401F\"",
            "itag": audio ? 140 : 136, "height": audio ? 0 : 720,
            "contentLength": String(payload.count),
            "initRange": ["start": "0", "end": String(header.count - 1)],
            "indexRange": ["start": header.count, "end": header.count + index.count - 1],
        ]
    }

    func reply(_ request: URLRequest, status: Int = 206, fields: [String: String] = [:],
               redirected: Bool = false) throws -> (Data, HTTPURLResponse) {
        guard request.httpMethod == "GET", request.value(forHTTPHeaderField: "Accept-Encoding") == "identity",
              request.value(forHTTPHeaderField: "Authorization") == nil, request.value(forHTTPHeaderField: "Cookie") == nil,
              let url = request.url, let value = request.value(forHTTPHeaderField: "Range"),
              value.hasPrefix("bytes=") else { throw StreamFault.invalidConfig }
        let bounds = value.dropFirst(6).split(separator: "-").compactMap { Int($0) }
        guard bounds.count == 2, bounds[0] >= 0, bounds[1] >= bounds[0], bounds[1] < payload.count else {
            throw StreamFault.invalidConfig
        }
        let body = payload.subdata(in: bounds[0]..<(bounds[1] + 1))
        var headers = ["Content-Range": "bytes \(value.dropFirst(6))/\(payload.count)", "Content-Length": String(body.count)]
        headers.merge(fields) { _, value in value }
        let target = redirected ? url.appendingPathComponent("other") : url
        return (body, HTTPURLResponse(url: target, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }

    func load() async throws -> IndexedMedia.Prepared {
        try await IndexedMedia(row)!.prepare { try reply($0) }
    }
}

private actor IndexedCallCount {
    private(set) var value = 0
    func increment() { value += 1 }
}

extension Checks {
    static func indexedMedia() async throws {
        let video = IndexedFixture()
        let audio = IndexedFixture(audio: true, version: 1)
        let media = IndexedMedia(video.row)!
        for key in ["drmFamilies", "licenseInfos"] {
            var row = video.row
            row[key] = [Any]()
            require(IndexedMedia(row) == media, "empty protection list is equivalent to an omitted list")
            for value in [NSNull(), "", JSON()] as [Any] {
                row[key] = value
                require(IndexedMedia(row) == nil, "malformed protection fields remain unsupported")
            }
        }
        for override: JSON in [
            ["url": "http://fixture.googlevideo.com/track"], ["url": "https://googlevideo.com.evil.example/track"],
            ["url": "https://fake.example@fixture.googlevideo.com/track"], ["url": "https://a.googlevideo.com:8888/x"],
            ["url": "https://fixture%2egooglevideo.com/x"], ["url": "https://a.googlevideo.com:999999999999999999999/x"],
            ["url": "https://a.googlevideo.com/x#secret"], ["url": ""], ["mimeType": "video/webm"],
            ["drmFamilies": ["test"]], ["cipher": "placeholder"], ["signatureCipher": "placeholder"],
            ["licenseInfos": [["type": "test"]]], ["drmFamilies": [String](), "isEncrypted": true],
            ["licenseInfos": [JSON](), "drmFamily": "test"], ["isDrm": true],
            ["contentLength": "9223372036854775808"], ["initRange": ["start": false, "end": "5"]],
            ["initRange": ["start": "4", "end": "3"]], ["indexRange": ["start": 2, "end": 5]],
            ["indexRange": ["start": "32", "end": String(Int.max)]], ["contentLength": "32"],
        ] {
            let row = video.row.merging(override) { _, new in new }
            require(IndexedMedia(row) == nil, "reject non-direct, protected or unsafe indexed tracks")
        }

        let v = try await video.load()
        let a = try await audio.load()
        require(v.index.header == video.header && a.index.header == audio.header, "preserve initialization bytes")
        require(v.index.sequence(at: 4.995) == 1 && a.index.sequence(at: 4.995) == 2, "independent fragment clocks")
        for n in [2, 1] {
            let videoData = try await v.segment(n)
            let audioData = try await a.segment(n)
            require(videoData == video.fragments[n - 1] && audioData == audio.fragments[n - 1], "sidx v0/v1 offset and sizes")
        }
        for n in [Int.min, 0, 3, Int.max] {
            let data = try? await v.segment(n)
            require(data == nil, "invalid one-based fragment index")
        }
        for fixture in [
            IndexedFixture(version: 2), IndexedFixture(version: 1, offset: UInt64.max),
            IndexedFixture(offset: 8), IndexedFixture { $0[3] -= 1 }, IndexedFixture { $0[4] = 0 },
            IndexedFixture { $0[16..<20] = Data(count: 4) }, IndexedFixture { $0[31] = 3 },
            IndexedFixture { $0[32] = 128 }, IndexedFixture { $0[32..<36] = Data(count: 4) },
            IndexedFixture { $0[36..<40] = Data(count: 4) },
        ] {
            let invalid = try? await fixture.load()
            require(invalid == nil, "reject malformed, overflowing or nested sidx")
        }
        let invalidResponses: [IndexedMedia.Fetch] = [
            { try video.reply($0, status: 200) }, { try video.reply($0, status: 302) },
            { try video.reply($0, fields: ["Content-Range": "bytes 0-31/99"]) },
            { try video.reply($0, fields: ["Content-Length": "999999999"]) },
            { try video.reply($0, fields: ["Content-Encoding": "gzip"]) },
            { try video.reply($0, redirected: true) },
            { let (data, response) = try video.reply($0); return (data.dropLast(), response) },
            { let (data, response) = try video.reply($0); return (Data(count: data.count), response) },
        ]
        for reply in invalidResponses {
            let invalid = try? await media.prepare(fetch: reply)
            require(invalid == nil, "reject whole-body, redirect, bad encoding, length or malformed MP4")
        }
        let protected = try? await media.prepare { request in
            var (data, response) = try video.reply(request)
            data[28..<32] = Data("pssh".utf8)
            return (data, response)
        }
        require(protected == nil, "reject protected initialization")
        let corrupt = try await media.prepare { request in
            var (data, response) = try video.reply(request)
            if data.count == video.fragments[0].count { data[4] = 0 }
            return (data, response)
        }
        let malformed = try? await corrupt.segment(1)
        require(malformed == nil, "reject an invalid fragment even when the range length matches")
        for status in [401, 403, 429] {
            let count = IndexedCallCount()
            do {
                _ = try await media.prepare { request in
                    await count.increment()
                    return try video.reply(request, status: status, fields: ["Retry-After": "9"])
                }
                fatalError("denial accepted")
            } catch let failure as HTTPFailure {
                let calls = await count.value
                require(failure.status == status && failure.retry == 9 && calls == 1, "surface status once without retry")
            }
        }
        let cancelled = Task {
            try await media.prepare { request in
                withUnsafeCurrentTask { $0?.cancel() }
                return try video.reply(request)
            }
        }
        do { _ = try await cancelled.value; fatalError("cancelled media request accepted") }
        catch is CancellationError {}
        try await indexedStore()
        print("PASS direct indexed MP4, v0/v1 byte ranges, track clocks, HTTP bounds, denial and cancellation")
    }
}

private actor IndexedPairSource {
    let video = IndexedFixture()
    let audio = IndexedFixture(audio: true, version: 1)
    private var active = [String: Int]()
    private(set) var calls = [String]()
    private(set) var cancellations = 0
    private(set) var peak = 0
    private(set) var trackPeak = 0
    let denied: String?
    let blocking: Bool

    init(denied: String? = nil, blocking: Bool = false) {
        self.denied = denied
        self.blocking = blocking
    }

    nonisolated func store() -> SegmentStore {
        let spec = StreamRequest(video: MediaTrack(video.row)!, audio: MediaTrack(audio.row)!, config: Data())
        return SegmentStore(spec: spec, indexedVideo: IndexedMedia(video.row)!, indexedAudio: IndexedMedia(audio.row)!) {
            try await self.reply($0)
        }
    }

    func reply(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let path = request.url!.lastPathComponent
        let fixture = path == "video" ? video : audio
        let (body, response) = try fixture.reply(request)
        let sequence = (fixture.fragments.firstIndex(of: body) ?? -1) + 1
        let segment = "\(path)-\(sequence)"
        calls.append(segment)
        active[path, default: 0] += 1
        peak = max(peak, active.values.reduce(0, +))
        trackPeak = max(trackPeak, active[path]!)
        defer { active[path]! -= 1 }
        do {
            try await Task.sleep(for: .milliseconds(blocking && sequence > 0 ? 3000 : 5))
        } catch {
            cancellations += 1
            if segment == denied { throw HTTPFailure(status: 403) }
            throw error
        }
        if segment == denied { return try fixture.reply(request, status: 403) }
        return (body, response)
    }

    func waitForMedia() async throws {
        for _ in 0..<500 {
            if calls.count > 2 { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw URLError(.timedOut)
    }
}

extension Checks {
    private static func indexedStore() async throws {
        let source = IndexedPairSource()
        let store = source.store()
        try await store.prepare()
        let master = try await store.deliver("master.m3u8").string
        let index = try await store.deliver("140.m3u8").string
        let header = try await store.deliver("136-0.mp4")
        require(master.contains("140.m3u8") && master.contains("136.m3u8") &&
                index.contains("#EXTINF:4.99,") && header == source.video.header, "indexed HLS timeline and init")
        try await store.prepareChapter(at: 4.995)
        let chapter = await source.calls
        require(chapter.count == 4 && Set(chapter.suffix(2)) == ["video-1", "audio-2"], "chapter checks both track clocks")
        let v1 = try await store.deliver("136-1.m4s")
        let a2 = try await store.deliver("140-2.m4s")
        require(v1 == source.video.fragments[0] && a2 == source.audio.fragments[1], "chapter cache reused by AVPlayer")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                for path in ["136-2.m4s", "140-1.m4s"] {
                    group.addTask { _ = try await store.deliver(path) }
                }
            }
            try await group.waitForAll()
        }
        let calls = await source.calls
        let peak = await source.peak
        let trackPeak = await source.trackPeak
        require(calls.count == 6 && peak <= 2 && trackPeak == 1, "coalesce duplicate requests and bound concurrency")
        await store.stop()

        let blocked = IndexedPairSource(denied: "video-2")
        let denied = blocked.store()
        try await denied.prepare()
        _ = try await denied.deliver("136-1.m4s")
        do { try await denied.prepareChapter(at: 6); fatalError("denied chapter committed") }
        catch let failure as HTTPFailure { require(failure.status == 403, "chapter denial preserved") }
        let before = await blocked.calls
        let original = try await denied.deliver("136-1.m4s")
        let failed = try? await denied.deliver("136-2.m4s")
        let after = await blocked.calls
        let originFault = await denied.deliveryFailure(at: 0)
        let target = await denied.deliveryFailure(at: 6) as? HTTPFailure
        require(failed == nil && original == v1 && before == after && originFault == nil && target?.status == 403,
                "no retry, route switch or poisoning current playback after speculative target refusal")
        await denied.stop()

        let late = IndexedPairSource(denied: "video-2", blocking: true)
        let lateStore = late.store()
        try await lateStore.prepare()
        let seek = Task { try await lateStore.prepareChapter(at: 6) }
        for _ in 0..<500 {
            if await late.calls.contains("video-2") { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        require(await late.calls.contains("video-2"), "indexed seek started")
        seek.cancel()
        do { try await seek.value; fatalError("obsolete indexed seek committed") }
        catch is CancellationError {}
        do { _ = try await lateStore.deliver("136-2.m4s"); fatalError("refused indexed range delivered") }
        catch let failure as HTTPFailure { require(failure.status == 403, "indexed refusal is retained") }
        require(await late.calls.filter { $0 == "video-2" }.count == 1, "do not reissue a cancelled, denied range")
        await lateStore.stop()
        print("PASS cancellation of indexed seek preserves the received refusal for that range")
        for stop in [false, true] {
            let pending = IndexedPairSource(blocking: true)
            let player = pending.store()
            try await player.prepare()
            let request = Task { try await player.prepareChapter(at: 2) }
            try await pending.waitForMedia()
            if stop { await player.stop() } else { request.cancel() }
            do { try await request.value; fatalError("cancelled seek committed") }
            catch is CancellationError {}
            let cancelled = await pending.cancellations
            let fault = await player.deliveryFailure(at: 2)
            require(cancelled > 0 && fault == nil, "cancel outstanding indexed transport without recording a fault")
            await player.stop()
        }
        print("PASS indexed HLS store, unequal clocks, cache, duplicate requests, chapter denial and cancellation")
    }
}
