import SwiftUI

struct MobileGuest: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @Binding var panel: MobilePanel?
    let message: String?

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width > 690 && area.size.height > 460
            let compact = area.size.height < 480
            let portrait = area.size.height > area.size.width
            ZStack(alignment: wide ? .leading : .bottomLeading) {
                GeometryReader { full in
                    let w = full.size.width
                    let h = full.size.height
                    let artWidth = max(w, h * 16 / 9)
                    VerbaArtwork().frame(width: artWidth, height: h)
                        .offset(x: (w - artWidth) * (portrait ? 0.775 : 0.55))
                }.ignoresSafeArea().clipped()
                LinearGradient(colors: [Color.ink.opacity(wide ? 0.96 : 0.32), Color.ink.opacity(wide ? 0.58 : 0.1), .clear],
                               startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
                LinearGradient(colors: [Color.ink.opacity(wide ? 0.68 : 1), Color.ink.opacity(wide ? 0.02 : 0.52), .clear, .ink.opacity(0.47)],
                               startPoint: .bottom, endPoint: .top).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 10 : 16) {
                        Text("想看点什么？").font(.system(size: wide ? 52 : compact ? 31 : 36, weight: .bold))
                        Text(browse.route.requiresAccount ? "登录后可以查看你的订阅和媒体库。" : "可以直接搜索公开视频，或登录查看你的订阅。")
                            .font(.system(size: wide ? 21 : 16)).foregroundStyle(Color(rgb: 0xC3D2DE))
                            .fixedSize(horizontal: false, vertical: true)
                        actions(wide: wide, compact: compact)
                        if let message {
                            HStack {
                                Text(message).font(.footnote).foregroundStyle(Color.secondaryText)
                                Button("重试") { browse.refresh() }.foregroundStyle(Color.seaGlass).frame(minHeight: 44)
                            }
                        }
                    }
                    .padding(.horizontal, wide ? 52 : 22)
                    .padding(.bottom, wide ? 0 : compact ? 14 : 32)
                    .frame(maxWidth: .infinity, minHeight: max(0, area.size.height - (wide ? 0 : 72)),
                           alignment: wide ? .leading : .bottomLeading)
                }.scrollBounceBehavior(.basedOnSize)
                .padding(.top, wide ? 0 : 72)
            }.frame(width: area.size.width, height: area.size.height)
        }
    }

    @ViewBuilder private func actions(wide: Bool, compact: Bool) -> some View {
        let row = wide || compact
        let layout = row ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            Button { browse.show(.search) } label: {
                Label("搜索视频", systemImage: "magnifyingglass")
                    .frame(maxWidth: row ? 154 : .infinity).frame(height: 50)
            }.verbaButton(.primary, unit: 1)
            HStack(spacing: 12) {
                Button { panel = model.accounts.isEmpty ? .login : .accounts } label: {
                    Text(model.accounts.isEmpty ? "登录账号" : "切换账号").frame(maxWidth: row ? 136 : .infinity).frame(height: 50)
                }
                Button { panel = .studio } label: {
                    Label("AI 双语字幕", systemImage: "sparkles")
                        .frame(maxWidth: row ? 166 : .infinity).frame(height: 50)
                }
            }.verbaButton(.chip, unit: 1)
        }.padding(.top, compact ? 0 : 12)
    }
}

struct MobileSpotlight: View {
    @EnvironmentObject private var model: VerbaModel
    let clip: Clip
    let width: CGFloat
    var body: some View {
        ZStack(alignment: .leading) {
            ClipArt(clip: clip, spotlight: true)
                .frame(width: width * 0.66)
                .overlay(LinearGradient(colors: [.ink, .ink.opacity(0.68), .clear, .clear],
                                        startPoint: .leading, endPoint: .trailing))
                .frame(maxWidth: .infinity, alignment: .trailing)
            LinearGradient(colors: [.ink, .clear, .ink.opacity(0.56)], startPoint: .bottom, endPoint: .top)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.caption)
                    Text(clip.isLive ? "观看直播" : "立即播放").font(.subheadline.weight(.semibold))
                }.foregroundStyle(Color.seaGlass)
                Text(clip.title.simplified(model.prefs.language))
                    .font(.system(size: width > 680 ? 29 : 19, weight: .bold)).lineLimit(2)
                Text(clip.subtitle.simplified(model.prefs.language))
                    .font(.subheadline).foregroundStyle(Color.secondaryText).lineLimit(1)
            }.padding(.leading, width > 680 ? 32 : 16).frame(width: width * 0.58, alignment: .leading)
        }.contentShape(Rectangle())
    }
}
