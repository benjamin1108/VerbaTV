import Foundation

// sidx defines the exact duration of every fragment. Sequence numbers begin at one.
struct SegmentIndex {
    let header: Data
    let durations: [Double]
    let starts: [Double]
    init(_ data: Data) throws {
        guard let box = data.range(of: Data("sidx".utf8)), box.lowerBound >= 4 else { throw StreamFault.missing }
        header = Data(data.prefix(box.lowerBound - 4))
        var reader = WireReader(data[box.upperBound...])
        let version = try reader.byte()
        _ = try reader.take(7)
        let scale = try reader.uint(4)
        guard scale > 0, version <= 1 else { throw StreamFault.truncated }
        _ = try reader.take(version == 0 ? 10 : 18)
        let count = try reader.uint(2)
        guard count > 0, count * 12 <= reader.available else { throw StreamFault.truncated }
        var times = [Double]()
        var offsets = [Double]()
        var total: Double = 0
        for _ in 0..<count {
            _ = try reader.uint(4)
            let ticks = try reader.uint(4)
            _ = try reader.uint(4)
            guard ticks > 0 else { throw StreamFault.truncated }
            offsets.append(total)
            times.append(Double(ticks) / Double(scale))
            total += times.last!
        }
        durations = times
        starts = offsets
    }
    func playlist(_ tag: Int) -> Data {
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-TARGETDURATION:\(Int(ceil(durations.max() ?? 10)))",
            "#EXT-X-MEDIA-SEQUENCE:1", "#EXT-X-MAP:URI=\"\(tag)-0.mp4\"",
        ]
        for (i, time) in durations.enumerated() {
            lines.append("#EXTINF:\(time),")
            lines.append("\(tag)-\(i+1).m4s")
        }
        lines.append("#EXT-X-ENDLIST\n")
        return Data(lines.joined(separator: "\n").utf8)
    }
}

actor SegmentStore {
    let spec: StreamRequest
    typealias Fetch = @Sendable (URLRequest) async throws -> Data
    private let fetch: Fetch
    private var remote: String
    private var cookie: Data?
    private var requestNumber = 0
    private var indexes = [Int: SegmentIndex]()
    private var cache = [String: Data]()
    private var order = [String]()
    private var size = 0
    private var inflight: Task<Void, Error>?
    private var fetching = UUID()
    private var stopped = false
    let diagnostics: PlaybackDiagnostics?
    private struct RangeFailure {
        let cause: Error
        let retryAt: TimeInterval?
        var requestedByPlayer: Bool
    }
    private var failures = [String: RangeFailure]()
    private var throttled: RangeFailure?
    private(set) var sessionFailure: Error?
    var deliveryDenied: Bool {
        if let http = sessionFailure as? HTTPFailure { return [401, 403].contains(http.status) }
        return sessionFailure as? StreamFault == .refused
    }

    init(spec: StreamRequest, url: String, diagnostics: PlaybackDiagnostics? = nil, fetch: @escaping Fetch = {
        try await Transport.fetch($0, limit: 48 * 1024 * 1024)
    }) {
        self.fetch = fetch
        self.spec = spec
        self.diagnostics = diagnostics
        remote = url
    }

    /// A failed look-ahead is not evidence about playback at the current clock.
    /// Only expose a range-specific error after a real AVPlayer delivery request.
    func deliveryFailure(at seconds: Double) -> Error? {
        if let sessionFailure { return sessionFailure }
        for track in [spec.video, spec.audio] {
            guard let sequence = indexes[track.itag]?.sequence(at: seconds) else { continue }
            let id = "\(track.itag)-\(sequence)"
            if let fault = failures[id], fault.requestedByPlayer, cache[id] == nil { return fault.cause }
        }
        return nil
    }

    private func remember(_ cause: Error, segments: Set<String>, speculative: Bool) {
        guard !stopped, !(cause is CancellationError), (cause as? URLError)?.code != .cancelled else { return }
        let safe: Error
        let terminal: Bool
        var retryAfter: TimeInterval?
        switch cause {
        case let fault as StreamFault:
            safe = fault
            terminal = [.refused, .verificationPending, .invalidConfig, .expired, .invalidHost].contains(fault)
            if fault == .truncated { retryAfter = 2 }
        case let http as HTTPFailure:
            safe = http
            terminal = http.status == 401 || http.status == 403
            if !http.permanent { retryAfter = max(2, Double(http.retry)) }
        case let network as URLError:
            safe = URLError(network.code)
            terminal = false
            retryAfter = 2
        default: return
        }
        if terminal && !speculative { sessionFailure = safe; return }
        let retryAt = retryAfter.map { ProcessInfo.processInfo.systemUptime + $0 }
        let failure = RangeFailure(cause: safe, retryAt: retryAt, requestedByPlayer: !speculative)
        if (safe as? HTTPFailure)?.status == 429 { throttled = failure }
        for id in segments where cache[id] == nil { failures[id] = failure }
    }

    private func checkFailure(for id: String, speculative: Bool) throws {
        if let sessionFailure { throw sessionFailure }
        let now = ProcessInfo.processInfo.systemUptime
        if let throttle = throttled, let deadline = throttle.retryAt, deadline > now { throw throttle.cause }
        throttled = nil
        guard let failure = failures[id] else { return }
        if let deadline = failure.retryAt, deadline <= now { failures[id] = nil; return }
        if !speculative { failures[id]?.requestedByPlayer = true }
        throw failure.cause
    }

    func prepare() async throws {
        try await request(at: 0)
        guard indexes[spec.audio.itag] != nil, indexes[spec.video.itag] != nil else { throw StreamFault.missing }
    }

    func stop() {
        stopped = true
        inflight?.cancel()
        cache.removeAll()
    }

    private func request(at time: Int, segments: Set<String> = [], speculative: Bool = false) async throws {
        var destination = remote
        let seconds = Double(time) / 1000
        for hop in 0..<3 {
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            if let sessionFailure { throw sessionFailure }
            let start = ProcessInfo.processInfo.systemUptime
            var bytes: Int?
            var signal: Int?
            func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            do {
                guard let endpoint = URL(string: destination + "&rn=\(requestNumber)"),
                      endpoint.scheme == "https", endpoint.host?.hasSuffix(".googlevideo.com") == true,
                      endpoint.user == nil, endpoint.port == nil || endpoint.port == 443
                else { throw StreamFault.invalidHost }
                requestNumber += 1
                var req = URLRequest(url: endpoint, timeoutInterval: 22)
                req.httpMethod = "POST"
                req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
                req.setValue(YouTube.agent, forHTTPHeaderField: "User-Agent")
                req.httpBody = spec.encode(position: time, cookie: cookie)
                diagnostics?.record(.segment, position: seconds)
                let data = try await fetch(req)
                bytes = data.count
                try Task.checkCancellation()
                guard !stopped else { throw CancellationError() }
                let response = try StreamResponse(data) { signal = $0 }
                if let next = response.redirect {
                    diagnostics?.record(.redirect, position: seconds, sabr: 43, bytes: bytes, elapsedMS: elapsed())
                    guard hop < 2 else { throw StreamFault.invalidHost }
                    destination = next
                    continue
                }
                // Initial indexes are usable before playback starts, but repeating
                // them alone cannot fulfill a later media request on either track.
                if response.protectionStatus == 2, !segments.isEmpty,
                   !response.parts.contains(where: { part in
                       part.index > 0 && !part.data.isEmpty &&
                           (part.track == spec.video.itag || part.track == spec.audio.itag)
                   }) {
                    throw StreamFault.verificationPending
                }
                try accept(response)
                remote = destination
                diagnostics?.record(.segmentResponse, position: seconds, sabr: signal, bytes: bytes, elapsedMS: elapsed())
                return
            } catch {
                let cancelled = stopped || Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled { remember(error, segments: segments, speculative: speculative) }
                diagnostics?.record(cancelled ? .cancelled : .failure, position: seconds,
                                    status: (error as? HTTPFailure)?.status, sabr: signal, bytes: bytes,
                                    elapsedMS: elapsed(), error: error)
                if cancelled { throw CancellationError() }
                throw error
            }
        }
    }

    private func accept(_ response: StreamResponse) throws {
        cookie = response.cookie ?? cookie
        for part in response.parts where [spec.audio.itag, spec.video.itag].contains(part.track) {
            if part.index == 0 {
                if indexes[part.track] == nil { indexes[part.track] = try SegmentIndex(part.data) }
            } else if part.index > 0, !part.data.isEmpty {
                let id = "\(part.track)-\(part.index)"
                failures[id] = nil
                if cache[id] == nil {
                    cache[id] = part.data
                    size += part.data.count
                    order.append(id)
                }
            }
        }
        while size > 40 * 1024 * 1024 && order.count > 2 {
            size -= cache.removeValue(forKey: order.removeFirst())?.count ?? 0
        }
    }

    func prepareChapter(at seconds: Double) async throws {
        let keys = try [spec.video, spec.audio].map { track -> String in
            guard !stopped, let index = indexes[track.itag],
                  let sequence = index.sequence(at: seconds) else { throw StreamFault.missing }
            return "\(track.itag)-\(sequence)"
        }
        let target = Set(keys)
        for key in keys {
            try Task.checkCancellation()
            let media = try await read(key + ".m4s", chapter: target)
            guard !media.isEmpty else { throw StreamFault.truncated }
        }
    }

    func deliver(_ path: String) async throws -> Data {
        try await read(path)
    }

    private func read(_ path: String, chapter: Set<String> = []) async throws -> Data {
        guard !stopped else { throw CancellationError() }
        let video = spec.video
        let audio = spec.audio
        if path == "master.m3u8" {
            let peak = max(1_000_000, video.rate + audio.rate)
            return Data(
                """
                #EXTM3U
                #EXT-X-VERSION:7
                #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="original",NAME="Audio",DEFAULT=YES,AUTOSELECT=YES,URI="\(audio.itag).m3u8"
                #EXT-X-STREAM-INF:BANDWIDTH=\(peak),CODECS="\(video.codec),\(audio.codec)",AUDIO="original"
                \(video.itag).m3u8\n
                """.utf8)
        }
        let components = path.split(whereSeparator: { $0 == "-" || $0 == "." })
        guard let first = components.first, let tag = Int(first), let idx = indexes[tag] else {
            throw StreamFault.missing
        }
        if path == "\(tag).m3u8" { return idx.playlist(tag) }
        guard components.count == 3, let n = Int(components[1]), n >= 0, n <= idx.durations.count else {
            throw StreamFault.missing
        }
        if n == 0 { return idx.header }
        let id = "\(tag)-\(n)"
        if let data = cache[id] { return data }
        let requested: Set<String> = chapter.isEmpty ? [id] : chapter
        try checkFailure(for: id, speculative: !chapter.isEmpty)
        // Coalesce parallel AVPlayer video and audio requests. A seek may miss that batch.
        for offset in [50, 500, 0] {
            while let task = inflight {
                let observed = fetching
                _ = try? await task.value
                if observed == fetching { inflight = nil }
                try Task.checkCancellation()
                if let data = cache[id] { return data }
            }
            guard !stopped else { throw CancellationError() }
            if let data = cache[id] { return data }
            try checkFailure(for: id, speculative: !chapter.isEmpty)
            try Task.checkCancellation()
            let start = Int(idx.starts[n - 1] * 1000) + min(offset, Int(idx.durations[n - 1] * 500))
            let task = Task { try await self.request(at: start, segments: requested, speculative: !chapter.isEmpty) }
            let serial = UUID()
            fetching = serial
            inflight = task
            defer { if fetching == serial { inflight = nil } }
            try await task.value
        }
        guard let data = cache[id] else {
            remember(StreamFault.truncated, segments: requested, speculative: !chapter.isEmpty)
            diagnostics?.record(.failure, position: idx.starts[n - 1], error: StreamFault.truncated)
            throw StreamFault.truncated
        }
        return data
    }
}
