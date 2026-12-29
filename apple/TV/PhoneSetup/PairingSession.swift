import Foundation

struct PairingSession {
    enum Request: Equatable {
        case more, page, submit(String), failure(Int)
    }
    let ticket = randomHex(24)
    let nonce = randomHex(16)
    private(set) var attempts = 0
    private(set) var checking = false
    private(set) var consumed = false
    private let deadline: ContinuousClock.Instant
    init(now: ContinuousClock.Instant = .now) {
        deadline = now.advanced(by: .seconds(180))
    }

    static func randomHex(_ length: Int) -> String {
        (0..<length).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    mutating func inspect(_ bytes: Data, origin: String, now: ContinuousClock.Instant = .now) -> Request {
        if now >= deadline { return .failure(410) }
        guard bytes.count <= 24576 else { return .failure(400) }
        guard let boundary = bytes.range(of: Data("\r\n\r\n".utf8)) else {
            return bytes.count > 20480 ? .failure(400) : .more
        }
        guard let head = String(data: bytes[..<boundary.lowerBound], encoding: .ascii) else { return .failure(400) }
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first, first == "GET / HTTP/1.1" || first == "POST /submit HTTP/1.1" else {
            return .failure(404)
        }
        var headers = [String: String]()
        var length = 0
        for line in lines.dropFirst() {
            length += line.utf8.count
            guard let split = line.firstIndex(of: ":"), split != line.startIndex,
                  line.utf8.count < 4096, length <= 16384,
                  line.utf8.allSatisfy({ (32...126).contains($0) }) else { return .failure(400) }
            let name = line[..<split].lowercased()
            guard name == name.trimmed, headers[name] == nil else { return .failure(400) }
            headers[name] = String(line[line.index(after: split)...]).trimmed
        }
        guard let host = headers["host"], origin == "https://" + host, headers["transfer-encoding"] == nil
        else { return .failure(403) }
        if first.hasPrefix("GET") { return .page }
        guard headers["origin"] == origin, headers["x-verba-pair"] == ticket else { return .failure(403) }
        guard headers["content-type"]?.lowercased().split(separator: ";").first == "text/plain"
        else { return .failure(415) }
        guard let raw = headers["content-length"], raw.matchesPattern("^[0-9]{1,4}$"),
              let count = Int(raw), (1...4096).contains(count) else { return .failure(400) }
        let body = bytes[boundary.upperBound...]
        if body.count < count { return .more }
        guard !consumed, !checking else { return .failure(409) }
        guard attempts < 6 else { return .failure(429) }
        guard body.count == count, let key = String(data: body, encoding: .ascii), ModelDirectory.validKey(key)
        else { return .failure(400) }
        attempts += 1
        checking = true
        return .submit(key)
    }

    mutating func finish(_ status: Int, now: ContinuousClock.Instant = .now) -> Int {
        checking = false
        guard now < deadline else { return 410 }
        if status == 200 { consumed = true }
        return status
    }

    func response(_ status: Int, page: Data = Data()) -> Data {
        let csp = "default-src 'none'; connect-src 'self'; form-action 'none'; base-uri 'none'; "
            + "frame-ancestors 'none'; style-src 'nonce-\(nonce)'; script-src 'nonce-\(nonce)'"
        let fields = [
            "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")", "Content-Type: text/html; charset=utf-8",
            "Connection: close", "Cache-Control: no-store", "Referrer-Policy: no-referrer",
            "X-Content-Type-Options: nosniff", "X-Frame-Options: DENY", "Content-Security-Policy: " + csp,
            "Content-Length: \(page.count)", "", "",
        ]
        return Data(fields.joined(separator: "\r\n").utf8) + page
    }
}
