import Foundation

private actor FeedGate {
    private var pending: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?

    func block() async {
        await withCheckedContinuation { callback in
            pending = callback
            waiting?.resume()
            waiting = nil
        }
    }
    func waitForRequest() async {
        if pending != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func reply() {
        pending?.resume()
        pending = nil
    }
}

extension Checks {
    @MainActor static func browseSession() async {
        let clip = Clip(id: "12345678901", title: "Fixture", channelID: "UC1")
        let channel = Clip(id: "channel:UC1", title: "Channel", channelID: "UC1")
        let channels = Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: [channel])], token: "next")
        let sources = HomeSources(signedIn: true, browse: { _,_ in Feed() }, channels: { _ in channels },
                                  uploads: { _ in UploadPage(videos: [clip]) }, popular: { _ in Feed() }, explore: { Feed() })
        let model = VerbaModel(testSources: sources)
        await model.load("home")
        require(model.sections.first?.items == [clip] && model.canLoadMore("subscriptions"), "model signed home")
        let titles = VisibleTitles { feed in
            require(feed.items.count == 1, "deduplicate visible title requests")
            var changed = feed
            changed.shelves[0].items[0].originalTitle = clip.title
            changed.shelves[0].items[0].title = "Community"
            return changed
        }
        titles.request(clip, model: model)
        await titles.waitForCompletion()
        require(model.sections.first?.items.first?.title == clip.title, "no community request when disabled")
        model.prefs.deArrow = true
        titles.request(clip, model: model)
        titles.request(clip, model: model)
        require(model.sections.first?.items.first?.title == clip.title, "show original immediately")
        await titles.waitForCompletion()
        let renamed = model.sections.first?.items.first
        require(renamed?.title == "Community" && renamed?.originalTitle == clip.title, "deferred title preserves original")
        titles.reset()
        model.prefs.deArrow = false
        await model.load("home")
        print("PASS visible-only community titles, preferences and original-title retention")
        let now = Date(timeIntervalSince1970: 1234)
        let extra = Clip(id: "bbbbbbbbbbb", title: "Page three", channelID: "UC2")
        model.sections[0].items.append(extra)
        guard let parent = BrowseSnapshot(model, now: now) else { fatalError("lost parent page") }
        let outgoing = model.request
        model.clearPage()
        require(parent.restore(to: model, now: now) && model.request != outgoing &&
                model.sections.first?.items == [clip, extra] && model.canLoadMore("subscriptions"),
                "parent restores cards and cursor without re-fetch")
        let child = model.request
        model.blockedChannels = ["UC1"]
        require(!parent.restore(to: model, now: now) && model.request == child, "block list invalidates snapshot")
        model.blockedChannels = []
        model.prefs.region = "HK"
        require(!parent.restore(to: model, now: now), "region invalidates snapshot")
        model.prefs.region = "US"
        require(!parent.restore(to: model, now: now.addingTimeInterval(901)), "expire stale navigation")
        model.browseEpoch = UUID()
        require(!parent.restore(to: model, now: now), "subscription write invalidates navigation")
        await model.load("home")
        guard let accountSnapshot = BrowseSnapshot(model) else { fatalError("no signed account snapshot") }
        print("PASS retained parent pagination, age, region, blocks and subscription invalidation")
        var offline = sources
        offline.uploads = { _ in throw VerbaError("offline") }
        model.sourceOverride = offline
        await model.load("home")
        require(model.feedNotice == "刷新失败，已保留当前推荐。" && model.sections.first?.items == [clip] &&
                model.canLoadMore("subscriptions") && !model.isLoading, "failed refresh preserves videos and paging")
        let gate = FeedGate()
        var delayed = sources
        delayed.channels = { _ in await gate.block(); return channels }
        model.sourceOverride = delayed
        let original = Task { await model.load("home") }
        await gate.waitForRequest()
        require(model.isLoading && model.sections.first?.items == [clip], "keep current feed throughout refresh")
        original.cancel()
        model.clearPage()
        let publicClip = Clip(id: "abcdefghijk", title: "Public")
        var guest = sources
        guest.signedIn = false
        guest.browse = { _, _ in Feed(shelves: [Shelf(id: "guest", title: "推荐", items: [publicClip])]) }
        model.profile = Profile(owner: "guest")
        model.sourceOverride = guest
        await model.load("home")
        require(!accountSnapshot.restore(to: model), "account switch invalidates parent")
        await gate.reply()
        await original.value
        require(model.sections.count == 1 && model.sections.first?.items == [publicClip] && !model.isLoading &&
                model.feedNotice == nil && model.error == nil, "old account response cannot replace current feed")
        print("PASS signed home model, refresh failure, paging retention and late account response")
    }
}
