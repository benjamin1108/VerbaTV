import Foundation

// The field numbers match exoplayer-amzn-2.10.6/library/sabr/src/main/proto/sabr.
// Media responses have UMP frames, each carrying protobuf metadata or raw fMP4.
struct WireReader {
    let bytes: Data
    private(set) var cursor: Int
    init(_ data: Data) {
        bytes = data
        cursor = data.startIndex
    }
    var available: Int { bytes.endIndex - cursor }

    mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, count <= available else { throw StreamFault.truncated }
        defer { cursor += count }
        return bytes.subdata(in: cursor..<(cursor + count))
    }
    mutating func byte() throws -> Int {
        guard available > 0 else { throw StreamFault.truncated }
        defer { cursor += 1 }
        return Int(bytes[cursor])
    }
    mutating func ump() throws -> Int {
        let first = try byte()
        let n = first < 128 ? 0 : first < 192 ? 1 : first < 224 ? 2 : first < 240 ? 3 : 4
        let bits = n == 4 ? 0 : 7 - n
        var result = first & ((1 << bits) - 1)
        for i in 0..<n { result |= try byte() << (bits + i * 8) }
        return result
    }
    mutating func varint() throws -> Int {
        var result = 0
        for i in 0..<10 {
            let next = try byte()
            result |= (next & 127) << (7 * i)
            if next < 128 { return result }
        }
        throw StreamFault.truncated
    }
    mutating func uint(_ count: Int) throws -> Int {
        var n = 0
        for _ in 0..<count { n = (n << 8) | (try byte()) }
        return n
    }
}

enum StreamFault: String, LocalizedError {
    case truncated = "视频分片不完整，请重试。"
    case missing = "当前视频没有兼容的音视频轨道。"
    case expired = "播放信息已过期，请重新加载。"
    case invalidHost = "媒体服务地址不受支持。"
    case refused = "视频服务拒绝播放，请在 YouTube 中检查权限。"
    case live = "当前直播未提供 Apple 可播放的直播清单。"
    var errorDescription: String? { rawValue }
}

struct Fields {
    var number = [Int: Int]()
    var data = [Int: Data]()
    init(_ payload: Data) throws {
        var reader = WireReader(payload)
        while reader.available > 0 {
            let tag = try reader.varint()
            let key = tag >> 3
            switch tag & 7 {
            case 0: number[key] = try reader.varint()
            case 1: _ = try reader.take(8)
            case 2:
                let size = try reader.varint()
                data[key] = try reader.take(size)
            case 5: _ = try reader.take(4)
            default: throw StreamFault.truncated
            }
        }
    }
}

private func encodeNumber(_ n: Int) -> Data {
    var value = max(0, n)
    var bytes = Data()
    while value > 127 {
        bytes.append(UInt8(value & 127) | 128)
        value >>= 7
    }
    bytes.append(UInt8(value))
    return bytes
}

func field(_ id: Int, _ value: Int) -> Data { encodeNumber(id * 8) + encodeNumber(value) }
func field(_ id: Int, _ data: Data) -> Data { encodeNumber(id * 8 + 2) + encodeNumber(data.count) + data }
func field(_ id: Int, _ value: String) -> Data { field(id, Data(value.utf8)) }

/// Normalize the sample entry once for decoder selection and diagnostics.
/// Keep the full codec string on the track for profile and HDR decisions.
enum DirectVideoCodec: String {
    case h264 = "H.264"
    case hevc = "HEVC"
    case vp9 = "VP9"
    case av1 = "AV1"

    init?(_ codec: String) {
        switch codec.split(separator: ".").first {
        case "avc1": self = .h264
        case "hvc1", "hev1": self = .hevc
        case "vp9", "vp09": self = .vp9
        case "av01": self = .av1
        default: return nil
        }
    }
}

struct MediaTrack: Hashable {
    let itag: Int
    let height: Int
    let width: Int
    let rate: Int
    let fps: Int
    let hdr: Bool
    let directURL: URL?
    let language: String
    let audioID: String
    let preferred: Bool
    let format: Data
    let codec: String
    let videoCodec: DirectVideoCodec?
    var isAudio: Bool { height == 0 }
    var isSABRCompatible: Bool {
        codec.hasPrefix("avc1.") || codec.hasPrefix("mp4a.")
    }

    init?(_ row: JSON) {
        let mime = row.str("mimeType")
        let codecName = mime.components(separatedBy: "\"").dropFirst().first ?? ""
        videoCodec = DirectVideoCodec(codecName)
        #if os(tvOS) || os(macOS)
        // These sample entries are only supported on the direct MPV path.
        let extended = (mime.hasPrefix("video/mp4") && videoCodec == .hevc)
            || ((mime.hasPrefix("video/mp4") || mime.hasPrefix("video/webm")) && codecName.hasPrefix("vp09."))
        #else
        let extended = false
        #endif
        let videoSupported = extended ||
            (mime.hasPrefix("video/mp4") && (codecName.hasPrefix("avc1.") || codecName.hasPrefix("av01.")))
            || (mime.hasPrefix("video/webm") && codecName.hasPrefix("vp9"))
        let audioSupported =
            (mime.hasPrefix("audio/mp4") && codecName.hasPrefix("mp4a."))
            || (mime.hasPrefix("audio/webm") && codecName.hasPrefix("opus"))
        guard
            videoSupported || audioSupported,
            row.num("itag") > 0, row["isDrc"] as? Bool != true
        else { return nil }
        codec = codecName
        itag = row.num("itag")
        height = row.num("height")
        width = row.num("width")
        rate = row.num("bitrate")
        fps = row.num("fps")
        let transfer = row.object("colorInfo").str("transferCharacteristics")
        hdr =
            codecName == "vp9.2"
            || transfer == "COLOR_TRANSFER_CHARACTERISTICS_SMPTEST2084"
            || transfer == "COLOR_TRANSFER_CHARACTERISTICS_ARIB_STD_B67"
        let rawURL = row.str("url")
        if let parsed = URL(string: rawURL), parsed.scheme == "https",
            parsed.host?.hasSuffix(".googlevideo.com") == true
        {
            directURL = parsed
        } else {
            directURL = nil
        }
        if extended && (directURL == nil || height <= 0 || codecName.contains(",")) { return nil }
        let info = row.object("audioTrack")
        language = info.str("displayName").isEmpty ? "原声" : info.str("displayName")
        audioID = info.str("id")
        preferred = info["audioIsDefault"] as? Bool ?? audioID.isEmpty
        var id = field(1, itag) + field(2, row.num("lastModified"))
        if !row.str("xtags").isEmpty { id += field(3, row.str("xtags")) }
        format = id
    }
}

struct StreamRequest {
    let video: MediaTrack
    let audio: MediaTrack
    let config: Data
    func encode(position: Int, cookie: Data?) -> Data {
        var state = field(28, position) + field(21, video.height) + field(16, video.height)
        state += field(23, max(4_000_000, video.rate)) + field(40, 0)
        state += encodeNumber(35 * 8 + 5) + Data([0, 0, 128, 63])  // playback_rate = 1.0
        if !audio.audioID.isEmpty { state += field(69, audio.audioID) }
        let device = field(12, "Apple") + field(13, YouTube.device)
        let platform = field(16, 5) + field(17, YouTube.version) + field(18, "iPhone") + field(19, YouTube.os)
        var context = field(1, device + platform)
        if let cookie { context += field(3, cookie) }
        return field(1, state) + field(5, config) + field(16, audio.format) + field(17, video.format)
            + field(19, context)
    }
}

struct MediaPart {
    let track: Int
    let index: Int
    let expected: Int
    var data = Data()
}

struct StreamResponse {
    var parts = [MediaPart]()
    var cookie: Data?
    var redirect: String?
    init(_ response: Data) throws {
        var input = WireReader(response)
        var open = [Int: MediaPart]()
        while input.available > 0 {
            let type = try input.ump()
            let length = try input.ump()
            let packet = try input.take(length)
            switch type {
            case 20:
                let meta = try Fields(packet)
                let id = meta.number[1] ?? 0
                guard let itag = meta.number[3] else { throw StreamFault.truncated }
                let segment = meta.number[8] == 1 ? 0 : meta.number[9] ?? -1
                open[id] = MediaPart(track: itag, index: segment, expected: meta.number[14] ?? 0)
            case 21:
                guard let first = packet.first else { throw StreamFault.truncated }
                open[Int(first)]?.data.append(packet.dropFirst())
            case 22:
                guard let first = packet.first, let part = open.removeValue(forKey: Int(first)) else { continue }
                if part.expected == 0 || part.expected == part.data.count { parts.append(part) }
            case 35: cookie = try Fields(packet).data[7]
            case 43: redirect = try Fields(packet).data[1]?.string
            case 44: throw StreamFault.refused
            case 46: throw StreamFault.expired
            case 58: if try Fields(packet).number[1] == 3 { throw StreamFault.refused }
            default: continue
            }
        }
    }
}
