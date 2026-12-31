import Foundation

/// A lost connection or an explicit request to replace a configuration can
/// be recovered once. Never treat an access check as a transient disconnect.
enum PlaybackRecovery {
    static func resume(for error: Error, attempted: Int, position: Double, start: Double, initial: Bool) -> Double? {
        guard attempted == 0 else { return nil }
        switch error {
        case let fault as StreamFault:
            guard fault == .expired || fault == .invalidConfig else { return nil }
        case let http as HTTPFailure:
            guard http.retry == 0, [408, 500, 502, 503, 504].contains(http.status) else { return nil }
        case let cause as URLError:
            guard [.networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed]
                .contains(cause.code) else { return nil }
        default: return nil
        }
        let elapsed = initial ? start : position
        return elapsed.isFinite ? max(0, elapsed) : nil
    }
}
