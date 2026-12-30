import SwiftUI

struct ClipArt: View {
    let clip: Clip
    var spotlight = false
    var body: some View {
        GeometryReader { area in
            AsyncImage(url: clip.thumbnail, transaction: .init(animation: .easeInOut(duration: 0.18))) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                        .frame(width: area.size.width, height: area.size.height)
                        .clipped()
                } else if spotlight {
                    VerbaArtwork()
                } else {
                    ZStack {
                        Color(rgb: 0x152938)
                        VerbaMark().frame(width: area.size.width / 5, height: area.size.width / 5)
                            .opacity(phase.error == nil ? 0.25 : 0.55)
                    }
                }
            }
        }
    }
}

struct ClipCard: View {
    @Environment(\.isFocused) private var focused
    let clip: Clip
    var language: String
    var progress: Double
    var width: CGFloat
    var tall = false
    var multiline = false
    var unit: CGFloat = 2
    private var badge: String {
        if clip.isLive { return "直播" }
        if !clip.isVideoCard { return clip.cardType }
        if tall { return "SHORTS" }
        return clip.duration
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ClipArt(clip: clip)
                .frame(width: width, height: width * (tall ? 5 / 3 : 0.55))
                .overlay(alignment: .bottomTrailing) {
                    if !badge.isEmpty {
                        Text(badge).font(.system(size: 12 * unit, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5*unit).padding(.vertical, 2*unit)
                            .background(clip.isLive ? Color(rgb: 0xC42D44) : Color.ink.opacity(0.89),
                                        in: RoundedRectangle(cornerRadius: 4*unit))
                            .padding(6*unit)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if progress > 0 {
                        Rectangle().fill(Color.seaGlass).frame(width: width * min(max(progress,0.01),1), height: 2*unit)
                    }
                }
            VStack(alignment: .leading, spacing: 2*unit) {
                Text(clip.title.simplified(language)).lineLimit(multiline ? 2 : 1)
                    .font(.system(size: 16*unit, weight: .medium)).foregroundStyle(Color.snow)
                if !clip.subtitle.isEmpty {
                    Text(clip.subtitle.simplified(language)).font(.system(size: 12*unit)).lineLimit(1)
                        .foregroundStyle(Color(rgb: focused ? 0xC5E7EA : 0xA9BCCF))
                }
            }.padding(.horizontal, 8*unit)
            .frame(width: width, height: (multiline ? 73 : 52) * unit, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .background(focused ? Color(rgb: 0x15373E) : Color.videoTile)
        .clipShape(RoundedRectangle(cornerRadius: 11*unit))
        .overlay(RoundedRectangle(cornerRadius: 11*unit).strokeBorder(focused ? Color.seaGlass : .clear, lineWidth: 2*unit))
        .accessibilityElement(children: .combine)
    }
}

extension View {
    @MainActor func observeTitle(_ clip: Clip, model: VerbaModel) -> some View {
        onChange(of: model.isLoading, initial: true) { _, busy in
            if !busy { model.visibleTitles.request(clip, model: model) }
        }
        .onChange(of: clip.id) { _, _ in
            if !model.isLoading { model.visibleTitles.request(clip, model: model) }
        }
    }
}
