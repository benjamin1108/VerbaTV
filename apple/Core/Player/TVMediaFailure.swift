#if os(tvOS) || os(macOS)
import Foundation

/// Only technical counters and a normalized codec. Never retain the signed media
/// URL, a response body, the title, visitor identifiers, or authorization headers.
struct RelayRefusal: Encodable {
    let status: Int
    let video: Bool
    let head: Bool
    let offset: Int?
    let speculative: Bool
    let attached: Bool
    let active: Int
    let videoBytes: Int64
    let audioBytes: Int64
    let videoRequests: Int
    let audioRequests: Int

    var phase: String {
        if head { return "元数据" }
        if speculative { return "预取分段" }
        if let offset { return offset == 0 ? "首段" : "后续分段" }
        return "媒体读取"
    }
}

struct TVMediaTracks: Encodable {
    let height: Int
    let codec: String
    let hdr: Bool
    let bitrate: Int
    let videoItag: Int?
    let audioItag: Int?

    init(spec: StreamRequest) {
        height = spec.video.height
        hdr = spec.video.hdr
        bitrate = spec.video.rate
        videoItag = spec.video.itag
        audioItag = spec.audio.itag
        codec = spec.video.videoCodec?.rawValue ?? "其他"
    }

    init(pair: DirectMediaPair, videoItag: Int?, audioItag: Int?) {
        height = pair.height
        hdr = pair.hdr
        bitrate = pair.bitrate
        self.videoItag = videoItag
        self.audioItag = audioItag
        codec = DirectVideoCodec(pair.codec)?.rawValue ?? "其他"
    }
}

struct TVMediaFailure: Encodable {
    let recordedAt = Int(Date().timeIntervalSince1970)
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    let tracks: TVMediaTracks
    let request: RelayRefusal
    let hadFrame: Bool
    let seeking: Bool
    let concurrency: Int
    var summary: String {
        let stage = seeking ? "定位" : request.phase
        return "MPV · \(tracks.height)p\(tracks.hdr ? " HDR" : "") · \(tracks.codec) · \(stage)"
    }

    #if os(tvOS)
    private static let writer = DispatchQueue(label: "dev.luma.verba.tv.media-report", qos: .utility)

    func save() {
        // Keep just the last rejection so a later retry cannot erase its context.
        guard let data = try? JSONEncoder().encode(self) else { return }
        let url = URL.cachesDirectory.appendingPathComponent("verba-tv-last-http.json")
        Self.writer.async { try? data.write(to: url, options: .atomic) }
    }
    #endif
}
#endif

#if VERBA_PLAYER_QA && os(tvOS)
extension TVMediaFailure {
    static let responseReport = URL.cachesDirectory.appendingPathComponent("verba-http-check.json")

    /// Only fixed categories and counts. Never copy URLs, credentials, response
    /// text, full headers or account identifiers into the hardware report.
    static func reviewResponse(_ response: HTTPURLResponse, for request: URLRequest) {
        guard ProcessInfo.processInfo.arguments.contains("--verba-account-check") else { return }
        let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate")?.lowercased() ?? ""
        let kind = ["invalid_token", "insufficient_scope", "invalid_request"].first { challenge.contains($0) }
        let until = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "expire" }?.value.flatMap { Double($0) }
        let row: JSON = [
            "status": response.statusCode, "sameURL": response.url == request.url,
            "challenge": kind ?? (challenge.isEmpty ? "absent" : "other"),
            "retryAfter": response.value(forHTTPHeaderField: "Retry-After") != nil,
            "length": response.expectedContentLength,
            "configuration": (try? Fields(request.httpBody ?? Data()).data[5]?.isEmpty) == false,
            "expiry": until.map { $0 > Date().timeIntervalSince1970 ? "future" : "past" } ?? "unknown"
        ]
        try? row.data().write(to: responseReport, options: .atomic)
    }
}
#endif

#if VERBA_PLAYER_QA && os(tvOS)
extension TVMediaFailure {
    private static var reviewEnabled: Bool { ProcessInfo.processInfo.arguments.contains("--verba-account-check") }

    static func saveSessionTelemetry(_ row: JSON) {
        let marker = URL.cachesDirectory.appendingPathComponent("verba-playback-enable")
        guard FileManager.default.fileExists(atPath: marker.path) else { return }
        let out = URL.cachesDirectory.appendingPathComponent("verba-tv-session-stats.json")
        try? row.data().write(to: out, options: .atomic)
    }

    static func clearReview() {
        for name in ["http", "reply", "first", "transport"] {
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appendingPathComponent("verba-\(name)-check.json"))
        }
    }

    static func reviewPlayer(_ root: JSON, id: String, request: URLRequest) {
        guard reviewEnabled else { return }
        let streams = root.object("streamingData")
        let rows = streams.rows("adaptiveFormats")
        let hd = rows.filter { $0.num("height") >= 2160 }
        let selected = request.httpBody?.json.path("context", "client")
        var report: JSON = [
            "authorizedRequest": request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true,
            "tvContext": selected?.str("clientName") == "TVHTML5"
                && [YouTube.tvPlayerVersion, YouTube.tvVersion].contains(selected?.str("clientVersion") ?? ""),
            "loginAcknowledged": PlaybackAccount.recognized(root) == true,
            "ok": root.object("playabilityStatus").str("status") == "OK",
            "matchingVideo": root.object("videoDetails").str("videoId") == id,
            "adaptive": rows.count, "urls": rows.filter { !$0.str("url").isEmpty }.count,
            "hls": !streams.str("hlsManifestUrl").isEmpty, "sabr": !streams.str("serverAbrStreamingUrl").isEmpty,
            "clearVideoURLs4K": hd.filter { IndexedMedia.isClear($0) && IndexedMedia.seekableFileURL($0.str("url")) != nil }.count,
            "fourK": hd.count, "fourKWebM": hd.filter { $0.str("mimeType").hasPrefix("video/webm") }.count,
            "fourKmp4": hd.filter { $0.str("mimeType").hasPrefix("video/mp4") }.count,
            "compatible4K": hd.compactMap(MediaTrack.init).filter { $0.isSABRCompatible }.count
        ]
        report["fourKDetails"] = hd.map { item -> JSON in
            let mime = item.str("mimeType")
            let family = ["vp9","vp09","av01","avc1","hvc1"].first { mime.contains($0) } ?? "other"
            return ["itag":item.num("itag"), "fps":item.num("fps"), "family":family,
                    "webM":mime.hasPrefix("video/webm"), "bitrate":item.num("bitrate"),
                    "url":!item.str("url").isEmpty, "directClear":IndexedMedia.isClear(item)]
        }
        report["progressiveURLs"] = streams.rows("formats").filter { !$0.str("url").isEmpty }.count
        report["live"] = root.object("videoDetails")["isLive"] as? Bool == true
        report["visitorSupplement"] = !root.object("responseContext").str("visitorData").isEmpty
        report["hasSignatureWrappedFormats"] = rows.contains { !$0.str("signatureCipher").isEmpty || !$0.str("cipher").isEmpty }
        try? report.data().write(to: URL.cachesDirectory.appendingPathComponent("verba-reply-check.json"), options: .atomic)
    }

    static func reviewFirstSegment(_ request: URLRequest, spec: StreamRequest, destination: String) {
        guard reviewEnabled, let data = request.httpBody, let decoded = try? Fields(data),
              let context = decoded.data[19], let stream = try? Fields(context) else { return }
        let suffix = destination.contains("?") ? "&rn=0" : "?rn=0"
        let report: JSON = [
            "originalEndpointPlusSequence": request.url?.absoluteString == destination + suffix,
            "post": request.httpMethod == "POST", "clientMatch": stream.data[1] == spec.client.context,
            "agentMatch": request.value(forHTTPHeaderField: "User-Agent") == spec.client.userAgent,
            "tvAccount": spec.client == .tvAccount,
            "configurationMatch": decoded.data[5] == spec.config && !spec.config.isEmpty,
            "audioMatch": decoded.data[16] == spec.audio.format, "videoMatch": decoded.data[17] == spec.video.format,
            "bodyBytes": data.count, "rawBearerOnMedia": request.value(forHTTPHeaderField: "Authorization") != nil,
            "playerProofPresent": StreamRequest.proofAttached(in: data) == true
        ]
        try? report.data().write(to: URL.cachesDirectory.appendingPathComponent("verba-first-check.json"), options: .atomic)
    }

    static func reviewTransport(_ task: URLSessionTask, metrics: URLSessionTaskMetrics) {
        guard reviewEnabled, let sent = metrics.transactionMetrics.last,
              let initial = task.originalRequest, initial.httpMethod == "POST" else { return }
        let http = sent.response as? HTTPURLResponse
        let report: JSON = [
            "status": http?.statusCode ?? 0, "transactions": metrics.transactionMetrics.count,
            "redirects": metrics.redirectCount, "urlPreserved": initial.url == sent.request.url,
            "methodPreserved": initial.httpMethod == sent.request.httpMethod, "proxy": sent.isProxyConnection,
            "bytesSent": sent.countOfRequestBodyBytesSent, "headersUnchanged": ["Content-Type", "User-Agent"].allSatisfy {
                initial.value(forHTTPHeaderField: $0) == sent.request.value(forHTTPHeaderField: $0)
            }
        ]
        try? report.data().write(to: URL.cachesDirectory.appendingPathComponent("verba-transport-check.json"), options: .atomic)
    }
}
#endif
