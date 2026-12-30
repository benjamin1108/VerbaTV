import SwiftUI

struct TVClipMenu: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    @EnvironmentObject private var browse: BrowseState
    private let source: Clip
    @State private var resolved: Clip?
    @State private var retry = 0
    @State private var lookupFailed = false
    @State private var retrying = false
    @State private var readingSubscription = true

    init(clip: Clip) { source = clip }

    private var clip: Clip {
        guard let resolved, resolved.id == source.id, source.channelID.isEmpty else { return source }
        return resolved
    }
    private enum Removal: String, Identifiable {
        case unsubscribe = "确定取消订阅这个频道？"
        case history = "从本机历史记录移除这个视频？"
        var id: String { rawValue }
    }
    @State private var removal: Removal?
    private var subscribed: Bool? { model.subscriptions[clip.channelID] }
    private var rating: String? { model.ratings[clip.id] }
    private var later: Bool { model.later.contains { $0.id == clip.id } }
    private var queued: Bool { model.queue.contains { $0.id == clip.id } }

    var body: some View {
        TVSheet(title: clip.title.simplified(model.prefs.language), subtitle: clip.subtitle,
                focusCloseOnAppear: model.active != nil, close: nav.pop) {
            ScrollView {
                VStack(spacing: 8) {
                    if clip.isVideoCard && model.active?.id != clip.id {
                        TVRow("播放", icon: "play.fill") { nav.clear(); model.play(clip) }
                        TVRow("从头播放", icon: "backward.end") { nav.clear(); model.playFromStart(clip) }
                        TVRow("无痕播放", icon: "eye.slash") { nav.clear(); model.playPrivate(clip) }
                    }
                    channelEntry
                    if let channel = clip.channelRoute {
                        if model.profile.owner != "guest" {
                            if subscribed == true {
                                TVRow("已订阅", icon: "bell.fill", value: "取消订阅", selected: true) { removal = .unsubscribe }
                            } else if subscribed == false {
                                TVRow("订阅频道", icon: "bell") {
                                    Task { [clip] in await model.subscribe(clip, enable: true) }
                                    nav.pop()
                                }
                            } else {
                                TVRow(readingSubscription ? "正在读取订阅状态…" : "重试读取订阅状态",
                                      icon: "arrow.clockwise") {
                                    guard !readingSubscription else { return }
                                    readingSubscription = true
                                    retry += 1
                                }
                            }
                        }
                        TVRow("在本机屏蔽频道", icon: "eye.slash") {
                            browse.options.blocked[channel.query] = channel.title
                            nav.pop()
                        }
                    }
                    if clip.isVideoCard { videoActions }
                    if let linked = clip.linkedRoute ?? clip.channelRoute {
                        let pinned = browse.options.order.contains(where: { $0.id == linked.id })
                        TVRow(pinned ? "取消固定" : "固定到侧栏", icon: pinned ? "pin.slash" : "pin") {
                            browse.options.pin(linked)
                            nav.pop()
                        }
                    }
                    TVRow("分享二维码", icon: "qrcode") { nav.push(.share(clip)) }
                }
            }
            .frame(height: clip.isVideoCard ? 610 : 410)
        }
        .task(id: source.id + ":" + String(retry)) {
            guard !Task.isCancelled else { return }
            let owner = model.profile.owner
            var current = clip
            if current.hasVideoID && current.channelID.isEmpty {
                let value = await model.creator(for: source)
                guard !Task.isCancelled, owner == model.profile.owner else { return }
                retrying = false
                if let value, value.id == source.id, !value.channelID.isEmpty {
                    resolved = value
                    current = value
                    lookupFailed = false
                } else {
                    lookupFailed = true
                }
            }
            if owner != "guest" {
                await model.readInteractions(current)
                guard !Task.isCancelled, owner == model.profile.owner else { return }
                readingSubscription = false
            }
        }
        .alert(item: $removal) { action in
            Alert(title: Text(action.rawValue), primaryButton: .cancel(Text("取消")),
                  secondaryButton: .destructive(Text(action == .unsubscribe ? "取消订阅" : "移除")) {
                if action == .unsubscribe {
                    Task { [clip] in await model.subscribe(clip, enable: false) }
                } else {
                    model.forget(clip)
                    if browse.route.key == "history" { browse.refresh() }
                }
                nav.pop()
            })
        }
    }

    @ViewBuilder private var channelEntry: some View {
        let channel = clip.channelRoute
        if channel != nil || lookupFailed {
            // Keep one focusable row across retry and success, without stealing focus from playback.
            TVRow(channel == nil ? "重新读取频道" : "打开频道",
                  icon: channel == nil ? "arrow.clockwise" : "person.crop.circle",
                  value: retrying ? "正在读取…" : "") {
                if let channel {
                    let origin = nav.browseOrigin
                    if model.active != nil { model.closePlayer() }
                    browse.show(channel, push: true, from: origin)
                    nav.clear()
                } else if !retrying {
                    retrying = true
                    retry += 1
                }
            }
        } else if clip.hasVideoID {
            ProgressView("正在读取频道…")
        }
    }

    @ViewBuilder private var videoActions: some View {
        TVRow(later ? "从稍后观看移除" : "添加到稍后观看", icon: "clock", value: "本机") {
            model.toggleLater(clip)
            if browse.route.key == "watchLater" { browse.refresh() }
            nav.pop()
        }
        TVRow(queued ? "从播放队列移除" : "添加到播放队列", icon: "text.badge.plus") {
            if queued { model.removeQueued(clip) } else { model.enqueue(clip) }
            nav.pop()
        }
        if model.history.contains(where: { $0.id == clip.id }) {
            TVRow("从本机历史移除", icon: "clock.arrow.circlepath") {
                removal = .history
            }
        }
        TVRow("视频信息", icon: "info.circle") { nav.push(.details(clip)) }
        TVRow("评论", icon: "bubble.left.and.bubble.right") { nav.push(.comments(clip)) }
        if model.profile.owner != "guest" {
            opinion("喜欢", "hand.thumbsup", "like", true)
            opinion("不喜欢", "hand.thumbsdown", "dislike", false)
            opinion(rating == "none" ? "尚未评价" : "清除评价", "minus.circle", "none", nil)
        }
    }

    private func opinion(_ label: String, _ icon: String, _ value: String, _ like: Bool?) -> some View {
        TVRow(label, icon: icon, selected: rating == value) {
            Task { await model.rate(clip, like: like) }
            nav.pop()
        }.disabled(rating == value)
    }
}

struct TVClipText: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    let clip: Clip
    let comments: Bool
    @State private var lines: [String]?
    @State private var issue: String?
    @State private var attempt = 0

    var body: some View {
        TVSheet(title: comments ? "评论" : "视频信息", subtitle: clip.title, width: 1300, close: nav.pop) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let issue {
                        Text(issue).foregroundStyle(Color.warning)
                        TVRow("重试", icon: "arrow.clockwise") { attempt += 1 }
                    }
                    else if let lines {
                        if lines.isEmpty { Text("暂无可显示的内容").foregroundStyle(Color.quiet) }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line).font(.system(size: 31)).lineSpacing(7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(20).background(Color.videoTile, in: RoundedRectangle(cornerRadius: 15))
                        }
                    } else { ProgressView() }
                }.padding(8)
            }
            .frame(height: 610).focusable()
        }
        .task(id: clip.id + String(attempt)) {
            issue = nil
            if comments {
                do { lines = try await model.comments(clip) }
                catch { if !Task.isCancelled { issue = error.localizedDescription } }
            } else {
                let info = model.active?.id == clip.id ? model.player?.description ?? "" : ""
                lines = [clip.channel, clip.duration, clip.detail, info, clip.originalTitle ?? ""].filter { !$0.isEmpty }
            }
        }
    }
}

struct TVShare: View {
    @EnvironmentObject private var nav: TVNavigation
    let clip: Clip
    var body: some View {
        TVSheet(title: "分享二维码", subtitle: clip.title, close: nav.pop) {
            if let url = clip.shareURL {
                VStack(spacing: 24) {
                    QRCode(url: url).frame(width: 510, height: 510)
                    Text(url.absoluteString).font(.system(size: 28)).foregroundStyle(Color.secondaryText)
                }.frame(maxWidth: .infinity)
            }
        }
    }
}
