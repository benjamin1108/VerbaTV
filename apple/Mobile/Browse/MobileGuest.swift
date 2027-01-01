import SwiftUI

/// Left-aligned native iOS dark editorial welcome view (eliminates stretched portrait TV artwork background).
struct MobileGuest: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @Binding var panel: MobilePanel?
    let message: String?

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width > 680
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Contained 16:9 cinema preview banner card instead of full-screen portrait stretched poster
                    ZStack(alignment: .bottomLeading) {
                        VerbaArtwork()
                            .frame(height: wide ? 220 : 172)
                            .frame(maxWidth: .infinity)
                            .clipped()
                        LinearGradient(
                            colors: [Color.mobileCanvas.opacity(0.95), Color.mobileCanvas.opacity(0.35), .clear],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                            Text("4K HDR 硬解 · 实时 AI 双语字幕 · 小窗与后台听音")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Color.mobileAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.mobileCanvas.opacity(0.78), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.mobileAccent.opacity(0.3), lineWidth: 0.8))
                        .padding(16)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text(browse.route.requiresAccount ? "登录以同步你的订阅与媒体库" : "开始探索高清双语视界")
                            .font(.system(size: wide ? 28 : 23, weight: .bold))
                            .foregroundStyle(Color.snow)

                        Text(
                            browse.route.requiresAccount
                                ? "连接 Google 账号后即可在此查看订阅频道动态、播放列表与云端观看记录。"
                                : "你可以直接搜索公开视频体验 AI 双语精校字幕，或登录账号同步个人订阅流。"
                        )
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.mobileMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    actions(wide: wide)

                    if let message {
                        HStack(spacing: 10) {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(Color.mobileMuted)
                            Spacer()
                            Button("重试") { browse.refresh() }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.mobileAccent)
                                .frame(minHeight: 40)
                        }
                        .padding(12)
                        .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, wide ? 36 : 18)
                .padding(.top, 12)
                .padding(.bottom, 96)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder
    private func actions(wide: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            Button {
                panel = model.accounts.isEmpty ? .login : .accounts
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                    Text(model.accounts.isEmpty ? "登录账号" : "切换账号")
                        .fontWeight(.semibold)
                }
                .font(.system(size: 15))
                .foregroundStyle(Color.mobileCanvas)
                .frame(maxWidth: wide ? 168 : .infinity)
                .frame(height: 48)
                .background(Color.mobileAccent, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(MobileTactileButtonStyle())

            HStack(spacing: 10) {
                Button { browse.show(.search) } label: {
                    Label("搜索视频", systemImage: "magnifyingglass")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Color.snow)
                        .frame(maxWidth: wide ? 150 : .infinity)
                        .frame(height: 48)
                        .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                        )
                }
                .buttonStyle(MobileTactileButtonStyle())

                Button { panel = .studio } label: {
                    Label("AI 双语字幕", systemImage: "sparkles")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Color.mobileAccent)
                        .frame(maxWidth: wide ? 168 : .infinity)
                        .frame(height: 48)
                        .background(Color.mobileAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.mobileAccent.opacity(0.32), lineWidth: 0.8)
                        )
                }
                .buttonStyle(MobileTactileButtonStyle())
            }
        }
    }
}

struct MobileSpotlight: View {
    @EnvironmentObject private var model: VerbaModel
    let clip: Clip
    let width: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ClipArt(clip: clip, spotlight: true)
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .clipped()

            LinearGradient(
                colors: [
                    Color.mobileCanvas.opacity(0.96),
                    Color.mobileCanvas.opacity(0.62),
                    Color.black.opacity(0.12)
                ],
                startPoint: .bottom,
                endPoint: .top
            )

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(clip.isLive ? "正在直播" : "精选推荐")
                        .font(.system(size: 11.5, weight: .semibold))
                    if !clip.duration.isEmpty && !clip.isLive {
                        Text("· " + clip.duration)
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    }
                }
                .foregroundStyle(Color.mobileAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.52), in: Capsule())

                Text(clip.title.simplified(model.prefs.language))
                    .font(.system(size: width > 620 ? 22 : 17.5, weight: .bold))
                    .foregroundStyle(Color.snow)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !clip.subtitle.isEmpty {
                    Text(clip.subtitle.simplified(model.prefs.language))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .lineLimit(1)
                }
            }
            .padding(width > 620 ? 22 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.mobileSurface)
        .contentShape(Rectangle())
    }
}
