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
    private var cache = MediaCache(limit: MemoryAllowance.current(retained: 0).maximum)
    private var memory = MemoryAllowance.current(retained: 0)
    private var memoryCheckedAt = 0.0
    private var policy = ReservePolicy()
    private var throughput = StreamBandwidth()
    private var rate = 1.0
    private var consumed = 0.0
    private var generation: UInt64 = 0
    private var handoffUntil = 0.0
    private var handoffOwner: UUID?
    private var lastReserve = 0.0
    private var nextOffer = 0.0
    private var fillingEnabled = false
    private var automaticQuality = false
    private var loadedSeconds = 0.0
    private var backingOffUntil = 0.0
    private var reserveTask: Task<Void, Never>?
    private var reserveID = UUID()
    private var awaitingDemand = 0
    private var speculativeFetch = false
    private var reachedLimit = false
    private var inflight: Task<Void, Error>?
    private var fetching = UUID()
    private var stopped = false
    private var refusedSegments = Set<String>()
    private(set) var deliveryDenied = false
    init(spec: StreamRequest, url: String, fetch: @escaping Fetch = {
        #if STREAM_LAB
        return try await Lab.fetch($0)
        #else
        return try await MediaDownload.fetch($0)
        #endif
    }) {
        self.fetch = fetch
        #if STREAM_LAB
        Lab.log("tracks \(spec.video.codec) \(spec.video.height) \(spec.video.rate) \(spec.audio.codec) \(spec.audio.rate)")
        #endif
        self.spec = spec
        remote = url
    }

    func prepare() async throws {
        try await request(at: 0)
        guard indexes[spec.audio.itag] != nil, indexes[spec.video.itag] != nil else { throw StreamFault.missing }
    }

    func stop() {
        stopped = true
        invalidate()
        cache.removeAll()
    }

    private func invalidate() {
        handoffOwner = nil
        handoffUntil = 0
        fillingEnabled = false
        speculativeFetch = false
        reserveID = UUID()
        reserveTask?.cancel()
        reserveTask = nil
        fetching = UUID()
        inflight?.cancel()
        inflight = nil
    }

    func reposition(_ epoch: UInt64, to time: Double) {
        guard generation < epoch, time.isFinite else { return }
        generation = epoch
        invalidate()
        consumed = time
        nextOffer = 0
        backingOffUntil = 0
        reachedLimit = false
        policy = ReservePolicy()
    }

    private func transfer(_ req: URLRequest) async throws -> Data {
        for attempt in 0...1 {
            try Task.checkCancellation()
            do {
                let began = ProcessInfo.processInfo.systemUptime
                let data = try await fetch(req)
                try Task.checkCancellation()
                let now = ProcessInfo.processInfo.systemUptime
                throughput.record(bytes: data.count, elapsed: now - began)
                // Waiting AVPlayer requests resume before the next UI tick.
                // Let it choose a replacement before they consume the shared link.
                if automaticQuality, fillingEnabled, now >= nextOffer, handoffOwner == nil,
                   throughput.budget(speed: rate, demand: spec.video.rate + spec.audio.rate,
                                     reserve: lastReserve) != nil {
                    handoffUntil = now + 0.55
                }
                return data
            } catch {
                let status = (error as? HTTPFailure)?.status ?? 0
                let retryable = (error as? URLError).map {
                    [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains($0.code)
                } ?? [408, 500, 502, 503, 504].contains(status)
                guard attempt == 0, retryable, !Task.isCancelled else { throw error }
                let wait = max(0, (error as? HTTPFailure)?.retry ?? 0)
                guard wait <= 2 else { throw error }
                try await Task.sleep(for: .milliseconds(max(250, wait * 1000)))
            }
        }
        throw StreamFault.missing
    }

    private func request(at time: Int, segments: Set<String> = [], speculative: Bool = false) async throws {
        for _ in 0..<3 {
            try Task.checkCancellation()
            guard !stopped, let endpoint = URL(string: remote + "&rn=\(requestNumber)"),
                endpoint.scheme == "https", endpoint.host?.hasSuffix(".googlevideo.com") == true,
                endpoint.user == nil, endpoint.port == nil || endpoint.port == 443
            else { throw StreamFault.invalidHost }
            requestNumber += 1
            var req = URLRequest(url: endpoint, timeoutInterval: 22)
            req.httpMethod = "POST"
            req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            req.setValue(YouTube.agent, forHTTPHeaderField: "User-Agent")
            req.httpBody = spec.encode(position: time, cookie: cookie, bandwidth: throughput.estimate, speed: rate)
            let response: StreamResponse
            do {
                response = try StreamResponse(await transfer(req))
            } catch StreamFault.refused {
                // Keep this refusal for both tracks. A speculative fetch for a distant
                // chapter says nothing about the currently playing fragments.
                try Task.checkCancellation()
                #if STREAM_LAB
                Lab.log("refused \(time)")
                #endif
                refusedSegments.formUnion(segments)
                throw StreamFault.refused
            }
            guard !stopped else { throw CancellationError() }
            if let next = response.redirect {
                remote = next
                continue
            }
            cookie = response.cookie ?? cookie
            for part in response.parts where [spec.audio.itag, spec.video.itag].contains(part.track) {
                if part.index == 0 {
                    if indexes[part.track] == nil { indexes[part.track] = try SegmentIndex(part.data) }
                } else if part.index > 0, let index = indexes[part.track],
                          part.index <= index.starts.count {
                    let id = "\(part.track)-\(part.index)"
                    let end = index.starts[part.index-1] + index.durations[part.index-1]
                    let saved = cache.insert(id, data: part.data, end: end, consumed: consumed,
                                             speculative: speculative, prefetchBudget: memory.prefetch)
                    if !saved && speculative { reachedLimit = true }
                }
            }
            #if STREAM_LAB
            Lab.batch(response, time: time, indexes: indexes, bytes: cache.size)
            #endif
            return
        }
        throw StreamFault.expired
    }

    var canAdapt: Bool {
        !stopped && refusedSegments.isEmpty && !deliveryDenied && memory.prefetch >= 4 * MemoryAllowance.mib
    }

    // Give the lower-rate stream the link while this item still has playable
    // data. Deadlines are monotonic and apply only to misses on the old item.
    func beginHandoff(_ owner: UUID) -> Bool {
        guard canAdapt else { return false }
        handoffOwner = owner
        handoffUntil = ProcessInfo.processInfo.systemUptime + min(14, max(0, lastReserve / rate - 2))
        return true
    }

    func endHandoff(_ owner: UUID) {
        guard handoffOwner == owner else { return }
        handoffOwner = nil
        handoffUntil = 0
    }

    func contiguous(from position: Double) -> Double {
        guard position.isFinite, !stopped else { return 0 }
        let video = frontier(spec.video.itag, after: position)
        let audio = frontier(spec.audio.itag, after: position)
        return max(0, min(video.0, audio.0) - position)
    }

    func prepareChapter(at seconds: Double) async throws {
        // User actions take priority over background extension of the previous range.
        if speculativeFetch { invalidate() }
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

    // A refused speculative chapter must not turn a playable buffer into a fatal error.
    func deliver(_ path: String) async throws -> Data {
        #if STREAM_LAB
        let before = Lab.now
        defer { Lab.log("serve \(path) \(Lab.now-before)") }
        #endif
        do { return try await read(path) }
        catch StreamFault.refused {
            deliveryDenied = true
            throw StreamFault.refused
        }
    }

    private func read(_ path: String, chapter: Set<String> = [], speculative: Bool = false) async throws -> Data {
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
        guard !deliveryDenied, refusedSegments.isDisjoint(with: requested) else { throw StreamFault.refused }
        let epoch = generation
        if !speculative { awaitingDemand += 1 }
        defer { if !speculative { awaitingDemand -= 1 } }
        // Coalesce parallel AVPlayer video and audio requests. A seek may miss that batch.
        for offset in [50, 500, 0] {
            while true {
                if generation != epoch || stopped { throw CancellationError() }
                if let data = cache[id] { return data }
                if chapter.isEmpty && ProcessInfo.processInfo.systemUptime < handoffUntil {
                    if speculative { throw CancellationError() }
                    try await Task.sleep(for: .milliseconds(100))
                    continue
                }
                guard let task = inflight else { break }
                let observed = fetching
                _ = try? await task.value
                guard generation == epoch else { throw CancellationError() }
                if observed == fetching { inflight = nil; speculativeFetch = false }
                try Task.checkCancellation()
                if let data = cache[id] { return data }
            }
            guard !stopped else { throw CancellationError() }
            if let data = cache[id] { return data }
            guard !deliveryDenied, refusedSegments.isDisjoint(with: requested) else { throw StreamFault.refused }
            try Task.checkCancellation()
            let start = Int(idx.starts[n - 1] * 1000) + min(offset, Int(idx.durations[n - 1] * 500))
            if speculative, reachedLimit || awaitingDemand > 0 { throw CancellationError() }
            let task = Task { try await self.request(at: start, segments: requested, speculative: speculative) }
            speculativeFetch = speculative
            let serial = UUID()
            fetching = serial
            inflight = task
            defer { if fetching == serial { inflight = nil; speculativeFetch = false } }
            try await task.value
            guard generation == epoch else { throw CancellationError() }
            if let data = cache[id] { return data }
            if speculative { throw StreamFault.truncated }
        }
        guard let data = cache[id] else { throw StreamFault.truncated }
        return data
    }

    // Count only consecutive complete fragments. Never bridge a hole with a
    // later range returned by the same request. The shorter track determines readiness.
    private func frontier(_ track: Int, after end: Double) -> (Double, String?) {
        guard let index = indexes[track], var sequence = index.sequence(at: end + 0.001) else {
            return (end, nil)
        }
        var cursor = end
        while sequence <= index.starts.count {
            let id = "\(track)-\(sequence)"
            if cache[id] == nil { return (cursor, id) }
            cursor = index.starts[sequence - 1] + index.durations[sequence - 1]
            sequence += 1
        }
        return (cursor, nil)
    }

    struct Snapshot {
        let seconds: Double
        let budget: Int?
        let bytes: Int
    }

    func update(epoch: UInt64, position: Double, loaded: Double, speed: Double, active: Bool,
                automatic: Bool = false) -> Snapshot? {
        guard !stopped, generation <= epoch, position.isFinite, position >= 0, loaded.isFinite else { return nil }
        reposition(epoch, to: position)
        rate = max(0.25, min(4, speed))
        if reachedLimit, Int(position) > Int(consumed) { reachedLimit = false }
        consumed = position
        automaticQuality = automatic
        fillingEnabled = active
        loadedSeconds = loaded
        let end = position + max(0, loaded)
        let video = frontier(spec.video.itag, after: end)
        let audio = frontier(spec.audio.itag, after: end)
        let reserve = max(0, min(video.0, audio.0) - position)
        lastReserve = reserve
        let budget = throughput.budget(speed: rate, demand: spec.video.rate + spec.audio.rate, reserve: reserve)
        let snapshot = Snapshot(seconds: reserve, budget: budget, bytes: cache.size)
        let now = ProcessInfo.processInfo.systemUptime
        let next = video.0 <= audio.0 ? video.1 : audio.1
        if now - memoryCheckedAt >= 1 {
            memoryCheckedAt = now
            memory = MemoryAllowance.current(retained: cache.size)
        }
        if cache.size > memory.prefetch {
            cache.trimPlayed(through: position, budget: memory.prefetch)
        }
        let target = ReserveTarget(network: throughput, speed: rate,
                                   bitsPerSecond: spec.video.rate + spec.audio.rate, memory: memory)
        let wantsData = policy.fill(seconds: reserve, target: target)
        #if STREAM_LAB
        Lab.log("window \(position) \(reserve) \(target.resume) \(target.high) \(throughput.tail) \(memory.prefetch) \(wantsData) \(inflight != nil) \(now < handoffUntil) \(now < backingOffUntil)")
        Lab.log("reserve \(video.0) \(audio.0) \(cache.size) \(throughput.estimate ?? 0) \(budget ?? 0) \(active) \(awaitingDemand) \(reachedLimit) \(deliveryDenied)")
        #endif
        // Leave one scheduling turn for the main actor to start a handoff
        // before assigning the next batch to the higher bitrate.
        if active, automatic, budget != nil, handoffOwner == nil, now >= nextOffer {
            nextOffer = now + 30
            handoffUntil = now + 0.55
        }
        guard active, now >= handoffUntil, !deliveryDenied, !reachedLimit, now >= backingOffUntil,
              reserveTask == nil, inflight == nil, awaitingDemand == 0,
              wantsData, let next, !refusedSegments.contains(next)
        else { return snapshot }
        let id = UUID()
        reserveID = id
        reserveTask = Task { [weak self] in
            guard let self else { return }
            await self.extend(next, id: id)
        }
        return snapshot
    }

    private func extend(_ key: String, id: UUID) async {
        guard reserveID == id, !Task.isCancelled else { return }
        defer { if reserveID == id { reserveTask = nil } }
        do {
            _ = try await read(key + ".m4s", speculative: true)
            guard reserveID == id, fillingEnabled, !Task.isCancelled else { return }
            // Continue serially without losing one UI polling interval per batch.
            // A new request is scheduled only after recomputing the A/V frontier.
            reserveTask = nil
            _ = update(epoch: generation, position: consumed, loaded: loadedSeconds,
                       speed: rate, active: true, automatic: automaticQuality)
        } catch {
            guard reserveID == id, !Task.isCancelled else { return }
            backingOffUntil = ProcessInfo.processInfo.systemUptime + 2
        }
    }
}
