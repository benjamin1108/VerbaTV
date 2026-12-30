import Foundation

extension Checks {
    @MainActor static func tvSubscriptions() async {
        let old = Clip(id: "channel:UC1", title: "Removed", channelID: "UC1")
        let other = Clip(id: "channel:UC2", title: "Quiet", channelID: "UC2")
        let upload = Clip(id: "aaaaaaaaaaa", title: "Upload", channelID: old.channelID)
        let publicClip = Clip(id: "bbbbbbbbbbb", title: "Public", channelID: old.channelID)
        let publicNext = FeedCursor.browse("public", tv: true)
        let privateNext = FeedCursor.uploads(channels: ["UC1", "UC3"], nextPage: "later")
        let rows = [
            Shelf(id: "recent-uploads", title: "Uploads", items: [upload], next: privateNext),
            Shelf(id: "subscriptions", title: "Channels", items: [old, other], next: .subscriptions("next")),
            Shelf(id: "public", title: "Public", items: [publicClip], next: publicNext)
        ]
        let sources = HomeSources(signedIn: true, browse: { _, _ in Feed() }, channels: { _ in
            Feed(shelves: [Shelf(id: "subscriptions", title: "Channels", items: [other])])
        }, uploads: { _ in UploadPage() }, popular: { _ in Feed() }, explore: { Feed() })
        let model = VerbaModel(testSources: sources)
        model.page = "home"
        model.sections = rows
        model.subscriptions[old.channelID] = false
        model.removeTVSubscription(old.channelID)
        await model.reloadSubscriptionsIfVisible()
        let channels = model.sections.first { $0.id == "subscriptions" }
        let uploads = model.sections.first { $0.id == "recent-uploads" }
        require(channels?.items == [other], "TV confirmed unsubscribe survives channel-only refresh")
        require(uploads?.items.isEmpty == true && uploads?.next == .uploads(channels: ["UC3"], nextPage: "later"),
                "TV unsubscribe prunes uploads and pending channel IDs, retaining other pages")
        let preserved = model.sections.first { $0.id == "public" }
        require(preserved?.items == [publicClip] && preserved?.next == publicNext,
                "TV unsubscribe must not block a public video from the same channel")
        var offline = sources
        offline.channels = { _ in throw VerbaError("offline") }
        model.sourceOverride = offline
        model.page = "subscriptions"
        model.sections = [
            Shelf(id: "subscriptions", title: "Channels", items: [old]),
            Shelf(id: "recent-uploads", title: "Uploads", items: [upload], next: .uploads(channels: ["UC1"], nextPage: nil))
        ]
        model.removeTVSubscription(old.channelID)
        await model.reloadSubscriptionsIfVisible()
        require(model.sections.isEmpty, "TV failed refresh cannot resurrect the last removed subscription")
        model.page = "channel"
        model.sections = rows
        model.removeTVSubscription(old.channelID)
        require(model.sections.flatMap(\.items) == [upload, old, other, publicClip], "TV other routes are untouched")
        print("PASS TV confirmed unsubscribe, quiet channels, failed refresh and independent public recommendations")
    }
}
