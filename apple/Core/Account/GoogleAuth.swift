import Foundation

/// Project OAuth and per-account refresh. Credentials are never shown to users.
actor GoogleAuth {
    static let shared = GoogleAuth()
    struct Client: Codable {
        let id: String
        let secret: String
    }
    struct Session: Codable {
        let clientID: String
        let access: String
        let refresh: String
        let expires: Date
    }
    private var pendingRefresh = [String: Task<String, Error>]()

    private func form(_ address: String, _ fields: [String: String]) async throws -> JSON {
        var req = try Transport.request("https://oauth2.googleapis.com/" + address)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(
            fields.map { pair in
                pair.key + "=" + (pair.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            }.joined(separator: "&").utf8)
        let (data, http) = try await Transport.send(req)
        let json = data.json
        guard http.statusCode < 500, !json.isEmpty else { throw HTTPFailure(status: http.statusCode) }
        return json
    }

    func authorize(show: @MainActor @Sendable (LoginCode) -> Void) async throws -> Account {
        let app = try Self.client()
        #if os(iOS)
        let request = try await NativeGoogleLogin.shared.start(clientID: app.id)
        let grant = try await form("token", request)
        guard grant.str("error").isEmpty else { throw VerbaError("Google 授权失败，请重试。") }
        #else
        let grant = try await deviceGrant(app, show: show)
        #endif
        try Task.checkCancellation()
        let session = try session(grant, app.id)
        let response = try await api("channels", ["part": "snippet", "mine": "true"], token: session.access)
        guard let channel = response.rows("items").first, !channel.str("id").isEmpty else {
            throw VerbaError("未找到 YouTube 频道，请检查 Data API 和账号。")
        }
        let id = ("channel:" + channel.str("id")).digest
        try Task.checkCancellation()
        try Vault.save(session, id: "auth." + id)
        return Account(id: id, name: channel.object("snippet").str("title"))
    }

    #if !os(iOS)
    private func deviceGrant(_ app: Client, show: @MainActor @Sendable (LoginCode) -> Void) async throws -> JSON {
        let code = try await form(
            "device/code", ["client_id": app.id, "scope": "https://www.googleapis.com/auth/youtube"])
        guard let login = LoginCode(code) else {
            throw VerbaError("Google 未提供设备码，请稍后重试。")
        }
        try Task.checkCancellation()
        await show(login)
        LoginReceipt.waiting.save()
        let expires = Date().addingTimeInterval(Double(min(1800, max(0, code.num("expires_in")))))
        var interval = min(60, max(5, code.num("interval")))
        while Date() < expires {
            try await Task.sleep(for: .seconds(interval))
            let grant = try await form(
                "token",
                [
                    "client_id": app.id, "client_secret": app.secret,
                    "device_code": code.str("device_code"),
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                ])
            switch grant.str("error") {
            case "authorization_pending": continue
            case "slow_down":
                interval += 5
                continue
            case "access_denied": throw VerbaError("Google 账号未授权。")
            case "expired_token": throw VerbaError("设备码已过期，请重试。")
            case "": break
            default: throw VerbaError("Google 授权失败，请稍后重试。")
            }
            return grant
        }
        throw VerbaError("设备码已过期，请重新登录。")
    }

    #endif

    private func session(_ reply: JSON, _ clientID: String, _ refresh: String = "") throws -> Session {
        let value = reply.str("access_token")
        let renewal = reply.str("refresh_token").isEmpty ? refresh : reply.str("refresh_token")
        guard !value.isEmpty, !renewal.isEmpty else { throw VerbaError("登录信息已过期，请重新登录。") }
        return Session(
            clientID: clientID, access: value, refresh: renewal,
            expires: Date().addingTimeInterval(Double(reply.num("expires_in")) - 90))
    }
    func token(_ owner: String) async throws -> String {
        if let task = pendingRefresh[owner] { return try await task.value }
        let app = try Self.client()
        guard let old = try Vault.read("auth." + owner, as: Session.self), app.id == old.clientID else {
            throw VerbaError("请重新登录 YouTube。")
        }
        if old.expires > Date() { return old.access }
        let task = Task {
            var fields = ["client_id": app.id, "refresh_token": old.refresh, "grant_type": "refresh_token"]
            if !app.secret.isEmpty { fields["client_secret"] = app.secret }
            let reply = try await form("token", fields)
            let renewed = try session(reply, app.id, old.refresh)
            try Task.checkCancellation()
            guard try Vault.read("auth." + owner, as: Session.self)?.refresh == old.refresh else {
                throw CancellationError()
            }
            try Vault.save(renewed, id: "auth." + owner)
            return renewed.access
        }
        pendingRefresh[owner] = task
        defer { pendingRefresh.removeValue(forKey: owner) }
        return try await task.value
    }

    func api(_ method: String, _ query: [String: String], token: String, verb: String = "GET", body: JSON? = nil)
        async throws -> JSON
    {
        var url = URLComponents(string: "https://www.googleapis.com/youtube/v3/" + method)!
        url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = try Transport.request(url.string!, body: body, auth: token)
        request.httpMethod = verb
        return try await Transport.fetch(request).json
    }

    func rate(_ id: String, _ value: Bool?, owner: String) async throws {
        let label = value.map { $0 ? "like" : "dislike" } ?? "none"
        let access = try await token(owner)
        _ = try await api("videos/rate", ["id": id, "rating": label], token: access, verb: "POST")
        let check = try await api("videos/getRating", ["id": id], token: access)
        guard check.rows("items").first?.str("rating") == label else { throw VerbaError("尚未确认评分，请稍后检查。") }
    }

    func subscribe(_ id: String, _ enabled: Bool, owner: String) async throws {
        guard !id.isEmpty else { throw VerbaError("没有频道标识。") }
        let access = try await token(owner)
        let query = ["part": "id", "mine": "true", "forChannelId": id]
        let existing = try await api("subscriptions", query, token: access).rows("items").first
        if enabled && existing == nil {
            let body: JSON = ["snippet": ["resourceId": ["kind": "youtube#channel", "channelId": id]]]
            _ = try await api("subscriptions", ["part": "snippet"], token: access, verb: "POST", body: body)
        } else if !enabled, let existing {
            _ = try await api("subscriptions", ["id": existing.str("id")], token: access, verb: "DELETE")
        }
        let check = try await api("subscriptions", query, token: access)
        guard check.rows("items").isEmpty != enabled else { throw VerbaError("订阅状态尚未同步。") }
    }
}
