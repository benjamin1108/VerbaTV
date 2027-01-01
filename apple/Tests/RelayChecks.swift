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
    private var interruptions = 0
    private var coalesced = [Range<Int>]()
    private var seekOffsets = [Int]()
    var seenDuringSeek: [Int] { queue.sync { seekOffsets } }
    var lectureReads: [Range<Int>] { queue.sync { coalesced } }
    private var audioOffsets = [Int]()
    var requestedAudioOffsets: [Int] { queue.sync { audioOffsets } }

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
            let audio = raw.hasPrefix("get /audio-refusal ")
            if audio { self.audioOffsets.append(range.start) }
            let laterVideo = raw.hasPrefix("get /later-video ") && range.start > 0
            if raw.hasPrefix("get /deny") || laterVideo || (audio && range.start > 0) {
                let reply = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let lo = range.start
            let hi = min(range.end ?? self.bytes.count, self.bytes.count)
            if raw.hasPrefix("get /lecture ") { self.coalesced.append(lo..<hi) }
            let bad = raw.hasPrefix("get /wrong") && lo == 2 * RelayWindow.mib && hi == 4 * RelayWindow.mib
            let contentRange = "bytes \(bad ? lo + 1 : lo)-\(hi - 1)/\(self.bytes.count)"
            let header = "HTTP/1.1 206 Partial Content\r\nContent-Range: \(contentRange)\r\nContent-Length: \(hi - lo)\r\nConnection: close\r\n\r\n"
            var data = self.bytes.subdata(in: lo..<hi)
            if raw.hasPrefix("head ") { data = Data() }
            if raw.hasPrefix("get /short"), !self.didTruncate, data.count > 131072 {
                self.didTruncate = true
                data = data.prefix(131072)
            }
            if raw.hasPrefix("get /broken "), lo < 262144, self.interruptions < 2 {
                self.interruptions += 1
                data = data.prefix(131072)
            }
            if raw.hasPrefix("get /seek-priority ") {
                self.seekOffsets.append(lo)
                // Reproduce an old response arriving while the new, distant
                // video range is still in flight. Keep both readers attached.
                let payload = Data(header.utf8) + data
                let delay = lo == 0 ? 160 : lo == 9 * RelayWindow.mib ? 500 : 1
                self.queue.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                    conn.send(content: payload, isComplete: true, completion: .contentProcessed { _ in conn.cancel() })
                }
                return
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
        var burst = VideoCadence()
        let mib = RelayWindow.mib
        require(burst.delay(now:0,count:4*mib,bitrate:2_411_104,lanes:1) == 0, "initial video request is immediate")
        let pause = burst.delay(now:1.35,count:4*mib,bitrate:2_411_104,lanes:1)
        require(pause > 2 && pause < 2.16, "fast single-lane continuation must not follow immediately")
        require(burst.delay(now:4,count:4*mib,bitrate:2_411_104,lanes:1) == 0 &&
                burst.delay(now:10,count:4*mib,bitrate:2_411_104,lanes:1) == 0, "slow downloads need no extra delay")
        var double = VideoCadence()
        require(double.delay(now:0,count:786432,bitrate:4_563_888,lanes:2) == 0 &&
                double.delay(now:0.4,count:4*mib,bitrate:4_563_888,lanes:2) == 0 &&
                double.delay(now:0.5,count:4*mib,bitrate:4_563_888,lanes:2) > 1.5, "two active requests before refill")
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
        for mode in ["normal", "short", "wrong", "deny", "single", "probe", "early", "attached", "seek",
                     "audioFirst", "audioLater"] {
            let audioURL: URL
            switch mode {
            case "audioFirst": audioURL = url.appendingPathComponent("deny")
            case "audioLater": audioURL = url.appendingPathComponent("audio-refusal")
            default: audioURL = url
            }
            let bridge = try DirectStreamRelay(video: url.appendingPathComponent(mode), audio: audioURL,
                                               userAgent: "Test", concurrency: mode == "single" ? 1 : 3)
            let primed = ["early", "attached", "seek", "deny", "single", "audioLater"].contains(mode)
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
            if mode == "audioFirst" {
                let (_, http) = try await read(local.audio!, range: "bytes=0-")
                let failed = bridge.sample
                let request = failed.failedRequest
                require(http.statusCode == 403 && failed.failedTrack == "音频" && failed.audio403 == 1 && failed.video403 == 0 &&
                        request?.videoBytes == Int64(data.count) &&
                        request?.audioBytes == 0 && request?.audioRequests == 1 && request?.offset == 0 &&
                        request?.phase == "首段", "first audio request denied after successful video")
            }
            if mode == "audioLater" {
                // The relay has already sent 206 locally when the second upstream range fails.
                // The local client may therefore report an incomplete body instead of HTTP 403.
                do {
                    let (prefix, http) = try await read(local.audio!, range: "bytes=0-")
                    require(http.statusCode == 206 && prefix == data.prefix(unit), "only the accepted audio prefix")
                } catch let error as URLError where error.code == .networkConnectionLost {}
                let failed = bridge.sample
                require(failed.refused == 403 && failed.failedTrack == "音频" && failed.lastTransportError == 0,
                        "the upstream audio refusal survives the local reader disconnect")
                require(failed.videoBytes == data.count && failed.audioBytes == unit && failed.audioRequests == 2,
                        "video and the first audio range both succeeded")
                let request = failed.failedRequest
                require(request?.videoBytes == sample.videoBytes && request?.videoRequests == sample.videoRequests &&
                        request?.audioBytes == Int64(unit) && request?.audioRequests == 2,
                        "freeze both tracks' counters at the audio refusal")
                require(request?.status == 403 && request?.video == false && request?.offset == unit &&
                        request?.attached == true && request?.speculative == false && request?.phase == "后续分段",
                        "report the blocked range, not the initial demuxer offset")
                for offset in [unit, 0] {
                    let (_, duplicate) = try await read(local.audio!, range: "bytes=\(offset)-")
                    require(duplicate.statusCode == 403, "denied audio stays denied after a reader reconnect")
                }
                let stopped = bridge.sample
                require(stopped.retries == 0 && stopped.fallbacks == 0 && stopped.audioActive == 0 &&
                        stopped.audioRequests == 2 && origin.requestedAudioOffsets == [0, unit],
                        "no upstream audio request after refusal, even on rewind")
                print("PASS independent audio 403 on first or later range, request attribution and denial latch")
            }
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
        // Simulate tvOS audio pacing on a shorter clock. Waits are per reader:
        // another seek and a cached read must not be delayed by the pending timer.
        let paced = try DirectStreamRelay(video: url, audio: url, userAgent: "Test",
                                          concurrency: 3, audioSpacing: 0.9)
        let pair = try await paced.start()
        defer { paced.stop() }
        let start = ProcessInfo.processInfo.systemUptime
        async let pendingRead = read(pair.audio!, range: "bytes=0-1342177")
        for _ in 0..<200 where paced.sample.audioBytes < unit || paced.sample.audioActive > 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        require(paced.sample.audioBytes == unit && paced.sample.audioRequests == 1,
                "a fast first audio response must not trigger immediate lookahead")
        let (cached, _) = try await read(pair.audio!, range: "bytes=1000-1999")
        require(cached == origin.bytes.subdata(in: 1000..<2000) && paced.sample.audioRequests == 1,
                "cached audio is available while pacing the next origin read")
        let (jumped, _) = try await read(pair.audio!, range: "bytes=4000000-4000999")
        require(jumped == origin.bytes.subdata(in: 4000000..<4001000) && paced.sample.audioRequests == 2,
                "an independent seek must not wait for audio lookahead")
        let (full, _) = try await pendingRead
        require(full == origin.bytes.prefix(1342178) && paced.sample.audioRequests == 3 &&
                ProcessInfo.processInfo.systemUptime - start >= 0.88, "resume paced audio in byte order")
        let stopped = try DirectStreamRelay(video: url, audio: url, userAgent: "Test",
                                             concurrency: 3, audioSpacing: 0.6)
        let toStop = try await stopped.start()
        let waiting = Task { try await read(toStop.audio!, range: "bytes=0-") }
        for _ in 0..<200 where stopped.sample.audioBytes < unit || stopped.sample.audioActive > 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        require(stopped.sample.audioBytes == unit && stopped.sample.audioRequests == 1, "waiting for audio")
        stopped.stop()
        _ = await waiting.result
        try await Task.sleep(for: .milliseconds(650))
        require(stopped.sample.audioRequests == 1 && stopped.sample.audioActive == 0,
                "stopped session cannot issue delayed requests")
        print("PASS paced audio continuation, cached overlap, independent seek and timer cancellation")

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
        // Auto mode on low-bitrate 4K lectures permits one origin transfer.
        // A second socket seeking into the pending block must share that cap.
        let limited = try DirectStreamRelay(video: url.appendingPathComponent("overlap"), audio: nil,
                                            userAgent: "Test", bitrate: 2_411_104, concurrency: 0, paceVideo: true)
        let single = try await limited.start()
        defer { limited.stop() }
        async let early = read(single.video, range: "bytes=0-4259840")
        for _ in 0..<100 where limited.sample.active == 0 { try await Task.sleep(for:.milliseconds(5)) }
        require(limited.sample.active == 1, "first range still active")
        let (new,_) = try await read(single.video, range: "bytes=1048576-5242880")
        let (initialBytes,_) = try await early
        require(new == origin.bytes.subdata(in: unit..<(5*unit+1)) && initialBytes == origin.bytes.prefix(4259841), "both overlapping ranges")
        require(limited.sample.peak == 1 && limited.sample.cachedBytes >= 3*unit, "bounded seek reuses pending range")
        print("PASS single-lane overlapping seek and cached prefix")
        let shared = try DirectStreamRelay(video:url, audio:url.appendingPathComponent("overlap"),
                                           userAgent:"Test", concurrency:2, audioSpacing:0.8)
        let sharedURL = try await shared.start().audio!
        defer { shared.stop() }
        let abandoned = Task { try await read(sharedURL, range: "bytes=0-") }
        for _ in 0..<150 where shared.sample.audioBytes == 0 { try await Task.sleep(for:.milliseconds(5)) }
        require(shared.sample.audioActive == 1 && shared.sample.audioBytes > 0, "partial audio delivery")
        abandoned.cancel()
        _ = await abandoned.result
        async let one = read(sharedURL, range:"bytes=0-1048575")
        async let two = read(sharedURL, range:"bytes=0-1048575")
        let reads = try await (one,two)
        require(reads.0.0 == origin.bytes.prefix(unit) && reads.1.0 == reads.0.0, "replacement readers receive the full block")
        require(shared.sample.audioRequests == 1 && shared.sample.audioBytes == unit,
                "same audio block is not fetched again after reader cancellation")
        print("PASS cancelled audio reader, two reattachments, one origin transfer")
        let progress = try DirectStreamRelay(video:url.appendingPathComponent("overlap"), audio:nil,
                                             userAgent:"Test",bitrate:40_000_000,concurrency:3,paceVideo:true)
        let checked = try await progress.start()
        defer { progress.stop() }
        let (ordered,_) = try await read(checked.video, range:"bytes=0-")
        require(ordered == origin.bytes && progress.sample.peak >= 2 && progress.sample.peak <= 3,
                "valid advancing ranges must still overlap and arrive in order")
        print("PASS paced requests retain concurrent delivery after validated response")
        let priority = try DirectStreamRelay(video: url.appendingPathComponent("seek-priority"), audio: nil,
                                              userAgent: "Test", bitrate: 30_117_644, concurrency: 3, paceVideo: true)
        let moving = try await priority.start()
        defer { priority.stop() }
        async let oldRead = read(moving.video, range: "bytes=0-")
        for _ in 0..<100 where origin.seenDuringSeek.isEmpty { try await Task.sleep(for: .milliseconds(3)) }
        async let newRead = read(moving.video, range: "bytes=9437184-")
        for _ in 0..<100 where origin.seenDuringSeek.count < 2 { try await Task.sleep(for: .milliseconds(3)) }
        try await Task.sleep(for: .milliseconds(300))
        require(origin.seenDuringSeek == [0,9 * unit] && priority.sample.videoBytes >= 2 * unit,
                "no stale video refill after a newer seek starts")
        let (oldBody,newBody) = try await (oldRead,newRead)
        require(oldBody.0 == origin.bytes && newBody.0 == origin.bytes.suffix(from:9*unit) &&
                priority.sample.peak >= 2 && priority.sample.peak <= 3,
                "the earlier reader can resume when the seeker finishes")
        print("PASS active seek owns new video reads until its socket closes")
        let lecture = try DirectStreamRelay(video:url.appendingPathComponent("lecture"), audio:nil, userAgent:"Test", bitrate:2_411_104, paceVideo:true)
        let screen = try await lecture.start(prepareTracks:true)
        defer { lecture.stop() }
        try await Task.sleep(for:.milliseconds(300))
        require(lecture.sample.videoBytes <= 4 * unit, "an unattached decoder bounds its input")
        let (content, reply) = try await read(screen.video,range:"bytes=0-")
        require(reply.statusCode == 206 && content == origin.bytes &&
                origin.lectureReads == [0..<(8*unit), (8*unit)..<origin.bytes.count],
                "uninterrupted tvOS single-lane playback must not reopen at 4 MiB")
        let (rewind,_) = try await read(screen.video, range:"bytes=5242880-")
        require(rewind == origin.bytes.suffix(from:5*unit) && lecture.sample.videoRequests == 2,
                "the continuous path retains verified seek data")
        print("PASS bounded continuous single-lane playback across 4 MiB and cached rewind")
        let overlapping = try DirectStreamRelay(video: url.appendingPathComponent("overlap"), audio: nil,
                                                userAgent: "Test", bitrate: 2_411_104, paceVideo: true)
        let move = try await overlapping.start()
        defer { overlapping.stop() }
        let previous = Task { try await read(move.video, range: "bytes=0-") }
        for _ in 0..<100 where overlapping.sample.videoBytes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        require(overlapping.sample.active == 1, "overlap begins on an active stream")
        let (suffix,_) = try await read(move.video, range: "bytes=9437184-")
        previous.cancel()
        _ = await previous.result
        require(suffix == origin.bytes.suffix(from: 9 * unit) && overlapping.sample.peak == 1,
                "late seek takes the occupied lane before the old reader closes")
        print("PASS pending single-lane video yields to a tail seek")
        let denied = try DirectStreamRelay(video: url.appendingPathComponent("later-video"), audio: url,
                                           userAgent: "Test", bitrate: 2_411_104, paceVideo: true)
        let deniedURLs = try await denied.start()
        defer { denied.stop() }
        if let (prefix, _) = try? await read(deniedURLs.video, range: "bytes=0-") {
            require(prefix == origin.bytes.prefix(8 * unit), "only deliver the accepted video prefix")
        }
        let (_,blocked) = try await read(deniedURLs.video, range: "bytes=0-")
        let (_,sound) = try await read(deniedURLs.audio!, range: "bytes=0-")
        let refusal = denied.sample
        require(blocked.statusCode == 403 && sound.statusCode == 403 && refusal.refused == 403 &&
                refusal.failedRequest?.offset == 8 * unit && refusal.failedRequest?.video == true &&
                refusal.videoRequests == 2 && refusal.audioRequests == 0 && refusal.videoBytes == 8 * unit &&
                refusal.retries == 0 && refusal.fallbacks == 0 && refusal.active == 0,
                "a later video refusal is terminal for all readers, including cached rewind")
        print("PASS a later video 403 stops the session, no retry, no cache replay")
        let broken = try DirectStreamRelay(video:url.appendingPathComponent("broken"), audio:nil,
                                           userAgent:"Test",bitrate:30_117_644,concurrency:3,paceVideo:true)
        let retry = try await broken.start()
        defer { broken.stop() }
        _ = try? await read(retry.video,range:"bytes=0-")
        require(broken.sample.retries == 1 && broken.sample.limit == 3 && broken.sample.fallbacks == 0,
                "a repeated transport interruption does not disable valid byte ranges")
        let (reconnected,_) = try await read(retry.video,range:"bytes=262144-")
        require(reconnected == origin.bytes.suffix(from:262144) && broken.sample.peak >= 2,
                "a new reader after a broken transfer can still use parallel validated ranges")
        print("PASS repeated transport interruption preserves range mode and parallelism")
        print("PASS parallel audio/video startup, early and late attachment, partial cache hits and short first ranges")
        print("PASS bounded parallel relay, ordered audio/video, tail, seek cache, HEAD, truncation, offset fallback and refusal")
    }
}
