import Foundation

/// Keep the requested chapter separate from the confirmed AVPlayer clock.
/// An asynchronous result belongs only to the last action on the same player.
struct ChapterNavigation {
    enum Kind { case manual, chapter }

    struct Request: Equatable {
        let kind: Kind
        let id = UUID()
        let target: Double
        let origin: Double
    }
    private(set) var pending: Request?

    func moving(by delta: Double, at position: Double) -> Double {
        if let pending, pending.kind == .manual { return pending.target + delta }
        return position + delta
    }

    mutating func begin(_ target: Double, from position: Double, duration: Double, kind: Kind = .chapter) -> Request? {
        guard target.isFinite, target >= 0, position.isFinite,
              duration <= 0 || target < duration else { return nil }
        let request = Request(kind: kind, target: target, origin: position)
        pending = request
        return request
    }

    mutating func cancel() { pending = nil }

    mutating func finish(_ request: Request) -> Bool {
        guard pending == request else { return false }
        pending = nil
        return true
    }
}

extension SegmentIndex {
    /// Audio and video have different clocks and different fragment counts.
    func sequence(at seconds: Double) -> Int? {
        guard let start = starts.last, let duration = durations.last,
              seconds.isFinite, seconds >= 0, seconds < start + duration else { return nil }
        var low = 0
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= seconds { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
