import Foundation

extension VerbaModel {
    // For an active replay the player response supersedes a stale "live" card.
    func isLivePlayback(_ clip: Clip) -> Bool {
        if let player, player.clip.id == clip.id, let movie = player.movie { return movie.live }
        return clip.isLive
    }

    func creator(for clip: Clip) async -> Clip? {
        guard clip.hasVideoID, clip.channelID.isEmpty else { return clip }
        let owner = profile.owner
        guard let root = try? await api.next(clip.id, live: isLivePlayback(clip)),
              !Task.isCancelled, owner == profile.owner,
              let resolved = FeedParser.withCreator(clip, from: root) else { return nil }
        var rows = sections
        for index in rows.indices {
            if let position = rows[index].items.firstIndex(where: { $0.id == clip.id && $0.channelID.isEmpty }) {
                rows[index].items[position].channelID = resolved.channelID
                rows[index].items[position].channel = resolved.channel
            }
        }
        sections = rows
        if active?.id == clip.id { active = resolved }
        return resolved
    }

    func readInteractions(_ clip: Clip) async {
        let account = profile.owner
        guard account != "guest" else { return }
        let channel = clip.channelID
        if !channel.isEmpty, !pendingInteractions.contains("channel:" + channel) {
            let result = try? await GoogleAuth.shared.subscribed(channel, owner: account)
            guard !Task.isCancelled, account == profile.owner else { return }
            if let result, !pendingInteractions.contains("channel:" + channel) { subscriptions[channel] = result }
        }
        if !clip.id.contains(":"), !pendingInteractions.contains(clip.id) {
            let result = try? await GoogleAuth.shared.rating(clip.id, owner: account)
            guard !Task.isCancelled, account == profile.owner else { return }
            if let result, !pendingInteractions.contains(clip.id) { ratings[clip.id] = result }
        }
    }

    private func confirm(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    func rate(_ clip: Clip, like: Bool?) async {
        let account = profile.owner
        guard account != "guest", !clip.id.contains(":"), pendingInteractions.insert(clip.id).inserted else { return }
        defer { if account == profile.owner { pendingInteractions.remove(clip.id) } }
        do {
            try await GoogleAuth.shared.rate(clip.id, like, owner: account)
            guard account == profile.owner else { return }
            ratings[clip.id] = like.map { $0 ? "like" : "dislike" } ?? "none"
            confirm(like.map { $0 ? "已喜欢" : "已标记为不喜欢" } ?? "已清除评价")
        } catch {
            if account == profile.owner { self.error = error.localizedDescription }
        }
    }

    func subscribe(_ clip: Clip, enable: Bool) async {
        let account = profile.owner
        let key = "channel:" + clip.channelID
        guard account != "guest", !clip.channelID.isEmpty, pendingInteractions.insert(key).inserted else { return }
        defer { if account == profile.owner { pendingInteractions.remove(key) } }
        do {
            try await GoogleAuth.shared.subscribe(clip.channelID, enable, owner: account)
            guard account == profile.owner else { return }
            browseEpoch = UUID()
            subscriptions[clip.channelID] = enable
            #if os(tvOS)
            if !enable { removeTVSubscription(clip.channelID) }
            #endif
            confirm(enable ? "已订阅频道" : "已取消订阅")
            await reloadSubscriptionsIfVisible()
        } catch {
            if account == profile.owner { self.error = error.localizedDescription }
        }
    }

    #if os(tvOS) || os(macOS)
    /// A failed refresh can retain the current feed. Remove confirmed cancellations
    /// from subscription rows first, without treating the creator as blocked.
    func removeTVSubscription(_ channel: String) {
        guard !channel.isEmpty, page == "home" || page == "subscriptions" else { return }
        sections = sections.compactMap { original in
            guard original.id == "subscriptions" || original.id == "recent-uploads" else { return original }
            var row = original
            row.items.removeAll { $0.channelID == channel }
            if case .uploads(let ids, let token) = row.next {
                let remaining = ids.filter { $0 != channel }
                row.next = remaining.isEmpty && token == nil ? nil : .uploads(channels: remaining, nextPage: token)
            }
            return row.items.isEmpty && row.next == nil ? nil : row
        }
    }
    #endif
}
