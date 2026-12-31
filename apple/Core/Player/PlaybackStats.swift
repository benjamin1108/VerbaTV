import Foundation

struct PlaybackStats: Equatable {
    var engine = ""
    var quality = ""
    var format = ""
    var videoRate: Double = 0
    var videoDownload: Double?
    var audioDownload: Double?
    var active = 0
    var limit = 1
    var decoder = ""
    var decodeSummary: String {
        if engine == "AVPlayer" { return "系统管理" }
        switch decoder {
        case "no": return "软解"
        #if os(tvOS)
        case "videotoolbox": return "硬解 · VideoToolbox 直连"
        case "videotoolbox-copy": return "硬解 · VideoToolbox 回拷"
        #else
        case "videotoolbox", "videotoolbox-copy": return "硬解 · VideoToolbox"
        #endif
        case "": return "待确认"
        default: return decoder
        }
    }
    var outputDrops: Int64?
    var decodeDrops: Int64?
    var status = "正在连接"
    var usingRelay = false
    var fallback = false

    static func rate(_ bps: Double?) -> String {
        guard let bps, bps.isFinite, bps >= 0 else { return "—" }
        return String(format: bps < 1_000_000 ? "%.2f Mbps" : "%.1f Mbps", bps / 1_000_000)
    }

    init() {}

    init(_ pair: DirectMediaPair) {
        engine = "MPV"
        quality = (pair.height > 0 ? "\(pair.height)p" : "自动") + (pair.hdr ? " HDR" : "")
        if pair.bitrate > 0 { quality += " · 标称 " + Self.rate(Double(pair.bitrate)) }
        format = DirectVideoCodec(pair.codec)?.rawValue ?? ""
        if pair.fps > 0 { format += " · \(pair.fps) fps" }
        usingRelay = true
    }

    mutating func record(_ sample: RelaySample, prior: RelaySample, seconds: Double,
                         intended: Bool, waiting: Bool, firstFrame: Bool, seeking: Bool,
                         frozen: Bool, recentDrops: Bool) {
        let bytes = sample.videoBytes + sample.audioBytes - prior.videoBytes - prior.audioBytes
        if seconds > 0 {
            videoDownload = Double(max(0, sample.videoBytes - prior.videoBytes)) * 8 / seconds
            audioDownload = Double(max(0, sample.audioBytes - prior.audioBytes)) * 8 / seconds
        }
        active = sample.active
        limit = sample.limit
        fallback = sample.fallbacks > 0
        if !intended { status = "已暂停" }
        else if seeking { status = "正在定位" }
        else if let reason = sample.rejection { status = reason }
        else if !firstFrame { status = "等待起播" }
        else if waiting { status = bytes == 0 ? "缓冲中，未收到新数据" : "正在补充缓冲" }
        else if frozen && sample.audioActive > 0 && sample.audioBytes == prior.audioBytes { status = "停滞，音频未收到新数据" }
        else if frozen && sample.active > 0 && sample.videoBytes == prior.videoBytes { status = "停滞，视频未收到新数据" }
        else if frozen { status = "播放时钟停滞" }
        else if recentDrops { status = "检测到掉帧" }
        else { status = "播放中" }
    }
}

/// Keeps the requested position stable while libmpv is still publishing the
/// previous clock. A failed seek releases the UI back to the real media clock.
struct PendingJump {
    let target: Double
    let started = ProcessInfo.processInfo.systemUptime
    func waiting(position: Double, seeking: Bool, now: Double) -> Bool {
        now - started < 15 && (seeking || abs(position - target) > 1.5)
    }
}
