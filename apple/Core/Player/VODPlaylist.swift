import Foundation

/// Parse the selected on-demand manifest, never infer playable tracks from unrelated adaptive rows.
struct VODPlaylist {
    struct Sound {
        let group: String
        let name: String
        let language: String
        let preferred: Bool
        let url: URL?
    }
    struct Variant {
        let url: URL
        let height: Int
        let width: Int
        let rate: Int
        let codec: String
        let frameRate: Int
        let hdr: Bool
        let group: String
    }
    struct Resource: Sendable {
        let url: URL
        let range: Range<Int>?
        let audio: Bool
    }
    let base: URL
    let lines: [String]
    var variants = [Variant]()
    var sounds = [Sound]()

    static func resolve(_ text: String, from base: URL) throws -> URL {
        guard !text.isEmpty, !text.contains("{$"), let absolute = URL(string: text, relativeTo: base)?.absoluteURL,
              let value = IndexedMedia.mediaURL(absolute.absoluteString) else { throw StreamFault.invalidHost }
        return value
    }

    private static func attributes(_ line: String) throws -> [String: String] {
        var result = [String:String]()
        var values = line.drop(while: { $0 != ":" }).dropFirst()
        while !values.isEmpty {
            guard let separator = values.firstIndex(of: "=") else { throw StreamFault.invalidConfig }
            let key = values[..<separator].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, result[key] == nil else { throw StreamFault.invalidConfig }
            values = values[values.index(after: separator)...]
            if values.first == "\"" {
                values = values.dropFirst()
                guard let end = values.firstIndex(of: "\"") else { throw StreamFault.invalidConfig }
                result[key] = String(values[..<end])
                values = values[values.index(after: end)...]
            } else {
                let value = values.prefix(while: { $0 != "," })
                result[key] = String(value)
                values = values.dropFirst(value.count)
            }
            if values.isEmpty { break }
            guard values.first == "," else { throw StreamFault.invalidConfig }
            values = values.dropFirst()
        }
        return result
    }

    init(_ data: Data, base: URL) throws {
        self.base = base
        lines = data.string.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }
        guard lines.first == "#EXTM3U", lines.count <= 100_000 else { throw StreamFault.invalidConfig }
        var pending: [String:String]?
        for line in lines {
            if line.hasPrefix("#EXT-X-SESSION-KEY:") || line.hasPrefix("#EXT-X-KEY:") {
                guard try Self.attributes(line)["METHOD"] == "NONE" else { throw StreamFault.invalidConfig }
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                let a = try Self.attributes(line)
                guard a["TYPE"] == "AUDIO", let group = a["GROUP-ID"], let name = a["NAME"] else { continue }
                sounds.append(Sound(group: group, name: name, language: a["LANGUAGE"] ?? "",
                                    preferred: a["DEFAULT"] == "YES", url: try a["URI"].map { try Self.resolve($0, from: base) }))
            } else if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = try Self.attributes(line)
            } else if !line.hasPrefix("#"), let a = pending {
                pending = nil
                let size = (a["RESOLUTION"] ?? "").split(separator: "x").compactMap { Int($0) }
                let rate = Int(a["BANDWIDTH"] ?? "") ?? 0
                let fps = Double(a["FRAME-RATE"] ?? "") ?? 0
                guard (0...1_000_000_000).contains(rate), (0...240).contains(fps),
                      size.allSatisfy({ (1...16384).contains($0) }) else { continue }
                let codec = (a["CODECS"] ?? "").components(separatedBy: ",").first ?? ""
                if size.isEmpty && ["mp4a","opus","ac-3"].contains(where: codec.hasPrefix) { continue }
                variants.append(Variant(url: try Self.resolve(line, from: base),
                    height: size.count == 2 ? size[1] : 0, width: size.first ?? 0, rate: rate, codec: codec,
                    frameRate: Int(fps.rounded()), hdr: ["PQ","HLG"].contains(a["VIDEO-RANGE"] ?? ""), group: a["AUDIO"] ?? ""))
            }
        }
        guard pending == nil else { throw StreamFault.invalidConfig }
    }

    var heights: [Int] { Array(Set(variants.map(\.height).filter { $0 > 0 })).sorted(by: >) }
    func select(height: Int, language: String?) -> (Variant, [Sound], Sound?) {
        let target = heights.first { height <= 0 || $0 <= height } ?? heights.last ?? 0
        let choices = variants.filter { $0.height == target }
        let matching = choices.filter { v in sounds.contains { $0.group == v.group && $0.name == language } }
        let variant = (matching.isEmpty ? choices : matching).max { $0.rate < $1.rate }
            ?? Variant(url: base, height: 0, width: 0, rate: 0, codec: "", frameRate: 0, hdr: false, group: "")
        let audio = sounds.filter { $0.group == variant.group }
        let selected = audio.first { $0.name == language } ?? audio.first(where: \.preferred) ?? audio.first
        return (variant, audio, selected)
    }

    private static func interval(_ text: String?, after previous: Resource?, url: URL) throws -> Range<Int>? {
        guard let text else { return nil }
        let values = text.split(separator: "@", omittingEmptySubsequences: false)
        guard values.count == 1 || values.count == 2, let length = Int(values[0]),
              (1...32*1024*1024).contains(length) else { throw StreamFault.invalidConfig }
        let offset = values.count == 2 ? Int(values[1]) : (previous?.url == url ? previous?.range?.upperBound : nil)
        guard let start = offset, start >= 0, start <= Int.max-length else { throw StreamFault.invalidConfig }
        return start..<(start+length)
    }

    struct Media {
        let playlist: Data
        let resources: [String: Resource]
        let order: [String]
    }
    func media(audio: Bool) throws -> Media {
        guard variants.isEmpty, lines.contains("#EXT-X-ENDLIST") else { throw StreamFault.invalidConfig }
        var resources = [String:Resource](), order = [String](), rendered = [String]()
        var range: String?, previous: Resource?
        var mapped = false
        let prefix = audio ? "a" : "v"
        for line in lines {
            if line.hasPrefix("#EXT-X-BYTERANGE:") {
                range = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let attributes = try Self.attributes(line)
                let url = try Self.resolve(attributes["URI"] ?? "", from: base)
                let key = "\(prefix)-init-\(resources.count).mp4"
                let bytes = try Self.interval(attributes["BYTERANGE"], after: nil, url: url)
                resources[key] = Resource(url: url, range: bytes, audio: audio)
                rendered.append("#EXT-X-MAP:URI=\"\(key)\"")
                mapped = true
            } else if !line.hasPrefix("#") {
                let url = try Self.resolve(line, from: base)
                let ext = mapped ? "m4s" : (audio && url.pathExtension == "aac" ? "aac" : "ts")
                let key = "\(prefix)-\(order.count).\(ext)"
                let part = Resource(url: url, range: try Self.interval(range, after: previous, url: url), audio: audio)
                previous = part
                range = nil
                resources[key] = part
                order.append(key)
                rendered.append(key)
            } else if ["#EXTM3U","#EXTINF:","#EXT-X-TARGETDURATION:","#EXT-X-VERSION:","#EXT-X-PLAYLIST-TYPE:",
                        "#EXT-X-MEDIA-SEQUENCE:","#EXT-X-DISCONTINUITY","#EXT-X-INDEPENDENT-SEGMENTS","#EXT-X-ENDLIST"]
                        .contains(where: line.hasPrefix) {
                // Never pass through keys, external references or untrusted attributes to libavformat.
                rendered.append(line)
            }
        }
        guard !order.isEmpty, range == nil else { throw StreamFault.invalidConfig }
        return Media(playlist: Data((rendered.joined(separator: "\n") + "\n").utf8), resources: resources, order: order)
    }
}
