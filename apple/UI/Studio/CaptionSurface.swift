import Foundation

enum CaptionTypography {
    static func scale(available: CGFloat, measured: @autoclosure () -> CGFloat, fixed: Bool) -> CGFloat {
        if fixed { return 1 }
        return min(1, max(0.8, available / max(measured(), 1)))
    }
}

#if canImport(UIKit)
import CoreText
import SwiftUI

/// Preview and playback share one layout. Only the media clock supplies live text.
struct CaptionSurface: View {
    let profile: Profile
    var source: String
    var target: String
    var controlsHeight: CGFloat = 0
    var preview = false

    var body: some View {
        GeometryReader { area in
            let w = area.size.width
            let h = area.size.height
            let u = w / 960
            let spot = StudioField.placement.index(profile)
            let avoid = profile.style.avoidControls
            if (!target.isEmpty || !source.isEmpty) && (profile.mode != .off || preview) {
                CaptionPosition(spot: spot, controls: controlsHeight, avoid: avoid) {
                    VStack(spacing: 4 * u) {
                        if !target.isEmpty {
                            line(target, target: true, unit: u)
                        }
                        if !source.isEmpty && (target.isEmpty || profile.mode != .translation) {
                            line(source, target: false, unit: u)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize()
                    .padding(.horizontal, 13 * u).padding(.vertical, 6 * u)
                    .background(Color(rgb: 0x030609, alpha: Double(max(0, min(100, 100 - profile.style.transparency))) / 100),
                                in: RoundedRectangle(cornerRadius: 7 * u))
                }
                .frame(width: w, height: h)
                .animation(.easeOut(duration: 0.16), value: avoid && controlsHeight > 0)
            }
        }
        .allowsHitTesting(false)
    }

    private func line(_ text: String, target: Bool, unit: CGFloat) -> some View {
        let idx = (target ? StudioField.targetSize : .sourceSize).index(profile)
        #if os(iOS)
        let fontScale = max(unit, 0.64)
        let fixed = false
        #else
        let fontScale = unit
        let fixed = true
        #endif
        let size = (target ? CaptionPalette.targetSizes : CaptionPalette.sourceSizes)[idx] * fontScale
        let font = target ? VerbaType.target : VerbaType.source
        let color = CaptionPalette.colors[(target ? StudioField.targetColor : .sourceColor).index(profile)]
        let kerning = size * (target ? 0.014 : 0.004)
        return CaptionLine(text: text, font: font, size: size, kerning: kerning, unit: unit)
            .equatable().foregroundStyle(color)
    }
}

private struct CaptionLine: View, Equatable {
    let text: String
    let font: String
    let size: CGFloat
    let kerning: CGFloat
    let unit: CGFloat

    var body: some View {
        let face = CTFontCreateWithName(font as CFString, size, nil)
        let wrapped = CaptionLayout.wrap(text, font: face, kern: kerning, width: unit * 836)
        Text(verbatim: wrapped)
            .font(.custom(font, fixedSize: size))
            .lineLimit(nil)
            .kerning(kerning)
            .lineSpacing(0.04 * size)
            .shadow(color: .black.opacity(0.93), radius: 2.2 * unit, y: 1.1 * unit)
    }
}

private struct CaptionPosition: Layout {
    let spot: Int
    let controls: CGFloat
    let avoid: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let box = subviews.first else { return }
        let unit = bounds.width / 960
        let y = CaptionLayout.top(height: bounds.height, box: box.sizeThatFits(.unspecified).height, unit: unit,
                                  spot: spot, margin: CaptionPalette.margins[spot] * unit, controls: controls, avoid: avoid)
        box.place(at: CGPoint(x: bounds.midX, y: bounds.minY + y), anchor: .top, proposal: .unspecified)
    }
}

struct StudioPreview: View {
    let draft: Profile
    var editingStyle: Bool
    var full = false
    var hint: String = "全屏预览  ·  按返回键退出"

    var body: some View {
        GeometryReader { proxy in
            let u = proxy.size.width / (full ? 960 : 496)
            ZStack(alignment: draft.style.placement == 4 ? .bottomLeading : .topLeading) {
                VerbaArtwork()
                LinearGradient(colors: [Color(rgb: 0x031018, alpha: 0.094), .clear, Color(rgb: 0x031018, alpha: 0.27)],
                               startPoint: .top, endPoint: .bottom)
                CaptionSurface(profile: draft, source: CaptionPalette.source,
                               target: CaptionPalette.examples[StudioField.language.index(draft)], preview: editingStyle)
                Text(full ? hint : (draft.mode == .off ? "字幕预览  ·  翻译已关闭" : "字幕预览"))
                    .font(.system(size: 12 * u)).foregroundStyle(Color.snow)
                    .padding(.horizontal, 10 * u).padding(.vertical, 5 * u)
                    .background(Color(rgb: 0x061019, alpha: 0.64), in: RoundedRectangle(cornerRadius: 8 * u))
                    .padding(14 * u)
            }
            .clipShape(RoundedRectangle(cornerRadius: full ? 0 : 17 * u))
            .overlay(RoundedRectangle(cornerRadius: full ? 0 : 17 * u)
                .strokeBorder(.white.opacity(0.15), lineWidth: full ? 0 : u))
        }
    }
}
#endif
