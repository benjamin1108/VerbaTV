import SwiftUI
import UIKit

/// Keep the transport legible on bright video frames and at TV viewing distance.
/// Only the five standard playback actions can appear without persistent text.
struct TVTransportLabel: View {
    enum Kind: Equatable {
        case transport
        case play
        case setting
        case tool
    }

    let kind: Kind
    let symbol: String
    let label: String
    let caption: String
    let focused: Bool
    let selected: Bool
    let seconds: Int?
    @Environment(\.isEnabled) private var enabled

    private var background: Color {
        if focused { return .seaGlass }
        switch kind {
        case .play: return .snow
        case .setting: return Color(rgb: 0x233444, alpha: 0.82)
        default: return .clear
        }
    }

    private var ink: Color {
        if focused || kind == .play { return .ink }
        if !enabled { return .secondaryText }
        if selected { return .seaGlass }
        return kind == .tool ? Color(rgb: 0xD3DEE8) : .snow
    }

    var body: some View {
        HStack(spacing: kind == .tool ? 8 : 14) {
            icon
            if !caption.isEmpty {
                Text(caption)
                    .font(.system(size: kind == .tool ? 25 : 27, weight: .medium))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, kind == .setting ? 26 : kind == .tool ? 12 : 0)
        .frame(width: kind == .play ? 94 : kind == .transport ? 80 : nil,
               height: kind == .play ? 94 : kind == .transport ? 80 : 72)
        .background(background, in: Capsule())
        .overlay {
            if kind == .setting && !focused {
                Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1.5)
            }
            if selected && focused {
                Capsule().inset(by: 5).stroke(Color.ink.opacity(0.66), lineWidth: 2)
            }
        }
        .shadow(color: .black.opacity(focused ? 0.38 : 0.22), radius: 8, y: 3)
        .contentShape(Capsule())
    }

    @ViewBuilder
    private var icon: some View {
        if let seconds {
            SkipMark(seconds: seconds, backwards: symbol == "gobackward")
        } else if let image = UIImage(systemName: symbol), image.size.width > 0, image.size.height > 0 {
            let size: CGFloat = kind == .play ? 42 : kind == .transport ? 38 : kind == .tool ? 29 : 34
            Image(systemName: symbol)
                .resizable().scaledToFit()
                .symbolRenderingMode(.monochrome)
                .font(.system(size: size, weight: .medium))
                .frame(width: size, height: size)
                .offset(x: symbol == "play.fill" ? 3 : 0)
        } else if caption.isEmpty {
            // A missing SF Symbol must never leave an empty focus target.
            Text(label).font(.system(size: 23, weight: .semibold)).lineLimit(1)
        }
    }
}

private struct SkipMark: View {
    let seconds: Int
    let backwards: Bool
    var body: some View {
        ZStack {
            Path { path in
                path.addArc(center: CGPoint(x: 24, y: 27), radius: 19,
                            startAngle: .degrees(-120), endAngle: .degrees(-450), clockwise: true)
                path.move(to: CGPoint(x: 18, y: 2))
                path.addLine(to: CGPoint(x: 25, y: 8))
                path.addLine(to: CGPoint(x: 18, y: 14))
            }
            .stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            .scaleEffect(x: backwards ? -1 : 1)
            Text(verbatim: String(seconds))
                .font(.system(size: 18, weight: .bold).monospacedDigit())
                .offset(y: 3)
        }.frame(width: 48, height: 48)
    }
}

/// The timeline has a spatial scale of its own. Growing the whole button on
/// focus would make the playhead appear to jump, even when paused.
struct TVTimelineStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct TVTimeline: View {
    @ObservedObject var playback: Playback
    let live: Bool
    let focused: Bool

    private var duration: Double {
        playback.duration.isFinite && playback.duration > 0 ? playback.duration : 0
    }
    private var played: Double {
        guard duration > 0, playback.position.isFinite else { return 0 }
        return min(1, max(0, playback.position / duration))
    }
    private var buffered: Double {
        guard duration > 0, playback.buffered.isFinite else { return played }
        return min(1, played + max(0, playback.buffered) / duration)
    }

    var body: some View {
        HStack(spacing: 28) {
            ZStack(alignment: .leading) {
                // Keep the rail fixed across 9:59, 10:00 and hour boundaries.
                if !live { Text(duration.mediaTime).hidden().accessibilityHidden(true) }
                Text(playback.position.mediaTime).foregroundStyle(Color.seaGlass)
            }
            GeometryReader { area in
                let width = area.size.width
                let thumb: CGFloat = focused ? 28 : 16
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(.white.opacity(0.62)).frame(width: width * buffered)
                    Capsule().fill(Color.seaGlass).frame(width: width * played)
                    ForEach(playback.chapters) { chapter in
                        if chapter.time > 0 && chapter.time < duration {
                            Rectangle().fill(Color.ink).frame(width: 4)
                                .offset(x: width * chapter.time / duration - 2)
                        }
                    }
                }
                .frame(height: focused ? 13 : 8)
                .overlay(alignment: .leading) {
                    Circle().fill(focused ? Color.white : .seaGlass)
                        .frame(width: thumb, height: thumb)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .offset(x: width * played - thumb / 2)
                }
                .frame(height: area.size.height)
            }
            Text(live ? "直播" : playback.duration.mediaTime)
        }
        .font(.system(size: 28, weight: .medium).monospacedDigit())
        .frame(height: 50)
        .contentShape(Rectangle())
    }
}
