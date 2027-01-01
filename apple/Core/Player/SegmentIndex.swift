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
        var total = 0
        for _ in 0..<count {
            _ = try reader.uint(4)
            let ticks = try reader.uint(4)
            _ = try reader.uint(4)
            guard ticks > 0 else { throw StreamFault.truncated }
            offsets.append(Double(total) / Double(scale))
            times.append(Double(ticks) / Double(scale))
            total += ticks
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
    nonisolated let meter = RelayMeter()
    private var parallelism = 1
    private var lookahead = Set<String>()
    private var parallelAllowed = true
    private var prefetchEnabled = true
    private var playerReading = false
    private var playerLead = 0.0

    func configureConcurrency(_ requested: Int) {
        let window = RelayWindow(bitrate: spec.video.rate, requested: requested)
        parallelism = window.limit
        prefetchEnabled = window.segmented
        playerReading = true
        meter.update { $0.limit = window.limit }
    }
    typealias Fetch = @Sendable (URLRequest) async throws -> Data
    private let fetch: Fetch
    private var remote: String
    private var cookie: Data?
    private var requestNumber = 0
    private let renewal: PlaybackRenewal?
    private var verification = PlaybackVerification()
    private var replacementConfig: Data?
    private var videoFormats: Set<Data>?
    private var handoffDenied = false
    private var renewing = false
    var waitingForServer: Bool {
        !stopped && sessionFailure == nil && (renewing || (notBefore.map { $0 > .now } ?? false))
    }
    private var playbackState = PlaybackSessionState()
    private var network = PlaybackDelivery()
    private var throughput = StreamBandwidth()
    private var generation: UInt64 = 0
    private var handoffOwner: UUID?
    private var handoffUntil = 0.0
    private var lastReserve = 0.0
    struct Snapshot {
        let seconds: Double
        let budget: Int?
        let bytes: Int
    }

    func reposition(_ epoch: UInt64, to position: Double) {
        guard generation < epoch, position.isFinite else { return }
        generation = epoch
        playerLead = 0
        handoffOwner = nil
        handoffUntil = 0
        cancelRefill()
        if let job = inflight, job.task.isCancelled { inflight = nil }
        consumed = position
        policy = ReservePolicy()
    }

    func contiguous(from position: Double) -> Double {
        guard position.isFinite, !stopped else { return 0 }
        return max(0, min(frontier(spec.video.itag, from: position).end,
                          frontier(spec.audio.itag, from: position).end) - position)
    }

    var canAdapt: Bool {
        !stopped && sessionFailure == nil && !verification.blocked && !verification.pending
            && failures.isEmpty && !deliveryDenied && memory.prefetch >= 4 * MemoryAllowance.mib
    }

    private var activeSession: PlaybackRenewal.Session? {
        guard canAdapt, !handoffDenied, !waitingForServer, indexed == nil,
              let endpoint = IndexedMedia.mediaURL(remote) else { return nil }
        return .init(endpoint: endpoint, configuration: replacementConfig ?? spec.config, videoFormats: videoFormats)
    }

    func beginHandoff(_ owner: UUID) -> PlaybackRenewal.Session? {
        guard handoffOwner == nil, let session = activeSession else { return nil }
        handoffOwner = owner
        handoffUntil = ProcessInfo.processInfo.systemUptime + min(14, max(0, lastReserve / rate - 2))
        cancelRefill()
        return session
    }

    func acceptsHandoff(_ owner: UUID, session: PlaybackRenewal.Session) -> Bool {
        handoffOwner == owner && activeSession == session
    }

    func declineHandoff(_ owner: UUID) {
        if handoffOwner == owner { handoffDenied = true }
    }

    func endHandoff(_ owner: UUID) {
        guard handoffOwner == owner else { return }
        handoffOwner = nil
        handoffUntil = 0
    }

    func update(epoch: UInt64, position: Double, loaded: Double, speed: Double, active: Bool,
                automatic: Bool = false) -> Snapshot? {
        guard !stopped, generation <= epoch, position.isFinite, position >= 0, loaded.isFinite else { return nil }
        reposition(epoch, to: position)
        rate = max(0.25, min(4, speed))
        playerReading = active && ProcessInfo.processInfo.systemUptime >= handoffUntil
        playerLead = max(0,loaded)
        let seconds = updateBuffer(position: position, loaded: loaded, active: playerReading)
        lastReserve = seconds
        let budget = active && automatic && canAdapt && verification.confirmed && indexed == nil
            ? throughput.budget(speed: rate, demand: spec.video.rate + spec.audio.rate, reserve: seconds) : nil
        return Snapshot(seconds: seconds, budget: budget, bytes: cache.size)
    }

    private var rate = 1.0
    private var notBefore: ContinuousClock.Instant?

    func setPlaybackRate(_ value: Double) { rate = value }
    private var indexes = [Int: SegmentIndex]()
    private var memory = MemoryAllowance.current(retained: 0)
    private var cache = MediaCache(limit: MemoryAllowance.current(retained: 0).maximum)
    private var consumed = 0.0
    private var nextMemoryCheck = 0.0
    private var policy = ReservePolicy()
    private var refill: Task<Void, Never>?
    private var refillKey: String?
    private var refillID = UUID()
    private var refillPausedUntil = 0.0
    private var demand = 0
    private var reservations = [UUID: Set<String>]()
    private struct Batch {
        let id = UUID()
        let keys: Set<String>
        let task: Task<Void, Error>
        var readers = Set<UUID>()
    }
    private var inflight: Batch?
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
        let pendingLookAhead: Bool
    }
    private var failures = [String: RangeFailure]()
    private var throttled: RangeFailure?
    private(set) var sessionFailure: Error?
    var deliveryDenied: Bool {
        if let http = sessionFailure as? HTTPFailure { return [401, 403].contains(http.status) }
        return sessionFailure as? StreamFault == .refused
    }

    // Record the actual HTTP result separately from UMP protection status.
    // Synthetic transports never report a fabricated HTTP code.
    static func validateResponse(_ response: HTTPURLResponse, diagnostics: PlaybackDiagnostics?) throws {
        diagnostics?.record(.sabrHTTP, status: response.statusCode)
        guard (200..<300).contains(response.statusCode) else {
            let delay = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
            throw HTTPFailure(status: response.statusCode, retry: max(0, delay))
        }
        guard response.expectedContentLength <= 48 * 1024 * 1024 else { throw StreamFault.truncated }
    }

    init(spec: StreamRequest, url: String, diagnostics: PlaybackDiagnostics? = nil,
         renewal: PlaybackRenewal? = nil, videoFormats: Set<Data>? = nil, fetch: Fetch? = nil) {
        self.videoFormats = videoFormats
        self.fetch = fetch ?? { request in
            try await RangeSession.shared.read(request, limit: 48 * 1024 * 1024) { response in
                #if VERBA_PLAYER_QA && os(tvOS)
                if [401, 403, 429].contains(response.statusCode) {
                    TVMediaFailure.reviewResponse(response, for: request)
                }
                #endif
                try Self.validateResponse(response, diagnostics: diagnostics)
            }
        }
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
            guard let index = indexes[track.itag], let sequence = index.sequence(at: seconds) else { continue }
            // At the end of the last decodable sample AVPlayer can stop just
            // short of the next fragment. Match the same 150 ms stall window
            // as Playback.tick, only after a real read, never across a gap.
            for n in sequence...min(index.starts.count, sequence + 1) {
                guard index.starts[n - 1] <= seconds + 0.15 else { break }
                let id = "\(track.itag)-\(n)"
                if let fault = failures[id], fault.requestedByPlayer, cache[id] == nil { return fault.cause }
            }
        }
        return nil
    }

    // A seek can detach its last reader after the transport has already
    // received a refusal. Keep the verdict on this range even though the
    // caller is cancelled. A cancelled connection alone proves nothing.
    private func cancelledTransfer(_ error: Error) -> Bool {
        if stopped { return true }
        if let http = error as? HTTPFailure, [401, 403, 429].contains(http.status) { return false }
        if error as? StreamFault == .refused { return false }
        return Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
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
        let pending = speculative && safe as? StreamFault == .verificationPending &&
            verification.mayRequestMedia && !waitingForServer
        let failure = RangeFailure(cause: safe, retryAt: retryAt, requestedByPlayer: !speculative,
                                   pendingLookAhead: pending)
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
        if !speculative, failure.pendingLookAhead, !failure.requestedByPlayer, verification.admitDemand() {
            failures[id] = nil
            return
        }
        if !speculative { failures[id]?.requestedByPlayer = true }
        throw failure.cause
    }

    func prepare(resume: Double = 0) async throws {
        if indexed != nil {
            try await prepareIndexed()
        } else {
            do { try await request(at: 0) }
            catch let error as HTTPFailure where error.retry == 0 && [500, 502, 503, 504].contains(error.status) {
                try await Task.sleep(for: .milliseconds(300))
                try await request(at: 0)
            }
            guard indexes[spec.audio.itag] != nil, indexes[spec.video.itag] != nil else { throw StreamFault.missing }
        }
        // A bookmark is real playback demand. Verify both tracks before
        // AVPlayer can replace the confirmed position with an unreadable clock.
        if resume.isFinite, resume > 0 {
            diagnostics?.record(.preflight, position: resume)
            try await preparePosition(at: resume, isResume: true)
            diagnostics?.record(.preflightReady, position: resume)
        }
    }

    func stop() {
        stopped = true
        cancelRefill()
        inflight?.task.cancel()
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
                let current = StreamRequest(video: spec.video, audio: spec.audio, config: replacementConfig ?? spec.config, client: spec.client)
                let req = try makeRequest(destination, instant: seconds, time: time, current: current, context: playbackState.encoded)
                diagnostics?.record(.segment, position: seconds)
                let data = try await measuredRead(req)
                bytes = data.count
                try Task.checkCancellation()
                guard !stopped else { throw CancellationError() }
                let response: StreamResponse
                do {
                    response = try StreamResponse(data, retainingPendingPolicy: true) { code in
                        signal = code
                        if (0...3).contains(code) {
                            diagnostics?.recordVerification(status: code,
                                attached: StreamRequest.proofAttached(in: req.httpBody), at: seconds)
                        }
                    }
                } catch StreamFault.refused {
                    // A response byte count includes control messages. Check
                    // the entire envelope without consuming any denied media.
                    diagnostics?.record(.refusedPayload, position: seconds, sabr: 3,
                                        bytes: StreamResponse.mediaByteCount(in: data))
                    throw StreamFault.refused
                }
                if let next = response.redirect {
                    guard redirects < 2, IndexedMedia.mediaURL(next) != nil else { throw StreamFault.invalidHost }
                    redirects += 1
                    verification.observe(status: response.protectionStatus, maximumRetries: response.maximumRetries)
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
                    try accept(response, requested: segments, speculative: speculative)
                }
                if hasMedia {
                    network.observe(bytes: data.count, milliseconds: elapsed())
                    throughput.record(bytes: data.count, elapsed: Double(elapsed()) / 1000)
                }
                remote = destination
                diagnostics?.record(.segmentResponse, position: seconds, sabr: signal, bytes: bytes, elapsedMS: elapsed())
                return
            } catch {
                let cancelled = cancelledTransfer(error)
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
        videoFormats = fresh.videoFormats
        requestNumber = 0
        cookie = nil
        playbackState = PlaybackSessionState()
    }

    private func accept(_ response: StreamResponse, requested: Set<String>, speculative: Bool) throws {
        let selected = response.parts.filter { $0.track == spec.audio.itag || $0.track == spec.video.itag }
        // The two tracks can arrive in either order, including data before its index.
        for part in selected where part.index == 0 && indexes[part.track] == nil {
            indexes[part.track] = try SegmentIndex(part.data)
        }
        // Admit explicitly requested fragments first. Extra parts must never
        // displace the bytes the current AVPlayer read is waiting for.
        for priority in [true, false] {
            for part in selected where part.index > 0 && !part.data.isEmpty {
                let id = "\(part.track)-\(part.index)"
                guard requested.contains(id) == priority else { continue }
                insert(part.data, tag: part.track, sequence: part.index, speculative: speculative || !priority,
                       protected: requested)
            }
        }
    }

    private func insert(_ data: Data, tag: Int, sequence: Int, speculative: Bool, protected: Set<String> = []) {
        guard let index = indexes[tag], (1...index.starts.count).contains(sequence) else { return }
        let end = index.starts[sequence - 1] + index.durations[sequence - 1]
        let id = "\(tag)-\(sequence)"
        let reserved = reservations.values.reduce(protected) { $0.union($1) }
        let budget = refillKey == nil ? memory.maximum : memory.prefetch
        if cache.insert(id, data: data, end: end, consumed: consumed, speculative: speculative,
                        prefetchBudget: budget, protected: reserved) {
            failures[id] = nil
        }
    }

    func prepareChapter(at seconds: Double) async throws {
        try await preparePosition(at: seconds, isResume: false)
    }

    private func preparePosition(at seconds: Double, isResume: Bool) async throws {
        try Task.checkCancellation()
        cancelRefill()
        let keys = try [spec.video, spec.audio].map { track -> String in
            guard !stopped, let index = indexes[track.itag],
                  let sequence = index.sequence(at: seconds) else { throw StreamFault.missing }
            return "\(track.itag)-\(sequence)"
        }
        let target = Set(keys)
        let lookAhead: Set<String> = isResume ? [] : target
        let reservation = UUID()
        reservations[reservation] = target
        defer { reservations[reservation] = nil }
        if indexed != nil {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for key in keys {
                    group.addTask { _ = try await self.read(key + ".m4s", chapter: lookAhead) }
                }
                while try await group.next() != nil {}
            }
        } else {
            for key in keys {
                try Task.checkCancellation()
                _ = try await read(key + ".m4s", chapter: lookAhead)
            }
        }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        guard keys.allSatisfy({ cache[$0] != nil }) else { throw StreamFault.truncated }
    }

    func deliver(_ path: String) async throws -> Data {
        demand += 1
        defer { demand -= 1 }
        let result = try await read(path)
        // MPV's demuxer can keep the proxy busy for an entire clip. Let the last
        // consumer arm lookahead at the handoff rather than waiting for an idle poll.
        if demand == 1, path.hasSuffix(".m4s"), playerReading, parallelism > 1, parallelAllowed,
           refill == nil, !Task.isCancelled, ProcessInfo.processInfo.systemUptime >= handoffUntil {
            _ = updateBuffer(position: consumed, loaded: playerLead, active: true, handingOff: true)
        }
        return result
    }

    private func waitForBatch(_ batch: Batch) async throws {
        let reader = UUID()
        inflight?.readers.insert(reader)
        try await withTaskCancellationHandler {
            let outcome = await batch.task.result
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            try outcome.get()
        } onCancel: {
            Task { await self.cancelReader(reader, batch: batch.id) }
        }
    }

    private func cancelReader(_ reader: UUID, batch: UUID) {
        guard inflight?.id == batch, inflight?.readers.remove(reader) != nil else { return }
        if inflight?.readers.isEmpty == true { inflight?.task.cancel() }
    }

    private func read(_ path: String, chapter: Set<String> = [], prefetch: Bool = false) async throws -> Data {
        try Task.checkCancellation()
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
        if !prefetch, lookahead.contains(id), let refill {
            await refill.value
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            if let data = cache[id] { return data }
        }
        if !prefetch, let refillKey, refillKey != id, inflight?.keys.contains(id) != true { cancelRefill() }
        if indexed != nil {
            return try await readIndexed(tag, n, key: id, speculative: !chapter.isEmpty)
        }
        let requested: Set<String> = chapter.isEmpty ? [id] : chapter
        try checkFailure(for: id, speculative: !chapter.isEmpty)
        // Coalesce parallel AVPlayer video and audio requests. A seek may miss that batch.
        for offset in prefetch ? [50] : [50, 500, 0] {
            while let task = inflight {
                if task.keys.contains(id), !task.task.isCancelled {
                    // A delivery reader can join a chapter request. Cancelling
                    // just one of them must not interrupt the other reader.
                    _ = try? await waitForBatch(task)
                } else {
                    _ = await task.task.result
                }
                if inflight?.id == task.id { inflight = nil }
                try Task.checkCancellation()
                if let data = cache[id] { return data }
            }
            guard !stopped else { throw CancellationError() }
            if let data = cache[id] { return data }
            try checkFailure(for: id, speculative: !chapter.isEmpty)
            try Task.checkCancellation()
            let start = Int((idx.starts[n - 1] * 1000).rounded(.up)) + min(offset, Int(idx.durations[n - 1] * 500))
            // A dual-track response can satisfy the other reader even
            // when sequence numbers differ. Protect that shared download.
            let instant = Double(start) / 1000
            var covered = requested
            for track in [video, audio] {
                if let other = indexes[track.itag]?.sequence(at: instant) {
                    covered.insert("\(track.itag)-\(other)")
                }
            }
            let affected = prefetch ? covered : requested
            let task = Task { try await self.request(at: start, segments: affected, speculative: !chapter.isEmpty) }
            let batch = Batch(keys: covered, task: task)
            inflight = batch
            defer { if inflight?.id == batch.id { inflight = nil } }
            try await waitForBatch(batch)
        }
        guard let data = cache[id] else {
            if prefetch { throw StreamFault.truncated }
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
            let result = await task.result
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            return try result.get()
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
            let audio = tag == spec.audio.itag
            meter.begin(audio: audio)
            defer { meter.end(audio: audio) }
            let data = try await track.segment(sequence)
            meter.update { if audio { $0.audioBytes += Int64(data.count) } else { $0.videoBytes += Int64(data.count) } }
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            let speculative = downloads[tag]?.forPlayer != true
            insert(data, tag: tag, sequence: sequence, speculative: speculative)
            if speculative && cache[key] == nil { throw StreamFault.truncated }
            network.observe(bytes: data.count, milliseconds: elapsed())
            diagnostics?.record(.segmentResponse, position: seconds, status: 206, bytes: data.count, elapsedMS: elapsed())
            return data
        } catch {
            let cancelled = cancelledTransfer(error)
            if !cancelled { remember(error, segments: [key], speculative: downloads[tag]?.forPlayer != true) }
            diagnostics?.record(cancelled ? .cancelled : .failure, position: seconds,
                                status: (error as? HTTPFailure)?.status, elapsedMS: elapsed(), error: error)
            if cancelled { throw CancellationError() }
            throw error
        }
    }
}

extension SegmentStore {
    /// AVPlayer's loaded ranges may extend past bytes already evicted here.
    /// Starting at that edge, walk each index separately, stopping at the first hole.
    private func frontier(_ tag: Int, from edge: Double) -> (end: Double, missing: String?) {
        guard let index = indexes[tag], var n = index.sequence(at: edge) else { return (edge, nil) }
        var end = edge
        while n <= index.starts.count {
            let id = "\(tag)-\(n)"
            guard cache[id] != nil else { return (end, id) }
            end = n < index.starts.count ? index.starts[n] : index.starts[n - 1] + index.durations[n - 1]
            n += 1
        }
        return (end, nil)
    }

    func cancelRefill() {
        refillID = UUID()
        lookahead.removeAll()
        if let refillKey, let job = inflight, job.keys.contains(refillKey), job.readers.count <= 1, demand == 0 {
            job.task.cancel()
            inflight = nil
        }
        refill?.cancel()
        refill = nil
        refillKey = nil
    }

    /// One bounded refill window at a time. Neither an unconfirmed
    /// session nor a service pause is an invitation to fetch further ahead.
    @discardableResult
    func updateBuffer(position: Double, loaded: Double, active: Bool, handingOff: Bool = false) -> Double {
        guard !stopped, position.isFinite, position >= 0, loaded.isFinite else { return 0 }
        if refill != nil, !active || position < consumed - 0.5 || position > consumed + 3 { cancelRefill() }
        consumed = position
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextMemoryCheck {
            memory = MemoryAllowance.current(retained: cache.size)
            if reservations.isEmpty { cache.trimPlayed(through: consumed, budget: memory.prefetch) }
            nextMemoryCheck = now + 1
        }
        let edge = position + max(0, loaded)
        let video = frontier(spec.video.itag, from: edge)
        let audio = frontier(spec.audio.itag, from: edge)
        let shorter = video.end <= audio.end ? video : audio
        let seconds = max(0, shorter.end - position)
        let target = ReserveTarget(network: network, speed: rate, bitsPerSecond: spec.video.rate + spec.audio.rate,
                                   memory: memory)
        guard prefetchEnabled, policy.fill(seconds: seconds, target: target), active, now >= refillPausedUntil,
              indexed != nil || verification.confirmed, !verification.blocked,
              sessionFailure == nil, !waitingForServer, reservations.isEmpty, demand == (handingOff ? 1 : 0),
              refill == nil, inflight == nil, downloads.isEmpty,
              let key = shorter.missing, failures[key] == nil, throttled == nil else { return seconds }
        let id = UUID()
        refillID = id
        refillKey = key
        refill = Task { [weak self] in await self?.extend(key, id: id) }
        return seconds
    }

    private func extend(_ key: String, id: UUID) async {
        guard refillID == id else { return }
        defer {
            if refillID == id {
                refill = nil
                lookahead.removeAll()
                refillKey = nil
            }
        }
        guard !Task.isCancelled, demand == 0, reservations.isEmpty else { return }
        do {
            if parallelAllowed && parallelism > 1, try await fillWindow(key, id: id) { return }
            _ = try await read(key + ".m4s", chapter: [key], prefetch: true)
        } catch {
            if !Task.isCancelled { refillPausedUntil = ProcessInfo.processInfo.systemUptime + 2 }
        }
    }
}

extension SegmentStore {
    private func makeRequest(_ destination: String, instant: Double, time: Int,
                             current: StreamRequest, context: Data) throws -> URLRequest {
        let separator = destination.contains("?") ? "&" : "?"
        guard let endpoint = IndexedMedia.mediaURL(destination + separator + "rn=\(requestNumber)")
        else { throw StreamFault.invalidHost }
        requestNumber += 1
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 22)
        req.httpShouldHandleCookies = false
        req.httpMethod = "POST"
        req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        req.setValue(current.client.userAgent, forHTTPHeaderField: "User-Agent")
        let ranges = [spec.video, spec.audio].compactMap { track in
            indexes[track.itag]?.cachedRange(for: track, around: instant) { seq in
                cache["\(track.itag)-\(seq)"] != nil
            }
        }
        req.httpBody = current.encode(position: time, cookie: cookie, context: context,
                                      buffered: ranges, rate: rate, bandwidth: network.bandwidth)
        #if VERBA_PLAYER_QA && os(tvOS)
        if requestNumber == 1 { TVMediaFailure.reviewFirstSegment(req, spec: current, destination: destination) }
        #endif
        return req
    }

    private func measuredRead(_ request: URLRequest) async throws -> Data {
        meter.begin(audio: false)
        defer { meter.end(audio: false) }
        let data = try await fetch(request)
        meter.update { $0.videoBytes += Int64(data.count) }
        return data
    }

    /// Only fill holes *after* confirmed playback. Stateful responses are never
    /// applied out of order. A policy change stops the window and serializes later reads.
    private func fillWindow(_ key: String, id: UUID) async throws -> Bool {
        let fields = key.split(separator: "-")
        guard fields.count == 2, let tag = Int(fields[0]), let first = Int(fields[1]),
              let index = indexes[tag], first > 0, first <= index.starts.count,
              indexed != nil || (verification.confirmed && !verification.pending && !verification.blocked),
              !waitingForServer, !deliveryDenied, throttled == nil else { return false }
        let audio = tag == spec.audio.itag
        if audio && indexed != nil { return false }
        let perSegment = Double(max(1,spec.video.rate + spec.audio.rate)) / 8
        var remaining = Double(max(0, memory.prefetch - cache.size))
        var targets = [(Int, String)]()
        for n in first...min(index.starts.count, first+parallelism-1) {
            let target = "\(tag)-\(n)"
            if failures[target] != nil { break }
            if cache[target] != nil { continue }
            remaining -= perSegment * index.durations[n-1]
            if remaining < 0 { break }
            targets.append((n,target))
        }
        guard targets.count > 1 else { return false }
        lookahead = Set(targets.map { $0.1 })
        let started = ProcessInfo.processInfo.systemUptime
        if let prepared = prepared[tag] {
            try await withThrowingTaskGroup(of: (Int,Data).self) { group in
                for (n, _) in targets {
                    group.addTask { [meter] in
                        try Task.checkCancellation()
                        meter.begin(audio: false)
                        defer { meter.end(audio: false) }
                        let bytes = try await prepared.segment(n)
                        meter.update { $0.videoBytes += Int64(bytes.count) }
                        return (n,bytes)
                    }
                }
                while let (n,data) = try await group.next() {
                    guard !Task.isCancelled, !stopped, refillID == id else { throw CancellationError() }
                    insert(data, tag: tag, sequence: n, speculative: true)
                }
            }
            return true
        }
        guard indexed == nil else { return false }
        let current = StreamRequest(video: spec.video, audio: spec.audio, config: replacementConfig ?? spec.config, client: spec.client)
        let context = playbackState.encoded
        var work = [(URLRequest,Set<String>)]()
        for (n, target) in targets {
            let instant = index.starts[n-1] + min(0.05, index.durations[n-1]/2)
            let keys = [spec.video.itag,spec.audio.itag].compactMap { t in
                indexes[t]?.sequence(at: instant).map { "\(t)-\($0)" }
            }
            let request = try makeRequest(remote, instant: instant, time: Int((instant*1000).rounded(.up)),
                                          current: current, context: context)
            work.append((request,Set(keys + [target])))
        }
        let keys = work.reduce(into: Set<String>()) { $0.formUnion($1.1) }
        lookahead = keys
        do {
            try await withThrowingTaskGroup(of: (Int, StreamResponse, Int).self) { group in
                for (offset,item) in work.enumerated() {
                    group.addTask {
                        try Task.checkCancellation()
                        let bytes = try await self.measuredRead(item.0)
                        try Task.checkCancellation()
                        return (offset, try StreamResponse(bytes, retainingPendingPolicy: true), bytes.count)
                    }
                }
                var next = 0
                var ordered = [Int:(StreamResponse,Int)]()
                while let (offset, response, count) = try await group.next() {
                    guard !Task.isCancelled, !stopped, refillID == id else { throw CancellationError() }
                    ordered[offset] = (response,count)
                    while let (part,size) = ordered.removeValue(forKey: next) {
                        let requested = work[next].1
                        next += 1
                        verification.observe(status: part.protectionStatus, maximumRetries: part.maximumRetries)
                        let changed = part.redirect != nil || !part.mutations.isEmpty || part.backoffMS > 0
                            || (part.cookie != nil && part.cookie != cookie) || !verification.confirmed
                        updatePolicy(part)
                        if changed {
                            group.cancelAll()
                            serializeWindow()
                            return
                        }
                        try accept(part, requested: requested, speculative: true)
                        let elapsed = max(0.001,ProcessInfo.processInfo.systemUptime-started)
                        network.observe(bytes: size, milliseconds: Int(elapsed*1000))
                        throughput.record(bytes: size, elapsed: elapsed)
                    }
                }
            }
        } catch {
            if !Task.isCancelled && refillID == id {
                serializeWindow()
                remember(error, segments: keys, speculative: true)
            }
            throw error
        }
        if cache[key] == nil { serializeWindow() }
        return true
    }

    private func serializeWindow() {
        parallelAllowed = false
        meter.update { $0.limit = 1; $0.fallbacks += 1 }
    }
}
