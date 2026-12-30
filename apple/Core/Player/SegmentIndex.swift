import Foundation

// sidx defines the exact duration of every fragment. Sequence numbers begin at one.
struct SegmentIndex {
    let header: Data
    let durations: [Double]
    let starts: [Double]
    init(header: Data, durations: [Double], starts: [Double]) {
        self.header = header
        self.durations = durations
        self.starts = starts
    }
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
    private let renewal: PlaybackRenewal?
    private var verification = PlaybackVerification()
    private var replacementConfig: Data?
    private var renewing = false
    var waitingForServer: Bool {
        !stopped && sessionFailure == nil && (renewing || (notBefore.map { $0 > .now } ?? false))
    }
    private var playbackState = PlaybackSessionState()
    private var network = PlaybackDelivery()
    private var rate = 1.0
    private var notBefore: ContinuousClock.Instant?

    func setPlaybackRate(_ value: Double) { rate = value }
    private var indexes = [Int: SegmentIndex]()
    private var cache = [String: Data]()
    private var order = [String]()
    private var size = 0
    private var inflight: Task<Void, Error>?
    private var fetching = UUID()
    private let indexed: (video: IndexedMedia, audio: IndexedMedia, fetch: IndexedMedia.Fetch?)?
    private var preparing: Task<[Int: IndexedMedia.Prepared], Error>?
    private var prepared = [Int: IndexedMedia.Prepared]()
    private struct RangeJob {
        let key: String
        let task: Task<Data, Error>
        var waiters = Set<UUID>()
        var forPlayer = false
    }
    private var downloads = [Int: RangeJob]()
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

    init(spec: StreamRequest, url: String, diagnostics: PlaybackDiagnostics? = nil,
         renewal: PlaybackRenewal? = nil, fetch: @escaping Fetch = {
        try await Transport.fetch($0, limit: 48 * 1024 * 1024)
    }) {
        self.fetch = fetch
        self.renewal = renewal
        self.spec = spec
        self.diagnostics = diagnostics
        remote = url
        indexed = nil
    }

    init(spec: StreamRequest, indexedVideo: IndexedMedia, indexedAudio: IndexedMedia,
         diagnostics: PlaybackDiagnostics? = nil, rangeFetch: IndexedMedia.Fetch? = nil) {
        self.spec = spec
        self.diagnostics = diagnostics
        indexed = (indexedVideo, indexedAudio, rangeFetch)
        renewal = nil
        // This store owns one transport for its entire lifetime.
        remote = ""
        fetch = { _ in throw StreamFault.invalidConfig }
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
        if (safe as? StreamFault) == .refused || [401, 403].contains((safe as? HTTPFailure)?.status ?? 0) {
            verification.blockRenewal()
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
        if indexed != nil { return try await prepareIndexed() }
        try await request(at: 0)
        guard indexes[spec.audio.itag] != nil, indexes[spec.video.itag] != nil else { throw StreamFault.missing }
    }

    func stop() {
        stopped = true
        inflight?.cancel()
        preparing?.cancel()
        for job in downloads.values { job.task.cancel() }
        prepared.removeAll()
        playbackState = PlaybackSessionState()
        cookie = nil
        replacementConfig = nil
        cache.removeAll()
    }

    private func request(at time: Int, segments: Set<String> = [], speculative: Bool = false) async throws {
        var destination = remote
        let seconds = Double(time) / 1000
        var redirects = 0
        // Each continuation consumes a redirect or empty-response budget.
        while true {
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            if let sessionFailure { throw sessionFailure }
            if let notBefore, notBefore > .now {
                try await Task.sleep(until: notBefore, clock: .continuous)
                guard !stopped else { throw CancellationError() }
            }
            let start = ProcessInfo.processInfo.systemUptime
            var bytes: Int?
            var signal: Int?
            func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            do {
                let separator = destination.contains("?") ? "&" : "?"
                guard let endpoint = IndexedMedia.mediaURL(destination + separator + "rn=\(requestNumber)")
                else { throw StreamFault.invalidHost }
                requestNumber += 1
                var req = URLRequest(url: endpoint, timeoutInterval: 22)
                req.httpMethod = "POST"
                req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
                req.setValue(YouTube.agent, forHTTPHeaderField: "User-Agent")
                let ranges = [spec.video, spec.audio].compactMap { track in
                    indexes[track.itag]?.cachedRange(for: track, around: seconds) { seq in
                        cache["\(track.itag)-\(seq)"] != nil
                    }
                }
                let current = StreamRequest(video: spec.video, audio: spec.audio, config: replacementConfig ?? spec.config)
                req.httpBody = current.encode(position: time, cookie: cookie, context: playbackState.encoded,
                                              buffered: ranges, rate: rate, bandwidth: network.bandwidth)
                diagnostics?.record(.segment, position: seconds)
                let data = try await fetch(req)
                bytes = data.count
                try Task.checkCancellation()
                guard !stopped else { throw CancellationError() }
                let response = try StreamResponse(data, retainingPendingPolicy: true) { signal = $0 }
                if let next = response.redirect {
                    guard redirects < 2, IndexedMedia.mediaURL(next) != nil else { throw StreamFault.invalidHost }
                    redirects += 1
                    updatePolicy(response)
                    diagnostics?.record(.redirect, position: seconds, sabr: 43, bytes: bytes, elapsedMS: elapsed())
                    destination = next
                    continue
                }
                let hasMedia = response.parts.contains { part in
                    part.index > 0 && !part.data.isEmpty &&
                        (part.track == spec.video.itag || part.track == spec.audio.itag)
                }
                let initial = segments.isEmpty
                if initial, response.protectionStatus == 2, !hasMedia,
                   !response.parts.contains(where: { $0.index == 0 && !$0.data.isEmpty }) {
                    throw StreamFault.verificationPending
                }
                let decision = verification.complete(status: response.protectionStatus,
                    maximumRetries: response.maximumRetries, initialization: initial, hasMedia: hasMedia,
                    canRenew: renewal != nil && !speculative, backoff: response.backoffMS > 0)
                updatePolicy(response)
                switch decision {
                case .stop:
                    throw StreamFault.verificationPending
                case .wait(let milliseconds):
                    diagnostics?.record(.pendingWait, position: seconds, sabr: signal, elapsedMS: milliseconds)
                    try await Task.sleep(for: .milliseconds(milliseconds))
                    continue
                case .renew:
                    diagnostics?.record(.renewal, position: seconds, sabr: signal)
                    try await renewPending()
                    destination = remote
                    continue
                case .accept:
                    try accept(response)
                }
                if hasMedia { network.observe(bytes: data.count, milliseconds: elapsed()) }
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

    /// Apply policy to the next request, even when the current response redirects.
    /// Backoff must not discard good bytes or invent a transport status.
    private func updatePolicy(_ response: StreamResponse) {
        cookie = response.cookie ?? cookie
        playbackState.apply(response.mutations)
        if response.backoffMS > 0 {
            let delay = min(Int(Int32.max), response.backoffMS)
            notBefore = ContinuousClock.now.advanced(by: .milliseconds(delay))
            diagnostics?.record(.backoff, elapsedMS: delay)
        }
    }

    private func renewPending() async throws {
        guard let renewal, !stopped, !verification.blocked else { throw StreamFault.verificationPending }
        renewing = true
        defer { renewing = false }
        let fresh: PlaybackRenewal.Session
        do {
            fresh = try await renewal.replacement(previous: spec.config)
        } catch let failure as HTTPFailure where [401, 403, 429].contains(failure.status) {
            throw failure
        } catch {
            try Task.checkCancellation()
            // A failed renewal never enters the ordinary player restart path.
            throw StreamFault.verificationPending
        }
        guard !stopped else { throw CancellationError() }
        remote = fresh.endpoint.absoluteString
        replacementConfig = fresh.configuration
        requestNumber = 0
        cookie = nil
        playbackState = PlaybackSessionState()
    }

    private func accept(_ response: StreamResponse) throws {
        for part in response.parts where [spec.audio.itag, spec.video.itag].contains(part.track) {
            if part.index == 0 {
                if indexes[part.track] == nil { indexes[part.track] = try SegmentIndex(part.data) }
            } else if part.index > 0, !part.data.isEmpty {
                insert(part.data, for: "\(part.track)-\(part.index)")
            }
        }
        trim()
    }

    private func insert(_ data: Data, for id: String) {
        failures[id] = nil
        guard cache[id] == nil else { return }
        cache[id] = data
        size += data.count
        order.append(id)
    }

    private func trim() {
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
        if indexed != nil {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for key in keys {
                    group.addTask { _ = try await self.read(key + ".m4s", chapter: target) }
                }
                while try await group.next() != nil {}
            }
            return
        }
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
        if indexed != nil {
            return try await readIndexed(tag, n, key: id, speculative: !chapter.isEmpty)
        }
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

private extension SegmentStore {
    func prepareIndexed() async throws {
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        guard let indexed, !indexed.video.isAudio, indexed.audio.isAudio, spec.video.itag != spec.audio.itag
        else { throw StreamFault.invalidConfig }
        guard prepared.isEmpty else { return }
        try checkFailure(for: "init", speculative: false)
        let video = spec.video.itag
        let audio = spec.audio.itag
        let task = preparing ?? Task {
            try await withThrowingTaskGroup(of: (Int, IndexedMedia.Prepared).self) { group in
                group.addTask { (video, try await indexed.video.prepare(fetch: indexed.fetch)) }
                group.addTask { (audio, try await indexed.audio.prepare(fetch: indexed.fetch)) }
                var tracks = [Int: IndexedMedia.Prepared]()
                for try await (id, track) in group { tracks[id] = track }
                return tracks
            }
        }
        preparing = task
        defer { preparing = nil }
        do {
            let tracks = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            prepared = tracks
            indexes = tracks.mapValues(\.index)
        } catch {
            remember(error, segments: ["init"], speculative: false)
            throw error
        }
    }

    /// One network request per track. A seek may share the player's request, but
    /// cancelling just that seek must never cancel a fragment still needed on screen.
    func readIndexed(_ tag: Int, _ sequence: Int, key: String, speculative: Bool) async throws -> Data {
        while let job = downloads[tag], job.key != key || job.task.isCancelled {
            _ = await job.task.result
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        if let bytes = cache[key] { return bytes }
        try checkFailure(for: key, speculative: speculative)
        guard let track = prepared[tag] else { throw StreamFault.missing }
        if downloads[tag] == nil {
            let task = Task { try await self.download(track, tag: tag, sequence: sequence, key: key) }
            downloads[tag] = RangeJob(key: key, task: task)
        }
        guard let task = downloads[tag]?.task else { throw StreamFault.missing }
        let waiter = UUID()
        downloads[tag]?.waiters.insert(waiter)
        if !speculative { downloads[tag]?.forPlayer = true }
        return try await withTaskCancellationHandler {
            let data = try await task.value
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            return data
        } onCancel: {
            Task { await self.cancelWaiter(waiter, tag: tag) }
        }
    }

    func cancelWaiter(_ waiter: UUID, tag: Int) {
        guard downloads[tag]?.waiters.remove(waiter) != nil else { return }
        if downloads[tag]?.waiters.isEmpty == true { downloads[tag]?.task.cancel() }
    }

    func download(_ track: IndexedMedia.Prepared, tag: Int, sequence: Int, key: String) async throws -> Data {
        defer { downloads[tag] = nil }
        let seconds = track.index.starts[sequence - 1]
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        diagnostics?.record(.segment, position: seconds)
        do {
            let data = try await track.segment(sequence)
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            insert(data, for: key)
            trim()
            diagnostics?.record(.segmentResponse, position: seconds, status: 206, bytes: data.count, elapsedMS: elapsed())
            return data
        } catch {
            let cancelled = stopped || Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            if !cancelled { remember(error, segments: [key], speculative: downloads[tag]?.forPlayer != true) }
            diagnostics?.record(cancelled ? .cancelled : .failure, position: seconds,
                                status: (error as? HTTPFailure)?.status, elapsedMS: elapsed(), error: error)
            if cancelled { throw CancellationError() }
            throw error
        }
    }
}
