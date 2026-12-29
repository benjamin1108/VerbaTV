import Foundation

extension GoogleAuth {
    /// The deployment machine places this project's file in the app's private container.
    /// No credential is copied into a build product, the source tree or a release asset.
    static func client() throws -> Client {
        #if os(iOS)
            guard let id = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
                  id.matchesPattern(#"^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$"#),
                  let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [JSON],
                  let schemes = types.first?["CFBundleURLSchemes"] as? [String],
                  schemes.contains(id.split(separator: ".").reversed().joined(separator: ".")) else {
                throw VerbaError("此版本尚未启用 Google 登录，请检查更新。")
            }
            return Client(id: id, secret: "")
        #else
            let key = "verba-tv.device.v1"
            let inbox = URL.cachesDirectory.appendingPathComponent("verba-oauth-inbox.json")
            if FileManager.default.fileExists(atPath: inbox.path) {
                let client = try parseProject(Data(contentsOf: inbox))
                try Vault.save(client, id: key)
                try FileManager.default.removeItem(at: inbox)
            }
            guard let app = try Vault.read(key, as: Client.self) else {
                throw VerbaError("此版本尚未启用电视登录，请检查更新。")
            }
            return app
        #endif
    }

    static func parseProject(_ data: Data) throws -> Client {
        let fields = data.json.object("installed")
        let id = fields.str("client_id")
        let secret = fields.str("client_secret")
        guard fields.str("project_id") == "verba-tv",
              fields.str("token_uri") == "https://oauth2.googleapis.com/token",
              id.hasSuffix(".apps.googleusercontent.com"), !secret.isEmpty else {
            throw VerbaError("电视登录暂不可用，请检查更新。")
        }
        return Client(id: id, secret: secret)
    }
}

/// Optional on-device QA receipt. Only written when enabled in a provisioned test container.
/// Never write a Google identifier, a user code, account data or an error response here.
enum LoginReceipt: String {
    case waiting, authorized, subscriptionsLoaded, failed, cancelled, ready
    func save() {
        let url = URL.cachesDirectory.appendingPathComponent("verba-auth-check")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? Data(rawValue.utf8).write(to: url, options: .atomic)
    }
}
