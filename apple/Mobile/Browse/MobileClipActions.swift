import SwiftUI

struct MobileClipActions: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @Environment(\.dismiss) private var dismiss
    @State private var unsubscribe = false
    @State private var forget = false
    let source: Clip
    @State private var resolved: Clip?
    @State private var retry = 0
    @State private var missingCreator = false
    private var clip: Clip { resolved ?? source }
    @Binding var deferred: (() -> Void)?

    init(clip: Clip, deferred: Binding<(() -> Void)?>) {
        source = clip
        _deferred = deferred
    }

    private var subscribed: Bool? { model.subscriptions[clip.channelID] }
    private var rating: String? { model.ratings[clip.id] }
    private var later: Bool { model.later.contains { $0.id == clip.id } }
    private var queued: Bool { model.queue.contains { $0.id == clip.id } }
    private var hasProgress: Bool { model.watched(clip) > 0.01 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Compact Thumbnail & Title Header Card
                HStack(alignment: .center, spacing: 12) {
                    ClipArt(clip: clip)
                        .frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(clip.title.simplified(model.prefs.language))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(Color.snow)
                            .lineLimit(2)
                        if !clip.subtitle.isEmpty {
                            Text(clip.subtitle.simplified(model.prefs.language))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.mobileMuted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )

                // 2. 1-Row High-Frequency Quick Action Matrix (Replaces 6 separate vertical rows!)
                if clip.isVideoCard {
                    HStack(spacing: 8) {
                        if model.profile.owner != "guest" {
                            let isLiked = rating == "like"
                            quickGridTile(
                                icon: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                                title: isLiked ? "已喜欢" : "喜欢",
                                highlighted: isLiked
                            ) {
                                Task { await model.rate(clip, like: isLiked ? nil : true) }
                                dismiss()
                            }
                        }

                        quickGridTile(
                            icon: later ? "checkmark.circle.fill" : "clock",
                            title: later ? "已加稍后" : "稍后观看",
                            highlighted: later
                        ) {
                            model.toggleLater(clip)
                            dismiss()
                        }

                        quickGridTile(
                            icon: queued ? "checkmark.circle.fill" : "text.badge.plus",
                            title: queued ? "已在队列" : "加入队列",
                            highlighted: queued
                        ) {
                            if queued { model.removeQueued(clip) } else { model.enqueue(clip) }
                            dismiss()
                        }

                        if let url = clip.shareURL {
                            ShareLink(item: url) {
                                VStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 16, weight: .medium))
                                    Text("分享")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(Color.snow)
                                .frame(maxWidth: .infinity, minHeight: 58)
                                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(MobileTactileButtonStyle())
                        }
                    }
                }

                // 3. Playback & Info Group
                if clip.isVideoCard {
                    VStack(spacing: 0) {
                        if model.active?.id != clip.id {
                            actionRow("立即播放", icon: "play.fill") {
                                launch { model.play(clip) }
                            }
                            Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                            if hasProgress {
                                actionRow("从头开始播放", icon: "backward.end") {
                                    launch { model.playFromStart(clip) }
                                }
                                Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                            }

                            actionRow("无痕播放（不记入历史）", icon: "eye.slash") {
                                launch { model.playPrivate(clip) }
                            }
                            Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                        }

                        NavigationLink {
                            MobileClipInfo(clip: clip, comments: false)
                        } label: {
                            navRowLabel("视频简介与信息", icon: "info.circle")
                        }
                        .buttonStyle(.plain)

                        Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                        NavigationLink {
                            MobileClipInfo(clip: clip, comments: true)
                        } label: {
                            navRowLabel("查看热门评论", icon: "bubble.left.and.bubble.right")
                        }
                        .buttonStyle(.plain)

                        if clip.shareURL != nil {
                            Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                            NavigationLink {
                                MobileShare(clip: clip)
                            } label: {
                                navRowLabel("分享二维码", icon: "qrcode")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )
                }

                // 4. Channel & Pinning Group
                if clip.hasVideoID && clip.channelID.isEmpty {
                    HStack {
                        if missingCreator {
                            Button {
                                retry += 1
                            } label: {
                                Label("重新读取频道信息", systemImage: "arrow.clockwise")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.mobileAccent)
                            }
                        } else {
                            ProgressView()
                                .padding(.trailing, 6)
                            Text("正在获取频道信息…")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Color.mobileMuted)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if let channel = clip.channelRoute {
                    VStack(spacing: 0) {
                        Button {
                            dismiss()
                            if model.active != nil { model.closePlayer() }
                            browse.show(channel, push: true, from: clip.id)
                        } label: {
                            navRowLabel("前往频道「\(channel.title.simplified(model.prefs.language))」", icon: "person.crop.circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("打开频道")

                        if model.profile.owner != "guest" {
                            Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                            if subscribed == true {
                                actionRow("已订阅（点击取消）", icon: "bell.fill", accent: true) {
                                    unsubscribe = true
                                }
                            } else {
                                actionRow("订阅此频道", icon: "bell") {
                                    Task { await model.subscribe(clip, enable: true) }
                                    dismiss()
                                }
                            }
                        }

                        if let route = clip.linkedRoute ?? clip.channelRoute {
                            Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                            let pinned = browse.options.order.contains { $0.id == route.id }
                            actionRow(pinned ? "从分类栏取消固定" : "固定到首页分类栏", icon: pinned ? "pin.slash" : "pin") {
                                browse.options.pin(route)
                                dismiss()
                            }
                        }
                    }
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )
                }

                // 5. Destructive Management Group
                let inHistory = model.history.contains(where: { $0.id == clip.id })
                let channel = clip.channelRoute
                if inHistory || channel != nil || (model.profile.owner != "guest" && clip.isVideoCard) {
                    VStack(spacing: 0) {
                        if model.profile.owner != "guest" && clip.isVideoCard {
                            let disliked = rating == "dislike"
                            actionRow(disliked ? "已标记不喜欢（点击取消）" : "对这类内容不感兴趣", icon: "hand.thumbsdown") {
                                Task { await model.rate(clip, like: disliked ? nil : false) }
                                dismiss()
                            }
                            if inHistory || channel != nil {
                                Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                            }
                        }

                        if inHistory {
                            actionRow("从观看历史中移除", icon: "trash", destructive: true) {
                                forget = true
                            }
                            if channel != nil {
                                Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                            }
                        }

                        if let channel {
                            Button {
                                browse.options.blocked[channel.query] = channel.title
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "hand.raised.slash")
                                        .font(.system(size: 15, weight: .medium))
                                        .frame(width: 22)
                                    Text("屏蔽此频道")
                                        .font(.system(size: 14.5, weight: .medium))
                                    Spacer()
                                }
                                .foregroundStyle(Color.warning)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("在本机屏蔽频道")
                        }
                    }
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )
                }
            }
            .padding(16)
        }
        .navigationTitle("视频操作")
        .background(Color.mobileCanvas)
        .task(id: retry) {
            if source.hasVideoID && source.channelID.isEmpty {
                missingCreator = false
                let value = await model.creator(for: source)
                guard !Task.isCancelled else { return }
                resolved = value
                missingCreator = value == nil
            }
            if model.profile.owner != "guest" { await model.readInteractions(clip) }
        }
        .confirmationDialog("确定取消订阅此频道？", isPresented: $unsubscribe, titleVisibility: .visible) {
            Button("取消订阅", role: .destructive) {
                Task { await model.subscribe(clip, enable: false) }
                dismiss()
            }
        }
        .confirmationDialog("从观看历史中移除此视频及播放进度？", isPresented: $forget, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                model.forget(clip)
                dismiss()
            }
        }
    }

    private func quickGridTile(icon: String, title: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(highlighted ? Color.mobileAccent : Color.snow)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(
                highlighted ? Color.mobileAccent.opacity(0.14) : Color.mobileSurface,
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        highlighted ? Color.mobileAccent.opacity(0.35) : Color.mobileStroke,
                        lineWidth: 0.8
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle())
    }

    private func actionRow(
        _ title: String,
        icon: String,
        accent: Bool = false,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                Spacer()
            }
            .foregroundStyle(destructive ? Color.warning : (accent ? Color.mobileAccent : Color.snow))
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func navRowLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.snow)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Color.snow)
                .lineLimit(1)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mobileMuted)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func launch(_ action: @escaping @MainActor () -> Void) {
        let owner = model.profile.owner
        deferred = {
            guard owner == model.profile.owner else { return }
            action()
        }
        dismiss()
    }
}

struct MobileClipInfo: View {
    @EnvironmentObject private var model: VerbaModel
    let clip: Clip
    let comments: Bool
    @State private var rows: [String]?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        List {
            Text(clip.title.simplified(model.prefs.language)).font(.headline)
            if let failure {
                Text(failure).foregroundStyle(Color.warning)
                Button("重试") { attempt += 1 }
            } else if let rows {
                if rows.isEmpty {
                    Text(comments ? "当前视频暂无公开评论" : "暂无更多视频简介")
                        .foregroundStyle(Color.mobileMuted)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, value in
                    Text(verbatim: value)
                        .textSelection(.enabled)
                        .lineSpacing(4)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(comments ? "热门评论" : "视频简介")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
        .task(id: attempt) {
            failure = nil
            if comments {
                do { rows = try await model.comments(clip) }
                catch { if !Task.isCancelled { failure = error.localizedDescription } }
            } else {
                let description = clip.id == model.active?.id ? model.player?.description ?? "" : ""
                rows = [clip.channel, clip.duration, clip.detail, description, clip.originalTitle ?? ""].filter { !$0.isEmpty }
            }
        }
    }
}

struct MobileShare: View {
    let clip: Clip
    var body: some View {
        ScrollView {
            if let url = clip.shareURL {
                VStack(alignment: .leading, spacing: 20) {
                    QRCode(url: url)
                        .frame(maxWidth: 240)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    Text(clip.title)
                        .font(.headline)
                    ShareLink(item: url) {
                        Label("调用系统分享链接", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.mobileCanvas)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.mobileAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                }
                .padding(24)
            }
        }
        .navigationTitle("分享二维码")
        .background(Color.mobileCanvas)
    }
}

struct MobileQueue: View {
    @EnvironmentObject private var model: VerbaModel
    @Binding var deferred: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if model.queue.isEmpty {
                Text("播放队列为空，可在视频卡片「更多操作」中添加待播视频。")
                    .font(.subheadline)
                    .foregroundStyle(Color.mobileMuted)
            }
            ForEach(model.queue) { clip in
                Button {
                    let owner = model.profile.owner
                    let player = model.player
                    deferred = {
                        guard model.profile.owner == owner, player === model.player else { return }
                        model.removeQueued(clip)
                        model.play(clip)
                    }
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        ClipArt(clip: clip)
                            .frame(width: 84, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(clip.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.snow)
                                .lineLimit(2)
                            if !clip.channel.isEmpty {
                                Text(clip.channel)
                                    .font(.caption)
                                    .foregroundStyle(Color.mobileMuted)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .swipeActions {
                    Button("移除", role: .destructive) { model.removeQueued(clip) }
                }
            }
        }
        .navigationTitle("播放队列")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
    }
}
