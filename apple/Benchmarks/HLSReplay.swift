import Foundation

/// Offline, accelerated transport test. Requests enter through the production
/// localhost listener. No external media, device, audio output or account.
private actor Fixture {
    let directory: URL
    let wave: Bool
    private(set) var count = 0
    private(set) var delayed = 0
    private(set) var peak = 0
    private var active = 0
    let indexes: [SegmentIndex]
    init(_ directory: URL, wave: Bool) throws {
        self.directory = directory
        self.wave = wave
        indexes = try (0...1).map { try SegmentIndex(Data(contentsOf: directory.appendingPathComponent("init-\($0)"))) }
    }
    nonisolated func bytes(_ track: Int, _ sequence: Int) throws -> Data {
        let file = sequence == 0 ? "init-\(track)" : String(format: "chunk-stream%d-%05d.m4s", track, sequence)
        return try Data(contentsOf: directory.appendingPathComponent(file))
    }
    func fetch(_ request: URLRequest) async throws -> Data {
        let packet = try Fields(request.httpBody!)
        let state = try Fields(packet.data[1]!)
        let clock = Double(state.number[28]!) / 1000
        count += 1
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        if wave && count % 17 == 0 {
            delayed += 1
            try await Task.sleep(for: .milliseconds(80))
        } else if wave { try await Task.sleep(for: .milliseconds(2)) }
        var data = Data([58,2,8,1])
        func frame(_ type: UInt8, _ body: Data) {
            data.append(type)
            data.append(240)
            withUnsafeBytes(of: UInt32(body.count).littleEndian) { data.append(contentsOf: $0) }
            data += body
        }
        for track in [1,0] {
            guard let requested = indexes[track].sequence(at: clock) else { continue }
            let sequences = packet.data[2] == nil ? [0,requested] : [requested]
            for n in sequences {
                let tag = track + 1
                let payload = try bytes(track, n)
                let meta = field(1, tag) + field(3, tag) + field(8, n == 0 ? 1 : 0)
                frame(20, meta + field(9, n) + field(14, payload.count))
                frame(21, Data([UInt8(tag)]) + payload)
                frame(22, Data([UInt8(tag)]))
            }
        }
        return data
    }
}

@main
enum HLSReplay {
    static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let wave = CommandLine.arguments.contains("--wave")
        let fixture = try Fixture(input, wave: wave)
        let video = MediaTrack(["itag":1, "bitrate":440000, "height":270, "mimeType":"video/mp4; codecs=\"avc1.42c015\""])!
        let audio = MediaTrack(["itag":2, "bitrate":96000, "mimeType":"audio/mp4; codecs=\"mp4a.40.2\""])!
        let store = SegmentStore(spec: StreamRequest(video: video, audio: audio, config: Data([1])),
                                 url: "https://fixture.googlevideo.com/test") { try await fixture.fetch($0) }
        let server = try LocalStream(store)
        let master = try await server.start()
        defer { server.stop() }
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        @Sendable func read(_ path: String) async throws -> Data {
            let url = master.deletingLastPathComponent().appendingPathComponent(path)
            guard url.host == "127.0.0.1" else { throw StreamFault.invalidHost }
            let (data, reply) = try await client.data(from: url)
            guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw StreamFault.truncated }
            return data
        }
        let list = try await read("master.m3u8").string
        precondition(list.contains("1.m3u8") && list.contains("2.m3u8"))
        let indexes = fixture.indexes
        var files = [FileHandle]()
        defer { for file in files { try? file.close() } }
        var parts = [[String]]()
        for i in 0...1 {
            let playlist = try await read("\(i+1).m3u8").string
            let fragments = playlist.components(separatedBy: "\n").filter { $0.hasSuffix("m4s") }
            precondition(fragments.count == indexes[i].starts.count && fragments.count > 450)
            parts.append(fragments)
            let header = try await read("\(i+1)-0.mp4")
            precondition(header == indexes[i].header)
            let target = output.appendingPathComponent("\(i).mp4")
            try header.write(to: target)
            let handle = try FileHandle(forWritingTo: target)
            try handle.seekToEnd()
            files.append(handle)
        }

        @Sendable func verify(_ track: Int, _ n: Int, _ path: String) async throws -> Data {
            let data = try await read(path)
            let expected = try fixture.bytes(track, n)
            precondition(data == expected, "mismatched fragment")
            return data
        }

        var jumps = 0
        let paths = parts
        for n in 1...450 {
            let time = indexes[0].starts[n - 1]
            if n == 2 || n == 220 || n == 380 {
                for dest in [198.0, 208.0, 193.0, time] {
                    try await store.prepareChapter(at: dest)
                    for i in 0...1 {
                        let seq = indexes[i].sequence(at: dest)!
                        _ = try await verify(i, seq, paths[i][seq - 1])
                    }
                    jumps += 1
                }
            }
            async let v = verify(0, n, paths[0][n - 1])
            async let a = verify(1, n, paths[1][n - 1])
            let pair = try await (v, a)
            try files[0].write(contentsOf: pair.0)
            try files[1].write(contentsOf: pair.1)
            let edge = min(indexes[0].starts[n], indexes[1].starts[n])
            await store.updateBuffer(position: time, loaded: edge - time, active: true)
        }
        await store.cancelRefill()
        let peak = await fixture.peak
        let delayed = await fixture.delayed
        precondition(peak == 1 && (!wave || delayed > 0))
        print("PASS mode=\(wave ? "jitter" : "normal") segments=900 seeks=\(jumps) requests=\(await fixture.count) delayed=\(delayed) peak=\(peak)")
    }
}
