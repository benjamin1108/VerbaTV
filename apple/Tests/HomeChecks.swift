import Foundation

extension Checks {
    static func home() async throws {
        let a = Clip(id: "jNQXAC9IVRw", title: "Me at the zoo", channelID: "UC1")
        let b = Clip(id: "bbbbbbbbbbb", title: "B", channelID: "UC1")
        let c = Clip(id: "ccccccccccc", title: "C", channelID: "UC2")
        let d = Clip(id: "ddddddddddd", title: "D", channelID: "UC3")
        let channel = Clip(id: "channel:UC1", title: "Subscribed", channelID: "UC1")
        let subscribed = Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: [channel])], token: "account")
        let publicRow = Feed(shelves: [Shelf(id: "public", title: "YouTube 推荐", items: [a, d])], token: "anon")
            .paged { .browse($0, tv: false) }
        let fail = VerbaError("network failed")
        let baseline = HomeSources(signedIn: true, browse: { _, _ in Feed() }, channels: { _ in subscribed },
                                   uploads: { _ in UploadPage(videos: [a]) }, popular: { _ in Feed() }, explore: { Feed() })
        var sources = baseline
        for behavior in 0...2 {
            sources.browse = { _, _ in
                if behavior == 1 { throw fail }
                return behavior == 2 ? subscribed : Feed()
            }
            let home = try await HomeFeed(sources: sources).load()
            require(home.shelves.map(\.id) == ["recent-uploads", "subscriptions"], "video before channels")
            require(home.items.first == a && home.shelves.last?.next == .subscriptions("account"),
                    "signed in, no history, no public recommendations, no cursor loss")
        }
        sources.browse = { _, tv in tv ? subscribed : publicRow }
        sources.uploads = { _ in UploadPage(videos: [a, b, c], incomplete: true) }
        let mixed = try await HomeFeed(sources: sources).load()
        require(mixed.items.map(\.id) == [a,c,b,d,channel].map(\.id), "diversity, unique across rows")
        require(mixed.notice != nil && mixed.shelves[1].next == .browse("anon", tv: false),
                "partial uploads keep public page context")
        let watched = try await HomeFeed(sources: sources, watched: [a.id]).load()
        require(watched.items.first == b, "unwatched first")
        let blocked = try await HomeFeed(sources: sources, blocked: ["UC1"]).load()
        require(blocked.items.filter(\.hasVideoID) == [d], "ignore blocked creators")
        sources.channels = { _ in throw fail }
        let partial = try await HomeFeed(sources: sources).load()
        require(partial.items == [a, d] && partial.notice != nil, "auth failure does not erase public rows")
        sources.signedIn = false
        sources.channels = { _ in fatalError("guest requested private data") }
        let guest = try await HomeFeed(sources: sources).load()
        require(guest.items == [a, d] && guest.notice == nil, "guest without OAuth")
        sources.browse = { id, _ in
            if id == Topic.learning.browseID { return publicRow }
            throw fail
        }
        let explore = try await HomeFeed(sources: sources).load()
        require(explore.shelves.first?.id == "discover-learning" && explore.items == [a,d], "honest source labels")
        sources.browse = { _, _ in throw fail }
        let offline = try? await HomeFeed(sources: sources).load()
        require(offline == nil, "all public sources unavailable")
        sources = baseline
        sources.uploads = { _ in throw fail }
        let unavailable = try await HomeFeed(sources: sources).load()
        require(unavailable.items == [channel] && unavailable.notice != nil, "explicit retry on channel-only home")
        sources.channels = { _ in Feed() }
        sources.popular = { _ in publicRow }
        let noSubscriptions = try await HomeFeed(sources: sources).load()
        require(noSubscriptions.items == [a,d], "no subscriptions still receives videos")
        print("PASS home signed-in, empty, channels-only, WEB, guest, offline, partial, filtering and attribution")

        var empty = baseline
        empty.uploads = { _ in UploadPage() }
        empty.browse = { id, _ in
            guard id == Topic.trending.browseID else { return Feed() }
            return Feed(shelves: [Shelf(id: "blocked", title: "", items: [c])], token: "still-more")
                .paged { .browse($0, tv: false) }
        }
        empty.popular = { _ in publicRow }
        let chartFallback = try await HomeFeed(sources: empty, blocked: ["UC2"]).load()
        require(chartFallback.items.first == a && chartFallback.items.contains(channel),
                "empty public shelf with a cursor cannot suppress regional videos")
        empty.signedIn = false
        empty.popular = { _ in fatalError("guest made a private chart request") }
        empty.explore = { publicRow }
        let searchFallback = try await HomeFeed(sources: empty, blocked: ["UC2"]).load()
        require(searchFallback.items == [a, d], "empty public rows cannot suppress search")
        empty.explore = { Feed() }
        let retryable = try await HomeFeed(sources: empty, blocked: ["UC2"]).load()
        require(retryable.notice != nil && retryable.shelves.first?.next == .browse("still-more", tv: false),
                "retain a useful continuation if there is no video source")
        let twice = publicRow.paged { .browse($0, tv: false) }
        require(twice.shelves.count == 1 && twice.shelves.first?.next == .browse("anon", tv: false),
                "channel fallback must bind the continuation only once")
        let tokenOnly = Feed(token: "empty").paged { .browse($0, tv: false) }.paged { .browse($0, tv: false) }
        require(tokenOnly.shelves.map(\.id) == ["next-page"], "never duplicate an empty continuation row")
        print("PASS empty, blocked and token-only pages retain useful videos and unique continuation rows")

        var many = baseline
        many.channels = { token in
            let list = (1...13).map { i in Clip(id: "channel:UC\(i)", title: "Channel", channelID: "UC\(i)") }
            return token == nil ? Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: list)], token: "more")
                : Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: [channel])])
        }
        many.uploads = { ids in
            require(ids.count <= 6, "bounded upload request")
            if ids.contains("UC7") { return UploadPage(videos: [c]) }
            if ids.contains("UC13") { return UploadPage(videos: [d]) }
            return UploadPage()
        }
        let account = HomeFeed(sources: many)
        let subscribedFeed = try await account.subscriptions(home: false)
        require(subscribedFeed.items.first == c, "skip six silent channels")
        guard case .uploads(let ids, let token) = subscribedFeed.shelves.first?.next else {
            fatalError("missing uploads cursor")
        }
        let remaining = try await account.uploads(ids, nextPage: token, home: false)
        require(remaining.items == [d] && remaining.continuation == .uploads(channels: [], nextPage: "more"),
                "continue uploads independently of channels")

        many.channels = { _ in
            let list = (1...19).map { i in Clip(id: "channel:UC\(i)", title: "Channel", channelID: "UC\(i)") }
            return Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: list)])
        }
        many.uploads = { ids in
            if ids.contains("UC1") { throw fail }
            return UploadPage(videos: ids.contains("UC19") ? [d] : [])
        }
        let quiet = HomeFeed(sources: many)
        let emptyFirst = try await quiet.load()
        guard case .uploads(let rest, let after) = emptyFirst.shelves.first?.next else {
            fatalError("a silent first 18 channels must not erase the next page")
        }
        let late = try await quiet.uploads(rest, nextPage: after, home: true)
        require(late.items == [d] && emptyFirst.notice != nil, "channel 19 recoverable after failed and empty batches")
        many.uploads = { ids in
            if ids.contains("UC1") { throw fail }
            return UploadPage(videos: [d])
        }
        let recovered = try await HomeFeed(sources: many).load()
        require(recovered.items.first == d && recovered.notice != nil, "first batch fails, second supplies video")
        let sentinel = Feed(token: "keep").paged(FeedCursor.collection)
        require(sentinel.shelves.first?.next == .collection("keep"), "empty result does not swallow cursor")

        var pager = ShelfPager()
        var rows = mixed.shelves
        let web1 = FeedCursor.browse("anon", tv: false)
        let web2 = FeedCursor.browse("second", tv: false)
        let overlap = Feed(shelves: [Shelf(id: "second", title: "", items: [a])], continuation: web2)
        require(pager.append(overlap, after: web1, to: "public", in: &rows) == 0 &&
                rows[1].next == web2, "overlap does not discard advancing cursor")
        let fresh = Clip(id: "eeeeeeeeeee", title: "E")
        let continuation = Feed(shelves: [Shelf(id: "third", title: "", items: [d, fresh])], continuation: web1)
        require(pager.append(continuation, after: web2, to: "public", in: &rows) == 1 &&
                rows[1].items == [d,fresh] && rows[1].next == nil, "cycles end, videos go to video row")
        require(rows.last?.items == [channel] && rows.last?.next == .subscriptions("account"), "channels independent")
        require(pager.append(continuation, after: web2, to: "subscriptions", in: &rows) == 0, "reject foreign cursor")
        print("PASS independent upload and channel windows, quiet channels, mixed pages, cycles and overlap")

        var suggestions = ViewingSuggestions()
        let now = Date(timeIntervalSince1970: 125)
        suggestions.remember([a,b,b,c,d], after: a.id, now: now)
        let picks = suggestions.shelf(history: [a], excluding: [b.id], blocked: ["UC3"], now: now)
        require(picks?.items == [c], "deduplicate and respect watched and blocked")
        require(suggestions.shelf(history: [], excluding: [], blocked: [], now: now) == nil, "no seed, no suggestions")
        require(suggestions.shelf(history: [a], excluding: [], blocked: ["UC1"], now: now) == nil, "blocked history")
        require(suggestions.shelf(history: [a], excluding: [], blocked: [], now: now.addingTimeInterval(259201)) == nil,
                "bounded recommendation lifetime")
        suggestions.forget(a.id)
        require(suggestions.shelf(history: [a], excluding: [], blocked: [], now: now) == nil, "remove history")
        require(PlaybackOrder.next(after: a.id, queue: [a,c], list: [a,c,a,channel,d], related: [b], blocked: ["UC2"]) == d,
                "next skips blocked, channel cards, duplicates and current item")
        require(PlaybackOrder.next(after: a.id, queue: [a,c], list: [a,d], related: [b], blocked: ["UC2"],
                                   autoplay: false) == nil, "blocked and duplicate queue cannot override disabled autoplay")
        require(PlaybackOrder.next(after: a.id, queue: [a,d], list: [a,c], related: [b], blocked: [],
                                   autoplay: false) == d, "explicit queue still works")
        print("PASS watch-based selection, remove history, expiry, next and queue")
    }

    static func feedShapes() {
        let badge: JSON = ["style": "LIVE", "text": ["simpleText": "En directo"]]
        let video: JSON = ["videoId": "12345678901", "title": ["simpleText": "a"],
                           "thumbnailOverlays": [["thumbnailOverlayTimeStatusRenderer": badge]]]
        let shelf: JSON = ["title": ["simpleText": "From YouTube"], "contents": [["videoRenderer": video]]]
        let parsed = FeedParser.parse(["contents": [["richShelfRenderer": shelf]]], title: "fallback")
        require(parsed.shelves.first?.title == "From YouTube" && parsed.items.first?.isLive == true,
                "rich shelf and live status in any language")
        func row(_ id: String, cursor: String) -> JSON {
            let command: JSON = ["continuationCommand": ["token": cursor]]
            let more: JSON = ["continuationItemRenderer": ["continuationEndpoint": command]]
            let item: JSON = ["gridVideoRenderer": ["videoId": id, "title": ["simpleText": id]] as JSON]
            return ["richShelfRenderer": ["contents": [item,more]]]
        }
        let rows = [row("12345678901", cursor: "first"), row("12345678902", cursor: "second")]
        let paged = FeedParser.parse(["contents": rows], title: "rows").paged { .browse($0, tv: true) }
        require(paged.shelves.map(\.next) == [.browse("first", tv: true), .browse("second", tv: true)],
                "nested continuations belong to the shelf that emitted them")
        let short: JSON = ["onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": "12345678902"]]],
                           "overlayMetadata": ["primaryText": ["content": "short"]]]
        let channelID = "UC" + String(repeating: "a", count: 22)
        let owner: JSON = ["navigationEndpoint": ["browseEndpoint": ["browseId": channelID]],
                           "title": ["simpleText": "Creator"]]
        let details: JSON = ["currentVideoEndpoint": ["watchEndpoint": ["videoId": "12345678902"]],
                             "videoOwnerRenderer": owner]
        let resolved = FeedParser.withCreator(Clip(id: "12345678902", title: "short"), from: details)
        require(resolved?.channelID == channelID && resolved?.channel == "Creator", "resolve Shorts creator")
        require(FeedParser.withCreator(Clip(id: "12345678901", title: "other"), from: details) == nil,
                "refuse creator from a different video")
        let mixed: [JSON] = [["shortsLockupViewModel": short], ["gridVideoRenderer": video]]
        let shorts = FeedParser.parse(["contents": mixed], title: "Shorts", filter: .shorts)
        require(shorts.items.map(\.id) == ["12345678902"], "exclude long-form from Shorts")
        let item: JSON = ["id": "12345678901", "snippet": ["title": "x", "channelId": "UCa"]]
        let chart = GoogleAuth.popularFeed(["items": [item, item], "nextPageToken": "p"], cursor: nil)
        require(chart.items.count == 1 && chart.shelves.first?.next == .popular("p"), "region chart")
        print("PASS rich shelves, live overlay, Shorts filtering and video chart")
    }
}
