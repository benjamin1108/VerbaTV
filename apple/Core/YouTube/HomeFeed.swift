import Foundation

/// Public endpoints are anonymous. Private requests are made only by GoogleAuth
/// with the active account. The two sets of tokens are never interchangeable.
struct HomeSources {
    var signedIn: Bool
    var browse: (_ id: String, _ tv: Bool) async throws -> Feed
    var channels: (_ cursor: String?) async throws -> Feed
    var uploads: (_ ids: [String]) async throws -> UploadPage
    var popular: (_ cursor: String?) async throws -> Feed
    var explore: () async throws -> Feed

    static func live(_ api: YouTube) -> Self {
        Self(signedIn: api.owner != "guest", browse: { id, tv in
            try await api.publicRows(id: id, name: "YouTube 推荐", tv: tv)
        }, channels: { token in
            try await GoogleAuth.shared.collection("subscriptions", owner: api.owner, query: "", cursor: token)
        }, uploads: { ids in
            try await GoogleAuth.shared.recentVideos(ids: ids, owner: api.owner)
        }, popular: { token in
            try await GoogleAuth.shared.popularVideos(owner: api.owner, region: api.prefs.region, cursor: token)
        }, explore: {
            try await api.topicSearch(.learning)
        })
    }
}

struct HomeFeed {
    let sources: HomeSources
    var blocked: Set<String> = []
    var watched: Set<String> = []

    func load(preview: (@Sendable (Feed) async -> Void)? = nil) async throws -> Feed {
        enum Part { case account(Feed), suggestions(Feed) }
        let result = await withTaskGroup(of: Part.self) { group in
            var account = Feed()
            var suggestions = Feed()
            if sources.signedIn {
                group.addTask {
                    do { return .account(try await subscriptions(home: true)) }
                    catch { return .account(Feed(notice: "暂时无法读取订阅，请重试或检查账号。")) }
                }
            }
            group.addTask { .suggestions(await publicSuggestions()) }
            for await part in group {
                if Task.isCancelled { group.cancelAll(); break }
                switch part {
                case .account(let feed): account = feed
                case .suggestions(let feed): suggestions = feed
                }
                if !group.isEmpty, let preview {
                    let partial = combine(account, suggestions)
                    if partial.items.contains(where: \.hasVideoID) { await preview(partial) }
                }
            }
            return combine(account, suggestions)
        }
        try Task.checkCancellation()
        guard !result.shelves.isEmpty else {
            throw VerbaError(result.notice ?? "暂时没有可用视频，请稍后重试。")
        }
        return result
    }

    private func combine(_ account: Feed, _ suggestions: Feed) -> Feed {
        let uploads = account.shelves.filter { $0.id == "recent-uploads" }
        let channels = account.shelves.filter { $0.id == "subscriptions" }
        var feed = Feed(shelves: uploads + suggestions.shelves).videos(omitting: blocked)
        feed.notice = account.notice
        if !feed.items.contains(where: \.hasVideoID) && feed.notice == nil {
            feed.notice = "暂时没有可用的推荐视频，请重试或检查已屏蔽的频道。"
        }
        let playable = feed.shelves.filter { !$0.items.isEmpty }
        let pending = feed.shelves.filter { $0.items.isEmpty }
        feed.shelves = playable + pending
        feed.shelves.insert(contentsOf: channels, at: min(2, feed.shelves.count))
        return feed
    }

    private func publicSuggestions() async -> Feed {
        var pending = Feed()
        for tv in [true, false] {
            guard !Task.isCancelled else { return Feed() }
            if let data = try? await sources.browse("FEwhat_to_watch", tv) {
                let videos = data.videos(omitting: blocked)
                if !videos.items.isEmpty { return videos }
                if pending.shelves.isEmpty { pending = videos }
            }
        }
        // A new / signed-out YouTube session can legitimately have no Home
        // feed. Preserve the provenance of public charts and editorial picks.
        guard !Task.isCancelled else { return Feed() }
        async let chart = try? sources.browse(Topic.trending.browseID, false)
        async let learning = try? sources.browse(Topic.learning.browseID, false)
        let picks = await [("discover-chart", "YouTube 热榜", chart), ("discover-learning", "知识精选", learning)]
        var rows = [Shelf]()
        var topics = [Shelf]()
        for (id, title, source) in picks {
            guard let source else { continue }
            let groups = source.videos(omitting: blocked).shelves
            for (index, row) in groups.enumerated() {
                let name = index == 0 || row.title.isEmpty ? title : title + " · " + row.title
                let stableID = index == 0 ? id : id + "-" + row.id
                let entry = Shelf(id: stableID, title: name, items: row.items, next: row.next)
                if index == 0 { rows.append(entry) } else { topics.append(entry) }
            }
        }
        rows += topics
        // A page can be all blocked or contain only a continuation. Keep
        // it available for a retry, but keep looking for actual video cards.
        if rows.contains(where: { !$0.items.isEmpty }) { return Feed(shelves: rows) }
        if !rows.isEmpty { pending = Feed(shelves: rows) }
        guard !Task.isCancelled else { return Feed() }
        if sources.signedIn, let popular = try? await sources.popular(nil).videos(omitting: blocked),
           !popular.items.isEmpty { return popular }
        guard !Task.isCancelled else { return Feed() }
        let search = (try? await sources.explore().videos(omitting: blocked)) ?? Feed()
        return search.items.isEmpty && !pending.shelves.isEmpty ? pending : search
    }

    func subscriptions(home: Bool) async throws -> Feed {
        guard sources.signedIn else { throw VerbaError("登录后可以查看订阅。") }
        var channels = try await sources.channels(nil)
            .paged(FeedCursor.subscriptions, emptyID: "subscriptions", title: "订阅频道")
        try Task.checkCancellation()
        let ids = channels.items.map(\.channelID)
        guard !ids.isEmpty || channels.token != nil else { return channels }
        do {
            let recent = try await uploads(ids, nextPage: channels.token, home: home)
            channels.shelves.insert(contentsOf: recent.shelves, at: 0)
            channels.notice = recent.notice
        } catch {
            try Task.checkCancellation()
            channels.notice = "近期订阅视频加载失败，请重试。"
        }
        return channels
    }

    func uploads(_ ids: [String], nextPage: String?, home: Bool) async throws -> Feed {
        var remaining = ids.filter { !$0.isEmpty && !blocked.contains($0) }
        var page = nextPage
        var incomplete = false
        var attempted = Set<String>()
        var videos = [Clip]()
        // Skip quiet channels. Limit automatic work per gesture, leaving a
        // continuation for the next explicitly requested group of channels.
        for _ in 0..<3 {
            try Task.checkCancellation()
            if remaining.isEmpty, let cursor = page, attempted.insert(cursor).inserted {
                let next = try await sources.channels(cursor)
                remaining = next.items.map(\.channelID).filter { !$0.isEmpty && !blocked.contains($0) }
                page = next.token.flatMap { attempted.contains($0) ? nil : $0 }
            }
            if remaining.isEmpty {
                if page == nil { break }
                continue
            }
            let batch = Array(remaining.prefix(6))
            remaining.removeFirst(batch.count)
            do {
                let recent = try await sources.uploads(batch)
                incomplete = incomplete || recent.incomplete
                videos = recent.videos.filter { $0.hasVideoID && !blocked.contains($0.channelID) }
                if !videos.isEmpty { break }
            } catch {
                try Task.checkCancellation()
                if let failure = error as? HTTPFailure, failure.status == 401 || failure.status == 429 { throw error }
                incomplete = true
            }
        }
        let cursor: FeedCursor? = remaining.isEmpty && page == nil ? nil : .uploads(channels: remaining, nextPage: page)
        let row = Shelf(id: "recent-uploads", title: home ? "订阅推荐" : "订阅频道的近期视频",
                        items: home ? recommendations(videos) : videos, next: cursor)
        return Feed(shelves: videos.isEmpty && cursor == nil ? [] : [row],
                    notice: incomplete ? "部分频道暂时无法读取，请稍后重试。" : nil, continuation: cursor)
    }

    // Prefer unseen uploads. Within each round, show one video per channel
    // before repeating any creator, retaining the server's publication order.
    func recommendations(_ videos: [Clip]) -> [Clip] {
        var counts = [String: Int]()
        return videos.enumerated().map { index, item -> (Int, Int, Int, Clip) in
            let seen = watched.contains(item.id) ? 1 : 0
            let key = String(seen) + item.channelID
            let round = counts[key, default: 0]
            counts[key] = round + 1
            return (seen, round, index, item)
        }.sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.map(\.3)
    }
}
