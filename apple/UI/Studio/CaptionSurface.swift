import Foundation

enum CaptionTypography {
    static func scale(available: CGFloat, measured: @autoclosure () -> CGFloat, fixed: Bool) -> CGFloat {
        if fixed { return 1 }
        return min(1, max(0.8, available / max(measured(), 1)))
    }
}

#if canImport(UIKit)
import SwiftUI

/// Preview and playback share one layout. Only the media clock supplies live text.
struct CaptionSurface: View {
    let profile: Profile
    var source: String
    var target: String
    var controlsHeight: CGFloat = 0
    var preview = false
    @State private var boxHeight: CGFloat = 0

    var body: some View {
        GeometryReader { area in
            let w = area.size.width
            let h = area.size.height
            let u = w / 960
            let spot = StudioField.placement.index(profile)
            let margin = CaptionPalette.margins[spot] * u
            let atTop = spot == 4
            let normal = atTop ? margin : spot == 3 ? (h - boxHeight) / 2 : h - margin - boxHeight
            let ceiling = h - controlsHeight - 10 * u
            let lifted = !atTop && controlsHeight > 0 && normal + boxHeight > ceiling
            let y = lifted ? min(normal, max(18 * u, min(40 * u, ceiling - boxHeight))) : normal
            if (!target.isEmpty || !source.isEmpty) && (profile.mode != .off || preview) {
                VStack(spacing: 4 * u) {
                    if !target.isEmpty {
                        line(target, target: true, unit: u)
                    }
                    if !source.isEmpty && (target.isEmpty || profile.mode != .translation) {
                        line(source, target: false, unit: u)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 13 * u).padding(.vertical, 6 * u)
                .background(Color(rgb: 0x030609, alpha: Double(max(0, min(100, 100 - profile.style.transparency))) / 100),
                            in: RoundedRectangle(cornerRadius: 7 * u))
                .frame(maxWidth: w - 98 * u)
                .background {
                    GeometryReader { box in
                        Color.clear.onChange(of: box.size.height, initial: true) { _, value in boxHeight = value }
                    }
                }
                .frame(width: w)
                .offset(y: max(0, y))
                .animation(.easeOut(duration: 0.16), value: lifted)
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
        let width = unit * (960 - 124)
        let kerning = size * (target ? 0.014 : 0.004)
        func measuredWidth() -> CGFloat {
            let uiFont = UIFont(name: font, size: size) ?? .systemFont(ofSize: size)
            return (text as NSString).size(withAttributes: [.font: uiFont, .kern: kerning]).width
        }
        // Long TV captions wrap at the viewer's chosen size, including in the preview.
        let ratio = CaptionTypography.scale(available: width, measured: measuredWidth(), fixed: fixed)
        return Text(verbatim: text)
            .font(.custom(font, fixedSize: size * ratio))
            .lineLimit(nil)
            #if os(tvOS)
            .minimumScaleFactor(1)
            .allowsTightening(false)
            #endif
            .kerning(kerning * ratio)
            .lineSpacing(0.04 * size)
            .foregroundStyle(color)
            .shadow(color: .black.opacity(0.93), radius: 2.2 * unit, y: 1.1 * unit)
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
