import AVFoundation
import Foundation
#if os(iOS) || os(tvOS)
import os
#endif

/// AVPlayer's local read-ahead and the proxy's playable A/V reserve are separate.
struct ReservePolicy {
    private(set) var filling = false
    static func loaded(at clock: Double, ranges: [CMTimeRange]) -> Double {
        guard clock.isFinite else { return 0 }
        var end = clock
        for part in ranges.filter({ $0.isValid && $0.start.isNumeric && $0.end.isNumeric })
            .sorted(by: { $0.start.seconds < $1.start.seconds }) {
            if part.start.seconds > end + 0.02 { break }
            end = max(end, part.end.seconds)
        }
        return end - clock
    }

    mutating func fill(seconds: Double, target: ReserveTarget) -> Bool {
        if seconds >= target.high { filling = false }
        if seconds < target.resume { filling = true }
        return filling
    }
}

struct MemoryAllowance {
    static let mib = 1024 * 1024
    let maximum: Int
    let prefetch: Int

    init(physical: Int, remaining: Int, retained: Int) {
        let mb = Self.mib
        maximum = (physical <= 1_536 * mb ? 16 : physical <= 2_560 * mb ? 24 : 40) * mb
        // Leave room for the decoder, an incoming batch and a possible handoff.
        let free = max(0, remaining - 64 * mb)
        prefetch = free == 0 ? 0 : min(maximum, (free + retained) / 4)
    }

    static func current(retained: Int) -> Self {
        let physical = Int(ProcessInfo.processInfo.physicalMemory)
        #if (os(iOS) || os(tvOS)) && !targetEnvironment(simulator)
        let remaining = Int(os_proc_available_memory())
        #else
        // Simulators and the command-line harness have no iOS jetsam allowance.
        let remaining = min(physical / 8, 512 * mib)
        #endif
        return MemoryAllowance(physical: physical, remaining: remaining, retained: retained)
    }
}

struct ReserveTarget {
    let high: Double
    let resume: Double
}

extension ReserveTarget {
    init(network: PlaybackDelivery, speed: Double, bitsPerSecond: Int, memory: MemoryAllowance) {
        let rate = speed.isFinite ? min(4, max(0.25, speed)) : 1
        let demand = Double(max(64_000, bitsPerSecond))
        let measured = Double(network.recentBandwidth ?? max(64_000, bitsPerSecond))
        let load = min(2, demand * rate / max(1, measured))
        // Protect against another long response, allowing for a second one
        // while the link is recovering. Five percent headroom for timing and
        // another twenty percent for VBR peaks and segment boundaries.
        let wallSeconds = min(90, 42 + 2 * network.tail + 8 * load)
        let byteSeconds = Double(memory.prefetch) * 8 * 0.75 / demand
        high = min(wallSeconds * rate, byteSeconds)
        resume = high - min(3 * rate, high * 0.10)
    }
}

/// The estimate includes response latency. A single unusually slow batch must
/// not change the selected quality, nor should a low estimate with ample reserve.
struct StreamBandwidth {
    private(set) var estimate: Int?
    private var samples: [Int] = []
    private var latency: [Double] = []
    var tail: Double { latency.max() ?? 0 }
    mutating func record(bytes: Int, elapsed: Double) {
        guard elapsed.isFinite, elapsed > 0, bytes > 0 else { return }
        latency.append(elapsed)
        if latency.count > 16 { latency.removeFirst() }
        guard bytes >= 16_384 else { return }
        let rate = Int(min(500_000_000, Double(bytes) * 8 / elapsed))
        samples.append(rate)
        if samples.count > 3 { samples.removeFirst() }
        estimate = max(1, samples.sorted()[samples.count / 2])
    }

    func budget(speed: Double, demand: Int, reserve: Double) -> Int? {
        guard samples.count >= 2, demand > 0, speed.isFinite, speed > 0 else { return nil }
        let required = Double(demand) * speed
        let recent = samples.suffix(2)
        let severe = reserve < 21 * speed && recent.allSatisfy { Double($0) < required * 0.65 }
        let sustained = reserve < 16 * speed && samples.count == 3 &&
            samples.allSatisfy { Double($0) < required }
        guard severe || sustained else { return nil }
        let available = severe ? recent.min() : estimate
        return Int(Double(available ?? 0) * 0.8 / max(0.25, speed))
    }
}

/// The byte limit applies to retained media, including the last two fragments.
/// Evict played bytes first. Never evict current media for distant speculation.
struct MediaCache {
    private struct Entry { let bytes: Data; let end: Double }
    private var entries: [String: Entry] = [:]
    private var order = [String]()
    let limit: Int
    private(set) var size = 0
    init(limit: Int = 40 * 1024 * 1024) { self.limit = limit }
    subscript(key: String) -> Data? { entries[key]?.bytes }

    @discardableResult
    mutating func insert(_ key: String, data: Data, end: Double, consumed: Double = 0,
                         speculative: Bool = false, prefetchBudget: Int? = nil, protected: Set<String> = []) -> Bool {
        if entries[key] != nil { return true }
        let cap = speculative ? min(limit, prefetchBudget ?? limit) : limit
        guard data.count <= cap, !data.isEmpty else { return false }
        while size + data.count > cap || order.count >= 1024 {
            let past = order.firstIndex { !protected.contains($0) && (entries[$0]?.end ?? 0) <= consumed }
            let alternative = speculative ? nil : order.firstIndex { !protected.contains($0) }
            guard let offset = past ?? alternative else { return false }
            let victim = order.remove(at: offset)
            size -= entries.removeValue(forKey: victim)?.bytes.count ?? 0
        }
        order.append(key)
        entries[key] = Entry(bytes: data, end: end)
        size += data.count
        return true
    }

    mutating func trimPlayed(through time: Double, budget: Int) {
        while size > budget, let index = order.firstIndex(where: { (entries[$0]?.end ?? 0) <= time }) {
            let key = order.remove(at: index)
            size -= entries.removeValue(forKey: key)?.bytes.count ?? 0
        }
    }

    mutating func removeAll() {
        entries.removeAll()
        order.removeAll()
        size = 0
    }
}
