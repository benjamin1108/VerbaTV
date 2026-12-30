import Foundation
import Network

/// Bridges libmpv/FFmpeg POSIX socket requests through Apple's URLSessionDataDelegate
/// (zero byte-loop overhead) so all requests automatically inherit iOS/tvOS system
/// HTTP/SOCKS/TUN proxies, IPv4/IPv6 routing, HTTP/2 multiplexing, and native TLS verification.
final class DirectStreamRelay: @unchecked Sendable {
    struct Entry {
        let target: URL
        let userAgent: String
    }

    private final class DelegateBridge: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var handlers = [Int: StreamForwarder]()

        func register(taskID: Int, forwarder: StreamForwarder) {
            lock.lock()
            handlers[taskID] = forwarder
            lock.unlock()
        }

        func unregister(taskID: Int) -> StreamForwarder? {
            lock.lock()
            defer { lock.unlock() }
            return handlers.removeValue(forKey: taskID)
        }

        private func lookup(_ taskID: Int) -> StreamForwarder? {
            lock.lock()
            defer { lock.unlock() }
            return handlers[taskID]
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let fwd = lookup(dataTask.taskIdentifier),
                let http = response as? HTTPURLResponse
            else {
                completionHandler(.cancel)
                return
            }
            let keepGoing = fwd.sendResponseHeader(http)
            completionHandler(keepGoing ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lookup(dataTask.taskIdentifier)?.sendBodyChunk(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            unregister(taskID: task.taskIdentifier)?.finish()
        }
    }

    private final class StreamForwarder: @unchecked Sendable {
        private let conn: NWConnection
        private let isHead: Bool
        private let lock = NSLock()
        private var inFlightBytes = 0
        private var closed = false
        weak var task: URLSessionDataTask?

        init(conn: NWConnection, isHead: Bool) {
            self.conn = conn
            self.isHead = isHead
        }

        func sendResponseHeader(_ http: HTTPURLResponse) -> Bool {
            let code = http.statusCode
            let reason = HTTPURLResponse.localizedString(forStatusCode: code).capitalized
            var lines = ["HTTP/1.1 \(code) \(reason)"]
            if let ct = http.value(forHTTPHeaderField: "Content-Type") {
                lines.append("Content-Type: \(ct)")
            }
            if let cl = http.value(forHTTPHeaderField: "Content-Length") {
                lines.append("Content-Length: \(cl)")
            }
            if let cr = http.value(forHTTPHeaderField: "Content-Range") {
                lines.append("Content-Range: \(cr)")
            }
            lines.append("Accept-Ranges: bytes")
            lines.append("Connection: close")
            let raw = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            let shouldStop = isHead || code >= 400
            conn.send(content: raw, completion: .contentProcessed { [weak self] err in
                if err != nil || shouldStop {
                    self?.closeAll()
                }
            })
            return !shouldStop
        }

        func sendBodyChunk(_ data: Data) {
            guard !data.isEmpty else { return }
            let count = data.count
            lock.lock()
            if closed {
                lock.unlock()
                return
            }
            inFlightBytes += count
            let shouldPause = inFlightBytes > 4 * 1024 * 1024
            lock.unlock()

            if shouldPause {
                task?.suspend()
            }

            conn.send(content: data, completion: .contentProcessed { [weak self] err in
                guard let self else { return }
                if err != nil {
                    self.closeAll()
                    return
                }
                self.lock.lock()
                self.inFlightBytes = max(0, self.inFlightBytes - count)
                let shouldResume = !self.closed && self.inFlightBytes < 1 * 1024 * 1024
                self.lock.unlock()
                if shouldResume {
                    self.task?.resume()
                }
            })
        }

        func finish() {
            lock.lock()
            if closed {
                lock.unlock()
                return
            }
            closed = true
            lock.unlock()
            conn.send(content: nil, isComplete: true, completion: .contentProcessed { [conn] _ in
                conn.cancel()
            })
        }

        func closeAll() {
            lock.lock()
            let wasClosed = closed
            closed = true
            lock.unlock()
            if !wasClosed {
                task?.cancel()
                conn.cancel()
            }
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.luma.verba.mpv.relay", qos: .userInteractive)
    private let delegate = DelegateBridge()
    private let session: URLSession
    private let token = UUID().uuidString
    private let entries: [String: Entry]
    private var starting: CheckedContinuation<UInt16, Error>?

    init(video: URL, audio: URL?, userAgent: String) throws {
        var map: [String: Entry] = ["video": Entry(target: video, userAgent: userAgent)]
        if let audio {
            map["audio"] = Entry(target: audio, userAgent: userAgent)
        }
        entries = map

        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 25
        cfg.httpMaximumConnectionsPerHost = 12
        let opQueue = OperationQueue()
        opQueue.underlyingQueue = queue
        session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: opQueue)

        let tcp = NWParameters.tcp
        tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: tcp)
    }

    deinit {
        stop()
    }

    func start() async throws -> (video: URL, audio: URL?) {
        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            starting = cont
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, let pending = self.starting else { return }
                switch state {
                case .ready:
                    self.starting = nil
                    if let p = self.listener.port?.rawValue {
                        pending.resume(returning: p)
                    } else {
                        pending.resume(throwing: StreamFault.missing)
                    }
                case .failed(let err):
                    self.starting = nil
                    pending.resume(throwing: err)
                case .cancelled:
                    self.starting = nil
                    pending.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                guard let self else {
                    conn.cancel()
                    return
                }
                conn.start(queue: self.queue)
                self.readHeader(conn, buffer: Data())
            }
            listener.start(queue: queue)
        }
        guard let vURL = URL(string: "http://127.0.0.1:\(port)/\(token)/video") else {
            throw StreamFault.missing
        }
        let aURL = entries["audio"] != nil ? URL(string: "http://127.0.0.1:\(port)/\(token)/audio") : nil
        return (vURL, aURL)
    }

    func stop() {
        listener.cancel()
        session.invalidateAndCancel()
    }

    private func readHeader(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, isComplete, err in
            guard let self, let chunk, err == nil, buffer.count + chunk.count <= 32768 else {
                conn.cancel()
                return
            }
            let combined = buffer + chunk
            guard let headerEnd = combined.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete { conn.cancel() } else { self.readHeader(conn, buffer: combined) }
                return
            }
            let headerText = String(decoding: combined[..<headerEnd.lowerBound], as: UTF8.self)
            let lines = headerText.components(separatedBy: "\r\n")
            guard let reqLine = lines.first else {
                conn.cancel()
                return
            }
            let parts = reqLine.split(separator: " ")
            let prefix = "/\(self.token)/"
            guard parts.count >= 2, ["GET", "HEAD"].contains(parts[0]), parts[1].hasPrefix(prefix) else {
                conn.cancel()
                return
            }
            let key = String(parts[1].dropFirst(prefix.count))
            guard let entry = self.entries[key] else {
                conn.cancel()
                return
            }
            let isHead = parts[0] == "HEAD"
            var rangeHeader: String?
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("range:") {
                    rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    break
                }
            }

            var req = URLRequest(url: entry.target)
            req.httpMethod = isHead ? "HEAD" : "GET"
            if !entry.userAgent.isEmpty {
                req.setValue(entry.userAgent, forHTTPHeaderField: "User-Agent")
            }
            if let rangeHeader, !rangeHeader.isEmpty {
                req.setValue(rangeHeader, forHTTPHeaderField: "Range")
            }

            let forwarder = StreamForwarder(conn: conn, isHead: isHead)
            let dataTask = self.session.dataTask(with: req)
            forwarder.task = dataTask
            self.delegate.register(taskID: dataTask.taskIdentifier, forwarder: forwarder)
            conn.stateUpdateHandler = { state in
                switch state {
                case .cancelled, .failed:
                    forwarder.closeAll()
                default:
                    break
                }
            }
            dataTask.resume()
        }
    }
}
