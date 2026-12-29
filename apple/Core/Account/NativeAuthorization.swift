import CryptoKit
import Foundation

/// A single-use authorization request for an installed Google iOS client.
struct NativeAuthorization {
    let clientID: String
    let verifier = randomParameter()
    let state = randomParameter()
    var scheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }
    var redirect: String { scheme + ":/oauthredirect" }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func randomParameter() -> String {
        var system = SystemRandomNumberGenerator()
        return encode(Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &system) }))
    }

    var url: URL {
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        let challenge = Self.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
        parts.queryItems = [
            "client_id": clientID, "redirect_uri": redirect, "response_type": "code",
            "scope": "https://www.googleapis.com/auth/youtube", "state": state,
            "code_challenge": challenge, "code_challenge_method": "S256",
            "access_type": "offline", "prompt": "select_account consent",
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts.url!
    }

    func exchange(_ callback: URL) throws -> [String: String] {
        guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.scheme == scheme, parts.host == nil, parts.path == "/oauthredirect",
              parts.fragment == nil, let fields = parts.queryItems,
              fields.filter({ $0.name == "state" }).map(\.value) == [state] else {
            throw VerbaError("登录已失效，请重新打开登录页。")
        }
        let codes = fields.filter { $0.name == "code" }
        guard !fields.contains(where: { $0.name == "error" }),
              codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
            throw VerbaError("Google 未授权，请重试。")
        }
        return [
            "grant_type": "authorization_code", "client_id": clientID, "code": code,
            "redirect_uri": redirect, "code_verifier": verifier,
        ]
    }
}
