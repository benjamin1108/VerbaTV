import Foundation

/// Resolve a single route from the current playable response before sending media
/// requests. No source switching on a denial or when a later fragment is missing.
struct Movie {
    enum Route { case hls, progressive, indexed, sabr, unavailable }
    enum ManifestAvailability { case absent, rejected, available }
    let manifestAvailability: ManifestAvailability
    let route: Route
    let highDefinition: HighDefinition
    let details: JSON
    let captions: [JSON]
    let formats: [MediaTrack]
    private let hls: URL?
    private let muxed: [Progressive]
    private let remote: URL?
    private let config: Data?
    var live: Bool { details["isLive"] as? Bool == true }
    var heights: [Int] {
        let values = route == .progressive ? muxed.map(\.height) : formats.map(\.height)
        return Array(Set(values.filter { $0 > 0 })).sorted(by: >)
    }
    var tracks: [MediaTrack] { formats.filter(\.isAudio).sorted { $0.rate > $1.rate } }

    private struct Progressive {
        let url: URL
        let height: Int
        let rate: Int
        init?(_ row: JSON) {
            let mime = row.str("mimeType")
            guard mime.hasPrefix("video/mp4;"), mime.contains("avc1."), mime.contains("mp4a."),
                  let direct = IndexedMedia.seekableFileURL(row.str("url")),
                  (0...16_384).contains(row.num("height")) else { return nil }
            url = direct
            height = row.num("height")
            rate = row.num("bitrate")
        }
    }

    init(_ root: JSON) throws {
        let status = root.object("playabilityStatus")
        guard status.str("status") == "OK" else {
            throw VerbaError(status.str("reason").isEmpty ? "此视频当前无法播放。" : status.str("reason"))
        }
        details = root.object("videoDetails")
        captions = root.path("captions", "playerCaptionsTracklistRenderer").rows("captionTracks")
        let data = root.object("streamingData")
        let activeLive = details["isLive"] as? Bool == true
        highDefinition = HighDefinition(activeLive ? [] : data.rows("adaptiveFormats"))
        let adaptive = data.rows("adaptiveFormats").filter(IndexedMedia.isClear).compactMap(MediaTrack.init)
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
            formats = []
        }
    }

    private static func paired(_ tracks: [MediaTrack]) -> Bool {
        tracks.contains(where: \.isAudio) && tracks.contains { !$0.isAudio }
    }

    func direct(height: Int) -> URL? {
        if route == .hls { return hls }
        guard route == .progressive else { return nil }
        return (muxed.first { $0.height <= (height > 0 ? height : 1080) } ?? muxed.last)?.url
    }

    /// Only an ordinary read through this playback's original service may
    /// supply a fresh configuration. No device, profile, or transport changes.
    func renewal(for spec: StreamRequest, service: YouTube) -> PlaybackRenewal? {
        let id = details.str("videoId")
        let duration = details.str("lengthSeconds")
        guard route == .sabr, !live, !id.isEmpty, (Int(duration) ?? 0) > 0 else { return nil }
        return PlaybackRenewal {
            let updated = try await service.player(id)
            return updated.compatibleSession(videoID: id, duration: duration, spec: spec)
        }
    }

    func compatibleSession(videoID: String, duration: String, spec: StreamRequest) -> PlaybackRenewal.Session? {
        guard route == .sabr, !live, !videoID.isEmpty, details.str("videoId") == videoID,
              details.str("lengthSeconds") == duration, let remote, let config, !config.isEmpty else { return nil }
        for previous in [spec.video, spec.audio] {
            guard formats.contains(where: {
                $0.format == previous.format && $0.audioID == previous.audioID &&
                    $0.codec == previous.codec && $0.height == previous.height
            }) else { return nil }
        }
        return .init(endpoint: remote, configuration: config)
    }

    func stream(height: Int, audio: String?, diagnostics: PlaybackDiagnostics? = nil,
                service: YouTube? = nil) throws -> LocalStream {
        guard !live else { throw StreamFault.live }
        let cap = height == 0 ? 1080 : height
        let selected = heights.first { $0 <= cap } ?? heights.last
        guard let selected,
              let video = formats.filter({ $0.height == selected }).max(by: { $0.rate < $1.rate }),
              let sound = tracks.first(where: { $0.language == audio }) ?? tracks.first(where: \.preferred) ?? tracks.first,
              sound.itag != video.itag else { throw StreamFault.missing }
        let spec = StreamRequest(video: video, audio: sound, config: config ?? Data())
        if route == .indexed, let image = video.indexed, let track = sound.indexed {
            return try LocalStream(SegmentStore(spec: spec, indexedVideo: image, indexedAudio: track, diagnostics: diagnostics))
        }
        guard route == .sabr, let remote, !spec.config.isEmpty else { throw StreamFault.missing }
        let refresh = service.flatMap { renewal(for: spec, service: $0) }
        return try LocalStream(SegmentStore(spec: spec, url: remote.absoluteString,
                                            diagnostics: diagnostics, renewal: refresh))
    }
}
