import Foundation

/// Measure complete successful transfers, including server latency. A partial
/// response, authorization notice, or seek cancellation isn't a speed sample.
struct PlaybackDelivery {
    private(set) var bandwidth: Int?
    private var latency = [Int]()
    private var recent = [Int]()
    // Isolate an outlier from the refill target. The wire estimate retains its smoothing.
    var recentBandwidth: Int? { recent.isEmpty ? nil : recent.sorted()[recent.count / 2] }
    var tail: Double { Double(latency.max() ?? 0) / 1000 }

    mutating func observe(bytes: Int, milliseconds: Int) {
        guard (1...50_331_648).contains(bytes), milliseconds > 0 else { return }
        latency.append(milliseconds)
        if latency.count > 16 { latency.removeFirst() }
        guard bytes >= 32_768 else { return }
        let sample = min(1_000_000_000, bytes * 8_000 / milliseconds)
        recent.append(sample)
        if recent.count > 3 { recent.removeFirst() }
        let old = bandwidth ?? sample
        bandwidth = sample < old ? (sample + old) / 2 : (sample + 3 * old) / 4
    }
}

extension SegmentIndex {
    /// Only describe contiguous, fully cached fragments next to this track's
    /// requested time. A distant seek can leave earlier, disjoint fragments.
    func cachedRange(for track: MediaTrack, around time: Double, contains: (Int) -> Bool) -> Data {
        guard let n = sequence(at: time), n > 0 else { return Data() }
        let currentCached = contains(n)
        var end = currentCached ? n : n - 1
        guard end > 0, currentCached || contains(end) else { return Data() }
        var begin = end
        while begin > 1, contains(begin - 1) { begin -= 1 }
        if currentCached {
            while end < durations.count, contains(end + 1) { end += 1 }
        }
        let first = Int((starts[begin - 1] * 1000).rounded())
        let last = Int(((starts[end - 1] + durations[end - 1]) * 1000).rounded())
        let duration = last - first
        guard duration > 0 else { return Data() }
        let ticks = field(1, first) + field(2, duration) + field(3, 1000)
        var value = field(1, track.format) + field(2, first) + field(3, duration)
        value += field(4, begin) + field(5, end) + field(6, ticks)
        return value
    }
}
