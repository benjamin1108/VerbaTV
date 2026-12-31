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
    @Published var playing = false
    @Published var loading = true
    @Published var firstFrame = false {
        didSet {
            // The recommendation feed and its thumbnails must not compete
            // with the media manifest, audio or video for the first frame.
            if firstFrame && !oldValue && related.isEmpty && recommendations == nil { loadRelated() }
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
        selectedAudio ?? movie?.tracks.first(where: \.preferred)?.language ?? movie?.tracks.first?.language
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
    private var service: YouTube { YouTube(prefs: preferences, owner: profile.owner) }

    init(clip: Clip, prefs: Preferences, profile: Profile) {
        self.clip = clip
        preferences = prefs
        self.profile = profile
        av.actionAtItemEnd = .pause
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
        startPosition = resume
        initialSeek = resume > 0
        loading = true
        firstFrame = false
        error = nil
        started = Date()
        stall = started
        let session = generation
        let yt = service
        prepare = Task { [weak self] in
            guard let self else { return }
            do {
                let media = try await yt.player(clip.id)
                try Task.checkCancellation()
                movie = media
                description = media.details.str("shortDescription")
                chapters = Self.parseChapters(description, duration: Double(media.details.str("lengthSeconds")) ?? 0)
                qualities = media.heights
                audio = Array(Set(media.tracks.map(\.language))).sorted()
                tracks = media.captions.compactMap(CaptionSource.init).map(\.name)
                loadCaptions()
                #if canImport(Libmpv) && (os(iOS) || os(tvOS))
                if let pair = media.directPair(height: preferences.quality, audio: selectedAudio) {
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
                    let audioTrack = pair.audio.flatMap { url in media.tracks.first { $0.directURL == url } }
                    tvAudioLanguage = audioTrack?.language
                    tvTracks = TVMediaTracks(pair: pair, videoItag: media.formats.first { $0.directURL == pair.video }?.itag,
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
                let url: URL
                if let direct = media.direct {
                    url = direct
                } else {
                    let server = try media.stream(height: preferences.quality, audio: selectedAudio)
                    stream = server
                    url = try await server.start()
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

    func loadRelated() {
        recommendations?.cancel()
        loadingRelated = true
        relatedIssue = nil
        let session = generation
        let yt = service
        recommendations = Task { [weak self, clip] in
            do {
                let result = try await yt.related(clip.id)
                guard let self, !Task.isCancelled, generation == session else { return }
                related = result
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
            failure(item.error ?? StreamFault.missing)
            return
        }
        // AVPlayer may expose the destination clock before it has decoded a frame.
        guard !committingSeek else { return }
        let time = av.currentTime().seconds
        let length = item.duration.seconds
        if length.isFinite, length > 0, duration != length { duration = length }
        if initialSeek && item.status == .readyToPlay {
            initialSeek = false
            seek(startPosition)
            if intended { resume() }
            return
        }
        if time.isFinite && time >= 0 && time < 100_000_000 {
            if time != position {
                position = time
                stall = Date()
            }
            let ranges = item.loadedTimeRanges.map(\.timeRangeValue)
            let end = ranges.first { $0.start.seconds <= time + 0.2 && $0.end.seconds >= time }?.end.seconds ?? time
            buffered = max(0, end - time)
        }
        playing = av.timeControlStatus == .playing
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
            let stream, await stream.store.deliveryDenied, !Task.isCancelled,
            av.currentItem === item, !committingSeek, intended, av.timeControlStatus != .playing {
            failure(StreamFault.refused)
            return
        }
        guard !Task.isCancelled, !committingSeek, av.currentItem === item else { return }
        if intended, -stall.timeIntervalSinceNow > 18 {
            failure(URLError(.timedOut))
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
        if retries < 1, cause is URLError || (cause as? StreamFault) == .expired {
            retries += 1
            start(at: max(position, initialSeek ? startPosition : 0))
            return
        }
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
        error =
            cause is VerbaError || cause is StreamFault || cause is HTTPFailure
            ? cause.localizedDescription : "播放中断，请检查网络后重试。"
        captionClock?.leave()
        subtitleTask?.cancel()
    }

    #if os(iOS)
    // This route is only entered by an explicit tap on the mobile error screen.
    func openOfficialPlayer() {
        guard error != nil else { return }
        av.replaceCurrentItem(with: nil)
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        mpv?.shutdown()
        mpv = nil
        relay?.stop()
        relay = nil
        #endif
        position = max(position, initialSeek ? startPosition : 0)
        firstFrame = false
        official = true
        officialEnded = false
        error = nil
        loadCaptions()
    }

    func officialTime(_ elapsed: Double, length: Double, state: Int) {
        guard official, elapsed.isFinite, elapsed >= 0, elapsed < 100_000_000, length.isFinite else { return }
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
        av.playImmediately(atRate: Float(preferences.speed))
    }
    func toggle() {
        if intended {
            intended = false
            #if canImport(Libmpv) && (os(iOS) || os(tvOS))
            mpv?.setPaused(true)
            #endif
            av.pause()
            playing = false
        } else {
            resume()
        }
    }
    func skip(_ delta: Double) { seek(position + delta) }
    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        cancelChapter()
        let target = max(0, duration > 0 ? min(duration, seconds) : seconds)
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
        guard let item = av.currentItem, item.status == .readyToPlay, error == nil, !official else {
            show("视频尚未就绪")
            return
        }
        cancelChapter()
        guard let request = navigation.begin(chapter.time, from: position, duration: duration) else {
            show("章节时间超出视频长度")
            return
        }
        let target = CMTime(seconds: request.target, preferredTimescale: 600)
        let store = stream?.store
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
                show((error as? StreamFault) == .refused
                     ? "YouTube 未提供这一章的音视频，已保留原进度"
                     : "这一章暂时无法加载，已保留原进度")
                return
            }
            guard let self, navigation.pending == request, av.currentItem === item else { return }
            committingSeek = true
            let previous = av.currentTime()
            let ok = await av.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled, navigation.pending == request, av.currentItem === item else { return }
            let actual = av.currentTime().seconds
            if ok, actual.isFinite, abs(actual - request.target) < 1 {
                position = actual
                skipEnd = nil
                renderCaptions()
            } else {
                let restore = previous.isNumeric ? previous : CMTime(seconds: request.origin, preferredTimescale: 600)
                _ = await av.seek(to: restore, toleranceBefore: .zero, toleranceAfter: .zero)
                guard !Task.isCancelled, navigation.pending == request, av.currentItem === item else { return }
                show("章节定位未完成")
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
