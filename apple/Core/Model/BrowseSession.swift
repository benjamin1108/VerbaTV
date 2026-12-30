import Foundation

extension VerbaModel {
    var canLoadMore: Bool { sections.contains { canLoadMore($0.id) } }

    func canLoadMore(_ id: String) -> Bool {
        !isLoading && !loadingRows.contains(id) && sections.contains { $0.id == id && $0.next != nil }
    }

    private var discovery: HomeFeed {
        #if os(macOS) || (DEBUG && targetEnvironment(simulator))
        let sources = sourceOverride ?? .live(api)
        #else
        let sources = HomeSources.live(api)
        #endif
        return HomeFeed(sources: sources, blocked: blockedChannels, watched: Set(history.map(\.id)))
    }

    func clearPage() {
        visibleTitles.reset()
        request = UUID()
        page = ""
        query = ""
        searchParams = nil
        sections = []
        pager = ShelfPager()
        loadingRows = []
        feedNotice = nil
        isLoading = false
        error = nil
    }

    func load(_ page: String, query: String = "", searchParams: String? = nil) async {
        visibleTitles.reset()
        let previous = self.page == page && self.query == query && self.searchParams == searchParams
        let keep = previous && !sections.isEmpty
        let id = UUID()
        request = id
        isLoading = true
        loadingRows = []
        defer { if id == request { isLoading = false } }
        self.page = page
        self.query = query
        self.searchParams = searchParams
        if !keep { sections = []; pager = ShelfPager() }
        error = nil
        feedNotice = nil
        if page == "history" { sections = localShelf(history, "本机历史记录"); return }
        if page == "watchLater" { sections = localShelf(later, "本机稍后观看"); return }
        if page == "search" && query.trimmed.isEmpty { return }
        if page == "home", !keep { updateLocalRows() }
        do {
            let feed = try await api.feed(page, query: query, searchParams: searchParams, context: discovery) {
                [weak self] partial in
                if !keep { await self?.preview(partial, request: id) }
            }
            guard id == request, !Task.isCancelled else { return }
            if keep && page == "home" && !feed.items.contains(where: \.hasVideoID)
                && sections.contains(where: { $0.id != "recent-local" && $0.items.contains(where: \.hasVideoID) }) {
                feedNotice = "刷新失败，已保留当前推荐。"
                return
            }
            pager = ShelfPager()
            sections = feed.shelves
            feedNotice = feed.notice
            trackSubscriptions(feed)
            if page == "home" { updateLocalRows(); scheduleUpdate() }
        } catch {
            guard id == request, !Task.isCancelled else { return }
            if sections.isEmpty { self.error = error.localizedDescription }
            else { feedNotice = error.localizedDescription }
        }
    }

    private func preview(_ feed: Feed, request id: UUID) {
        guard id == request, !Task.isCancelled else { return }
        sections = feed.shelves
        trackSubscriptions(feed)
        updateLocalRows()
    }

    private func trackSubscriptions(_ feed: Feed) {
        for row in feed.shelves where row.id == "subscriptions" {
            for clip in row.items where !clip.channelID.isEmpty { subscriptions[clip.channelID] = true }
        }
    }

    func updateLocalRows() {
        guard page == "home" else { return }
        var rows = sections.filter { $0.id != "recent-local" && $0.id != "viewing-suggestions" }
        let excluded = Set(rows.flatMap { $0.items.map(\.id) })
        if let suggestions = viewing.shelf(history: history, excluding: excluded, blocked: blockedChannels) {
            rows.insert(suggestions, at: 0)
        }
        let recent = history.filter { $0.hasVideoID && !blockedChannels.contains($0.channelID) }.prefix(20)
        if !recent.isEmpty {
            // Keep the first video row stable after dismissing playback on touch devices.
            #if os(tvOS)
                let index = 0
            #else
                let index = rows.first?.items.contains(where: \.hasVideoID) == true ? 1 : 0
            #endif
            rows.insert(Shelf(id: "recent-local", title: "继续观看", items: Array(recent)), at: index)
        }
        sections = rows
    }

    func more(in rowID: String? = nil) async {
        guard let target = rowID ?? sections.last(where: { canLoadMore($0.id) })?.id, canLoadMore(target) else { return }
        let id = request
        loadingRows.insert(target)
        defer { if request == id { loadingRows.remove(target) } }
        do {
            for _ in 0..<3 {
                guard let next = sections.first(where: { $0.id == target })?.next else { return }
                let result = try await api.nextPage(next, page: page, query: query, home: discovery)
                guard id == request, !Task.isCancelled else { return }
                var rows = sections
                let more = pager.append(result, after: next, to: target, in: &rows,
                                        blocked: page == "channel" ? [] : blockedChannels)
                sections = rows
                trackSubscriptions(result)
                if let message = result.notice { feedNotice = message }
                if more > 0 { break }
            }
        } catch {
            if request == id, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
