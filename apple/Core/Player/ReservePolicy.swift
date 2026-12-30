import AVFoundation
import Foundation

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

    mutating func fill(seconds: Double, speed: Double) -> Bool {
        let rate = min(2, max(0.75, speed))
        if seconds >= 42 * rate { filling = false }
        if seconds < 27 * rate { filling = true }
        return filling
    }
}

/// The estimate includes response latency. A single unusually slow batch must
/// not change the selected quality, nor should a low estimate with ample reserve.
struct StreamBandwidth {
    private(set) var estimate: Int?
    private var samples: [Int] = []
    mutating func record(bytes: Int, elapsed: Double) {
        guard elapsed.isFinite, elapsed > 0, bytes >= 16_384 else { return }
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
                         speculative: Bool = false) -> Bool {
        if entries[key] != nil { return true }
        guard data.count <= limit, !data.isEmpty else { return false }
        while size + data.count > limit || order.count >= 1024 {
            let past = order.firstIndex { (entries[$0]?.end ?? 0) <= consumed }
            if speculative && past == nil { return false }
            let victim = order.remove(at: past ?? 0)
            size -= entries.removeValue(forKey: victim)?.bytes.count ?? 0
        }
        order.append(key)
        entries[key] = Entry(bytes: data, end: end)
        size += data.count
        return true
    }

    mutating func removeAll() {
        entries.removeAll()
        order.removeAll()
        size = 0
    }
}
