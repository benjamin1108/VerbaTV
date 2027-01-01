import Foundation
import Network

/// Bridges libmpv/FFmpeg POSIX socket requests through Apple's URLSessionDataDelegate
/// (zero byte-loop overhead) so all requests automatically inherit iOS/tvOS system
/// HTTP/SOCKS/TUN proxies, IPv4/IPv6 routing, HTTP/2 multiplexing, and native TLS verification.
final class DirectStreamRelay: @unchecked Sendable {
    struct Entry {
        let target: URL
        let userAgent: String

        func request(method: String = "GET", range: String? = nil) -> URLRequest {
            var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpShouldHandleCookies = false
            request.httpMethod = method
            if !userAgent.isEmpty { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
            if let range, !range.isEmpty { request.setValue(range, forHTTPHeaderField: "Range") }
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            return request
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.luma.verba.mpv.relay", qos: .userInteractive)
    private let delegate = RelayDelegate()
    private let window: RelayWindow
    private let audioWindow: RelayWindow
    var sample: RelaySample { delegate.meter.read() }
    private let session: URLSession
    private let token = UUID().uuidString
    private let entries: [String: Entry]
    private var starting: CheckedContinuation<UInt16, Error>?

    #if os(tvOS)
    static let defaultAudioSpacing: TimeInterval = 8
    static let defaultVideoPacing = true
    #else
    static let defaultAudioSpacing: TimeInterval = 0
    static let defaultVideoPacing = false
    #endif

    init(video: URL, audio: URL?, userAgent: String, bitrate: Int = 0, concurrency: Int = 0,
         audioSpacing: TimeInterval = DirectStreamRelay.defaultAudioSpacing,
         paceVideo: Bool = DirectStreamRelay.defaultVideoPacing) throws {
        window = RelayWindow(bitrate: bitrate, requested: concurrency, paceVideo: paceVideo)
        audioWindow = RelayWindow(bitrate: 0, requested: concurrency, audio: true, audioSpacing: audioSpacing)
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
        opQueue.maxConcurrentOperationCount = 1
        opQueue.underlyingQueue = queue
        session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: opQueue)

        let tcp = NWParameters.tcp
        tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: tcp)
        delegate.meter.update { $0.limit = window.limit }
    }

    deinit {
        stop()
    }

    func start(prepareTracks: Bool = false) async throws -> (video: URL, audio: URL?) {
        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            starting = cont
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, let pending = self.starting else { return }
                switch state {
                case .ready:
                    self.starting = nil
                    if let p = self.listener.port?.rawValue {
                        // Overlap the first network round trip with MPV initialization.
                        // These are the same tasks the first demuxer reads consume.
                        if prepareTracks && self.window.segmented {
                            for key in ["video", "audio"] {
                                guard let entry = self.entries[key] else { continue }
                                self.delegate.prepare(session: self.session, request: entry.request(range: "bytes=0-"),
                                                      window: key == "video" ? self.window : self.audioWindow)
                            }
                        }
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
        queue.async { [delegate, session] in
            delegate.stop()
            session.invalidateAndCancel()
        }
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

            let req = entry.request(method: isHead ? "HEAD" : "GET", range: rangeHeader)
            self.delegate.serve(conn, session: self.session, request: req,
                                window: key == "video" ? self.window : self.audioWindow)
        }
    }
}
