import SwiftUI

/// Left-aligned editorial watch metadata, creator subscribe bar, and cohesive horizontal action strip.
struct WatchDetails: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    let clip: Clip
    @ObservedObject var playback: Playback
    let shareURL: URL?
    let wide: Bool
    @Binding var panel: MobilePanel?

    private var subscribed: Bool? { model.subscriptions[clip.channelID] }
    private var liked: Bool { model.ratings[clip.id] == "like" }
    private var savedLater: Bool { model.later.contains { $0.id == clip.id } }
    private var inQueue: Bool { model.queue.contains { $0.id == clip.id } }

    var body: some View {
        let title = clip.title.simplified(model.prefs.language)
        let channelName = clip.channel.simplified(model.prefs.language)
        let metaItems = [
            clip.detail.simplified(model.prefs.language),
            playback.showDiagnostics ? "" : playback.qualitySummary
        ].filter { !$0.isEmpty }

        VStack(alignment: .leading, spacing: 12) {
            // 1. Left-aligned Video Title + Metadata & Description Trigger
            Button { panel = .details(clip) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(wide ? .title3.weight(.bold) : .system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.snow)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        if !metaItems.isEmpty {
                            Text(metaItems.joined(separator: "  ·  "))
                                .font(.system(size: 12.5).monospacedDigit())
                                .foregroundStyle(Color.mobileMuted)
                                .lineLimit(1)
                        }
                        Text("展开简介")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.snow.opacity(0.82))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.mobileMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看视频简介与详细信息")

            // 2. Creator Bar + Subscribe Pill
            if !channelName.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        if let route = clip.channelRoute {
                            model.closePlayer()
                            browse.show(route, push: true, from: clip.id)
                        } else {
                            panel = .details(clip)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            MobileChannelAvatar(name: channelName, size: 34)
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(channelName)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.snow)
                                    .lineLimit(1)
                                Text("查看频道主页")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.mobileMuted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 8)

                    if model.profile.owner != "guest", !clip.channelID.isEmpty {
                        let isSub = subscribed == true
                        Button {
                            Task { await model.subscribe(clip, enable: !isSub) }
                        } label: {
                            Text(isSub ? "已订阅" : "订阅")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isSub ? Color.snow : Color.mobileCanvas)
                                .padding(.horizontal, 15)
                                .frame(height: 32)
                                .background(
                                    isSub ? Color.mobileElevated : Color.snow,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(isSub ? Color.mobileStroke : .clear, lineWidth: 0.8)
                                )
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(MobileTactileButtonStyle())
                    }
                }
            }

            // 3. Cohesive Horizontal Action Pill Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    actionChip(
                        icon: "sparkles",
                        title: model.profile.configured ? "AI 双语 · 已开" : "AI 双语字幕",
                        accessibility: "AI 双语字幕",
                        highlighted: true
                    ) {
                        panel = .studio
                    }

                    if model.profile.owner != "guest" {
                        actionChip(
                            icon: liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                            title: liked ? "已喜欢" : "喜欢",
                            accessibility: "喜欢",
                            highlighted: liked
                        ) {
                            Task { await model.rate(clip, like: liked ? nil : true) }
                        }
                    }

                    actionChip(
                        icon: savedLater ? "checkmark.circle.fill" : "clock",
                        title: savedLater ? "已在稍后看" : "稍后观看",
                        accessibility: "稍后观看",
                        highlighted: savedLater
                    ) {
                        model.toggleLater(clip)
                    }

                    actionChip(
                        icon: inQueue ? "checkmark" : "text.badge.plus",
                        title: inQueue ? "已在队列" : "队列",
                        accessibility: "播放队列",
                        highlighted: inQueue
                    ) {
                        panel = .queue
                    }

                    actionChip(
                        icon: "bubble.left.and.bubble.right",
                        title: "评论",
                        accessibility: "评论"
                    ) {
                        panel = .comments(clip)
                    }

                    if let shareURL {
                        ShareLink(item: shareURL) {
                            chipLabel(icon: "square.and.arrow.up", title: "分享", highlighted: false)
                        }
                        .buttonStyle(MobileTactileButtonStyle())
                    }

                    actionChip(
                        icon: "ellipsis",
                        title: "更多",
                        accessibility: "更多操作"
                    ) {
                        panel = .menu(clip)
                    }

                    // Clean off-stage caption status/diagnostic chip (zero overlap with video stage!)
                    Button {
                        playback.showCaptionDebug.toggle()
                    } label: {
                        chipLabel(
                            icon: "waveform.and.magnifyingglass",
                            title: "字幕状态",
                            highlighted: playback.showCaptionDebug
                        )
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                    .accessibilityLabel("字幕调试")
                    .accessibilityValue(playback.showCaptionDebug ? "开" : "关")
                    .accessibilityIdentifier("player.captionDebug")
                }
            }
        }
        .task(id: clip.id) {
            if model.profile.owner != "guest" {
                await model.readInteractions(clip)
            }
        }
    }

    private func actionChip(
        icon: String,
        title: String,
        accessibility: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            chipLabel(icon: icon, title: title, highlighted: highlighted)
        }
        .buttonStyle(MobileTactileButtonStyle())
        .accessibilityLabel(accessibility)
    }

    private func chipLabel(icon: String, title: String, highlighted: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .foregroundStyle(highlighted ? Color.mobileAccent : Color.snow)
        .background(
            highlighted ? Color.mobileAccent.opacity(0.14) : Color.mobileSurface,
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    highlighted ? Color.mobileAccent.opacity(0.35) : Color.mobileStroke,
                    lineWidth: 0.8
                )
        )
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct WatchSuggestions: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    let related: [Clip]
    let loading: Bool
    let issue: String?
    let retry: () -> Void
    @Binding var panel: MobilePanel?

    var body: some View {
        let clips = related.filter { browse.options.blocked[$0.channelID] == nil && $0.id != model.active?.id }
        VStack(alignment: .leading, spacing: 12) {
            Button { panel = .related } label: {
                HStack {
                    Text("接下来播放")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.snow)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("查看全部")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.mobileAccent)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("相关推荐")
            .buttonStyle(.plain)

            if clips.isEmpty {
                if loading {
                    VStack(spacing: 12) {
                        ForEach(0..<3, id: \.self) { _ in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.mobileSurface)
                                    .frame(width: 132, height: 74)
                                VStack(alignment: .leading, spacing: 6) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.mobileElevated)
                                        .frame(height: 13)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color.mobileSurface)
                                        .frame(width: 110, height: 11)
                                }
                            }
                        }
                    }
                    .allowsHitTesting(false)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(issue ?? "暂无更多相关推荐。")
                            .font(.subheadline)
                            .foregroundStyle(Color.mobileMuted)
                        Button("重新加载", action: retry)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.mobileAccent)
                            .frame(minHeight: 44)
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 14) {
                ForEach(clips) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Button { model.play(item) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                ClipArt(clip: item)
                                    .frame(width: 136, height: 76)
                                    .overlay(alignment: .bottomTrailing) {
                                        if !item.duration.isEmpty {
                                            Text(item.duration)
                                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 5))
                                                .padding(5)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                                    )

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title.simplified(model.prefs.language))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color.snow)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(item.subtitle.simplified(model.prefs.language))
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.mobileMuted)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MobileTactileButtonStyle(scale: 0.985))
                        .accessibilityIdentifier("watch.related." + item.id)

                        Button { panel = .menu(item) } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.mobileMuted)
                                .frame(width: 32, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("更多操作")
                    }
                    .observeTitle(item, model: model)
                    .contextMenu {
                        Button("加入队列", systemImage: "text.badge.plus") { model.enqueue(item) }
                        Button("稍后观看", systemImage: "clock") { model.toggleLater(item) }
                        Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(item) }
                    }
                }
            }
        }
    }
}
