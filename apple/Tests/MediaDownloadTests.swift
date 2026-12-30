import Foundation
import Network

/// Exercise URLSession itself with fixed HTTP responses on the loopback interface.
private final class HTTPProbe {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.luma.verba.tests.media")
    private var startResult: CheckedContinuation<URL, Error>?
    private var held = [NWConnection]()
    private var observed = false
    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }
    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { result in
            startResult = result
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, let startResult else { return }
                switch state {
                case .ready:
                    self.startResult = nil
                    guard let port = listener.port,
                          let url = URL(string: "http://127.0.0.1:\(port.rawValue)/") else {
                        startResult.resume(throwing: StreamFault.missing)
                        return
                    }
                    startResult.resume(returning: url)
                case .failed(let cause):
                    self.startResult = nil
                    startResult.resume(throwing: cause)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                connection.start(queue: queue)
                receive(connection, Data())
            }
            listener.start(queue: queue)
        }
    }
    func stop() {
        queue.sync {
            held.forEach { $0.cancel() }
            held.removeAll()
            listener.cancel()
        }
    }
    var receivedSlowRequest: Bool { queue.sync { observed } }

    private func receive(_ connection: NWConnection, _ previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            guard let self, let data, previous.count + data.count <= 8192, error == nil else {
                connection.cancel()
                return
            }
            let request = previous + data
            let header = String(decoding: request, as: UTF8.self)
            guard header.contains("\r\n\r\n") else {
                if done { connection.cancel() } else { receive(connection, request) }
                return
            }
            let response: String
            if header.hasPrefix("GET /wait ") {
                observed = true
                held.append(connection)
                return
            } else if header.hasPrefix("GET /oversize ") {
                // Keep the body open. An immediate disconnect would test a
                // transport failure instead of the declared-length check.
                held.append(connection)
                let start = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: 50331649\r\n\r\n"
                connection.send(content: Data(start.utf8) + Data(count: 65536), completion: .contentProcessed { _ in })
                return
            } else if header.hasPrefix("GET /busy ") {
                response = "503 Service Unavailable\r\nRetry-After: 4\r\nContent-Length: 0\r\n\r\n"
            } else if header.hasPrefix("GET /redirect ") {
                response = "302 Found\r\nLocation: /ok\r\nContent-Length: 0\r\n\r\n"
            } else if header.hasPrefix("GET /quota ") {
                response = "429 Too Many Requests\r\nContent-Length: 0\r\n\r\n"
            } else {
                response = "200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n"
            }
            let bytes = Data(("HTTP/1.1 " + response).utf8)
            connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

extension Checks {
    static func mediaTransport() async throws {
        let origin = try HTTPProbe()
        let base = try await origin.start()
        defer { origin.stop() }
        @Sendable func fetch(_ route: String) async throws -> Data {
            try await MediaDownload.fetch(URLRequest(url: base.appendingPathComponent(route), timeoutInterval: 5))
        }
        let slow = Task { try await fetch("wait") }
        for _ in 0..<200 {
            if origin.receivedSlowRequest { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        require(origin.receivedSlowRequest, "in-flight HTTP request")
        require(try await fetch("ok") == Data("abcde".utf8), "chunked response while another connection waits")
        slow.cancel()
        do {
            _ = try await slow.value
            fatalError("cancelled transfer completed")
        } catch let reason as URLError {
            require(reason.code == .cancelled, "cancelled transfer did not time out")
        }
        for (route, code, retry) in [("redirect",302,0), ("busy",503,4), ("quota",429,0)] {
            do {
                _ = try await fetch(route)
                fatalError("unexpected HTTP success")
            } catch let error as HTTPFailure {
                require(error.status == code && error.retry == retry, "preserve HTTP failure and delay")
            }
        }
        do {
            _ = try await fetch("oversize")
            fatalError("oversize body accepted")
        } catch StreamFault.truncated {}
        print("PASS loopback HTTP chunking, simultaneous cancellation, refusal to redirect, 429/503 and size cap")
    }
}
