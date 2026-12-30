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

    var body: some View {
        List {
            Section {
                Text(clip.title.simplified(model.prefs.language)).font(.headline)
                if !clip.subtitle.isEmpty { Text(clip.subtitle).font(.subheadline).foregroundStyle(Color.secondaryText) }
            }
            if clip.isVideoCard && model.active?.id != clip.id {
                Section {
                    Button("播放", systemImage: "play.fill") { launch { model.play(clip) } }
                    Button("从头播放", systemImage: "backward.end") { launch { model.playFromStart(clip) } }
                    Button("无痕播放", systemImage: "eye.slash") { launch { model.playPrivate(clip) } }
                }
            }
            if clip.hasVideoID && clip.channelID.isEmpty {
                if missingCreator {
                    Button("重新读取频道", systemImage: "arrow.clockwise") { retry += 1 }
                } else {
                    ProgressView("正在读取频道…")
                }
            }
            if let channel = clip.channelRoute {
                Section("频道") {
                    Button("打开频道", systemImage: "person.crop.circle") {
                        dismiss()
                        if model.active != nil { model.closePlayer() }
                        browse.show(channel, push: true, from: clip.id)
                    }
                    if model.profile.owner != "guest" {
                        if subscribed == true {
                            Button { unsubscribe = true } label: {
                                HStack {
                                    Label("已订阅", systemImage: "bell.fill")
                                    Image(systemName: "checkmark")
                                    Spacer()
                                    Text("取消订阅").font(.subheadline).foregroundStyle(Color.secondaryText)
                                }
                            }.accessibilityAddTraits(.isSelected)
                        } else {
                            Button("订阅频道", systemImage: "bell") { Task { await model.subscribe(clip, enable: true) }; dismiss() }
                            if subscribed == nil {
                                Button("取消订阅", systemImage: "bell.slash") { unsubscribe = true }
                            }
                        }
                    }
                    Button("在本机屏蔽频道", systemImage: "eye.slash") {
                        browse.options.blocked[channel.query] = channel.title
                        dismiss()
                    }
                }
            }
            if clip.isVideoCard { videoActions }
            Section {
                if let route = clip.linkedRoute ?? clip.channelRoute {
                    let pinned = browse.options.order.contains { $0.id == route.id }
                    Button(pinned ? "取消固定" : "固定到侧栏", systemImage: pinned ? "pin.slash" : "pin") {
                        browse.options.pin(route)
                        dismiss()
                    }
                }
                if let url = clip.shareURL { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
                NavigationLink("分享二维码") { MobileShare(clip: clip) }
            }
        }
        .navigationTitle("更多操作")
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
        .confirmationDialog("确定取消订阅？", isPresented: $unsubscribe, titleVisibility: .visible) {
            Button("取消订阅", role: .destructive) { Task { await model.subscribe(clip, enable: false) }; dismiss() }
        }
        .confirmationDialog("移除本机历史和进度？", isPresented: $forget, titleVisibility: .visible) {
            Button("移除", role: .destructive) { model.forget(clip); dismiss() }
        }
    }

    @ViewBuilder private var videoActions: some View {
        Section {
            Button(later ? "从本机稍后观看移除" : "添加到本机稍后观看", systemImage: "clock") {
                model.toggleLater(clip)
                dismiss()
            }
            Button(queued ? "从播放队列移除" : "添加到播放队列", systemImage: "text.badge.plus") {
                if queued { model.removeQueued(clip) } else { model.enqueue(clip) }
                dismiss()
            }
            if model.history.contains(where: { $0.id == clip.id }) {
                Button("从本机历史移除", systemImage: "clock.arrow.circlepath") { forget = true }
            }
            NavigationLink("视频信息") { MobileClipInfo(clip: clip, comments: false) }
            NavigationLink("评论") { MobileClipInfo(clip: clip, comments: true) }
        }
        if model.profile.owner != "guest" {
            Section {
                opinion("喜欢", "hand.thumbsup", "like", true)
                opinion("不喜欢", "hand.thumbsdown", "dislike", false)
                opinion(rating == "none" ? "尚未评价" : "清除评价", "minus.circle", "none", nil)
            }
        }
    }

    private func opinion(_ label: String, _ icon: String, _ value: String, _ like: Bool?) -> some View {
        Button {
            Task { await model.rate(clip, like: like) }
            dismiss()
        } label: {
            HStack {
                Label(label, systemImage: icon)
                Spacer()
                if rating == value { Image(systemName: "checkmark").foregroundStyle(Color.seaGlass) }
            }
        }
        .disabled(rating == value)
        .accessibilityAddTraits(rating == value ? .isSelected : [])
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
                if rows.isEmpty { Text("暂无可显示的内容") }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, value in
                    Text(verbatim: value).textSelection(.enabled).lineSpacing(4)
                }
            } else { ProgressView() }
        }
        .navigationTitle(comments ? "评论" : "视频信息")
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
                VStack(spacing: 24) {
                    QRCode(url: url).frame(maxWidth: 280)
                    Text(clip.title).font(.headline)
                    ShareLink(item: url) { Label("分享链接", systemImage: "square.and.arrow.up") }
                }.padding(24).frame(maxWidth: .infinity)
            }
        }.navigationTitle("分享二维码")
    }
}

struct MobileQueue: View {
    @EnvironmentObject private var model: VerbaModel
    @Binding var deferred: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            if model.queue.isEmpty { Text("暂无待播放的视频") }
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
                    Label(clip.title, systemImage: "play.fill")
                }
                .swipeActions {
                    Button("移除", role: .destructive) { model.removeQueued(clip) }
                }
            }
        }.navigationTitle("播放队列")
    }
}
