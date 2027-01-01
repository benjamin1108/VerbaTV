import Foundation
#if os(iOS) || os(tvOS)
import VideoToolbox
#endif

actor VisitorTokenStore {
    static let shared = VisitorTokenStore()
    private var cached: String?
    private var expires: Date = .distantPast
    private var inflight: Task<String, Error>?

    func token(language: String, region: String) async throws -> String {
        if let cached, !cached.isEmpty, Date() < expires { return cached }
        if let inflight { return try await inflight.value }
        let task = Task<String, Error> {
            let body: JSON = [
                "context": [
                    "client": [
                        "clientName": "WEB",
                        "clientVersion": "2.20260907.06.00",
                        "hl": language,
                        "gl": region,
                    ]
                ]
            ]
            let req = try Transport.request(
                "https://www.youtube.com/youtubei/v1/guide?prettyPrint=false",
                body: body, agent: YouTube.visionAgent)
            let root = try await Transport.fetch(req).json
            let value = root.object("responseContext").str("visitorData")
            guard !value.isEmpty else { throw VerbaError("未能获取播放访客会话令牌。") }
            return value
        }
        inflight = task
        defer { inflight = nil }
        let fresh = try await task.value
        cached = fresh
        expires = Date().addingTimeInterval(3600)
        return fresh
    }

    func invalidate() {
        cached = nil
        expires = .distantPast
    }
}

struct YouTube {
    // Keep the media context in sync with the bundled MediaServiceCore client profile.
    static let version = "21.26.4"
    static let device = "iPhone16,2"
    static let os = "18.3.2.22D82"
    static let agent = "com.google.ios.youtube/\(version) (\(device); U; CPU iOS 18_3_2 like Mac OS X;)"
    static let tvAgent = "Mozilla/5.0 Cobalt/25.lts.30.1034943-gold"
    static let tvVersion = "7.20260901.15.00"
    static let tvPlayerAgent = "Mozilla/5.0 (DirectFB; Linux x86_64) Cobalt/4.13031-qa (unlike Gecko) Starboard/1"
    static let tvPlayerVersion = "5.20260901"
    static let visionDevice = "RealityDevice17,1"
    static let visionName = "visionOS"
    static let visionOS = "26.5.23O471"
    static let visionVersion = "1.02"
    static let visionAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    let prefs: Preferences
    let owner: String
    let playbackAccount: PlaybackAccount
    init(prefs: Preferences = Preferences(), owner: String = "guest", playbackAccount: PlaybackAccount = .device) {
        self.playbackAccount = playbackAccount
        self.prefs = prefs
        self.owner = owner
    }

    func post(_ route: String, _ params: JSON, media: Bool = false, tv: Bool = false, visionVisitor: String? = nil)
        async throws -> JSON
    {
        let req = try Self.request(route, params, prefs: prefs, media: media, tv: tv, visitor: visionVisitor)
        let root = try await Transport.fetch(req).json
        guard !root.isEmpty else { throw VerbaError("无法读取 YouTube 响应。") }
        return root
    }

    // Build the provider request before adding any account credentials.
    // Only live lookup may use a visitor context.
    static func request(_ route: String, _ params: JSON, prefs: Preferences, media: Bool = false,
                        tv: Bool = false, tvPlayer: Bool = false, signatureTimestamp: Int? = nil,
                        visitor: String? = nil) throws -> URLRequest {
        let isVision = visitor != nil
        let name = isVision ? "VISIONOS" : media ? "IOS" : (tv || tvPlayer) ? "TVHTML5" : "WEB"
        let version = isVision
            ? Self.visionVersion
            : media ? Self.version : tvPlayer ? Self.tvPlayerVersion : tv ? Self.tvVersion : "2.20260907.06.00"
        let ua = isVision
            ? Self.visionAgent
            : media ? Self.agent : tvPlayer ? Self.tvPlayerAgent : tv ? Self.tvAgent : "Mozilla/5.0"
        var client: JSON = [
            "clientName": name, "clientVersion": version, "hl": prefs.language, "gl": prefs.region, "userAgent": ua,
        ]
        if isVision {
            client.merge([
                "clientScreen": "WATCH", "deviceMake": "Apple", "deviceModel": Self.visionDevice,
                "osName": Self.visionName, "osVersion": Self.visionOS,
            ]) { $1 }
            if let visitor { client["visitorData"] = visitor }
        } else if media {
            client.merge([
                "deviceModel": Self.device, "deviceMake": "Apple", "osVersion": Self.os, "osName": "iPhone",
            ]) { $1 }
        } else if tvPlayer {
            client.merge([
                "clientScreen": "WATCH", "acceptLanguage": prefs.language, "acceptRegion": prefs.region,
            ]) { $1 }
        } else if tv {
            client["tvAppInfo"] = ["appQuality": "TV_APP_QUALITY_FULL_ANIMATION", "zylonLeftNav": true] as JSON
        }
        var body = params
        if tvPlayer {
            body["racyCheckOk"] = true
            body["contentCheckOk"] = true
            body["context"] = [
                "client": client,
                "user": ["enableSafetyMode": false, "lockedSafetyMode": false],
            ] as JSON
            if let signatureTimestamp, signatureTimestamp > 0 {
                body["playbackContext"] = [
                    "contentPlaybackContext": [
                        "html5Preference": "HTML5_PREF_WANTS",
                        "lactMilliseconds": 60_000,
                        "isInlinePlaybackNoAd": true,
                        "signatureTimestamp": signatureTimestamp,
                    ],
                    "devicePlaybackCapabilities": [
                        "supportsVp9Encoding": true,
                        "supportXhr": false,
                    ],
                ] as JSON
            }
        } else {
            body["context"] = ["client": client]
        }
        var req = try Transport.request(
            "https://www.youtube.com/youtubei/v1/" + route + "?prettyPrint=false",
            body: body, agent: ua)
        if isVision {
            req.setValue("101", forHTTPHeaderField: "X-Youtube-Client-Name")
            req.setValue(Self.visionVersion, forHTTPHeaderField: "X-Youtube-Client-Version")
            if let visitor { req.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        } else if tv || tvPlayer {
            req.setValue("7", forHTTPHeaderField: "X-Youtube-Client-Name")
            req.setValue(version, forHTTPHeaderField: "X-Youtube-Client-Version")
            req.setValue("https://www.youtube.com/tv", forHTTPHeaderField: "Referer")
        }
        return req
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

    func player(_ id: String, live: Bool = false, diagnostics: PlaybackDiagnostics? = nil) async throws -> Movie {
        if live {
            let candidate = try await livePlayer(id)
            if candidate.live { return candidate }
            // A scheduled stream may have become a replay since the shelf
            // loaded. Discard the live lookup, including its media URLs.
            try Task.checkCancellation()
        }
        let root = try await playbackAccount.load(.player, videoID: id, owner: owner, prefs: prefs,
                                                   diagnostics: diagnostics)
        let movie = try Movie(root, userAgent: Self.tvPlayerAgent, playbackOwner: owner)
        guard movie.details.str("videoId") == id else { throw VerbaError("播放服务返回的视频不匹配。") }
        return movie
    }

    private func livePlayer(_ id: String) async throws -> Movie {
        let params: JSON = ["videoId": id, "contentCheckOk": true, "racyCheckOk": true]
        if let visitor = try? await VisitorTokenStore.shared.token(language: prefs.language, region: prefs.region) {
            if let root = try? await post("player", params, visionVisitor: visitor),
                let movie = try? Movie(root, userAgent: Self.visionAgent),
                movie.direct(height: 0) != nil || movie.hasDirectAdaptive || !movie.highDefinition.heights.isEmpty
            {
                return movie
            }
            await VisitorTokenStore.shared.invalidate()
            if let fresh = try? await VisitorTokenStore.shared.token(language: prefs.language, region: prefs.region),
                let root = try? await post("player", params, visionVisitor: fresh),
                let movie = try? Movie(root, userAgent: Self.visionAgent),
                movie.direct(height: 0) != nil || movie.hasDirectAdaptive || !movie.highDefinition.heights.isEmpty
            {
                return movie
            }
        }
        let root = try await post("player", ["videoId": id], media: true)
        return try Movie(root, userAgent: Self.agent)
    }
    func next(_ id: String, continuation: String? = nil, live: Bool = false) async throws -> JSON {
        if !live {
            return try await playbackAccount.load(.next, videoID: id, owner: owner, prefs: prefs,
                                                  continuation: continuation)
        }
        return try await post("next", continuation.map { ["continuation": $0] } ?? ["videoId": id])
    }
    func watchNext(_ id: String, live: Bool = false) async throws -> (related: [Clip], chapters: [Chapter]) {
        let root = try await next(id, live: live)
        let active = root.path("currentVideoEndpoint", "watchEndpoint").str("videoId")
        let chapters = active.isEmpty || active == id ? ChapterMetadata.chapters(in: root, duration: 0) : []
        let items = FeedParser.parse(root, title: "相关推荐", filter: .video).items
            .filter { $0.id != id }
        return (items, chapters)
    }
    func comments(_ id: String, continuation: String? = nil, live: Bool = false) async throws -> (lines: [String], next: String?) {
        let token: String
        if let continuation {
            token = continuation
        } else {
            let root = try await next(id, live: live)
            let panels = FeedParser.objects(root, named: "itemSectionRenderer")
            let section = panels.first {
                $0.str("sectionIdentifier") == "comment-item-section" || $0.str("targetId").contains("comments")
            }
            guard let start = FeedParser.objects(section ?? [:], named: "continuationCommand").first?.str("token")
            else { return ([], nil) }
            token = start
        }
        let response = try await next(id, continuation: token, live: live)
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
