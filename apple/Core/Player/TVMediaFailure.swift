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

    init(pair: DirectMediaPair, videoItag: Int?, audioItag: Int?) {
        height = pair.height
        hdr = pair.hdr
        bitrate = pair.bitrate
        self.videoItag = videoItag
        self.audioItag = audioItag
        switch pair.codec.split(separator: ".").first {
        case "avc1": codec = "H.264"
        case "vp9": codec = "VP9"
        case "av01": codec = "AV1"
        default: codec = "其他"
        }
    }
}

struct TVMediaFailure: Encodable {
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
