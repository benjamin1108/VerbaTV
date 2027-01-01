import SwiftUI

extension Color {
    static let mobileCanvas = Color(rgb: 0x090D13)
    static let mobileSurface = Color(rgb: 0x111823)
    static let mobileElevated = Color(rgb: 0x172130)
    static let mobileAccent = Color(rgb: 0x54DEC7)
    static let mobileMuted = Color(rgb: 0x94A6B8)
    static let mobileSubtle = Color(rgb: 0x64778B)
    static let mobileStroke = Color.white.opacity(0.08)
    static let mobileGlassFill = Color(rgb: 0x0E1520, alpha: 0.72)
}

struct MobileTactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

/// Liquid-glass circular button with 1px inner specular rim for cinema overlays and compact headers.
struct MobileGlassIconButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 36
    var hitSize: CGFloat = 44
    var iconSize: CGFloat = 15.5
    var highlighted = false
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: prominent ? .semibold : .medium))
                .foregroundStyle(highlighted ? Color.mobileAccent : Color.snow)
                .frame(width: size, height: size)
                .background {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Circle()
                                .fill(highlighted ? Color.mobileAccent.opacity(0.16) : Color.black.opacity(0.28))
                        )
                }
                .overlay(
                    Circle()
                        .strokeBorder(
                            highlighted ? Color.mobileAccent.opacity(0.45) : Color.white.opacity(0.13),
                            lineWidth: 0.8
                        )
                )
                .frame(width: max(size, hitSize), height: max(size, hitSize))
                .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle())
        .accessibilityLabel(label)
    }
}

/// deterministic editorial monogram avatar when remote channel avatar URL is absent.
struct MobileChannelAvatar: View {
    let name: String
    var size: CGFloat = 32

    private var initial: String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = cleaned.first else { return "V" }
        return String(first).uppercased()
    }

    private var tintPair: (Color, Color) {
        let hash = abs(name.hashValue)
        let palettes: [(UInt32, UInt32)] = [
            (0x1B3B48, 0x2F7A78),
            (0x1F2E46, 0x3B5B8C),
            (0x2A2742, 0x524C7A),
            (0x1D3834, 0x356B5E),
            (0x362938, 0x6B4E6E)
        ]
        let pick = palettes[hash % palettes.count]
        return (Color(rgb: pick.0), Color(rgb: pick.1))
    }

    var body: some View {
        let pair = tintPair
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [pair.0, pair.1],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initial)
                .font(.system(size: size * 0.41, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.snow.opacity(0.94))
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8))
        .accessibilityHidden(true)
    }
}

/// Unboxed native iOS/iPadOS editorial video card:
/// - Clean 16:9 thumbnail with zero floating corner button covering artwork
/// - Left-aligned 2-line title + channel avatar + trailing ellipsis action button below thumbnail
struct MobileEditorialVideoCard: View {
    let clip: Clip
    let language: String
    let progress: Double
    let width: CGFloat
    var tall = false
    var showAvatar = true
    let onPrimaryTap: () -> Void
    let onMoreTap: () -> Void

    private var badge: String {
        if clip.isLive { return "直播" }
        if !clip.isVideoCard { return clip.cardType }
        if tall { return "Shorts" }
        return clip.duration
    }

    private var artHeight: CGFloat {
        width * (tall ? 1.56 : 9.0 / 16.0)
    }

    var body: some View {
        let displayTitle = clip.title.simplified(language)
        let displayChannel = clip.channel.simplified(language)
        let displaySubtitle = clip.subtitle.simplified(language)

        Button(action: onPrimaryTap) {
            VStack(alignment: .leading, spacing: 10) {
                ClipArt(clip: clip)
                    .frame(width: width, height: artHeight)
                    .overlay(alignment: .bottomTrailing) {
                        if !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(
                                    clip.isLive ? Color(rgb: 0xC93549) : Color.black.opacity(0.78),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if progress > 0 {
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.18))
                                Rectangle().fill(Color.mobileAccent)
                                    .frame(width: width * min(max(progress, 0.02), 1))
                            }
                            .frame(width: width, height: 2.5)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )

                HStack(alignment: .top, spacing: 10) {
                    if showAvatar && !tall && !displayChannel.isEmpty && clip.isVideoCard {
                        MobileChannelAvatar(name: displayChannel, size: 33)
                            .padding(.top, 1)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.snow)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if !displaySubtitle.isEmpty {
                            Text(displaySubtitle)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.mobileMuted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 34)
                }
                .frame(minHeight: 42, alignment: .topLeading)
                .frame(width: width, alignment: .topLeading)
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle(scale: 0.985))
        .accessibilityIdentifier("clip." + clip.id)
        .accessibilityLabel([displayTitle, displaySubtitle].filter { !$0.isEmpty }.joined(separator: "，"))
        .overlay(alignment: .bottomTrailing) {
            Button(action: onMoreTap) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mobileMuted)
                    .frame(width: 36, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多操作")
        }
    }
}

/// Left-aligned dark skeletal shimmer loader replacing full-screen blank portrait voids during route loads.
struct MobileFeedSkeleton: View {
    let width: CGFloat

    var body: some View {
        let margin: CGFloat = width > 700 ? 28 : 16
        let cols = width > 980 ? 3 : (width > 640 ? 2 : 1)
        let spacing: CGFloat = 16
        let cardWidth = max(160, (width - margin * 2 - spacing * CGFloat(cols - 1)) / CGFloat(cols))

        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            let phase = (sin(timeline.date.timeIntervalSinceReferenceDate * 2.4) + 1) * 0.5
            let pulse = 0.45 + 0.35 * phase

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: spacing), count: cols),
                        spacing: 22
                    ) {
                        ForEach(0..<(cols * 3), id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 10) {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.mobileSurface)
                                    .frame(width: cardWidth, height: cardWidth * 9.0 / 16.0)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                                    )
                                HStack(alignment: .top, spacing: 10) {
                                    Circle()
                                        .fill(Color.mobileSurface)
                                        .frame(width: 32, height: 32)
                                    VStack(alignment: .leading, spacing: 6) {
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(Color.mobileElevated)
                                            .frame(width: cardWidth * 0.72, height: 13)
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(Color.mobileSurface)
                                            .frame(width: cardWidth * 0.46, height: 11)
                                    }
                                }
                            }
                            .opacity(pulse)
                        }
                    }
                }
                .padding(.horizontal, margin)
                .padding(.top, 8)
                .padding(.bottom, 88)
            }
            .allowsHitTesting(false)
            .accessibilityLabel("正在加载内容")
        }
    }
}
