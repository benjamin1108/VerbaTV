import SwiftUI

/// Stays below the video in portrait, with recommendations beside it on a wide iPad.
struct WatchDetails: View {
    @EnvironmentObject private var model: VerbaModel
    let clip: Clip
    let quality: String
    let wide: Bool
    @Binding var panel: MobilePanel?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { panel = .details(clip) } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(clip.title.simplified(model.prefs.language))
                            .font(wide ? .title2.bold() : .headline)
                            .multilineTextAlignment(.leading).lineLimit(3)
                        if !clip.channel.isEmpty {
                            Text(clip.channel.simplified(model.prefs.language)).font(.subheadline)
                                .foregroundStyle(Color.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.subheadline.bold())
                        .foregroundStyle(Color.secondaryText).frame(height: 24)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityHint("视频信息")
            if !quality.isEmpty {
                Text(quality).font(.footnote.monospacedDigit()).foregroundStyle(Color.seaGlass)
            }
            HStack(spacing: 4) {
                Button { panel = .studio } label: {
                    Label("AI 双语字幕", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 12).frame(height: 36)
                        .foregroundStyle(Color.seaGlass)
                        .background(Color.seaGlass.opacity(0.12), in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                Spacer(minLength: 0)
                action("text.badge.plus", "播放队列") { panel = .queue }
                action("bubble.left.and.bubble.right", "评论") { panel = .comments(clip) }
                action("ellipsis", "更多操作") { panel = .menu(clip) }
            }
        }.buttonStyle(.plain)
    }

    private func action(_ symbol: String, _ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                if wide { Text(title).font(.subheadline).lineLimit(1) }
            }.padding(.horizontal, wide ? 10 : 0).frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }.accessibilityLabel(title)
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
        VStack(alignment: .leading, spacing: 8) {
            Button { panel = .related } label: {
                HStack {
                    Text("相关推荐").font(.headline)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("查看全部")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline.weight(.medium)).foregroundStyle(Color.seaGlass)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("相关推荐").buttonStyle(.plain)
            if clips.isEmpty {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    Text(issue ?? "没有更多相关推荐。").font(.subheadline).foregroundStyle(Color.secondaryText)
                    Button("重新加载", action: retry).frame(minHeight: 44)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 295), spacing: 18)], spacing: 14) {
                ForEach(clips) { clip in
                    Button { model.play(clip) } label: {
                        HStack(spacing: 12) {
                            ClipArt(clip: clip)
                                .frame(width: 120, height: 68)
                                .overlay(alignment: .bottomTrailing) {
                                    if !clip.duration.isEmpty {
                                        Text(clip.duration).font(.caption2.monospacedDigit())
                                            .padding(.horizontal, 4).padding(.vertical, 2)
                                            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                                            .padding(4)
                                    }
                                }.clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(clip.title.simplified(model.prefs.language))
                                    .font(.subheadline.weight(.semibold)).lineLimit(2)
                                Text(clip.channel.simplified(model.prefs.language))
                                    .font(.caption).foregroundStyle(Color.secondaryText).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("watch.related." + clip.id)
                    .observeTitle(clip, model: model)
                    .contextMenu {
                        Button("加入队列", systemImage: "text.badge.plus") { model.enqueue(clip) }
                        Button("稍后观看", systemImage: "clock") { model.toggleLater(clip) }
                        Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
                    }
                }
            }
        }
    }
}
