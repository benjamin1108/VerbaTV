import Foundation

/// Server state for a single AVPlayer item. A PENDING notice can accompany usable
/// media. It is neither confirmation of a proof nor permission to replace one.
/// Android counterparts: SabrStream.onResponseEnd and PendingSessionRefresh.
struct PlaybackVerification {
    // SabrProcessor.processStreamProtectionStatus distinguishes the
    // response code from proof presence on that particular media request.
    // These are closed diagnostic categories, never credentials.
    enum Result: String, Sendable {
        case unknown, ok, notRequired, pending, pendingMissing, invalid, missing

        init(status: Int, attached: Bool?) {
            guard let attached else { self = .unknown; return }
            switch status {
            case 1: self = attached ? .ok : .notRequired
            case 2: self = attached ? .pending : .pendingMissing
            case 3: self = attached ? .invalid : .missing
            default: self = .unknown
            }
        }
    }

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

    // A redirect can change the server policy without delivering media.
    // Only an explicit OK releases a pending allowance. UNKNOWN is not OK.
    mutating func observe(status: Int?, maximumRetries: Int?) {
        switch status {
        case 1:
            confirmed = true
            pending = false
            serviceBudget = nil
            consecutiveEmpty = 0
        case 2:
            confirmed = false
            pending = true
        case 3:
            confirmed = false
            pending = false
            blockRenewal()
        case nil: break
        default: confirmed = false
        }
        if let maximumRetries, pending {
            serviceBudget = min(serviceBudget ?? Int.max, max(0, maximumRetries))
        }
    }

    /// One response can deliver both selected tracks. A concurrent reader must
    /// never count the same network result a second time or renew independently.
    mutating func complete(status: Int?, maximumRetries: Int?, initialization: Bool,
                           hasMedia: Bool, canRenew: Bool, backoff: Bool) -> Decision {
        observe(status: status, maximumRetries: maximumRetries)
        if status == 3 { return .stop }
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
    struct Session: Sendable, Equatable {
        let endpoint: URL
        let configuration: Data
        // A refreshed response may remove video formats that the first
        // response offered. Carry the restriction into subsequent switches.
        var videoFormats: Set<Data>?

        func binding(_ candidate: StreamRequest) -> StreamRequest? {
            guard !configuration.isEmpty, videoFormats?.contains(candidate.video.format) != false else { return nil }
            return StreamRequest(video: candidate.video, audio: candidate.audio,
                                 config: configuration, client: candidate.client)
        }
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
