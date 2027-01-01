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
    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= available else { throw StreamFault.truncated }
        cursor += count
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
    case refused = "播放服务要求验证当前客户端，暂时无法继续播放。"
    case invalidConfig = "当前播放配置不可用，请重新加载。"
    case sabrError = "视频分片服务返回错误，请稍后重试。"
    case verificationPending = "播放服务仍在验证当前客户端，暂未提供音视频。"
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
    let indexed: IndexedMedia?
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
            row.num("itag") > 0, row["isDrc"] as? Bool != true, !codecName.contains(","),
            (0...16_384).contains(row.num("height")), mime.hasPrefix("audio/") == (row.num("height") == 0),
            (0...1_000_000_000).contains(row.num("bitrate"))
        else { return nil }
        indexed = IndexedMedia(row)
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
    /// Inspect only the outgoing request. Login, response cookies and
    /// server context updates provide no evidence of an attached proof.
    static func proofAttached(in body: Data?) -> Bool? {
        guard let body, let context = try? Fields(body).data[19],
              let fields = try? Fields(context), fields.data[1] != nil else { return nil }
        return fields.data[2]?.isEmpty == false
    }

    let video: MediaTrack
    let audio: MediaTrack
    let config: Data
    var client: PlaybackClient = .ios

    enum PlaybackClient {
        case ios, appleDirect, tvAccount
        var userAgent: String {
            switch self {
            case .ios: return YouTube.agent
            case .appleDirect: return YouTube.visionAgent
            case .tvAccount: return YouTube.tvPlayerAgent
            }
        }

        var context: Data {
            if self == .tvAccount { return field(16, 7) + field(17, YouTube.tvPlayerVersion) }
            let direct = self == .appleDirect
            let device = field(12, "Apple") + field(13, direct ? YouTube.visionDevice : YouTube.device)
            let version = field(16, direct ? 101 : 5) + field(17, direct ? YouTube.visionVersion : YouTube.version)
            let platform = field(18, direct ? YouTube.visionName : "iPhone") + field(19, direct ? YouTube.visionOS : YouTube.os)
            return device + version + platform
        }
    }

    func encode(position: Int, cookie: Data?, context session: Data = Data(), buffered: [Data] = [],
                rate: Double = 1, bandwidth: Int? = nil) -> Data {
        var state = field(28, position) + field(21, video.height) + field(16, video.height)
        state += field(23, max(1, bandwidth ?? (video.rate + audio.rate))) + field(40, 0)
        let speed = Float(rate.isFinite ? max(0.25, min(4, rate)) : 1)
        state += encodeNumber(35 * 8 + 5) + withUnsafeBytes(of: speed.bitPattern.littleEndian) { Data($0) }
        state += field(22, 0) + field(46, 0)
        if !audio.audioID.isEmpty { state += field(69, audio.audioID) }
        var context = field(1, client.context)
        if let cookie { context += field(3, cookie) }
        context += session
        var packet = field(1, state)
        if !buffered.isEmpty {
            packet += field(2, video.format) + field(2, audio.format)
            for range in buffered where !range.isEmpty { packet += field(3, range) }
        }
        packet += field(5, config) + field(16, audio.format) + field(17, video.format)
        return packet + field(19, context)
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
    private(set) var protectionStatus: Int?
    private(set) var maximumRetries: Int?
    private(set) var backoffMS = 0
    private(set) var mutations = [PlaybackSessionState.Mutation]()

    /// Count only the UMP MEDIA payload, excluding the leading header ID.
    /// Not a claim of complete fragments, correct tracks or usable content.
    /// A malformed envelope returns unknown; it must never be reported as zero.
    static func mediaByteCount(in response: Data) -> Int? {
        var cursor = WireReader(response)
        var total = 0
        do {
            while cursor.available > 0 {
                let kind = try cursor.ump()
                let length = try cursor.ump()
                try cursor.skip(length)
                if kind == 21 {
                    guard length > 0 else { return nil }
                    total += length - 1
                }
            }
            return total
        } catch { return nil }
    }

    // Match only the documented, non-sensitive discriminator. Never retain or
    // surface arbitrary upstream text, action numbers or nested status strings.
    private static func serviceFault(_ packet: Data) -> StreamFault {
        guard let fields = try? Fields(packet), let type = fields.data[1] else { return .sabrError }
        switch type {
        case Data("sabr.malformed_config".utf8): return .invalidConfig
        case Data("sabr.no_available_formats".utf8), Data("sabr.no_video_selected".utf8): return .missing
        default: return .sabrError
        }
    }

    init(_ response: Data, retainingPendingPolicy: Bool = false, signal: (Int) -> Void = { _ in }) throws {
        var failure: StreamFault?
        var input = WireReader(response)
        var metadataBudget = 65_536
        var metadataPackets = 0
        var open = [Int: MediaPart]()
        while input.available > 0 {
            let type = try input.ump()
            let length = try input.ump()
            let packet = try input.take(length)
            switch type {
            case 20:
                guard let meta = try? Fields(packet) else {
                    if failure == nil { failure = .truncated }
                    continue
                }
                let id = meta.number[1] ?? 0
                // MediaHeader may name the track in FormatId only. A bad
                // header must not mask a later protection verdict in this UMP.
                let format = meta.data[13].flatMap { try? Fields($0) }
                guard meta.data[13] == nil || format != nil, (0...255).contains(id),
                      let itag = format?.number[1] ?? meta.number[3], itag > 0,
                      meta.number[3] == nil || meta.number[3] == itag,
                      let segment = meta.number[8] == 1 ? 0 : meta.number[9], segment >= 0,
                      segment != 0 || meta.number[8] == 1 else {
                    open[id] = nil
                    if failure == nil { failure = .truncated }
                    continue
                }
                open[id] = MediaPart(track: itag, index: segment, expected: meta.number[14] ?? 0)
            case 21:
                guard let first = packet.first else { throw StreamFault.truncated }
                open[Int(first)]?.data.append(packet.dropFirst())
            case 22:
                guard let first = packet.first, let part = open.removeValue(forKey: Int(first)) else { continue }
                if part.expected == 0 || part.expected == part.data.count { parts.append(part) }
            case 35:
                let policy = try Fields(packet)
                if let next = policy.data[7], next.count <= 64 * 1024 { cookie = next }
                backoffMS = max(backoffMS, policy.number[4] ?? 0)
            case 57, 59:
                guard metadataPackets < 64, packet.count <= metadataBudget else { continue }
                metadataPackets += 1
                metadataBudget -= packet.count
                if let mutation = try? PlaybackSessionState.parse(type, packet) { mutations.append(mutation) }
            case 43: redirect = try Fields(packet).data[1]?.string
            // SABR_ERROR may contain an opaque service error. It is not an account verdict.
            case 44: failure = Self.serviceFault(packet)
            case 46: if failure == nil { failure = .expired }
            case 58:
                let policy = try Fields(packet)
                let status = policy.number[1]
                if let maximum = policy.number[2] { maximumRetries = min(maximumRetries ?? Int.max, max(0, maximum)) }
                if status == 3 { signal(3); throw StreamFault.refused }
                // A later UNKNOWN in this envelope must not erase PENDING.
                if status == 1 || status == 2 { protectionStatus = status }
                else if status == 0 && protectionStatus == nil { protectionStatus = 0 }
            default: continue
            }
        }
        // Verification takes precedence even if a reload packet came first.
        if let failure {
            if failure != .truncated { signal(failure == .expired ? 46 : 44) }
            throw failure
        }
        if let protectionStatus { signal(protectionStatus) }
        // PENDING can accompany usable media or the two initialization indexes.
        // Do not discard them, or re-probe an empty response in a tight loop.
        if !retainingPendingPolicy, protectionStatus == 2, redirect == nil, !parts.contains(where: { !$0.data.isEmpty }) {
            throw StreamFault.verificationPending
        }
    }
}
