import Foundation

/// Resolve playback as the selected account. Credentials are looked up at
/// request time, never stored on a Movie, MPV instance, relay or media URL.
struct PlaybackAccount: Sendable {
    enum Endpoint: String { case player, next }
    let token: @Sendable (String) async throws -> String
    let fetch: @Sendable (URLRequest) async throws -> Data
    var challenge: (@Sendable () async throws -> TVPlayerChallenge.Prepared)? = nil

    static let device = PlaybackAccount(
        token: { try await GoogleAuth.shared.token($0) },
        fetch: { try await Transport.fetch($0) },
        challenge: { try await TVPlayerChallenge.shared.prepared() }
    )

    func load(_ endpoint: Endpoint, videoID: String, owner: String, prefs: Preferences,
              continuation: String? = nil, diagnostics: PlaybackDiagnostics? = nil) async throws -> JSON {
        guard !owner.isEmpty, owner != "guest" else { throw VerbaError("请先登录 YouTube。") }
        try Task.checkCancellation()
        let access = try await token(owner)
        try Task.checkCancellation()
        guard !access.isEmpty, access.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw VerbaError("当前账号的授权已失效，请重新登录。")
        }

        // Only these first-party endpoints receive the access token. Never
        // pass it to a response-supplied host or follow a redirect with it.
        let player = endpoint == .player
        let prepared = player ? try await challenge?() : nil
        try Task.checkCancellation()
        let params: JSON
        if !player, let continuation { params = ["continuation": continuation] }
        else { params = ["videoId": videoID] }
        var request = try YouTube.request(
            endpoint.rawValue, params, prefs: prefs, tv: !player,
            tvPlayer: player, signatureTimestamp: prepared?.signatureTimestamp)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        diagnostics?.record(.accountRequest)
        let root: JSON
        do {
            root = try await fetch(request).json
        } catch let error as HTTPFailure where [401,403].contains(error.status) {
            diagnostics?.record(.accountDeclined, status: error.status)
            throw HTTPFailure(status: error.status, retry: error.retry, playbackAuthorization: true)
        }
        try Task.checkCancellation()
        guard !root.isEmpty else { throw VerbaError("无法读取当前账号的播放响应。") }
        let recognized = Self.recognized(root)
        if recognized == false || root.object("playabilityStatus").str("status") == "LOGIN_REQUIRED" {
            diagnostics?.record(.accountDeclined)
            throw VerbaError("播放服务未接受当前账号，请检查登录和视频权限。")
        }
        if player && recognized == nil {
            diagnostics?.record(.accountUnconfirmed)
            throw VerbaError("无法确认播放账号，已停止加载。")
        }
        let resolved = player ? (try prepared?.decipher(root) ?? root) : root
        #if VERBA_PLAYER_QA && os(tvOS)
        if player { TVMediaFailure.reviewPlayer(resolved, id: videoID, request: request) }
        #endif
        diagnostics?.record(recognized == true ? .accountConfirmed : .accountUnconfirmed, signedIn: recognized)
        return resolved
    }

    // A successful HTTP status alone does not identify the viewer.
    static func recognized(_ root: JSON) -> Bool? {
        let context = root.object("responseContext")
        let loggedOut = context.object("mainAppWebResponseContext")["loggedOut"] as? Bool
        if loggedOut == true { return false }
        var recognized = loggedOut == false
        for group in context.rows("serviceTrackingParams") {
            for field in group.rows("params") where field.str("key") == "logged_in" {
                switch field.str("value") {
                case "0", "false": return false
                case "1", "true": recognized = true
                default: break
                }
            }
        }
        return recognized ? true : nil
    }
}
