import Foundation

struct YouTube {
    // Keep the media context in sync with the bundled MediaServiceCore client profile.
    static let version = "21.26.4"
    static let device = "iPhone16,2"
    static let os = "18.3.2.22D82"
    static let agent = "com.google.ios.youtube/\(version) (\(device); U; CPU iOS 18_3_2 like Mac OS X;)"
    let prefs: Preferences
    let owner: String
    init(prefs: Preferences = Preferences(), owner: String = "guest") {
        self.prefs = prefs
        self.owner = owner
    }

    func post(_ route: String, _ params: JSON, media: Bool = false, tv: Bool = false) async throws -> JSON {
        let name = media ? "IOS" : tv ? "TVHTML5" : "WEB"
        let version = media ? Self.version : tv ? "7.20260901.15.00" : "2.20260907.06.00"
        let ua = media ? Self.agent : tv ? "Mozilla/5.0 Cobalt/25.lts.30.1034943-gold" : "Mozilla/5.0"
        var client: JSON = [
            "clientName": name, "clientVersion": version, "hl": prefs.language, "gl": prefs.region, "userAgent": ua,
        ]
        if media {
            client.merge([
                "deviceModel": Self.device, "deviceMake": "Apple", "osVersion": Self.os, "osName": "iPhone",
            ]) { $1 }
        } else if tv {
            client["tvAppInfo"] = ["appQuality": "TV_APP_QUALITY_FULL_ANIMATION", "zylonLeftNav": true] as JSON
        }
        var body = params
        body["context"] = ["client": client]
        let req = try Transport.request(
            "https://www.youtube.com/youtubei/v1/" + route + "?prettyPrint=false",
            body: body, agent: ua)
        let root = try await Transport.fetch(req).json
        guard !root.isEmpty else { throw VerbaError("无法读取 YouTube 响应。") }
        return root
    }

    func feed(_ page: String, query: String, token: String? = nil, searchParams: String? = nil,
              context: HomeFeed? = nil, preview: (@Sendable (Feed) async -> Void)? = nil) async throws -> Feed {
        let home = context ?? HomeFeed(sources: .live(self))
        let result: Feed
        if page == "home" {
            result = try await home.load(preview: preview)
        } else if page == "subscriptions" && home.sources.signedIn {
            result = try await home.subscriptions(home: false)
        } else if owner != "guest" && ["library", "playlists", "uploads", "playlist"].contains(page) {
            result = try await GoogleAuth.shared.collection(page, owner: owner, query: query, cursor: token)
                .paged(FeedCursor.collection)
        } else {
            result = try await searchAndBrowse(page, query: query, params: searchParams, token: token)
        }
        return result
    }

    func player(_ id: String) async throws -> Movie {
        let root = try await post("player", ["videoId": id], media: true)
        return try Movie(root)
    }
    func watchNext(_ id: String) async throws -> (related: [Clip], chapters: [Chapter]) {
        let root = try await post("next", ["videoId": id])
        let active = root.path("currentVideoEndpoint", "watchEndpoint").str("videoId")
        let chapters = active.isEmpty || active == id ? ChapterMetadata.chapters(in: root, duration: 0) : []
        let items = FeedParser.parse(root, title: "相关推荐", filter: .video).items
            .filter { $0.id != id }
        return (items, chapters)
    }
    func comments(_ id: String, continuation: String? = nil) async throws -> (lines: [String], next: String?) {
        let token: String
        if let continuation {
            token = continuation
        } else {
            let root = try await post("next", ["videoId": id])
            let panels = FeedParser.objects(root, named: "itemSectionRenderer")
            let section = panels.first {
                $0.str("sectionIdentifier") == "comment-item-section" || $0.str("targetId").contains("comments")
            }
            guard let start = FeedParser.objects(section ?? [:], named: "continuationCommand").first?.str("token")
            else { return ([], nil) }
            token = start
        }
        let response = try await post("next", ["continuation": token])
        let lines = FeedParser.objects(response, named: "commentEntityPayload").compactMap { row -> String? in
            let text = row.path("properties", "content").str("content")
            return text.isEmpty ? nil : row.object("author").str("displayName") + "  " + text
        }
        let next = FeedParser.objects(response, named: "continuationItemRenderer").last?.path(
            "continuationEndpoint", "continuationCommand"
        ).str("token")
        return (lines, next)
    }
}
