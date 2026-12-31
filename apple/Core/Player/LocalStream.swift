import Foundation
import Network

protocol MPVRelay: AnyObject {
    var sample: RelaySample { get }
    func stop()
}

extension DirectStreamRelay: MPVRelay {}

final class LocalStream: MPVRelay {
    let store: SegmentStore
    private let server: PlaylistServer
    var sample: RelaySample { store.meter.read() }
    init(_ store: SegmentStore) throws {
        self.store = store
        server = try PlaylistServer { try await store.deliver($0) }
    }
    func start(resume: Double = 0) async throws -> URL {
        try await store.prepare(resume: resume)
        try Task.checkCancellation()
        return try await server.start()
    }
    func stop() {
        server.stop()
        Task { [store] in await store.stop() }
    }
}

/// One ephemeral, loopback-only listener per selected VOD. Only mapped resource IDs are served.
final class PlaylistServer {
    private let listener: NWListener
    private let key = UUID().uuidString
    private let queue = DispatchQueue(label: "dev.luma.verba.hls")
    private let deliver: @Sendable (String) async throws -> Data
    private var starting: CheckedContinuation<URL, Error>?
    init(deliver: @escaping @Sendable (String) async throws -> Data) throws {
        self.deliver = deliver
        let config = NWParameters.tcp
        config.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: config)
    }
    deinit { listener.cancel() }
    func start() async throws -> URL {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            starting = continuation
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, let pending = self.starting else { return }
                switch state {
                case .ready:
                    self.starting = nil
                    if let port = self.listener.port,
                        let url = URL(string: "http://127.0.0.1:\(port)/\(self.key)/master.m3u8")
                    {
                        pending.resume(returning: url)
                    } else {
                        pending.resume(throwing: StreamFault.missing)
                    }
                case .failed(let error):
                    self.starting = nil
                    pending.resume(throwing: error)
                case .cancelled:
                    self.starting = nil
                    pending.resume(throwing: CancellationError())
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else {
                    connection.cancel()
                    return
                }
                connection.start(queue: self.queue)
                self.receive(connection, Data())
            }
            listener.start(queue: queue)
        }
    }
    func stop() { listener.cancel() }
    private func receive(_ conn: NWConnection, _ prior: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self, let data, error == nil, prior.count + data.count <= 16384 else {
                conn.cancel()
                return
            }
            let received = prior + data
            let request = received.string
            guard request.contains("\r\n\r\n") else {
                if done { conn.cancel() } else { self.receive(conn, received) }
                return
            }
            let lines = request.components(separatedBy: "\r\n")
            let args = lines[0].components(separatedBy: " ")
            let prefix = "/\(self.key)/"
            guard args.count == 3, ["GET", "HEAD"].contains(args[0]), args[1].hasPrefix(prefix) else {
                conn.cancel()
                return
            }
            let path = String(args[1].dropFirst(prefix.count))
            Task {
                do {
                    let bytes = try await self.deliver(path)
                    let mime = path.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" :
                        path.hasSuffix(".ts") ? "video/mp2t" : path.hasSuffix(".aac") ? "audio/aac" : "video/mp4"
                    var result = bytes
                    var status = "200 OK"
                    var extra = ""
                    if let line = lines.first(where: { $0.lowercased().hasPrefix("range: bytes=") }) {
                        let interval = line.dropFirst(13).components(separatedBy: "-")
                        if interval.count == 2, let lo = Int(interval[0]), lo >= 0, lo < bytes.count {
                            let hi = min(bytes.count - 1, Int(interval[1]) ?? bytes.count - 1)
                            guard hi >= lo else { throw StreamFault.missing }
                            result = bytes.subdata(in: lo..<(hi + 1))
                            extra = "Content-Range: bytes \(lo)-\(hi)/\(bytes.count)\r\n"
                            status = "206 Partial Content"
                        }
                    }
                    let header =
                        "HTTP/1.1 \(status)\r\nContent-Type: \(mime)\r\n\(extra)Content-Length: \(result.count)\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                    let out = Data(header.utf8) + (args[0] == "HEAD" ? Data() : result)
                    conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                } catch {
                    let response = Data(
                        "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    conn.send(content: response, completion: .contentProcessed { _ in conn.cancel() })
                }
            }
        }
    }
}
