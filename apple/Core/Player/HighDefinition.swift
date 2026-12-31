import Foundation

/// Independent, clear VOD resources present in a single successful player response.
/// No reconstructed URL, auxiliary lookup, alternate client, or live segment source.
struct HighDefinition: Sendable {
    struct File: Sendable {
        let url: URL
        let size: Int
        let container: String
    }

    struct Video: Sendable {
        let file: File
        let height: Int
        let fps: Int
        let bitrate: Int
        let codec: String
        let hdr: Bool
    }

    struct Audio: Sendable {
        let file: File
        let name: String
        let preferred: Bool
        let bitrate: Int
    }

    struct Pair: Sendable {
        let video: Video
        let audio: Audio
    }

    private var video: [Video] = []
    private var audio: [Audio] = []
    var heights: [Int] { audio.isEmpty ? [] : Array(Set(video.map(\.height))).sorted(by: >) }
    var languages: [String] { Array(Set(audio.map(\.name))).sorted() }

    init(_ rows: [JSON]) {
        for row in rows {
            guard IndexedMedia.isClear(row), row.str("type") != "FORMAT_STREAM_TYPE_OTF",
                  row["isDrc"] as? Bool != true,
                  let url = IndexedMedia.seekableFileURL(row.str("url")),
                  (1...1_099_511_627_776).contains(row.num("contentLength")),
                  (1...1_000_000_000).contains(row.num("bitrate")) else { continue }
            let mime = row.str("mimeType").lowercased()
            let type = mime.split(separator: ";").first.map(String.init) ?? ""
            guard ["video/webm", "video/mp4", "audio/webm", "audio/mp4"].contains(type),
                  let start = mime.range(of: "codecs=\""),
                  let stop = mime[start.upperBound...].firstIndex(of: "\"") else { continue }
            let codec = String(mime[start.upperBound..<stop])
            guard !codec.contains(",") else { continue }
            let file = File(url: url, size: row.num("contentLength"), container: type.hasSuffix("webm") ? "webm" : "mp4")
            if type.hasPrefix("video/") {
                let height = row.num("height")
                let fps = row.num("fps")
                guard (720...2160).contains(height), (0...120).contains(fps) else { continue }
                let name: String
                if codec == "vp9" || codec.hasPrefix("vp9.") || codec.hasPrefix("vp09.") { name = "VP9" }
                else if codec.hasPrefix("av01.") { name = "AV1" }
                else { continue }
                let transfer = row.object("colorInfo").str("transferCharacteristics").uppercased()
                let hdr = transfer.contains("2084") || transfer.contains("HLG") || transfer.contains("B67")
                video.append(Video(file: file, height: height, fps: fps, bitrate: row.num("bitrate"),
                                   codec: name, hdr: hdr))
            } else if codec == "opus" || codec.hasPrefix("mp4a.40.") {
                let info = row.object("audioTrack")
                let label = info.str("displayName")
                audio.append(Audio(file: file, name: label.isEmpty ? "原声" : label,
                                   preferred: info["audioIsDefault"] as? Bool ?? info.str("id").isEmpty,
                                   bitrate: row.num("bitrate")))
            }
        }
    }

    func select(limit: Int, language: String?, nativeHeights: [Int]) -> Pair? {
        let ceiling = limit > 0 ? limit : 2160
        let native = nativeHeights.filter { $0 <= ceiling }.max() ?? 0
        let candidates = video.filter { $0.height <= ceiling && $0.height >= native }
        guard let image = candidates.max(by: {
            ($0.height, $0.fps, $0.hdr ? 1 : 0, $0.bitrate) < ($1.height, $1.fps, $1.hdr ? 1 : 0, $1.bitrate)
        }) else { return nil }
        let available = audio.filter { $0.file.url != image.file.url }
        let preferred = available.filter { $0.preferred }
        let manual = available.filter { $0.name == language }
        let choices = manual.isEmpty ? (preferred.isEmpty ? available : preferred) : manual
        guard let sound = choices.max(by: { $0.bitrate < $1.bitrate }) else { return nil }
        return Pair(video: image, audio: sound)
    }
}
