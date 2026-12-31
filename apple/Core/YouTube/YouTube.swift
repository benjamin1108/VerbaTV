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
    static let visionVersion = "1.02"
    static let visionAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    let prefs: Preferences
    let owner: String
    init(prefs: Preferences = Preferences(), owner: String = "guest") {
        self.prefs = prefs
        self.owner = owner
    }

    func post(_ route: String, _ params: JSON, media: Bool = false, tv: Bool = false, visionVisitor: String? = nil)
        async throws -> JSON
    {
        let isVision = visionVisitor != nil
        let name = isVision ? "VISIONOS" : media ? "IOS" : tv ? "TVHTML5" : "WEB"
        let version = isVision ? Self.visionVersion : media ? Self.version : tv ? "7.20260901.15.00" : "2.20260907.06.00"
        let ua = isVision ? Self.visionAgent : media ? Self.agent : tv ? "Mozilla/5.0 Cobalt/25.lts.30.1034943-gold" : "Mozilla/5.0"
        var client: JSON = [
            "clientName": name, "clientVersion": version, "hl": prefs.language, "gl": prefs.region, "userAgent": ua,
        ]
        if let visionVisitor {
            client.merge([
                "clientScreen": "WATCH", "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
                "osName": "visionOS", "osVersion": "26.5.23O471", "visitorData": visionVisitor,
            ]) { $1 }
        } else if media {
            client.merge([
                "deviceModel": Self.device, "deviceMake": "Apple", "osVersion": Self.os, "osName": "iPhone",
            ]) { $1 }
        } else if tv {
            client["tvAppInfo"] = ["appQuality": "TV_APP_QUALITY_FULL_ANIMATION", "zylonLeftNav": true] as JSON
        }
        var body = params
        body["context"] = ["client": client]
        var req = try Transport.request(
            "https://www.youtube.com/youtubei/v1/" + route + "?prettyPrint=false",
            body: body, agent: ua)
        if let visionVisitor {
            req.setValue("101", forHTTPHeaderField: "X-Youtube-Client-Name")
            req.setValue(Self.visionVersion, forHTTPHeaderField: "X-Youtube-Client-Version")
            req.setValue(visionVisitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        let root = try await Transport.fetch(req).json
        guard !root.isEmpty else { throw VerbaError("无法读取 YouTube 响应。") }
        return root
    }

    func feed(_ page: String, query: String, token: String? = nil, searchParams: String? = nil,
              context: HomeFeed? = nil, preview: (@Sendable (Feed) async -> Void)? = nil) async throws -> Feed {
        let home = context ?? HomeFeed(sources: .live(self))
        let result: Feed
        if page == "home" {
            #if os(tvOS)
            // The remote's guest screen deliberately focuses Search when YouTube
            // returns no Home feed. Keep this entry point and its focus order.
            if owner == "guest" {
                result = try await publicRows(id: "FEwhat_to_watch", name: "推荐", tv: true)
            } else {
                result = try await home.load(preview: preview)
            }
            #else
            result = try await home.load(preview: preview)
            #endif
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
        let params: JSON = ["videoId": id, "contentCheckOk": true, "racyCheckOk": true]
        if let visitor = try? await VisitorTokenStore.shared.token(language: prefs.language, region: prefs.region) {
            if let root = try? await post("player", params, visionVisitor: visitor),
                let movie = try? Movie(root, userAgent: Self.visionAgent),
                movie.direct != nil || movie.hasDirectAdaptive
            {
                return movie
            }
            await VisitorTokenStore.shared.invalidate()
            if let fresh = try? await VisitorTokenStore.shared.token(language: prefs.language, region: prefs.region),
                let root = try? await post("player", params, visionVisitor: fresh),
                let movie = try? Movie(root, userAgent: Self.visionAgent),
                movie.direct != nil || movie.hasDirectAdaptive
            {
                return movie
            }
        }
        let root = try await post("player", ["videoId": id], media: true)
        return try Movie(root, userAgent: Self.agent)
    }
    func related(_ id: String) async throws -> [Clip] {
        let root = try await post("next", ["videoId": id])
        let items = FeedParser.parse(root, title: "相关推荐", filter: .video).items
            .filter { $0.id != id }
        return items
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

struct Movie {
    var direct: URL?
    let userAgent: String
    let details: JSON
    let captions: [JSON]
    let formats: [MediaTrack]
    let remote: String
    let config: Data?
    var live: Bool { details["isLive"] as? Bool == true }
    var heights: [Int] { Array(Set(formats.map(\.height).filter { $0 > 0 })).sorted(by: >) }
    var tracks: [MediaTrack] { formats.filter(\.isAudio).sorted { $0.rate > $1.rate } }
    var hasDirectAdaptive: Bool {
        formats.contains { !$0.isAudio && $0.directURL != nil } && tracks.contains { $0.directURL != nil }
    }

    init(_ root: JSON, userAgent: String = YouTube.agent) throws {
        self.userAgent = userAgent
        let status = root.object("playabilityStatus")
        guard status.str("status") == "OK" else {
            throw VerbaError(status.str("reason").isEmpty ? "此视频当前无法播放。" : status.str("reason"))
        }
        details = root.object("videoDetails")
        captions = root.path("captions", "playerCaptionsTracklistRenderer").rows("captionTracks")
        let data = root.object("streamingData")
        formats = data.rows("adaptiveFormats").compactMap(MediaTrack.init)
        let hls = data.str("hlsManifestUrl")
        let src =
            hls.isEmpty ? data.rows("formats").first { $0.str("mimeType").hasPrefix("video/mp4") }?.str("url") : hls
        if let src, let url = URL(string: src), url.scheme == "https",
            url.host?.hasSuffix(".googlevideo.com") == true || url.host?.hasSuffix(".youtube.com") == true
        {
            direct = url
        }
        remote = data.str("serverAbrStreamingUrl")
        var encoded = root.path("playerConfig", "mediaCommonConfig", "mediaUstreamerRequestConfig").str(
            "videoPlaybackUstreamerConfig")
        encoded = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        config = Data(base64Encoded: encoded)
    }

    func directPair(height: Int, audio: String?,
                    accelerated: (MediaTrack) -> Bool = Movie.accelerated) -> DirectMediaPair? {
        guard !live else { return nil }
        let directVideos = formats.filter { !$0.isAudio && $0.directURL != nil }
        let directAudios = tracks.filter { $0.directURL != nil }
        guard !directVideos.isEmpty else { return nil }
        let availableHeights = Array(Set(directVideos.map(\.height).filter { $0 > 0 })).sorted(by: >)
        let cap = height == 0 ? (availableHeights.first ?? 2160) : height
        guard let selectedHeight = availableHeights.first(where: { $0 <= cap }) ?? availableHeights.last else {
            return nil
        }
        // Keep the selected resolution. Prefer codecs the actual device can
        // accelerate, then use the existing HDR, frame rate and bitrate ranking.
        let candidates = directVideos.filter { $0.height == selectedHeight }
        #if os(tvOS) && !targetEnvironment(simulator)
        // Registration is per process. Do this before ranking and before MPV
        // opens a single-candidate stream (max never invokes its comparator then).
        if candidates.contains(where: { $0.videoCodec == .vp9 }) { _ = Self.registerVP9 }
        #endif
        let chosenVideo = candidates.max { lhs, rhs in
            let leftHW = accelerated(lhs)
            let rightHW = accelerated(rhs)
            if leftHW != rightHW { return !leftHW }
            if selectedHeight > 1080 && lhs.hdr != rhs.hdr { return !lhs.hdr }
            let lScore = Self.videoCodecRank(lhs, targetHeight: selectedHeight)
            let rScore = Self.videoCodecRank(rhs, targetHeight: selectedHeight)
            if lScore != rScore { return lScore < rScore }
            if lhs.fps != rhs.fps { return lhs.fps < rhs.fps }
            return lhs.rate < rhs.rate
        }
        guard let video = chosenVideo, let videoURL = video.directURL else { return nil }
        let languageAudios = directAudios.filter { audio != nil ? $0.language == audio : $0.preferred }
        let pool = languageAudios.isEmpty ? directAudios : languageAudios
        let chosenAudio = pool.max { lhs, rhs in
            let lM4a = lhs.codec.hasPrefix("mp4a.") ? 1 : 0
            let rM4a = rhs.codec.hasPrefix("mp4a.") ? 1 : 0
            if lM4a != rM4a { return lM4a < rM4a }
            return lhs.rate < rhs.rate
        }
        return DirectMediaPair(
            video: videoURL,
            audio: chosenAudio?.directURL,
            userAgent: userAgent,
            height: video.height,
            hdr: video.hdr,
            width: video.width, bitrate: video.rate, codec: video.codec, fps: video.fps
        )
    }

    #if os(tvOS) && !targetEnvironment(simulator)
    private static let registerVP9: Void = {
        if #available(tvOS 26.2, *) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        }
    }()
    #endif

    private static func accelerated(_ track: MediaTrack) -> Bool {
        #if (os(iOS) || os(tvOS)) && !targetEnvironment(simulator)
        switch track.videoCodec {
        case .h264: return VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
        case .hevc: return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        case .vp9: return VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
        case .av1: return VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        case nil: return false
        }
        #else
        return false
        #endif
    }

    private static func videoCodecRank(_ track: MediaTrack, targetHeight: Int) -> Int {
        if targetHeight > 1080 {
            if track.codec == "vp9.2" { return 4 }
            if track.videoCodec == .vp9 || track.videoCodec == .hevc { return 3 }
            if track.videoCodec == .h264 { return 2 }
            return 1
        } else {
            if track.videoCodec == .h264 { return 4 }
            if track.codec == "vp9.2" { return 3 }
            if track.videoCodec == .vp9 || track.videoCodec == .hevc { return 2 }
            return 1
        }
    }

    func stream(height: Int, audio: String?) throws -> LocalStream {
        guard !live else { throw StreamFault.live }
        let sabrFormats = formats.filter { !$0.isAudio && $0.isSABRCompatible }
        let sabrAudios = tracks.filter(\.isSABRCompatible)
        let sabrHeights = Array(Set(sabrFormats.map(\.height).filter { $0 > 0 })).sorted(by: >)
        let cap = height == 0 ? 1080 : min(1080, height)
        let selected = sabrHeights.first { $0 <= cap } ?? sabrHeights.last
        guard let config, !config.isEmpty, !remote.isEmpty, let selected,
            let video = sabrFormats.filter({ $0.height == selected }).max(by: { $0.rate < $1.rate }),
            let sound = sabrAudios.first(where: { $0.language == audio }) ?? sabrAudios.first(where: \.preferred)
                ?? sabrAudios.first
        else {
            throw StreamFault.missing
        }
        return try LocalStream(
            SegmentStore(spec: StreamRequest(video: video, audio: sound, config: config), url: remote))
    }
}
