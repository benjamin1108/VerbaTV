import AVFoundation
import Combine
import Foundation

@MainActor final class Playback: ObservableObject {
    @Published private(set) var av = AVPlayer()
    let clip: Clip
    @Published var official = false
    @Published var playing = false
    @Published var loading = true
    @Published var firstFrame = false
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var buffered = 0.0
    @Published var progress: Double?
    @Published var source = ""
    @Published var translation = ""
    @Published var notice: String?
    @Published var error: String?
    @Published var related = [Clip]()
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
    private var prepare: Task<Void, Never>?
    private var recommendations: Task<Void, Never>?
    private var subtitleTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var chapterTask: Task<Void, Never>?
    private var navigation = ChapterNavigation()
    private var committingSeek = false
    private var endToken: NSObjectProtocol?
    private var segments: [SponsorSegment] = []
    private var skipEnd: Double?
    private var intended = true
    private var startPosition = 0.0
    private var initialSeek = false
    private var started = Date()
    private var stall = Date()
    private var retries = 0
    private var generation = UUID()
    private let adaptation = AdaptiveQuality()
    private var seekEpoch: UInt64 = 0
    private var lastReserveUpdate = 0.0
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
                #if STREAM_LAB
                let media = try await Lab.movie(yt, id: clip.id)
                #else
                let media = try await yt.player(clip.id)
                #endif
                try Task.checkCancellation()
                movie = media
                description = media.details.str("shortDescription")
                chapters = Self.parseChapters(description, duration: Double(media.details.str("lengthSeconds")) ?? 0)
                qualities = media.heights
                audio = Array(Set(media.tracks.map(\.language))).sorted()
                tracks = media.captions.compactMap(CaptionSource.init).map(\.name)
                loadCaptions()
                let url: URL
                if let direct = media.direct {
                    url = direct
                } else {
                    let server = try media.stream(height: preferences.quality, audio: selectedAudio)
                    stream = server
                    url = try await server.start()
                    if intended && !initialSeek && !Task.isCancelled {
                        _ = await server.store.update(epoch: seekEpoch, position: 0, loaded: 0,
                            speed: preferences.speed, active: true, automatic: preferences.quality == 0)
                    }
                }
                try Task.checkCancellation()
                guard session == generation else { return }
                attach(url, live: media.live)
            } catch {
                guard !Task.isCancelled, session == generation else { return }
                failure(error)
            }
        }
        #if STREAM_LAB
        if Lab.mode != "real" { return }
        #endif
        recommendations = Task { [weak self, clip] in
            async let related = try? yt.related(clip.id)
            let markers: [SponsorSegment] = yt.prefs.sponsorSkip ? await SponsorSegment.fetch(clip.id) : []
            let next = await related
            guard !Task.isCancelled else { return }
            self?.segments = markers
            self?.related = next ?? []
        }
    }

    private func attach(_ url: URL, live: Bool) {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = live ? 15 : 12
        if preferences.quality > 0 {
            item.preferredMaximumResolution = CGSize(width: preferences.quality * 16 / 9, height: preferences.quality)
        }
        av.replaceCurrentItem(with: item)
        observe(item)
    }

    private func observe(_ item: AVPlayerItem) {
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
        guard let item = av.currentItem, error == nil else { return }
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
            let contiguous = ReservePolicy.loaded(at: time, ranges: ranges)
            if buffered != contiguous { buffered = contiguous }
            let now = ProcessInfo.processInfo.systemUptime
            if let stream, now - lastReserveUpdate >= 0.24 {
                lastReserveUpdate = now
                let epoch = seekEpoch
                let snapshot = await stream.store.update(epoch: epoch, position: time, loaded: contiguous,
                    speed: preferences.speed, active: intended && !initialSeek && navigation.pending == nil,
                    automatic: preferences.quality == 0)
                guard !Task.isCancelled, av.currentItem === item, seekEpoch == epoch else { return }
                if let snapshot { considerLowerQuality(snapshot, for: stream) }
            }
        }
        playing = av.timeControlStatus == .playing
        loading = !firstFrame || (intended && av.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        progress =
            movie?.live == true || buffered <= 0
            ? nil : min(1, buffered / ((firstFrame ? 5 : 1.25) * max(0.1, preferences.speed)))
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
        cancelChapter()
        adaptation.cancel()
        if retries < 1, cause is URLError || (cause as? StreamFault) == .expired {
            retries += 1
            start(at: max(position, startPosition))
            return
        }
        av.pause()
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
        position = max(position, initialSeek ? startPosition : 0)
        firstFrame = false
        official = true
        error = nil
        loadCaptions()
    }

    func officialTime(_ elapsed: Double, length: Double, state: Int) {
        guard official, elapsed.isFinite, elapsed >= 0, elapsed < 100_000_000, length.isFinite else { return }
        position = elapsed
        duration = max(0, length)
        if state == 1 { firstFrame = true }
        playing = state == 1
        loading = state == 3
        if firstFrame { onProgress?() }
        renderCaptions()
        if state == 0 && firstFrame {
            firstFrame = false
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
        av.playImmediately(atRate: Float(preferences.speed))
    }
    func toggle() {
        if intended {
            adaptation.cancel()
            intended = false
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
        markSeek(target)
        position = target
        stall = Date()
        av.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        renderCaptions()
    }
    private func markSeek(_ seconds: Double) {
        adaptation.cancel()
        seekEpoch &+= 1
        lastReserveUpdate = 0
        if let store = stream?.store {
            let epoch = seekEpoch
            Task { await store.reposition(epoch, to: seconds) }
        }
    }

    private func cancelChapter() {
        chapterTask?.cancel()
        chapterTask = nil
        navigation.cancel()
        if committingSeek { av.currentItem?.cancelPendingSeeks() }
        committingSeek = false
    }

    func seekChapter(_ chapter: Chapter) {
        guard let item = av.currentItem, item.status == .readyToPlay, error == nil, !official else {
            show("视频尚未就绪")
            return
        }
        cancelChapter()
        adaptation.cancel()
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
            markSeek(request.target)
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
        adaptation.cancel()
        preferences.speed = max(0.25, min(speed, 4))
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
        guard let movie, !movie.live, ai || selectedTrack != nil else { return }
        let list = movie.captions.compactMap(CaptionSource.init)
        subtitleTask = Task {
            do {
                guard let (track, raw) = try await CaptionSource.select(list, manual: selectedTrack) else {
                    if ai { show("此视频没有可用的英文字幕") }
                    return
                }
                let lines = ai ? await Task.detached { Speech.prepare(raw, asr: track.asr) }.value : raw
                try Task.checkCancellation()
                let clock = CaptionClock(lines)
                captionClock = clock
                if ai {
                    await CaptionDisk.shared.pruneIssues()
                    try Task.checkCancellation()
                    await clock.begin(clip.id, kind: track.identity, p: profile)
                }
            } catch { if !Task.isCancelled { show(error.localizedDescription) } }
        }
    }
    private func renderCaptions() {
        guard let clock = captionClock else { return }
        let frame = clock.read(Int(position * 1000))
        if source != frame.0 { source = frame.0 }
        if translation != frame.1 { translation = frame.1 }
        if let message = clock.notice() { show(message) }
    }
    func show(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
    private func considerLowerQuality(_ snapshot: SegmentStore.Snapshot, for source: LocalStream) {
        guard preferences.quality == 0, intended, firstFrame, navigation.pending == nil,
              !initialSeek, !committingSeek, let budget = snapshot.budget, let movie, !movie.live else { return }
        let epoch = seekEpoch
        adaptation.prepare(movie: movie, source: source, budget: budget, speed: preferences.speed, clock: { [weak self] in
            self?.av.currentTime().seconds ?? .nan
        }) { [weak self] alternate, ready in
            guard let self, stream === source, epoch == seekEpoch, intended, error == nil,
                  navigation.pending == nil, preferences.quality == 0 else { return false }
            let clock = av.currentTime().seconds
            guard clock.isFinite, clock >= 0, clock + 5 < duration else { return false }
            guard let item = ready.currentItem, item.status == .readyToPlay,
                  HandoffTiming.aligned(from: clock, to: ready.currentTime().seconds) else { return false }
            let previous = av
            let muted = previous.isMuted
            let volume = previous.volume
            stall = Date()
            ticker?.cancel()
            if let endToken { NotificationCenter.default.removeObserver(endToken) }
            previous.pause()
            stream = alternate
            ready.volume = volume
            ready.isMuted = muted
            item.preferredForwardBufferDuration = 12
            av = ready
            observe(item)
            previous.replaceCurrentItem(with: nil)
            source.stop()
            show("网络波动，已自动调低画质")
            return true
        }
    }

    private func disconnect() {
        generation = UUID()
        adaptation.cancel(reset: true)
        cancelChapter()
        notice = nil
        ticker?.cancel()
        prepare?.cancel()
        subtitleTask?.cancel()
        recommendations?.cancel()
        noticeTask?.cancel()
        if let endToken {
            NotificationCenter.default.removeObserver(endToken)
            self.endToken = nil
        }
        av.pause()
        av.replaceCurrentItem(with: nil)
        stream?.stop()
        stream = nil
        captionClock?.leave()
        captionClock = nil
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
