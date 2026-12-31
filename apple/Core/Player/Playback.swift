import AVFoundation
import Combine
import Foundation
#if os(iOS) || os(tvOS)
import UIKit
#endif

@MainActor final class Playback: ObservableObject {
    let av = AVPlayer()
    #if canImport(Libmpv) && (os(iOS) || os(tvOS))
    @Published private(set) var mpv: MPVSession?
    private var relay: DirectStreamRelay?
    #if DEBUG && targetEnvironment(simulator)
    private(set) var lastRelaySample = RelaySample()
    var reviewSample: RelaySample { relay?.sample ?? RelaySample() }
    #endif
    private var bgTokens = [NSObjectProtocol]()
    #endif
    @Published private(set) var videoSize: CGSize = .zero
    @Published var isMuted: Bool = false {
        didSet {
            av.isMuted = isMuted
            #if canImport(Libmpv) && (os(iOS) || os(tvOS))
            mpv?.setMuted(isMuted)
            #endif
        }
    }
    var hasActiveSession: Bool {
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if mpv != nil { return true }
        #endif
        return av.currentItem != nil
    }
    let clip: Clip
    @Published var official = false
    private var officialEnded = false
    #if os(iOS)
    @Published private(set) var declinedChapter: Double?
    @Published private(set) var officialJump: ChapterNavigation.Request?
    private(set) var officialStart: Double?
    private var hdEnded = false
    @Published private(set) var hdPlayer: MPVPlayback?
    @Published private(set) var decodedSize = CGSize.zero
    @Published private(set) var decodedFormat = ""
    @Published private(set) var hdOffers = [Int]()
    @Published private(set) var muted = false
    var playerInfo: String {
        if hdPlayer != nil { return decodedFormat.isEmpty ? "MPV · 正在加载" : decodedFormat }
        let height = av.currentItem?.presentationSize.height ?? 0
        return (1...16_384).contains(height) ? "AVPlayer · \(Int(height))p" : "AVPlayer"
    }
    func toggleMute() {
        av.isMuted.toggle()
        muted = av.isMuted
        hdPlayer?.mute(av.isMuted)
    }
    private func closeHD() {
        hdPlayer?.stop()
        hdPlayer = nil
        hdEnded = false
        decodedSize = .zero
        decodedFormat = ""
    }
    #endif
    @Published var playing = false
    @Published var loading = true
    @Published var firstFrame = false {
        didSet {
            // The recommendation feed and its thumbnails must not compete
            // with the media manifest, audio or video for the first frame.
            if firstFrame && !oldValue && related.isEmpty && recommendations == nil { loadRelated() }
            if firstFrame && !oldValue { diagnostics.record(.firstFrame, position: position, buffered: buffered) }
        }
    }
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var buffered = 0.0
    @Published var progress: Double?
    @Published var source = ""
    @Published var translation = ""
    @Published var notice: String?
    @Published var error: String?
    @Published var related = [Clip]()
    @Published private(set) var loadingRelated = false
    @Published private(set) var relatedIssue: String?
    @Published var qualities = [Int]()
    @Published var description = ""
    @Published var chapters = [Chapter]()
    @Published var tracks = [String]()
    @Published var audio = [String]()
    var onEnd: (() -> Void)?
    var onProgress: (() -> Void)?
    var preferences: Preferences
    private var profile: Profile
    private var stream: LocalStream?
    private var movie: Movie?
    private var captionClock: CaptionClock?
    @Published private(set) var selectedTrack: String?
    @Published private(set) var selectedAudio: String?
    #if os(tvOS)
    private(set) var tvAudioLanguage: String?
    private(set) var tvFailureDetail = ""
    private var tvTracks: TVMediaTracks?
    #endif
    var activeAudio: String? {
        #if os(iOS)
        if let hdPlayer { return hdPlayer.selection.audio.name }
        #endif
        return selectedAudio ?? movie?.tracks.first(where: \.preferred)?.language ?? movie?.tracks.first?.language
    }
    private var prepare: Task<Void, Never>?
    private var recommendations: Task<Void, Never>?
    private var sponsorLookup: Task<Void, Never>?
    private var subtitleTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var chapterTask: Task<Void, Never>?
    private var navigation = ChapterNavigation()
    private var committingSeek = false
    private var endToken: NSObjectProtocol?
    private var segments: [SponsorSegment] = []
    private var skipEnd: Double?
    @Published private(set) var intended = true
    @Published var showDiagnostics = false
    @Published var showCaptionDebug = false {
        didSet { updateCaptionDebug() }
    }
    @Published private(set) var captionDebug = CaptionDebugInfo("AI 字幕", "加载中")
    @Published private(set) var stats = PlaybackStats()
    var qualitySummary: String { stats.quality }
    private var lastStatsTime = 0.0
    private var previousSample = RelaySample()
    private var pendingJump: PendingJump?
    private var startPosition = 0.0
    private var initialSeek = false
    private var started = Date()
    private var stall = Date()
    private var retries = 0
    private var generation = UUID()
    private let diagnostics = PlaybackDiagnostics()
    private var lastTransportState: AVPlayer.TimeControlStatus?
    private var structuredChapters = [Chapter]()
    private var service: YouTube { YouTube(prefs: preferences, owner: profile.owner) }

    init(clip: Clip, prefs: Preferences, profile: Profile) {
        self.clip = clip
        preferences = prefs
        self.profile = profile
        av.actionAtItemEnd = .pause
        #if targetEnvironment(simulator)
            // UI tests may open a clip repeatedly. Mute before attaching any item.
            if ProcessInfo.processInfo.environment["VERBA_UI_TEST_MUTE"] == "1" {
                av.isMuted = true
                return
            }
        #endif
        #if os(tvOS) || os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
    }

    func start(at resume: Double) {
        disconnect()
        official = false
        pendingJump = nil
        #if os(tvOS)
        tvAudioLanguage = nil
        tvFailureDetail = ""
        tvTracks = nil
        #endif
        stats = PlaybackStats()
        lastStatsTime = 0
        previousSample = RelaySample()
        buffered = 0
        videoSize = .zero
        progress = nil
        #if os(iOS)
        declinedChapter = nil
        officialStart = nil
        officialJump = nil
        hdOffers = []
        muted = av.isMuted
        #endif
        startPosition = resume
        initialSeek = resume > 0
        loading = true
        firstFrame = false
        error = nil
        started = Date()
        stall = started
        let session = generation
        let yt = service
        diagnostics.record(.request, signedIn: profile.owner != "guest", position: resume)
        lastTransportState = nil
        prepare = Task { [weak self] in
            guard let self else { return }
            do {
                let media = try await yt.player(clip.id)
                try Task.checkCancellation()
                diagnostics.record(.response)
                diagnostics.recordManifest(media.manifestAvailability)
                movie = media
                description = media.details.str("shortDescription")
                updateChapters()
                qualities = media.heights
                audio = Array(Set(media.tracks.map(\.language))).sorted()
                tracks = media.captions.compactMap(CaptionSource.init).map(\.name)
                loadCaptions()
                #if canImport(Libmpv) && (os(iOS) || os(tvOS))
                if media.hasDirectAdaptive, let pair = media.directPair(height: preferences.quality, audio: selectedAudio) {
                    qualities = Array(Set(media.directFormats.map(\.height).filter { $0 > 0 })).sorted(by: >)
                    audio = Array(Set(media.directFormats.filter(\.isAudio).map(\.language))).sorted()
                    let bridge = try DirectStreamRelay(
                        video: pair.video, audio: pair.audio, userAgent: pair.userAgent,
                        bitrate: pair.bitrate, concurrency: preferences.videoConcurrency)
                    let localURLs = try await bridge.start(prepareTracks: true)
                    try Task.checkCancellation()
                    guard session == generation else {
                        bridge.stop()
                        return
                    }
                    relay = bridge
                    stats = PlaybackStats(pair)
                    #if os(tvOS)
                    let audioTrack = pair.audio.flatMap { url in media.directFormats.first { $0.directURL == url } }
                    tvAudioLanguage = audioTrack?.language
                    tvTracks = TVMediaTracks(pair: pair, videoItag: media.directFormats.first { $0.directURL == pair.video }?.itag,
                                             audioItag: audioTrack?.itag)
                    #endif
                    lastStatsTime = ProcessInfo.processInfo.systemUptime
                    let relayedPair = DirectMediaPair(
                        video: localURLs.video,
                        audio: localURLs.audio,
                        userAgent: pair.userAgent,
                        height: pair.height,
                        hdr: pair.hdr, width: pair.width, bitrate: pair.bitrate, codec: pair.codec, fps: pair.fps
                    )
                    try attachMPV(relayedPair)
                    return
                }
                #endif
                #if os(iOS)
                hdOffers = media.highDefinition.heights
                qualities = Array(Set(qualities + hdOffers)).sorted(by: >)
                if let pair = media.highDefinition.select(limit: preferences.quality, language: selectedAudio,
                                                          nativeHeights: media.heights) {
                    audio = media.highDefinition.languages
                    startHD(pair, at: resume)
                    return
                }
                #endif
                let url: URL
                if let direct = media.direct(height: preferences.quality) {
                    diagnostics.record(media.route == .hls ? .nativeHLS : .direct)
                    url = direct
                } else {
                    diagnostics.record(media.route == .indexed ? .indexed : .sabr)
                    let server = try media.stream(height: preferences.quality, audio: selectedAudio,
                                                  diagnostics: diagnostics, service: yt)
                    stream = server
                    await server.store.setPlaybackRate(preferences.speed)
                    try Task.checkCancellation()
                    url = try await server.start(resume: resume)
                }
                try Task.checkCancellation()
                guard session == generation else { return }
                attach(url, live: media.live)
            } catch {
                guard !Task.isCancelled, session == generation else { return }
                failure(error)
            }
        }
        loadingRelated = related.isEmpty
        segments = []
        if yt.prefs.sponsorSkip {
            sponsorLookup = Task { [weak self, clip] in
                let markers = await SponsorSegment.fetch(clip.id)
                guard !Task.isCancelled, self?.generation == session else { return }
                self?.segments = markers
            }
        }
    }

    #if os(iOS)
    private func startHD(_ pair: HighDefinition.Pair, at resume: Double, fetch: IndexedMedia.Fetch? = nil) {
        let session = generation
        diagnostics.record(.hdPair, position: resume)
        hdPlayer = MPVPlayback(pair: pair, start: resume, speed: preferences.speed,
                               paused: !intended, muted: av.isMuted, fetch: fetch) { [weak self] event in
            guard let self, generation == session, hdPlayer != nil, !official, error == nil else { return }
            switch event {
            case .failed(let cause):
                failure(cause)
            case .ended:
                hdEnded = true
                intended = false
                playing = false
                loading = false
                onEnd?()
            case let .frame(time, length, reserve, running, width, height, fps, transfer, sound):
                guard sound, time.isFinite, time >= 0, time < 100_000_000 else { return }
                if let pending = navigation.pending {
                    guard abs(pending.target - time) < 1.25, navigation.finish(pending) else { return }
                    diagnostics.record(.seekApplied, position: time)
                    if pending.kind == .chapter || skipEnd.map({ time > $0 + 3 }) == true { skipEnd = nil }
                }
                if initialSeek {
                    guard abs(startPosition - time) < 1.25 else { return }
                    initialSeek = false
                }
                if !firstFrame || Int(decodedSize.height) != height || Int(decodedSize.width) != width {
                    decodedSize = CGSize(width: width, height: height)
                    let rate = fps > 0 ? String(fps) : ""
                    let hdr = ["pq", "hlg"].contains(transfer.lowercased()) ? " · HDR 源" : ""
                    decodedFormat = "MPV · \(pair.video.codec) · \(height)p\(rate)\(hdr)"
                }
                if !firstFrame { firstFrame = true }
                if length.isFinite && length > 0 && length < 100_000_000 { duration = length }
                position = time
                buffered = max(0, reserve)
                playing = running && intended
                loading = intended && !running
                renderCaptions()
                onProgress?()
                if preferences.sponsorSkip, playing, let mark = segments.first(where: {
                    time >= $0.start && time < $0.end
                }), mark.end != skipEnd {
                    skipEnd = mark.end
                    seek(mark.end)
                }
            }
        }
    }

    private func seekHD(_ target: Double, kind: ChapterNavigation.Kind) {
        guard let hdPlayer, firstFrame, error == nil, !initialSeek, target.isFinite else { return }
        let bounded = kind == .manual && duration > 0 ? min(target, max(0, duration - 0.1)) : target
        if hdEnded { start(at: bounded); return }
        guard let request = navigation.begin(bounded, from: position, duration: duration, kind: kind) else { return }
        diagnostics.record(.seek, position: request.target, buffered: buffered)
        loading = intended
        hdPlayer.seek(request.target)
    }
    #endif

    private func updateChapters() {
        guard let movie else { return }
        let length = Double(movie.details.str("lengthSeconds")) ?? 0
        let valid = structuredChapters.filter { length <= 0 || $0.time < length }
        chapters = valid.isEmpty ? Self.parseChapters(description, duration: length) : valid
    }

    func loadRelated() {
        recommendations?.cancel()
        loadingRelated = true
        relatedIssue = nil
        let session = generation
        let yt = service
        recommendations = Task { [weak self, clip] in
            do {
                let result = try await yt.watchNext(clip.id)
                guard let self, !Task.isCancelled, generation == session else { return }
                related = result.related
                if !result.chapters.isEmpty {
                    structuredChapters = result.chapters
                    updateChapters()
                }
                loadingRelated = false
            } catch {
                guard let self, !Task.isCancelled, generation == session else { return }
                relatedIssue = "暂时无法加载相关推荐。"
                loadingRelated = false
            }
        }
    }

    #if canImport(Libmpv) && (os(iOS) || os(tvOS))
    private func attachMPV(_ pair: DirectMediaPair) throws {
        let aspect = pair.width > 0 && pair.height > 0 ? CGFloat(pair.width) / CGFloat(pair.height) : 16.0 / 9.0
        let engine = try MPVSession(pair: pair, aspect: aspect)
        mpv = engine
        isMuted = av.isMuted
        initialSeek = false
        engine.load(
            pair: pair,
            startAt: startPosition,
            speed: preferences.speed,
            muted: isMuted,
            play: intended
        )
        let bg = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.mpv?.enterBackground() }
        }
        let fg = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.mpv?.enterForeground(resumePlayback: self.intended)
            }
        }
        bgTokens = [bg, fg]
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    #endif

    private func attach(_ url: URL, live: Bool) {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = live ? 15 : 12
        if preferences.quality > 0 {
            item.preferredMaximumResolution = CGSize(width: preferences.quality * 16 / 9, height: preferences.quality)
        }
        diagnostics.record(.attached)
        av.replaceCurrentItem(with: item)
        if let movie, !movie.live,
            let preferredTrack = movie.tracks.first(where: { selectedAudio != nil ? $0.language == selectedAudio : $0.preferred }),
            let rawCode = preferredTrack.audioID.split(separator: ".").first.map(String.init), !rawCode.isEmpty
        {
            Task { @MainActor [weak self] in
                guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
                      self?.av.currentItem === item else { return }
                let matches = AVMediaSelectionGroup.mediaSelectionOptions(
                    from: group.options, with: Locale(identifier: rawCode))
                if let match = matches.first {
                    item.select(match, in: group)
                }
            }
        }
        endToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.av.currentItem === item else { return }
                self.playing = false
                self.onEnd?()
            }
        }
        if intended && !initialSeek { self.resume() }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func tick() async {
        guard error == nil else { return }
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let engine = mpv {
            let snap = engine.snapshot()
            if let sample = relay?.sample, let reason = sample.rejection,
               snap.failed || snap.eof || pendingJump != nil || !firstFrame || (intended && -stall.timeIntervalSinceNow > 2) {
                failure(VerbaError(reason + "，请重试。"))
                return
            }
            if snap.failed {
                let code = relay?.sample.lastTransportError ?? 0
                failure(VerbaError(code == 0 ? "视频流加载失败，请重试。" : "媒体连接中断（\(code)），请重试。"))
                return
            }
            if snap.size.width > 0 && snap.size.height > 0 && videoSize != snap.size {
                videoSize = snap.size
            }
            if snap.duration > 0 && duration != snap.duration {
                duration = snap.duration
            }
            if snap.firstFrame && !firstFrame {
                firstFrame = true
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let jump = pendingJump, !jump.waiting(position: snap.position, seeking: snap.seeking, now: now) {
                pendingJump = nil
                stall = Date()
            }
            let locating = pendingJump != nil || snap.seeking
            if !locating, snap.position.isFinite, snap.position >= 0, snap.position < 100_000_000 {
                if abs(snap.position - position) > 0.01 {
                    position = snap.position
                    stall = Date()
                }
            }
            let seconds = locating ? 0 : snap.buffered
            if buffered != seconds { buffered = seconds }
            let advancing = firstFrame && intended && !snap.paused && !snap.buffering && !snap.eof && !locating
            let waiting = !firstFrame || locating || (intended && snap.buffering)
            if playing != advancing { playing = advancing }
            if loading != waiting { loading = waiting }
            let fraction = !waiting || seconds <= 0
                ? nil : min(1, seconds / ((firstFrame ? 5 : 1.25) * max(0.1, preferences.speed)))
            if progress != fraction { progress = fraction }
            if !intended || snap.paused { stall = Date() }
            if now - lastStatsTime >= 1, let sample = relay?.sample {
                var updated = stats
                let recentDrops = snap.outputDrops > (stats.outputDrops ?? 0) || snap.decodeDrops > (stats.decodeDrops ?? 0)
                updated.videoRate = snap.bitrate
                updated.outputDrops = snap.outputDrops
                updated.decodeDrops = snap.decodeDrops
                updated.decoder = snap.decoder
                updated.record(sample, prior: previousSample, seconds: now - lastStatsTime,
                               intended: intended, waiting: snap.buffering, firstFrame: firstFrame,
                               seeking: locating, frozen: firstFrame && -stall.timeIntervalSinceNow > 1.5,
                               recentDrops: recentDrops)
                previousSample = sample
                lastStatsTime = now
                if stats != updated { stats = updated }
            }
            if !locating && snap.eof && firstFrame {
                guard intended else { return }
                if preferences.loop {
                    seek(0)
                    resume()
                } else {
                    playing = false
                    intended = false
                    onEnd?()
                }
                return
            }
            if intended, !snap.paused, -stall.timeIntervalSinceNow > 22 {
                failure(URLError(.timedOut))
                return
            }
            if locating { return }
            if firstFrame { onProgress?() }
            if navigation.pending == nil, preferences.sponsorSkip, playing,
                let mark = segments.first(where: { position >= $0.start && position < $0.end }), mark.end != skipEnd
            {
                skipEnd = mark.end
                seek(mark.end)
                show("已跳过赞助内容")
            }
            renderCaptions()
            return
        }
        #endif
        guard let item = av.currentItem else { return }
        let pSize = item.presentationSize
        if pSize.width > 0 && pSize.height > 0 && videoSize != pSize {
            videoSize = pSize
        }
        if item.status == .failed {
            let fault = await stream?.store.deliveryFailure(at: position)
            guard !Task.isCancelled, av.currentItem === item else { return }
            failure(fault ?? item.error ?? StreamFault.missing)
            return
        }
        // AVPlayer may expose the destination clock before it has decoded a frame.
        guard !committingSeek else { return }
        let time = av.currentTime().seconds
        let length = item.duration.seconds
        if length.isFinite, length > 0, duration != length { duration = length }
        if initialSeek && item.status == .readyToPlay {
            let target = duration > 0 ? min(duration, startPosition) : startPosition
            diagnostics.record(.seek, position: target)
            committingSeek = true
            let ok = await av.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled, av.currentItem === item, initialSeek, committingSeek else { return }
            committingSeek = false
            let actual = av.currentTime().seconds
            guard ok, actual.isFinite, abs(actual - target) < 1 else {
                let fault = await stream?.store.deliveryFailure(at: target)
                guard !Task.isCancelled, av.currentItem === item, initialSeek else { return }
                failure(fault ?? VerbaError("未能恢复到上次观看的位置。"))
                return
            }
            initialSeek = false
            position = actual
            stall = Date()
            diagnostics.record(.seekApplied, position: actual)
            renderCaptions()
            if intended { resume() }
            return
        }
        if time.isFinite && time >= 0 && time < 100_000_000 {
            if time != position {
                position = time
                stall = Date()
            }
            let ranges = item.loadedTimeRanges.map(\.timeRangeValue)
            buffered = ReservePolicy.loaded(at: time, ranges: ranges)
            if let store = stream?.store {
                await store.updateBuffer(position: time, loaded: buffered,
                                         active: intended && firstFrame && !initialSeek && navigation.pending == nil)
                guard !Task.isCancelled, av.currentItem === item, !committingSeek else { return }
            }
        }
        let state = av.timeControlStatus
        if state != lastTransportState {
            let stage: PlaybackDiagnostics.Stage = state == .playing ? .playing : (intended ? .waiting : .paused)
            diagnostics.record(stage, position: time, buffered: buffered)
            lastTransportState = state
        }
        playing = state == .playing
        loading = !firstFrame || (intended && av.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        progress =
            movie?.live == true || buffered <= 0
            ? nil : min(1, buffered / ((firstFrame ? 5 : 1.25) * max(0.1, preferences.speed)))
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastStatsTime >= 1 {
            var updated = PlaybackStats()
            if pSize.height > 0 { updated.quality = "\(Int(pSize.height))p" }
            let access: AVPlayerItemAccessLog?
            #if compiler(>=6.4)
            if #available(iOS 27, tvOS 27, macOS 27, *) {
                access = await item.accessLog
                guard !Task.isCancelled, av.currentItem === item, !committingSeek else { return }
            } else {
                access = item.accessLog()
            }
            #else
            access = item.accessLog()
            #endif
            if let entry = access?.events.last {
                if entry.indicatedBitrate > 0 { updated.quality += " · 标称 " + PlaybackStats.rate(entry.indicatedBitrate) }
                updated.outputDrops = Int64(entry.numberOfDroppedVideoFrames)
            }
            updated.status = !intended ? "已暂停" : loading ? "正在缓冲" : "播放中"
            updated.engine = "AVPlayer"
            if stats != updated { stats = updated }
            lastStatsTime = now
        }
        if !intended || playing { stall = Date() }
        if intended, !playing, buffered < 0.15, -stall.timeIntervalSinceNow > 2,
            let stream, let fault = await stream.store.deliveryFailure(at: position), !Task.isCancelled,
            av.currentItem === item, !committingSeek, intended, av.timeControlStatus != .playing {
            diagnostics.record(.stall, position: position, buffered: buffered, error: fault)
            failure(fault)
            return
        }
        guard !Task.isCancelled, !committingSeek, av.currentItem === item else { return }
        if intended, !playing, -stall.timeIntervalSinceNow > 1, let stream,
           await stream.store.waitingForServer {
            guard !Task.isCancelled, av.currentItem === item else { return }
            // Honor an explicit service pause without turning it into a new
            // playback request when the generic stall timer would have fired.
            stall = Date()
            return
        }
        if intended, -stall.timeIntervalSinceNow > 18 {
            let fault = await stream?.store.deliveryFailure(at: position)
            guard !Task.isCancelled, av.currentItem === item, intended, !committingSeek,
                  av.timeControlStatus != .playing, -stall.timeIntervalSinceNow > 18 else { return }
            diagnostics.record(.stall, position: position, buffered: buffered, error: fault)
            failure(fault ?? URLError(.timedOut))
            return
        }
        if firstFrame { onProgress?() }
        if navigation.pending == nil, preferences.sponsorSkip, playing,
            let mark = segments.first(where: { position >= $0.start && position < $0.end }), mark.end != skipEnd
        {
            skipEnd = mark.end
            seek(mark.end)
            show("已跳过赞助内容")
        }
        renderCaptions()
    }

    private func failure(_ cause: Error) {
        #if DEBUG && targetEnvironment(simulator) && canImport(Libmpv)
        lastRelaySample = reviewSample
        #endif
        cancelChapter()
        if let resume = PlaybackRecovery.resume(for: cause, attempted: retries, position: position,
                                                start: startPosition, initial: initialSeek) {
            diagnostics.record(.retry, position: resume, buffered: buffered, error: cause)
            retries += 1
            start(at: resume)
            return
        }
        diagnostics.record(.failure, position: position, buffered: buffered, error: cause)
        #if os(iOS)
        closeHD()
        #endif
        av.pause()
        #if os(tvOS) && canImport(Libmpv)
        if let failure = relay?.sample.failedRequest, let tracks = tvTracks {
            let report = TVMediaFailure(tracks: tracks, request: failure, hadFrame: firstFrame,
                                        seeking: pendingJump != nil, concurrency: preferences.videoConcurrency)
            tvFailureDetail = report.summary
            report.save()
        }
        #endif
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        mpv?.shutdown()
        mpv = nil
        relay?.stop()
        relay = nil
        #endif
        ticker?.cancel()
        playing = false
        loading = false
        stream?.stop()
        stream = nil
        if let http = cause as? HTTPFailure, [401, 403].contains(http.status) {
            error = "当前媒体请求未获授权（HTTP \(http.status)）。"
        } else {
            error = cause is VerbaError || cause is StreamFault || cause is HTTPFailure
                ? cause.localizedDescription : "播放中断，请检查网络后重试。"
        }
        captionClock?.leave()
        subtitleTask?.cancel()
    }

    #if os(iOS)
    // Switching to the embedded player always requires an explicit tap.
    func chooseOfficialPlayer() {
        guard !official, firstFrame, error == nil, hdOffers.isEmpty,
              !clip.isLive, navigation.pending == nil, !initialSeek else { return }
        enterOfficialPlayer(at: position)
    }

    func openOfficialPlayer() {
        guard error != nil else { return }
        enterOfficialPlayer(at: max(position, initialSeek ? startPosition : 0))
    }

    func openDeclinedChapter(_ target: Double) {
        guard !official, error == nil, target == declinedChapter, navigation.pending == nil,
              chapters.contains(where: { $0.time == target }) else { return }
        enterOfficialPlayer(at: target)
    }

    private func enterOfficialPlayer(at target: Double) {
        cancelChapter()
        closeHD()
        ticker?.cancel()
        av.pause()
        av.replaceCurrentItem(with: nil)
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        mpv?.shutdown()
        mpv = nil
        relay?.stop()
        relay = nil
        #endif
        position = target
        stream?.stop()
        stream = nil
        if let endToken {
            NotificationCenter.default.removeObserver(endToken)
            self.endToken = nil
        }
        officialStart = target
        officialJump = nil
        declinedChapter = nil
        firstFrame = false
        official = true
        officialEnded = false
        loading = true
        playing = false
        notice = nil
        error = nil
        // A rejected chapter still has the active native subtitle task.
        if captionClock == nil || subtitleTask?.isCancelled == true { loadCaptions() }
    }

    func officialSeek(_ chapter: Chapter) {
        guard official, firstFrame, error == nil, chapters.contains(where: { $0.time == chapter.time }),
              chapter.time.isFinite, chapter.time >= 0, duration <= 0 || chapter.time < duration else { return }
        officialJump = ChapterNavigation.Request(kind: .chapter, target: chapter.time, origin: position)
    }

    func issuedOfficialSeek(_ id: UUID, sent: Bool) {
        guard officialJump?.id == id else { return }
        officialJump = nil
        if !sent { show("YouTube 播放器暂时无法跳到这一章") }
    }

    func officialTime(_ elapsed: Double, length: Double, state: Int) {
        guard official, elapsed.isFinite, elapsed >= 0, elapsed < 100_000_000, length.isFinite else { return }
        // An initializing iframe reports zero even for a nonzero start.
        // A request or JavaScript acknowledgement is not a new bookmark.
        guard firstFrame || state == 1 else { return }
        officialStart = nil
        initialSeek = false
        position = elapsed
        duration = max(0, length)
        if state == 1 { firstFrame = true; officialEnded = false }
        playing = state == 1
        loading = state == 3
        if firstFrame { onProgress?() }
        renderCaptions()
        if state == 0 && firstFrame && !officialEnded {
            officialEnded = true
            onEnd?()
        }
    }
    #endif

    func retry() {
        retries = 0
        start(at: max(position, initialSeek ? startPosition : 0))
    }
    func resume() {
        intended = true
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let mpv {
            mpv.setSpeed(preferences.speed)
            mpv.setPaused(false)
            return
        }
        #endif
        #if os(iOS)
        if hdEnded { start(at: 0); return }
        if let hdPlayer { hdPlayer.pause(false); return }
        #endif
        av.playImmediately(atRate: Float(preferences.speed))
    }
    func toggle() {
        if intended {
            intended = false
            #if canImport(Libmpv) && (os(iOS) || os(tvOS))
            mpv?.setPaused(true)
            #endif
            #if os(iOS)
            hdPlayer?.pause(true)
            #endif
            av.pause()
            playing = false
        } else {
            resume()
        }
    }
    func skip(_ delta: Double) { seek(navigation.moving(by: delta, at: position)) }
    func seek(_ seconds: Double) {
        guard seconds.isFinite, !initialSeek else { return }
        cancelChapter()
        let target = max(0, duration > 0 ? min(duration, seconds) : seconds)
        #if os(iOS)
        if hdPlayer != nil { seekHD(target, kind: .manual); return }
        #endif
        diagnostics.record(.seek, position: target, buffered: buffered)
        if let store = stream?.store { Task { await store.cancelRefill() } }
        // A buffered destination can still take multiple ticks to seek.
        // Use the same confirmed clock for native HLS, progressive and local
        // items. Only uncached local segments require a transport preflight.
        if target < duration, movie?.live != true, !official, av.currentItem?.status == .readyToPlay {
            preflight(target, kind: .manual)
            return
        }
        if let skipEnd, target > skipEnd + 3 { self.skipEnd = nil }
        position = target
        stall = Date()
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let mpv {
            pendingJump = PendingJump(target: target)
            buffered = 0
            mpv.seek(to: target)
            renderCaptions()
            return
        }
        #endif
        av.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        renderCaptions()
    }
    private func cancelChapter() {
        chapterTask?.cancel()
        chapterTask = nil
        navigation.cancel()
        if committingSeek { av.currentItem?.cancelPendingSeeks() }
        committingSeek = false
    }

    func seekChapter(_ chapter: Chapter) {
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let mpv {
            guard error == nil, !official else {
                show("视频尚未就绪")
                return
            }
            cancelChapter()
            guard let request = navigation.begin(chapter.time, from: position, duration: duration) else {
                show("章节时间超出视频长度")
                return
            }
            _ = navigation.finish(request)
            position = request.target
            skipEnd = nil
            stall = Date()
            pendingJump = PendingJump(target: request.target)
            buffered = 0
            mpv.seek(to: request.target)
            if intended { mpv.setPaused(false) }
            renderCaptions()
            return
        }
        #endif
        #if os(iOS)
        if hdPlayer != nil { seekHD(chapter.time, kind: .chapter); return }
        #endif
        preflight(chapter.time, kind: .chapter)
    }

    private func preflight(_ seconds: Double, kind: ChapterNavigation.Kind) {
        guard let item = av.currentItem, item.status == .readyToPlay, error == nil, !initialSeek, !official else {
            show("视频尚未就绪")
            return
        }
        cancelChapter()
        #if os(iOS)
        declinedChapter = nil
        #endif
        guard let request = navigation.begin(seconds, from: position, duration: duration, kind: kind) else {
            show("目标时间超出视频长度")
            return
        }
        let target = CMTime(seconds: request.target, preferredTimescale: 600)
        let store = stream?.store
        diagnostics.record(.preflight, position: request.target, buffered: buffered)
        chapterTask = Task { [weak self] in
            do {
                // Preserve the original item, captions and history while loading both tracks.
                if !item.loadedTimeRanges.contains(where: { $0.timeRangeValue.containsTime(target) }) {
                    try await store?.prepareChapter(at: request.target)
                }
                try Task.checkCancellation()
            } catch {
                guard let self, !Task.isCancelled, av.currentItem === item,
                      navigation.finish(request) else { return }
                chapterTask = nil
                diagnostics.record(.seekRestored, position: position, buffered: buffered, error: error)
                #if os(iOS)
                if kind == .chapter, (error as? StreamFault) == .refused {
                    declinedChapter = request.target
                    show("YouTube 要求验证。已保留原进度，可在章节菜单选择 YouTube 播放器")
                    return
                }
                #endif
                if kind == .manual {
                    show("该位置暂时无法播放，已保留原进度")
                } else {
                    show((error as? StreamFault) == .refused
                         ? "YouTube 未提供这一章的音视频，已保留原进度"
                         : "这一章暂时无法加载，已保留原进度")
                }
                return
            }
            guard let self, navigation.pending == request, av.currentItem === item else { return }
            diagnostics.record(.preflightReady, position: request.target, buffered: buffered)
            committingSeek = true
            let previous = av.currentTime()
            let ok = await av.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled, navigation.pending == request, av.currentItem === item else { return }
            let actual = av.currentTime().seconds
            if ok, actual.isFinite, abs(actual - request.target) < 1 {
                position = actual
                diagnostics.record(.seekApplied, position: actual)
                if kind == .chapter || skipEnd.map({ actual > $0 + 3 }) == true { skipEnd = nil }
                renderCaptions()
            } else {
                let restore = previous.isNumeric ? previous : CMTime(seconds: request.origin, preferredTimescale: 600)
                _ = await av.seek(to: restore, toleranceBefore: .zero, toleranceAfter: .zero)
                guard !Task.isCancelled, navigation.pending == request, av.currentItem === item else { return }
                diagnostics.record(.seekRestored, position: request.origin)
                show(kind == .chapter ? "章节定位未完成" : "未能定位到该位置")
            }
            guard navigation.finish(request) else { return }
            stall = Date()
            committingSeek = false
            chapterTask = nil
            if intended { resume() } else { av.pause() }
        }
    }

    func setSpeed(_ speed: Double) {
        preferences.speed = max(0.25, min(speed, 4))
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        mpv?.setSpeed(preferences.speed)
        #endif
        #if os(iOS)
        if let hdPlayer { hdPlayer.speed(preferences.speed); return }
        #endif
        if let store = stream?.store {
            Task { [rate = preferences.speed] in await store.setPlaybackRate(rate) }
        }
        if intended { resume() }
    }
    func setQuality(_ height: Int) {
        preferences.quality = height
        start(at: position)
    }
    func selectAudio(_ name: String) {
        selectedAudio = name
        start(at: position)
    }
    func selectTrack(_ name: String?) {
        selectedTrack = name
        loadCaptions()
    }
    func applyProfile(_ p: Profile) {
        profile = p
        selectedTrack = nil
        loadCaptions()
    }

    private func loadCaptions() {
        subtitleTask?.cancel()
        captionClock?.leave()
        captionClock = nil
        source = ""
        translation = ""
        let ai = profile.configured && selectedTrack == nil
        captionDebug = CaptionDebugInfo("AI 字幕", movie?.live == true ? "直播不可用" :
            ai || selectedTrack != nil ? "加载中" : profile.mode == .off ? "已关闭" : "未配置")
        guard let movie, !movie.live, ai || selectedTrack != nil else { return }
        let list = movie.captions.compactMap(CaptionSource.init)
        subtitleTask = Task {
            do {
                guard let (track, raw) = try await CaptionSource.select(list, manual: selectedTrack) else {
                    try Task.checkCancellation()
                    captionDebug = CaptionDebugInfo("暂无字幕", ai ? "无英文轨" : "无可用轨道")
                    if ai && !showCaptionDebug { show("此视频没有可用的英文字幕") }
                    return
                }
                let lines = ai ? await Task.detached { Speech.prepare(raw, asr: track.asr) }.value : raw
                try Task.checkCancellation()
                let clock = CaptionClock(lines)
                if ai {
                    await CaptionDisk.shared.pruneIssues()
                    try Task.checkCancellation()
                }
                captionClock = clock
                if ai { await clock.begin(clip.id, kind: track.identity, p: profile) }
            } catch {
                guard !Task.isCancelled else { return }
                captionDebug = CaptionDebugInfo("字幕", "加载失败", warning: true)
                if !showCaptionDebug { show(error.localizedDescription) }
            }
        }
    }
    private func updateCaptionDebug() {
        guard showCaptionDebug, let clock = captionClock else { return }
        let info = clock.debugInfo()
        if captionDebug != info { captionDebug = info }
    }
    private func renderCaptions() {
        guard let clock = captionClock else { return }
        let frame = clock.read(Int(position * 1000))
        if source != frame.0 { source = frame.0 }
        if translation != frame.1 { translation = frame.1 }
        updateCaptionDebug()
        if let message = clock.notice(), !showCaptionDebug { show(message) }
    }
    func show(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
    private func disconnect() {
        generation = UUID()
        #if os(iOS)
        closeHD()
        #endif
        cancelChapter()
        notice = nil
        ticker?.cancel()
        prepare?.cancel()
        subtitleTask?.cancel()
        recommendations?.cancel()
        recommendations = nil
        sponsorLookup?.cancel()
        noticeTask?.cancel()
        if let endToken {
            NotificationCenter.default.removeObserver(endToken)
            self.endToken = nil
        }
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        for token in bgTokens {
            NotificationCenter.default.removeObserver(token)
        }
        bgTokens.removeAll()
        mpv?.shutdown()
        mpv = nil
        relay?.stop()
        relay = nil
        #endif
        av.pause()
        av.replaceCurrentItem(with: nil)
        stream?.stop()
        stream = nil
        captionClock?.leave()
        captionClock = nil
        captionDebug = CaptionDebugInfo("AI 字幕", "加载中")
        movie = nil
    }
    func stop() {
        diagnostics.record(.stopped, position: position, buffered: buffered)
        disconnect()
        onProgress = nil
        onEnd = nil
    }

    nonisolated static func parseChapters(_ text: String, duration: Double = 0) -> [Chapter] {
        var seen = Set<Double>()
        return text.components(separatedBy: .newlines).compactMap { line in
            guard let range = line.range(of: #"(?<![\d:])(?:\d{1,3}:[0-5]\d|\d{1,2}):[0-5]\d(?![\d:])"#, options: .regularExpression)
            else { return nil }
            let seconds = line[range].split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            let label = line.replacingCharacters(in: range, with: "").trimmingCharacters(
                in: CharacterSet(charactersIn: " -–—[]()"))
            guard !label.isEmpty, duration <= 0 || seconds < duration, seen.insert(seconds).inserted else { return nil }
            return Chapter(title: label, time: seconds)
        }.sorted { $0.time < $1.time }
    }
}
