import Foundation

/// Server state for a single AVPlayer item. A PENDING notice can accompany usable
/// media. It is neither confirmation of a proof nor permission to replace one.
/// Android counterparts: SabrStream.onResponseEnd and PendingSessionRefresh.
struct PlaybackVerification {
    enum Decision: Equatable {
        case accept
        case wait(milliseconds: Int)
        case renew
        case stop
    }

    private(set) var confirmed = false
    private(set) var pending = false
    private(set) var consecutiveEmpty = 0
    private(set) var renewed = false
    private(set) var blocked = false
    private var serviceBudget: Int?

    mutating func blockRenewal() { blocked = true }

    var mayRequestMedia: Bool { !blocked && !renewed && serviceBudget != 0 }

    /// Promote a speculative PENDING miss to a single on-screen request.
    /// Its service allowance is shared with the normal pending response path.
    mutating func admitDemand() -> Bool {
        guard mayRequestMedia else { return false }
        if let budget = serviceBudget { serviceBudget = budget - 1 }
        return true
    }

    /// One response can deliver both selected tracks. A concurrent reader must
    /// never count the same network result a second time or renew independently.
    mutating func complete(status: Int?, maximumRetries: Int?, initialization: Bool,
                           hasMedia: Bool, canRenew: Bool, backoff: Bool) -> Decision {
        if status == 3 {
            blocked = true
            return .stop
        }
        if let status {
            pending = status == 2
            confirmed = status == 1
        }
        if let maximumRetries, pending {
            serviceBudget = min(serviceBudget ?? Int.max, max(0, maximumRetries))
        }
        if initialization || hasMedia || !pending {
            consecutiveEmpty = 0
            if !pending { serviceBudget = nil }
            return .accept
        }
        guard canRenew, !backoff, admitDemand() else { return .stop }
        consecutiveEmpty += 1
        if consecutiveEmpty < 3 { return .wait(milliseconds: 250 * consecutiveEmpty) }
        renewed = true
        consecutiveEmpty = 0
        return .renew
    }
}

/// A renewal may only replace the current VOD configuration, never its video,
/// format identities, account, or delivery route. No credentials are copied.
struct PlaybackRenewal: Sendable {
    struct Session: Sendable {
        let endpoint: URL
        let configuration: Data
    }

    private let load: @Sendable () async throws -> Session?
    init(load: @escaping @Sendable () async throws -> Session?) {
        self.load = load
    }

    func replacement(previous: Data) async throws -> Session {
        try Task.checkCancellation()
        guard let session = try await load(), !session.configuration.isEmpty,
              previous != session.configuration,
              IndexedMedia.mediaURL(session.endpoint.absoluteString) != nil
        else { throw StreamFault.verificationPending }
        try Task.checkCancellation()
        return session
    }
}
