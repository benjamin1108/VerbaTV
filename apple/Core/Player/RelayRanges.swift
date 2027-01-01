import Foundation

/// Internally all ranges are half-open. Never infer a byte offset from a playback time.
struct RelayRange: Equatable {
    let start: Int
    let end: Int?

    init?(_ header: String?) {
        guard let header else { start = 0; end = nil; return }
        let parts = header.lowercased().split(separator: "=", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "bytes" else { return nil }
        let pair = parts[1].split(separator: "-", omittingEmptySubsequences: false)
        guard pair.count == 2, let lo = Int(pair[0]), lo >= 0, lo < Int.max else { return nil }
        start = lo
        if pair[1].isEmpty { end = nil }
        else {
            guard let hi = Int(pair[1]), hi >= lo, hi < Int.max else { return nil }
            end = hi + 1
        }
    }

    static func validated(_ response: HTTPURLResponse, for requested: Range<Int>) -> Int? {
        guard response.statusCode == 206,
              let raw = response.value(forHTTPHeaderField: "Content-Range")?.lowercased(),
              raw.hasPrefix("bytes "),
              (response.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity"
        else { return nil }
        let parts = raw.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let total = Int(parts[1]), total > requested.lowerBound else { return nil }
        let end = min(total, requested.upperBound)
        guard parts[0] == "\(requested.lowerBound)-\(end - 1)" else { return nil }
        if let length = response.value(forHTTPHeaderField: "Content-Length"),
           Int(length) != end - requested.lowerBound { return nil }
        return total
    }
}

/// Scoped to one selected video URL, on the relay's serial queue. Only completed,
/// verified blocks survive a reconnect. Audio, tracks and sessions never share data.
final class RelayWindow {
    static let mib = 1024 * 1024
    private(set) var limit: Int
    private(set) var segmented: Bool
    let blockSize: Int
    let bitrate: Int
    let audio: Bool
    var audioEdge = -1
    var audioAfter = 0.0
    let audioSpacing: TimeInterval
    let paceVideo: Bool
    private(set) var total: Int?
    private(set) var mime: String?
    private var validator: String?
    private var bulkUntil = 0.0
    private var cache = [(span: Range<Int>, bytes: Data)]()

    init(bitrate: Int, requested: Int, audio: Bool = false, audioSpacing: TimeInterval = 0,
         paceVideo: Bool = false) {
        self.paceVideo = paceVideo && !audio && bitrate > 0
        self.audioSpacing = audio ? min(8, max(0, audioSpacing)) : 0
        self.audio = audio
        self.bitrate = bitrate
        segmented = requested != 1
        if audio {
            // Keep small audio packets moving even on a slow long-lived stream.
            limit = 1
            blockSize = Self.mib
            return
        }
        if requested != 0 { limit = min(8, max(1, requested)) }
        else if bitrate >= 40_000_000 { limit = 5 }
        else if bitrate >= 12_000_000 { limit = 3 }
        else if bitrate >= 3_000_000 || bitrate == 0 { limit = 2 }
        else { limit = 1 }
        // Bound speculative storage even at the highest manual setting.
        blockSize = (limit <= 2 ? 4 : limit <= 4 ? 2 : 1) * Self.mib
    }

    func observedTransfer(constrained: Bool, now: Double) {
        // Reuse recent evidence for a seek on the same track. A new session,
        // slower sample or idle connection must measure again.
        bulkUntil = constrained ? 0 : now + 15
    }

    /// Large parallel blocks are good for bulk transfer, but none of the
    /// later bytes can be played until the very first range is complete.
    /// Start near 1.25 seconds of video. Fast connections return to the normal
    /// block size right away. Slower ones grow the window after each round.
    func chunkSize(at relativeOffset: Int, constrained: Bool) -> Int {
        guard !audio, limit > 1, bitrate > 0 else { return blockSize }
        let quantum = Self.mib / 4
        let target = min(blockSize, bitrate / 8 * 5 / 4)
        let initial = min(blockSize, max(2, (target + quantum - 1) / quantum) * quantum)
        if relativeOffset == 0 {
            return ProcessInfo.processInfo.systemUptime < bulkUntil ? blockSize : initial
        }
        guard constrained else { return blockSize }
        let round = relativeOffset / (initial * limit)
        if round < 2 { return initial }
        if round < 6 { return min(blockSize, initial * 2) }
        if round < 12 { return min(blockSize, initial * 4) }
        return blockSize
    }

    func accept(_ response: HTTPURLResponse, total size: Int) -> Bool {
        let tag = response.value(forHTTPHeaderField: "ETag") ?? response.value(forHTTPHeaderField: "Last-Modified")
        if let total { return total == size && validator == tag }
        total = size
        validator = tag
        mime = response.value(forHTTPHeaderField: "Content-Type")
        return true
    }

    func disable() {
        limit = 1
        segmented = false
        cache.removeAll()
    }

    // A seek may cross several cached blocks or start just before one.
    // Return the nearest cached range so the origin only serves missing gaps.
    func nextCached(from offset: Int, until end: Int) -> Range<Int>? {
        var found: Range<Int>?
        for block in cache where block.span.upperBound > offset && block.span.lowerBound < end {
            let start = max(offset, block.span.lowerBound)
            if let found, found.lowerBound <= start { continue }
            found = start..<min(end, block.span.upperBound)
            if start == offset { break }
        }
        return found
    }

    func cached(_ range: Range<Int>) -> Data? {
        guard let block = cache.last(where: {
            $0.span.lowerBound <= range.lowerBound && range.upperBound <= $0.span.upperBound
        }) else { return nil }
        let begin = range.lowerBound - block.span.lowerBound
        return block.bytes.subdata(in: begin..<(begin + range.count))
    }

    func store(_ bytes: Data, at start: Int) {
        guard segmented, !bytes.isEmpty, bytes.count <= blockSize else { return }
        cache.removeAll { $0.span.lowerBound == start }
        cache.append((start..<(start + bytes.count), bytes))
        let maxBytes = (audio ? 4 : 8) * Self.mib
        while cache.count > 16 || cache.reduce(0, { $0 + $1.bytes.count }) > maxBytes {
            cache.removeFirst()
        }
    }
}

struct RelaySample {
    var videoBytes: Int64 = 0
    var audioBytes: Int64 = 0
    var cachedBytes: Int64 = 0
    var active = 0
    var peak = 0
    var limit = 1
    var fallbacks = 0
    var failure: Int?
    var failedTrack = ""
    #if os(tvOS) || os(macOS)
    var failedRequest: RelayRefusal?
    #endif
    var videoRequests = 0
    var audioRequests = 0
    var video403 = 0
    var audio403 = 0
    var refused: Int? {
        guard let failure, [401, 403, 429].contains(failure) else { return nil }
        return failure
    }
    var rejection: String? {
        guard let failure else { return nil }
        if failure == 403 { return "媒体服务器拒绝了这次\(failedTrack)请求（HTTP 403）" }
        return "\(failedTrack)请求失败（HTTP \(failure)）"
    }
    var lastTransportError = 0
    var invalidRanges = 0
    var retries = 0
    var audioActive = 0
}

/// The UI reads counters at most once a second. Never retain a URL, cookie or header here.
final class RelayMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var sample = RelaySample()
    func update(_ body: (inout RelaySample) -> Void) {
        lock.lock()
        body(&sample)
        lock.unlock()
    }
    func read() -> RelaySample {
        lock.lock()
        defer { lock.unlock() }
        return sample
    }
}

extension RelayMeter {
    func begin(audio: Bool) {
        update { sample in
            if audio { sample.audioActive += 1; sample.audioRequests += 1 }
            else { sample.active += 1; sample.videoRequests += 1; sample.peak = max(sample.active, sample.peak) }
        }
    }
    func end(audio: Bool) {
        update { if audio { $0.audioActive -= 1 } else { $0.active -= 1 } }
    }
}

/// Refill one video window at a time on fast links. Slow transfers consume
/// their own delay. Playback starts with all available lanes, never a sleep.
struct VideoCadence {
    private var next = 0.0
    private var slots = 0
    private var started = 0.0
    private var advance = 0.0

    mutating func delay(now: Double, count: Int, bitrate: Int, lanes: Int) -> Double {
        guard bitrate > 0, count > 0 else { return 0 }
        if slots == 0 {
            if next > now { return next - now }
            started = now
            advance = 0
            slots = max(1,lanes)
        }
        slots -= 1
        advance += 8 * Double(count) / Double(bitrate)
        // Target at least 4x real time, capped well inside the demux timeout.
        next = started + min(3.5, advance/4)
        return 0
    }
}
