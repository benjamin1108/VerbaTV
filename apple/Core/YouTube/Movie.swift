import Foundation
#if os(iOS) || os(tvOS)
import VideoToolbox
#endif

/// Resolve a single route from the current playable response before sending media
/// requests. No source switching on a denial or when a later fragment is missing.
struct Movie {
    enum Route { case hls, progressive, indexed, sabr, unavailable }
    enum ManifestAvailability { case absent, rejected, available }
    let manifestAvailability: ManifestAvailability
    let route: Route
    let highDefinition: HighDefinition
    let userAgent: String
    private let playbackOwner: String
    let accountConfirmed: Bool
    var playbackClient: StreamRequest.PlaybackClient {
        if playbackOwner != "guest" { return .tvAccount }
        return userAgent == YouTube.visionAgent ? .appleDirect : .ios
    }
    let directFormats: [MediaTrack]
    var hasDirectAdaptive: Bool {
        !live && directFormats.contains { !$0.isAudio } && directFormats.contains { $0.isAudio }
    }
    let details: JSON
    let captions: [JSON]
    let formats: [MediaTrack]
    private let hls: URL?
    private let muxed: [Progressive]
    let remote: URL?
    private let config: Data?
    var live: Bool { details["isLive"] as? Bool == true }
    var heights: [Int] {
        if hasDirectAdaptive, route == .hls || route == .unavailable { return Array(Set(directFormats.map(\.height).filter { $0 > 0 })).sorted(by: >) }
        let values = route == .progressive ? muxed.map(\.height) : formats.map(\.height)
        return Array(Set(values.filter { $0 > 0 })).sorted(by: >)
    }
    var tracks: [MediaTrack] { formats.filter(\.isAudio).sorted { $0.rate > $1.rate } }

    private struct Progressive {
        let url: URL
        let height: Int
        let rate: Int
        let codec: String
        let width: Int
        let fps: Int
        init?(_ row: JSON) {
            let mime = row.str("mimeType")
            guard mime.hasPrefix("video/mp4;"), mime.contains("avc1."), mime.contains("mp4a."),
                  let direct = IndexedMedia.seekableFileURL(row.str("url")),
                  (0...16_384).contains(row.num("height")) else { return nil }
            url = direct
            height = row.num("height")
            rate = max(0, min(1_000_000_000, row.num("bitrate")))
            codec = mime.components(separatedBy: "\"").dropFirst().first?.components(separatedBy: ",").first ?? ""
            width = max(0,min(16384,row.num("width")))
            fps = max(0,min(240,row.num("fps")))
        }
    }

    init(_ root: JSON, userAgent: String = YouTube.agent, playbackOwner: String = "guest") throws {
        self.playbackOwner = playbackOwner
        accountConfirmed = playbackOwner != "guest" && PlaybackAccount.recognized(root) == true
        self.userAgent = userAgent
        let status = root.object("playabilityStatus")
        guard status.str("status") == "OK" else {
            throw VerbaError(status.str("reason").isEmpty ? "此视频当前无法播放。" : status.str("reason"))
        }
        details = root.object("videoDetails")
        captions = root.path("captions", "playerCaptionsTracklistRenderer").rows("captionTracks")
        let data = root.object("streamingData")
        let activeLive = details["isLive"] as? Bool == true
        highDefinition = HighDefinition(activeLive ? [] : data.rows("adaptiveFormats"))
        let all = data.rows("adaptiveFormats").filter(IndexedMedia.isClear).compactMap(MediaTrack.init)
        directFormats = all.filter { $0.directURL.flatMap { IndexedMedia.seekableFileURL($0.absoluteString) } != nil }
        let adaptive = all.filter(\.isSABRCompatible)
        let indexed = adaptive.filter { $0.indexed != nil }
        let manifest = data.str("hlsManifestUrl")
        hls = IndexedMedia.mediaURL(manifest)
        manifestAvailability = hls != nil ? .available : manifest.isEmpty ? .absent : .rejected
        muxed = data.rows("formats").filter(IndexedMedia.isClear).compactMap(Progressive.init).sorted {
            $0.height == $1.height ? $0.rate > $1.rate : $0.height > $1.height
        }
        remote = IndexedMedia.mediaURL(data.str("serverAbrStreamingUrl"))
        var encoded = root.path("playerConfig", "mediaCommonConfig", "mediaUstreamerRequestConfig").str(
            "videoPlaybackUstreamerConfig")
        encoded = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        config = Data(base64Encoded: encoded)
        if !activeLive && Self.paired(indexed) {
            route = .indexed
            formats = indexed
        } else if hls != nil {
            route = .hls
            formats = []
        } else if !activeLive, remote != nil, config?.isEmpty == false, Self.paired(adaptive) {
            route = .sabr
            formats = adaptive
        } else {
            route = !activeLive && !muxed.isEmpty ? .progressive : .unavailable
            formats = route == .unavailable && !activeLive ? adaptive : []
        }
    }

    private static func paired(_ tracks: [MediaTrack]) -> Bool {
        tracks.contains(where: \.isAudio) && tracks.contains { !$0.isAudio }
    }

    enum Source {
        case live(URL)
        case file(DirectMediaPair, [Int], [String], String?)
        case playlist(URL)
        case segmented
    }

    /// AVPlayer is reserved for live playback. Never send a video-only adaptive
    /// URL to MPV when its companion audio is absent.
    func source(height: Int, audio: String?) throws -> Source {
        if live {
            guard let hls else { throw StreamFault.live }
            return .live(hls)
        }
        let directHeights = hasDirectAdaptive ? directFormats.filter { !$0.isAudio }.map(\.height) : []
        let choices = Array(Set(directHeights + highDefinition.heights)).sorted(by: >)
        let pair = hasDirectAdaptive ? directPair(height: height, audio: audio) : nil
        let selected = choices.first { height <= 0 || $0 <= height } ?? choices.last
        if let pair, let sound = pair.audio, selected == pair.height {
            let audios = directFormats.filter(\.isAudio)
            return .file(pair, choices, Array(Set(audios.map(\.language))).sorted(),
                         audios.first(where: { $0.directURL == sound })?.language)
        }
        if let hd = highDefinition.select(limit: selected ?? height, language: audio, nativeHeights: []),
           selected == hd.video.height {
            let video = hd.video
            let pair = DirectMediaPair(video: video.file.url, audio: hd.audio.file.url, userAgent: userAgent,
                height: video.height, hdr: video.hdr, bitrate: video.bitrate, codec: video.codec == "VP9" ? "vp9" : "av01",
                fps: video.fps)
            return .file(pair, choices, highDefinition.languages, hd.audio.name)
        }
        switch route {
        case .hls:
            if let hls { return .playlist(hls) }
        case .progressive:
            if let url = direct(height: height), let row = muxed.first(where: { $0.url == url }) {
                let item = DirectMediaPair(video: url, audio: nil, userAgent: userAgent, height: row.height,
                    hdr: false, width: row.width, bitrate: row.rate, codec: row.codec, fps: row.fps)
                return .file(item, heights, [], nil)
            }
        case .indexed, .sabr: return .segmented
        case .unavailable: break
        }
        throw StreamFault.missing
    }

    func direct(height: Int) -> URL? {
        if route == .hls { return hls }
        guard route == .progressive else { return nil }
        return (muxed.first { $0.height <= (height > 0 ? height : 1080) } ?? muxed.last)?.url
    }

    /// Check the same identity before exposing *any* signed VOD route,
    /// including direct MPV and HLS. A live listing alone is not a grant.
    func authorized(for service: YouTube) -> Bool {
        !live && accountConfirmed && !playbackOwner.isEmpty && playbackOwner != "guest" && service.owner == playbackOwner
    }

    func requireAccount(_ service: YouTube, videoID: String) throws {
        guard authorized(for: service), !videoID.isEmpty, details.str("videoId") == videoID else {
            throw VerbaError("无法确认当前账号的视频授权，请重新打开视频。")
        }
    }

    /// Only an ordinary read through this playback's original service may
    /// supply a fresh configuration. No device, profile, or transport changes.
    func renewal(for spec: StreamRequest, service: YouTube) -> PlaybackRenewal? {
        let id = details.str("videoId")
        let duration = details.str("lengthSeconds")
        guard authorized(for: service), route == .sabr, !id.isEmpty, (Int(duration) ?? 0) > 0,
              spec.client == playbackClient else { return nil }
        return PlaybackRenewal {
            let updated = try await service.player(id)
            try updated.requireAccount(service, videoID: id)
            return updated.compatibleSession(videoID: id, duration: duration, spec: spec)
        }
    }

    func compatibleSession(videoID: String, duration: String, spec: StreamRequest) -> PlaybackRenewal.Session? {
        guard route == .sabr, !live, playbackClient == spec.client, !videoID.isEmpty, details.str("videoId") == videoID,
              details.str("lengthSeconds") == duration, let remote, let config, !config.isEmpty else { return nil }
        for previous in [spec.video, spec.audio] {
            guard formats.contains(where: {
                $0.format == previous.format && $0.audioID == previous.audioID &&
                    $0.codec == previous.codec && $0.height == previous.height
            }) else { return nil }
        }
        return .init(endpoint: remote, configuration: config,
                     videoFormats: Set(formats.filter { !$0.isAudio }.map(\.format)))
    }

    func stream(height: Int, audio: String?, diagnostics: PlaybackDiagnostics? = nil,
                service: YouTube? = nil, fetch: SegmentStore.Fetch? = nil) throws -> LocalStream {
        guard !live else { throw StreamFault.live }
        if playbackOwner != "guest" {
            guard let service else { throw VerbaError("无法确认当前播放账号。") }
            try requireAccount(service, videoID: details.str("videoId"))
        }
        let cap = height == 0 ? 1080 : height
        let selected = heights.first { $0 <= cap } ?? heights.last
        guard let selected,
              let video = formats.filter({ $0.height == selected }).max(by: { $0.rate < $1.rate }),
              let sound = tracks.first(where: { $0.language == audio }) ?? tracks.first(where: \.preferred) ?? tracks.first,
              sound.itag != video.itag else { throw StreamFault.missing }
        let spec = StreamRequest(video: video, audio: sound, config: config ?? Data(), client: playbackClient)
        if route == .indexed, let image = video.indexed, let track = sound.indexed {
            return try LocalStream(SegmentStore(spec: spec, indexedVideo: image, indexedAudio: track, diagnostics: diagnostics))
        }
        guard route == .sabr, let remote, !spec.config.isEmpty else { throw StreamFault.missing }
        let refresh = service.flatMap { renewal(for: spec, service: $0) }
        return try LocalStream(SegmentStore(spec: spec, url: remote.absoluteString,
                                            diagnostics: diagnostics, renewal: refresh, fetch: fetch))
    }
    func directPair(height: Int, audio: String?,
                    accelerated: (MediaTrack) -> Bool = Movie.accelerated) -> DirectMediaPair? {
        guard !live else { return nil }
        let directVideos = directFormats.filter { !$0.isAudio && $0.directURL != nil }
        let directAudios = directFormats.filter { $0.isAudio && $0.directURL != nil }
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
    static let registerVP9: Void = {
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

}
