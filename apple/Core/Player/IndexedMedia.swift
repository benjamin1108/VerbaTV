import Foundation

/// One clear, directly addressed fMP4 track from an already playable VOD response.
/// No alternative URL, credentials, or substitution if the server declines the request.
struct IndexedMedia: Hashable, Sendable {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    let url: URL
    let contentLength: Int
    let isAudio: Bool
    private let initialization: Range<Int>
    private let indexRange: Range<Int>
    private static let maximumFragment = 12 * 1024 * 1024

    static func isClear(_ row: JSON) -> Bool {
        let unsupported = ["cipher", "signatureCipher", "drmFamily", "drmTrackType",
                           "contentProtection", "encryptionScheme"]
        guard unsupported.allSatisfy({ row[$0] == nil }),
              row["isEncrypted"] as? Bool != true, row["isDrm"] as? Bool != true else { return false }
        for key in ["drmFamilies", "licenseInfos"] {
            if let value = row[key], (value as? [Any])?.isEmpty != true { return false }
        }
        return true
    }

    init?(_ row: JSON) {
        let mime = row.str("mimeType")
        guard Self.isClear(row), row.str("type") != "FORMAT_STREAM_TYPE_OTF",
              (mime.hasPrefix("video/mp4;") && mime.contains("codecs=\"avc1.")) ||
              (mime.hasPrefix("audio/mp4;") && mime.contains("codecs=\"mp4a.")),
              !mime.contains(","), let url = Self.seekableFileURL(row.str("url")),
              let length = Self.number(row["contentLength"]),
              let initialization = Self.range(row.object("initRange"), length),
              let index = Self.range(row.object("indexRange"), length),
              initialization.upperBound <= index.lowerBound, index.upperBound < length else { return nil }
        self.url = url
        contentLength = length
        isAudio = mime.hasPrefix("audio/")
        self.initialization = initialization
        indexRange = index
    }

    /// Indexed and progressive files must support arbitrary byte offsets.
    /// An address for a fixed slice cannot be used as the whole resource.
    /// Inspect the decoded parameter name only. Never rewrite the supplied URL.
    static func seekableFileURL(_ raw: String) -> URL? {
        guard let url = mediaURL(raw),
              let parsed = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parsed.queryItems?.contains(where: { $0.name.lowercased() == "range" }) != true
        else { return nil }
        return url
    }

    static func mediaURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw, encodingInvalidCharacters: false),
              url.scheme == "https", url.fragment == nil, !url.path.isEmpty,
              let host = url.host(percentEncoded: true)?.lowercased(),
              host.hasSuffix(".googlevideo.com"), !host.hasPrefix("."), !host.contains(".."),
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 })
        else { return nil }
        // URL.port is also nil for an overflowing port. Require the entire original
        // authority to be exactly the validated hostname, optionally with :443.
        let authority = raw.dropFirst("https://".count).prefix { $0 != "/" }.lowercased()
        return authority == host || authority == host + ":443" ? url : nil
    }

    private static func number(_ input: Any?) -> Int? {
        if let value = input as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
            return Int(value.stringValue)
        }
        guard let string = input as? String, string.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(string)
    }

    private static func range(_ row: JSON, _ length: Int) -> Range<Int>? {
        guard let start = number(row["start"]), let end = number(row["end"]),
              start >= 0, end >= start, end < length, (8...1_048_576).contains(end - start + 1) else { return nil }
        return start..<(end + 1)
    }

    struct Prepared: Sendable {
        let index: SegmentIndex
        fileprivate let media: IndexedMedia
        fileprivate let ranges: [Range<Int>]
        fileprivate let fetch: Fetch?

        func segment(_ sequence: Int) async throws -> Data {
            guard sequence > 0, sequence <= ranges.count else { throw StreamFault.missing }
            let bytes = try await media.read(ranges[sequence - 1], fetch)
            try MP4Index.checkBoxes(bytes, expected: ["moof", "mdat"])
            return bytes
        }
    }

    func prepare(fetch: Fetch? = nil) async throws -> Prepared {
        let header: Data
        let index: Data
        if initialization.upperBound == indexRange.lowerBound {
            let both = try await read(initialization.lowerBound..<indexRange.upperBound, fetch)
            header = both.prefix(initialization.count)
            index = both.suffix(indexRange.count)
        } else {
            header = try await read(initialization, fetch)
            index = try await read(indexRange, fetch)
        }
        try MP4Index.checkBoxes(header, expected: ["ftyp", "moov"])
        let parsed = try MP4Index(index, end: indexRange.upperBound, length: contentLength, limit: Self.maximumFragment)
        let timeline = SegmentIndex(header: header, durations: parsed.durations, starts: parsed.starts)
        return Prepared(index: timeline, media: self, ranges: parsed.ranges, fetch: fetch)
    }

    private func read(_ range: Range<Int>, _ fetch: Fetch?) async throws -> Data {
        try await Self.read(range, from: url, length: contentLength, fetch: fetch)
    }

    static func read(_ range: Range<Int>, from url: URL, length contentLength: Int,
                     fetch: Fetch? = nil) async throws -> Data {
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= contentLength else {
            throw StreamFault.invalidConfig
        }
        try Task.checkCancellation()
        let interval = "\(range.lowerBound)-\(range.upperBound - 1)"
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        request.httpShouldHandleCookies = false
        request.setValue("bytes=\(interval)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let validate: @Sendable (HTTPURLResponse) throws -> Void = { response in
            guard response.url == url else { throw StreamFault.invalidHost }
            if response.statusCode >= 400 {
                let retry = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
                throw HTTPFailure(status: response.statusCode, retry: max(0, retry))
            }
            let encoding = response.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
            let size = response.value(forHTTPHeaderField: "Content-Length")
            guard response.statusCode == 206, encoding == nil || encoding == "identity",
                  size == nil || size == String(range.count),
                  response.value(forHTTPHeaderField: "Content-Range")?.lowercased() == "bytes \(interval)/\(contentLength)"
            else { throw StreamFault.truncated }
        }
        let bytes: Data
        if let fetch {
            let (data, response) = try await fetch(request)
            try Task.checkCancellation()
            try validate(response)
            bytes = data
        } else {
            bytes = try await RangeSession.shared.read(request, limit: range.count, validate: validate)
        }
        try Task.checkCancellation()
        guard bytes.count == range.count else { throw StreamFault.truncated }
        return bytes
    }
}

/// Offsets are relative to the end of the sidx box, never the end of the initialization.
/// AVPlayer's VOD clock is relative to each first presentation timestamp.
private struct MP4Index {
    var starts = [Double]()
    var durations = [Double]()
    var ranges = [Range<Int>]()

    private static func box(_ reader: inout WireReader) throws -> (String, Int) {
        let size = try reader.uint(4)
        let kind = try reader.take(4).string
        let length = size == 1 ? try reader.uint(8) : size
        let header = size == 1 ? 16 : 8
        guard length >= header, length - header <= reader.available else { throw StreamFault.truncated }
        return (kind, length - header)
    }

    static func checkBoxes(_ data: Data, expected: [String]) throws {
        var reader = WireReader(data)
        var remaining = expected[...]
        while reader.available > 0 {
            try Task.checkCancellation()
            let (kind, size) = try box(&reader)
            if kind == "pssh" { throw StreamFault.invalidConfig }
            if kind == remaining.first {
                guard size > 0 else { throw StreamFault.truncated }
                remaining = remaining.dropFirst()
            }
            if kind == "moov" {
                let metadata = try reader.take(size)
                for marker in ["pssh", "encv", "enca", "sinf"] where metadata.range(of: Data(marker.utf8)) != nil {
                    throw StreamFault.invalidConfig
                }
            } else {
                // A Data slice advances without duplicating a large mdat payload.
                reader = WireReader(reader.bytes[(reader.cursor + size)...])
            }
        }
        guard remaining.isEmpty else { throw StreamFault.truncated }
    }

    init(_ data: Data, end: Int, length: Int, limit: Int) throws {
        var reader = WireReader(data)
        let (kind, size) = try Self.box(&reader)
        guard kind == "sidx", size == reader.available else { throw StreamFault.truncated }
        let version = try reader.byte()
        guard version <= 1, try reader.uint(3) == 0 else { throw StreamFault.truncated }
        _ = try reader.uint(4) // reference_ID
        let scale = try reader.uint(4)
        _ = try reader.take(version == 0 ? 4 : 8) // earliest_presentation_time
        let offset = try reader.uint(version == 0 ? 4 : 8)
        guard scale > 0, offset >= 0, offset < length - end, try reader.uint(2) == 0 else {
            throw StreamFault.truncated
        }
        let count = try reader.uint(2)
        guard count > 0, count * 12 == reader.available else { throw StreamFault.truncated }
        var byte = end + offset
        var ticks = 0
        for _ in 0..<count {
            try Task.checkCancellation()
            let size = try reader.uint(4) // high bit denotes an unsupported subordinate sidx
            let duration = try reader.uint(4)
            _ = try reader.uint(4) // SAP
            guard (1...limit).contains(size), size <= length - byte, duration > 0 else { throw StreamFault.truncated }
            starts.append(Double(ticks) / Double(scale))
            durations.append(Double(duration) / Double(scale))
            ranges.append(byte..<(byte + size))
            byte += size
            ticks += duration
        }
    }
}

/// Validate headers before admitting any body and cap the received bytes even for chunked responses.
/// The serial delegate queue owns each transfer's mutable data. Only registration crosses queues.
final class RangeSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = RangeSession()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 12
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: shared, delegateQueue: nil)
    }()

    private final class Transfer {
        let limit: Int
        let validate: @Sendable (HTTPURLResponse) throws -> Void
        let continuation: CheckedContinuation<Data, Error>
        var data = Data()
        var error: Error?
        var accepted = false

        init(_ limit: Int, _ validate: @escaping @Sendable (HTTPURLResponse) throws -> Void,
             _ continuation: CheckedContinuation<Data, Error>) {
            self.limit = limit
            self.validate = validate
            self.continuation = continuation
        }
    }
    private let lock = NSLock()
    private var active = [Int: Transfer]()

    #if VERBA_PLAYER_QA && os(tvOS)
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        TVMediaFailure.reviewTransport(task, metrics: metrics)
    }
    #endif

    func read(_ request: URLRequest, limit: Int,
              validate: @escaping @Sendable (HTTPURLResponse) throws -> Void) async throws -> Data {
        let task = Self.session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let registered = lock.withLock {
                    guard !Task.isCancelled else { return false }
                    active[task.taskIdentifier] = Transfer(limit, validate, continuation)
                    return true
                }
                if registered {
                    task.resume()
                } else {
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }),
              let response = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        do {
            try transfer.validate(response)
            transfer.accepted = true
            completionHandler(.allow)
        } catch {
            transfer.error = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }) else { return }
        guard transfer.accepted, data.count <= transfer.limit - transfer.data.count else {
            transfer.error = StreamFault.truncated
            dataTask.cancel()
            return
        }
        transfer.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = lock.withLock({ active.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let cause = transfer.error {
            transfer.continuation.resume(throwing: cause)
        } else if let error {
            let code = (error as? URLError)?.code ?? .unknown
            if code == .cancelled { transfer.continuation.resume(throwing: CancellationError()) }
            else { transfer.continuation.resume(throwing: URLError(code)) }
        } else if transfer.accepted {
            transfer.continuation.resume(returning: transfer.data)
        } else {
            transfer.continuation.resume(throwing: StreamFault.truncated)
        }
    }
}
