import Foundation
import Network

/// A deterministic, loopback-only origin. Its first block finishes late so that
/// forwarding callbacks in arrival order would corrupt the player stream.
private final class TestOrigin: @unchecked Sendable {
    let bytes: Data
    let listener: NWListener
    private let queue = DispatchQueue(label: "verba.tests.relay")
    private var pending: CheckedContinuation<URL, Error>?
    private var didTruncate = false

    init() throws {
        var data = Data()
        for n in 0..<161 { data.append(Data(repeating: UInt8(n), count: 65536)) }
        bytes = data
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, let pending = self.pending else { return }
                switch state {
                case .ready:
                    self.pending = nil
                    pending.resume(returning: URL(string: "http://127.0.0.1:\(self.listener.port!.rawValue)/")!)
                case .failed(let error):
                    self.pending = nil
                    pending.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                guard let self else { conn.cancel(); return }
                conn.start(queue: self.queue)
                self.receive(conn, Data())
            }
            listener.start(queue: queue)
        }
    }

    private func receive(_ conn: NWConnection, _ previous: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, done, _ in
            guard let self, let chunk, previous.count < 16384 else { conn.cancel(); return }
            let request = previous + chunk
            let raw = String(decoding: request, as: UTF8.self).lowercased()
            guard raw.contains("\r\n\r\n") else {
                if done { conn.cancel() } else { self.receive(conn, request) }
                return
            }
            let lines = raw.components(separatedBy: "\r\n")
            let field = lines.first { $0.hasPrefix("range:") }?.dropFirst(6).trimmingCharacters(in: .whitespaces)
            guard let range = RelayRange(field), range.start < self.bytes.count else { conn.cancel(); return }
            if raw.hasPrefix("head /probe") || raw.hasPrefix("get /probe"), range.start == 12 {
                let reply = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            if raw.hasPrefix("get /deny") {
                let reply = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let lo = range.start
            let hi = min(range.end ?? self.bytes.count, self.bytes.count)
            let bad = raw.hasPrefix("get /wrong") && lo == 2 * RelayWindow.mib && hi == 4 * RelayWindow.mib
            let contentRange = "bytes \(bad ? lo + 1 : lo)-\(hi - 1)/\(self.bytes.count)"
            let header = "HTTP/1.1 206 Partial Content\r\nContent-Range: \(contentRange)\r\nContent-Length: \(hi - lo)\r\nConnection: close\r\n\r\n"
            var data = self.bytes.subdata(in: lo..<hi)
            if raw.hasPrefix("head ") { data = Data() }
            if raw.hasPrefix("get /short"), !self.didTruncate, data.count > 131072 {
                self.didTruncate = true
                data = data.prefix(131072)
            }
            let overlap = raw.hasPrefix("get /overlap") && (lo == 0 || lo == 4 * RelayWindow.mib)
            let pause = lo == 0 && data.count > 256 * 1024
            conn.send(content: Data(header.utf8) + data.prefix(65536), completion: .idempotent)
            let tail = Data(data.dropFirst(65536))
            let delay = overlap ? 350 : (pause ? 120 : 1)
            self.queue.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                conn.send(content: tail, isComplete: true, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
    }
}

extension Checks {
    static func relay() async throws {
        let old = try JSONEncoder().encode(Preferences(quality: 720))
        var prefs = try JSONDecoder().decode(Preferences.self, from: old)
        require(prefs.quality == 720 && prefs.videoConcurrency == 0, "legacy profiles retain quality and auto")
        prefs.videoConcurrency = 12
        require(prefs.videoConcurrency == 8, "manual concurrency cap")
        require(RelayRange("bytes=7-")?.start == 7 && RelayRange("bytes=1-2")?.end == 3, "byte offsets")
        for bad in ["bytes=-40", "bytes=3-1", "bytes=1-2,6-7", "bytes=0-\(Int.max)"] {
            require(RelayRange(bad) == nil, "do not split suffix, multi or overflowing ranges")
        }
        for (bitrate, expected) in [(2_690_000, 1), (3_000_000, 2), (12_000_000, 3), (40_000_000, 5)] {
            let window = RelayWindow(bitrate: bitrate, requested: 0)
            require(window.segmented && window.limit == expected, "adaptive window")
            require(window.blockSize * window.limit <= 8 * RelayWindow.mib, "bounded speculation")
        }
        let unit = RelayWindow.mib
        let adaptive = RelayWindow(bitrate: 3_260_000, requested: 0)
        require(adaptive.chunkSize(at: 0, constrained: false) == unit / 2, "short first range")
        require(adaptive.chunkSize(at: unit / 2, constrained: false) == 4 * unit, "fast path restores bulk size")
        require(adaptive.chunkSize(at: unit / 2, constrained: true) == unit / 2, "slow start keeps ranges short")
        require(adaptive.chunkSize(at: 6 * unit, constrained: true) == 2 * unit, "ramp under load")
        require(adaptive.chunkSize(at: 12 * unit, constrained: true) == 4 * unit, "eventual steady size")
        let now = ProcessInfo.processInfo.systemUptime
        adaptive.observedTransfer(constrained: false, now: now)
        require(adaptive.chunkSize(at: 0, constrained: false) == 4 * unit, "reuse the measured fast path on seek")
        adaptive.observedTransfer(constrained: true, now: now)
        require(adaptive.chunkSize(at: 0, constrained: true) == unit / 2, "discard stale throughput after slowdown")
        let conservative = RelayWindow(bitrate: 2_690_000, requested: 0)
        require(conservative.chunkSize(at: 0, constrained: true) == 4 * unit, "avoid extra low bitrate requests")
        var stats = PlaybackStats()
        stats.engine = "MPV"
        require(stats.decodeSummary == "待确认", "never infer acceleration from the engine name")
        stats.decoder = "no"
        require(stats.decodeSummary == "软解", "actual software decode")
        stats.decoder = "videotoolbox-copy"
        require(stats.engine == "MPV" && stats.decodeSummary.contains("硬解"), "separate engine and decoder")
        stats.record(RelaySample(videoBytes: 1_000_000, audioActive: 1), prior: RelaySample(), seconds: 2,
                     intended: true, waiting: false, firstFrame: true, seeking: false, frozen: true, recentDrops: false)
        require(stats.videoDownload == 4_000_000 && stats.audioDownload == 0 && stats.status.contains("音频"),
                "distinguish a stopped clock with missing audio from video progress")
        let origin = try TestOrigin()
        let url = try await origin.start()
        defer { origin.listener.cancel() }
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        @Sendable func read(_ url: URL, range: String, head: Bool = false) async throws -> (Data, HTTPURLResponse) {
            var r = URLRequest(url: url, timeoutInterval: 6)
            r.httpMethod = head ? "HEAD" : "GET"
            r.setValue(range, forHTTPHeaderField: "Range")
            let (data, response) = try await client.data(for: r)
            return (data, response as! HTTPURLResponse)
        }
        for mode in ["normal", "short", "wrong", "deny", "single", "probe", "early", "attached", "seek"] {
            let bridge = try DirectStreamRelay(video: url.appendingPathComponent(mode), audio: url,
                                               userAgent: "Test", concurrency: mode == "single" ? 1 : 3)
            let primed = ["early", "attached", "seek", "deny", "single"].contains(mode)
            let local = try await bridge.start(prepareTracks: primed)
            defer { bridge.stop() }
            if mode == "single" {
                require(bridge.sample.videoRequests == 0 && bridge.sample.audioRequests == 0, "single mode waits for MPV")
            }
            if mode == "early" || mode == "attached" {
                require(bridge.sample.videoRequests == 1 && bridge.sample.audioRequests == 1,
                        "both first requests precede the player connection")
                if mode == "early" {
                    for _ in 0..<150 where bridge.sample.active + bridge.sample.audioActive > 0 {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    require(bridge.sample.videoBytes == Int64(2 * unit) && bridge.sample.audioBytes == Int64(unit),
                            "unattached tracks retain one block each")
                }
            }
            if mode == "seek" {
                let (other, _) = try await read(local.video, range: "bytes=7300000-")
                require(other == origin.bytes.suffix(from: 7300000), "never reuse a prefix on a different first range")
                continue
            }
            if mode == "probe" {
                for head in [true, false] {
                    let (_, probe) = try await read(local.video, range: "bytes=12-27", head: head)
                    require(probe.statusCode == 416 && bridge.sample.rejection == nil,
                            "range probe must not invalidate playback")
                }
            }
            let (data, response) = try await read(local.video, range: "bytes=0-")
            let sample = bridge.sample
            if mode == "deny" {
                require(response.statusCode == 403 && sample.retries == 0 && sample.fallbacks == 0, "never retry denial")
                let (_, duplicate) = try await read(local.video, range: "bytes=27-")
                require(duplicate.statusCode == 403 && bridge.sample.videoRequests == 1,
                        "repeated demuxer reads never reissue a denied upstream request")
                continue
            }
            require(response.statusCode == 206 && data == origin.bytes, "exact ordered body including tail: \(mode)")
            require(response.expectedContentLength == Int64(data.count), "reconstructed length")
            if mode == "single" { require(sample.peak == 1, "single mode has no speculative tasks") }
            if mode == "short" { require(sample.retries == 1, "repair a truncated response exactly once") }
            if mode == "wrong" { require(sample.fallbacks == 1 && sample.limit == 1, "reject wrong offset and resume serially") }
            if mode == "early" || mode == "attached" {
                let (audio, _) = try await read(local.audio!, range: "bytes=0-")
                require(audio == data, "complete ordered prefetched audio")
                require(bridge.sample.videoBytes == data.count && bridge.sample.audioBytes == audio.count,
                        "each byte fetched once across the handoff")
            }
            if mode == "normal" {
                require(sample.peak == 3 && sample.fallbacks == 0, "parallel video transfers")
                let start = data.count - 32768
                let (tail, _) = try await read(local.video, range: "bytes=\(start)-")
                require(tail == data.suffix(32768) && bridge.sample.videoBytes == sample.videoBytes, "cached seek")
                let (across, _) = try await read(local.video, range: "bytes=\(4 * unit)-")
                require(across == data.suffix(from: 4 * unit) && bridge.sample.videoBytes == sample.videoBytes,
                        "replay spans multiple cached ranges without an origin request")
                let (gap, _) = try await read(local.video, range: "bytes=\(3 * unit)-")
                require(gap == data.suffix(from: 3 * unit) && bridge.sample.videoBytes - sample.videoBytes == Int64(unit),
                        "download the missing gap only, then drain the existing cache")
                let (audio, _) = try await read(local.audio!, range: "bytes=555-2525257")
                require(audio == data.subdata(in: 555..<2525258), "audio offsets, order and tail")
                let (head, headers) = try await read(local.video, range: "bytes=1-21", head: true)
                require(head.isEmpty && headers.value(forHTTPHeaderField: "Content-Length") == "21", "HEAD stays HEAD")
            }
        }
        // Model an FFmpeg seek that opens a new range before closing the old one.
        let concurrent = try DirectStreamRelay(video: url.appendingPathComponent("overlap"),
                                               audio: nil, userAgent: "Test", concurrency: 2)
        let target = try await concurrent.start()
        defer { concurrent.stop() }
        async let first = read(target.video, range: "bytes=0-")
        for _ in 0..<100 where concurrent.sample.active < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        require(concurrent.sample.active == 2, "initial reader holds both lanes")
        let (later, _) = try await read(target.video, range: "bytes=5242880-")
        let (earlier, _) = try await first
        require(earlier == origin.bytes && later == origin.bytes.suffix(from: 5 * unit),
                "independent reads stay valid while lookahead yields its lane")
        require(concurrent.sample.peak == 2, "prioritize a new seeker over speculative work")
        print("PASS parallel audio/video startup, early and late attachment, partial cache hits and short first ranges")
        print("PASS bounded parallel relay, ordered audio/video, tail, seek cache, HEAD, truncation, offset fallback and refusal")
    }
}
