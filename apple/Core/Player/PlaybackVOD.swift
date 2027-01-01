#if canImport(Libmpv) && (os(iOS) || os(tvOS))
import Foundation

extension Playback {
    /// All VOD sources converge here. Only the delivery method differs.
    func startVOD(_ source: Movie.Source, media: Movie, resume: Double, session: UUID,
                  service: YouTube, playlistFetch: IndexedMedia.Fetch? = nil,
                  segmentFetch: SegmentStore.Fetch? = nil) async throws {
        let concurrency = preferences.videoConcurrency
        let pair: DirectMediaPair
        let provider: any MPVRelay
        let choices: [Int]
        let languages: [String]
        let language: String?
        var videoTag: Int?
        var audioTag: Int?
        switch source {
        case .live: throw StreamFault.live
        case let .file(file, heights, tracks, sound):
            let bridge = try DirectStreamRelay(video: file.video, audio: file.audio, userAgent: file.userAgent,
                                               bitrate: file.bitrate, concurrency: concurrency)
            provider = bridge
            let local = try await bridge.start(prepareTracks: true)
            pair = DirectMediaPair(video: local.video, audio: local.audio, userAgent: file.userAgent,
                height: file.height, hdr: file.hdr, width: file.width, bitrate: file.bitrate, codec: file.codec, fps: file.fps)
            choices = heights
            languages = tracks
            language = sound
            videoTag = media.directFormats.first { $0.directURL == file.video }?.itag
            audioTag = file.audio.flatMap { url in media.directFormats.first { $0.directURL == url }?.itag }
            diagnostics.record(file.audio == nil ? .direct : .hdPair)
        case .playlist(let url):
            let bridge = try await VODHLSRelay(url: url, agent: media.userAgent, height: preferences.quality,
                                              language: selectedAudio, concurrency: concurrency, fetch: playlistFetch)
            provider = bridge
            pair = try await bridge.start()
            choices = bridge.heights
            languages = bridge.languages
            language = bridge.selected?.name
            diagnostics.record(.vodHLS)
        case .segmented:
            diagnostics.record(media.route == .indexed ? .indexed : .sabr)
            let server = try media.stream(height: preferences.quality, audio: selectedAudio, diagnostics: diagnostics,
                                          service: service, fetch: segmentFetch)
            let spec = server.store.spec
            #if os(tvOS)
            // A denial during preparation precedes the first MPV frame.
            // Preserve the selected tracks without retaining any addresses.
            tvTracks = TVMediaTracks(spec: spec)
            #endif
            await server.store.setPlaybackRate(preferences.speed)
            await server.store.configureConcurrency(concurrency)
            provider = server
            let url: URL
            do { url = try await server.start(resume: resume) }
            catch { server.stop(); throw error }
            guard session == generation, !Task.isCancelled else { server.stop(); throw CancellationError() }
            stream = server
            pair = Self.streamPair(spec, url: url)
            choices = media.heights
            languages = Array(Set(media.tracks.map(\.language))).sorted()
            language = spec.audio.language
            videoTag = spec.video.itag
            audioTag = spec.audio.itag
        }
        guard session == generation, !Task.isCancelled else { provider.stop(); throw CancellationError() }
        relay = provider
        qualities = choices
        audio = languages
        currentLanguage = language
        #if os(tvOS)
        tvAudioLanguage = language
        tvTracks = TVMediaTracks(pair: pair, videoItag: videoTag, audioItag: audioTag)
        #endif
        stats = PlaybackStats(pair)
        lastStatsTime = ProcessInfo.processInfo.systemUptime
        try attachMPV(pair)
    }

    static func streamPair(_ spec: StreamRequest, url: URL) -> DirectMediaPair {
        let track = spec.video
        return DirectMediaPair(video: url, audio: nil, userAgent: "", height: track.height, hdr: track.hdr,
            width: track.width, bitrate: track.rate, codec: track.codec, fps: track.fps)
    }
}
#endif
