import SwiftUI

/// Informational only. It must not intercept scrubs, taps or remote focus.
struct StreamStatsOverlay: View {
    @ObservedObject var playback: Playback
    let size: CGSize
    var inline = false
    private var stats: PlaybackStats { playback.stats }
    private var scale: CGFloat {
        #if os(tvOS)
        return 2
        #else
        return size.width >= 700 ? 1.24 : 1
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: (inline ? 6 : 3) * scale) {
            if inline {
                HStack {
                    Text(stats.status).foregroundStyle(Color.seaGlass).bold()
                    Spacer()
                    Text(stats.quality)
                }
                Divider().overlay(Color.white.opacity(0.22))
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        if !stats.engine.isEmpty { Text("内核 " + stats.engine) }
                        if !stats.format.isEmpty { Text(stats.format) }
                        if stats.usingRelay { Text("视频码率 " + PlaybackStats.rate(stats.videoRate > 0 ? stats.videoRate : nil)) }
                        Text(String(format: "视频缓冲 %.1f 秒", playback.buffered))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        if !stats.engine.isEmpty { Text("解码 " + stats.decodeSummary) }
                        if stats.usingRelay {
                            Text("视频下载 " + PlaybackStats.rate(stats.videoDownload))
                            Text("音频下载 " + PlaybackStats.rate(stats.audioDownload))
                        }
                        Text(drops)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if stats.usingRelay {
                    Text("视频请求 " + lanes).foregroundStyle(Color.secondaryText)
                }
            } else {
                Text(stats.status).foregroundStyle(Color.seaGlass).bold()
                if !stats.quality.isEmpty { Text(stats.quality) }
                if !stats.engine.isEmpty {
                    Text("内核 " + stats.engine + "  ·  解码 " + stats.decodeSummary)
                }
                if !stats.format.isEmpty { Text(stats.format) }
                if stats.usingRelay {
                    Text("视频码率 " + PlaybackStats.rate(stats.videoRate > 0 ? stats.videoRate : nil))
                    Text("视频下载 " + PlaybackStats.rate(stats.videoDownload) + " · " + lanes)
                    Text("音频下载 " + PlaybackStats.rate(stats.audioDownload))
                }
                Text(String(format: "视频缓冲 %.1f 秒", playback.buffered))
                if !drops.isEmpty { Text(drops) }
            }
        }
        .font(.system(size: (inline ? 12.5 : 11.5) * scale, weight: .medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.72)
        .foregroundStyle(.white)
        .padding(.horizontal, 10 * scale).padding(.vertical, 7 * scale)
        .frame(maxWidth: inline ? .infinity : nil, alignment: .leading)
        .background(inline ? Color.edge.opacity(0.55) : .black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8 * scale))
        .frame(maxWidth: inline ? .infinity : size.width * 0.88, alignment: .leading)
        .padding(.leading, inline ? 0 : size.width < 540 ? 8 : 40 * scale)
        .padding(.top, inline ? 0 : min(54 * scale, max(4, size.height - 145 * scale)))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.stats")
    }

    private var lanes: String {
        let current = stats.active == 0 ? "空闲，最多 \(stats.limit) 路" : "\(stats.active)/\(stats.limit) 路"
        return current + (stats.fallback ? "（回退）" : "")
    }

    private var drops: String {
        guard let output = stats.outputDrops else { return "" }
        if let decode = stats.decodeDrops { return "掉帧 \(decode) 解码 / \(output) 输出" }
        return "掉帧 \(output)"
    }
}
