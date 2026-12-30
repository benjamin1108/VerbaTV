import Foundation

/// Browse destinations exposed by YouTube's public navigation. "Shorts" links
/// directly to the viewer and Games to game cards, so those need video results.
enum Topic: String {
    case trending, live, gaming, news, music, sports, learning, shorts, kids

    var browseID: String {
        switch self {
        case .trending: return "FEhype_leaderboard"
        case .news: return "UCYfdidRxbB8Qhf0Nx7ioOYw"
        case .sports: return "UCEgdi0XIXXZ-qJOFPf4JSKw"
        case .live: return "UC4R8DWoMoI7CAwX8_LjQHig"
        case .learning: return "UCtFRv9O2AHqOZjjynzrv-xg"
        case .music: return "UC-9-kyTW8ZkZNDHQJ6FgpwQ"
        case .gaming, .shorts, .kids: return ""
        }
    }

    var title: String {
        switch self {
        case .trending: return "YouTube 热榜"
        case .live: return "直播"
        case .gaming: return "游戏"
        case .news: return "新闻"
        case .sports: return "体育"
        case .music: return "音乐"
        case .learning: return "科普"
        case .shorts: return "Shorts"
        case .kids: return "儿童科普"
        }
    }

    func query(language: String) -> String {
        if self == .shorts { return "#shorts" }
        if language.hasPrefix("zh") { return title }
        switch self {
        case .learning: return "science education"
        case .kids: return "science for kids"
        case .live: return "live now"
        default: return rawValue
        }
    }

    var filter: VideoFilter { self == .shorts ? .shorts : self == .live ? .live : .video }
}

extension YouTube {
    func publicRows(id: String, name: String, tv: Bool, filter: VideoFilter = .all) async throws -> Feed {
        let root = try await post("browse", ["browseId": id], tv: tv)
        return FeedParser.parse(root, title: name, filter: filter).paged { .browse($0, tv: tv) }
    }

    func topicFeed(_ topic: Topic) async throws -> Feed {
        if !topic.browseID.isEmpty,
           let rows = try? await publicRows(id: topic.browseID, name: topic.title, tv: false, filter: topic.filter).videos(),
           !rows.items.isEmpty { return rows }
        try Task.checkCancellation()
        return try await topicSearch(topic)
    }

    func topicSearch(_ topic: Topic) async throws -> Feed {
        let query = topic.query(language: prefs.language)
        var options = SearchFilters()
        options[.kind] = 1
        if topic == .live { options.toggle(.live) }
        var params: JSON = ["query": query]
        if topic != .shorts { params["params"] = options.params }
        let root = try await post("search", params)
        let rows = FeedParser.parse(root, title: "搜索 · " + query, filter: topic.filter)
        return rows.paged { .search($0, filter: topic.filter) }
    }

    func searchAndBrowse(_ page: String, query: String, params: String?, token: String? = nil) async throws -> Feed {
        if let topic = Topic(rawValue: page), token == nil { return try await topicFeed(topic) }
        let search = page == "search"
        let name: String
        var body = JSON()
        switch page {
        case "search":
            name = "搜索"
            body["query"] = query
            if let params, !params.isEmpty { body["params"] = params }
        case "channel":
            name = "频道视频"
            body = ["browseId": query, "params": "EgZ2aWRlb3PyBgQKAjoA"]
        case "playlist":
            name = "播放列表"
            body = ["browseId": query.hasPrefix("VL") ? query : "VL" + query]
        default: throw VerbaError("此栏目暂无内容。")
        }
        if let token { body = ["continuation": token] }
        let root = try await post(search ? "search" : "browse", body)
        var feed = FeedParser.parse(root, title: name)
        if page == "channel", token == nil, feed.items.isEmpty, feed.token == nil {
            return try await publicRows(id: query, name: name, tv: false)
        }
        if token == feed.token { feed.token = nil }
        return feed.paged { search ? .search($0, filter: .all) : .browse($0, tv: false) }
    }

    func nextPage(_ cursor: FeedCursor, page: String, query: String, home: HomeFeed) async throws -> Feed {
        let feed: Feed
        switch cursor {
        case .collection(let token):
            feed = try await GoogleAuth.shared.collection(page, owner: owner, query: query, cursor: token)
                .paged(FeedCursor.collection)
        case .subscriptions(let token):
            feed = try await home.sources.channels(token).paged(FeedCursor.subscriptions)
        case .uploads(let channels, let token):
            feed = try await home.uploads(channels, nextPage: token, home: page == "home")
        case .popular(let token):
            feed = try await home.sources.popular(token)
        case .search(let token, let filter):
            let root = try await post("search", ["continuation": token])
            feed = FeedParser.parse(root, title: "", filter: filter).paged { .search($0, filter: filter) }
        case .browse(let token, let tv):
            let root = try await post("browse", ["continuation": token], tv: tv)
            let filter = Topic(rawValue: page)?.filter ?? (page == "home" ? VideoFilter.video : .all)
            feed = FeedParser.parse(root, title: "", filter: filter).paged { .browse($0, tv: tv) }
        }
        return feed
    }
}
