import SwiftUI

struct MobileRecommendations: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: Playback
    @Binding var deferred: (() -> Void)?
    private var clips: [Clip] {
        player.related.filter { browse.options.blocked[$0.channelID] == nil && $0.id != player.clip.id }
    }

    var body: some View {
        List {
            if clips.isEmpty {
                if player.loadingRelated {
                    ProgressView("正在加载相关推荐…")
                } else {
                    Text(player.relatedIssue ?? "没有更多相关推荐。").foregroundStyle(Color.secondaryText)
                    Button("重新加载", action: player.loadRelated)
                }
            }
            ForEach(clips) { clip in
                Button {
                    let owner = model.profile.owner
                    deferred = {
                        guard owner == model.profile.owner, player === model.player else { return }
                        model.play(clip)
                    }
                    dismiss()
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        ClipArt(clip: clip).frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(clip.title.simplified(model.prefs.language)).font(.headline).lineLimit(2)
                            Text([clip.channel, clip.duration].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Color.secondaryText).lineLimit(1)
                        }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("related." + clip.id)
                .observeTitle(clip, model: model)
                .swipeActions {
                    Button("加入队列", systemImage: "text.badge.plus") { model.enqueue(clip) }
                    Button("稍后观看", systemImage: "clock") { model.toggleLater(clip) }
                }
            }
        }.navigationTitle("相关推荐")
    }
}
