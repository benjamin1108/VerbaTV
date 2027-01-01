import Foundation

// Do not forward provider keys, OAuth codes or bearer tokens to redirect targets.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct HTTPFailure: LocalizedError {
    var status: Int
    var retry: Int = 0
    var playbackAuthorization = false
    var permanent: Bool { status < 500 && status != 408 && status != 429 }
    var errorDescription: String? {
        switch status {
        case 401, 403: return "授权失败，请检查账号或密钥。"
        case 429: return "请求过于频繁，请稍后再试。"
        default: return "服务暂时不可用（HTTP \(status)）。"
        }
    }
}

enum Transport {
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw VerbaError("无效的服务器响应。") }
        return (data, response)
    }

    static func fetch(_ request: URLRequest, limit: Int = 12 * 1024 * 1024) async throws -> Data {
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw HTTPFailure(
                status: response.statusCode, retry: Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0)
        }
        guard data.count <= limit else { throw VerbaError("响应超过大小限制。") }
        return data
    }

    static func request(_ url: String, body: JSON? = nil, auth: String? = nil, agent: String? = nil) throws
        -> URLRequest
    {
        guard let endpoint = URL(string: url), endpoint.scheme == "https" else { throw VerbaError("无效的服务地址。") }
        var req = URLRequest(url: endpoint, timeoutInterval: 18)
        if let body {
            req.httpMethod = "POST"
            req.httpBody = try body.data()
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        if let auth { req.setValue("Bearer " + auth, forHTTPHeaderField: "Authorization") }
        if let agent { req.setValue(agent, forHTTPHeaderField: "User-Agent") }
        return req
    }
}
