import AVFoundation
import AVKit
import Combine
import SwiftUI

/// One layer per playback lifetime. Do not replace it when a menu, subtitle or toolbar changes.
final class AVSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var firstFrame: NSKeyValueObservation?
    weak var observedFirstFramePlayback: Playback?

    func observeReadyForDisplay(for playback: Playback) {
        guard observedFirstFramePlayback !== playback else { return }
        firstFrame?.invalidate()
        observedFirstFramePlayback = playback
        firstFrame = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak playback] layer, _ in
            DispatchQueue.main.async {
                guard let playback, layer.player === playback.av, layer.isReadyForDisplay else { return }
                playback.firstFrame = true
            }
        }
    }
    #if os(iOS)
    let pipSampleLayer = AVSampleBufferDisplayLayer()
    private var pipLayerInstalled = false

    func ensurePiPSampleLayer(fill: Bool) {
        if !pipLayerInstalled {
            pipLayerInstalled = true
            pipSampleLayer.backgroundColor = UIColor.clear.cgColor
            layer.insertSublayer(pipSampleLayer, at: 0)
        }
        let gravity: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        if pipSampleLayer.videoGravity != gravity {
            pipSampleLayer.videoGravity = gravity
        }
    }
    #endif

    #if canImport(Libmpv) && (os(iOS) || os(tvOS))
    weak var activeMPVLayer: MPVMetalLayer?
    private var previousFill: Bool?
    private var activeVideoSize: CGSize = .zero

    func setMetalHidden(_ hidden: Bool) {
        guard let metal = activeMPVLayer, metal.isHidden != hidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.isHidden = hidden
        CATransaction.commit()
    }

    func configure(_ engine: MPVSession?, fill: Bool, videoSize: CGSize = .zero, hideMetalForPiP: Bool = false) {
        attachMPVLayer(engine?.metalLayer)
        setMetalHidden(hideMetalForPiP)
        guard engine != nil, (previousFill != fill || activeVideoSize != videoSize) else { return }
        previousFill = fill
        activeVideoSize = videoSize
        setNeedsLayout()
    }
    #endif

    override func layoutSubviews() {
        super.layoutSubviews()
        #if os(iOS)
        if pipLayerInstalled {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pipSampleLayer.frame = bounds
            CATransaction.commit()
        }
        #endif
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let metal = activeMPVLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let natural = metal.bounds.size
            let ratio: CGFloat
            #if os(iOS)
            if previousFill == true, natural.width > 1, natural.height > 1 {
                let vAspect = activeVideoSize.width > 0 && activeVideoSize.height > 0
                    ? (activeVideoSize.width / activeVideoSize.height)
                    : (natural.width / natural.height)
                let contentW = min(natural.width, natural.height * vAspect)
                let contentH = min(natural.height, natural.width / max(0.1, vAspect))
                ratio = max(bounds.width / max(1, contentW), bounds.height / max(1, contentH))
            } else {
                let x = bounds.width / max(1, natural.width)
                let y = bounds.height / max(1, natural.height)
                ratio = previousFill == true ? max(x, y) : min(x, y)
            }
            #else
            let x = bounds.width / max(1, natural.width)
            let y = bounds.height / max(1, natural.height)
            ratio = previousFill == true ? max(x, y) : min(x, y)
            #endif
            metal.position = CGPoint(x: bounds.midX, y: bounds.midY)
            if ratio > 0 { metal.setAffineTransform(CGAffineTransform(scaleX: ratio, y: ratio)) }
            CATransaction.commit()
        }
        #endif
    }

    #if canImport(Libmpv) && (os(iOS) || os(tvOS))
    func attachMPVLayer(_ metal: MPVMetalLayer?) {
        if activeMPVLayer === metal { return }
        previousFill = nil
        activeMPVLayer?.removeFromSuperlayer()
        activeMPVLayer = metal
        if let metal {
            metal.framebufferOnly = true
            metal.backgroundColor = UIColor.black.cgColor
            clipsToBounds = true
            layer.addSublayer(metal)
            setNeedsLayout()
        }
    }
    #endif
}

@MainActor
final class PictureWindow: ObservableObject {
    private var controller: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    @Published var possible = false
    @Published private(set) var active = false

    #if os(iOS)
    private enum BindingKind: Equatable {
        case none
        case avPlayer
        case sampleBuffer(ObjectIdentifier)
    }
    private var bindingKind: BindingKind = .none
    private weak var boundSurface: AVSurfaceView?
    private weak var boundPlayback: Playback?
    private var delegateProxy: SampleBufferPiPProxy?
    private var playbackSubscriptions = Set<AnyCancellable>()
    private var lifecycleTokens = [NSObjectProtocol]()
    private var observedPlaybackID: ObjectIdentifier?
    private var seededSize: CGSize = .zero
    private var lastSyncedRate: Double = -1
    private var lastSyncedDuration: Double = -1

    private var manualStartTask: Task<Void, Never>?

    func synchronize(surface: AVSurfaceView, playback: Playback) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        boundSurface = surface
        boundPlayback = playback
        observePlaybackSignalsIfNeeded(playback)
        delegateProxy?.updateCachedState(
            duration: playback.duration,
            isLive: playback.clip.isLive || playback.movie?.live == true,
            isPaused: !playback.intended
        )

        let hasMediaSource: Bool = {
            #if canImport(Libmpv)
            if playback.mpv != nil { return true }
            #endif
            return playback.av.currentItem != nil
        }()

        // iPadOS SpringBoard auto-activates PiP on Home press whenever an inline sample-buffer
        // AVPictureInPictureController remains attached, even if canStartPictureInPictureAutomaticallyFromInline == false.
        // Only keep the standing inline controller attached in `.pip` mode (or while manual PiP is active);
        // in `.audio` / `.off` modes, detach the standing controller while keeping manual `toggle()` available.
        if playback.preferences.backgroundPlayback != .pip && !active && manualStartTask == nil {
            if controller != nil {
                teardownControllerOnly()
            }
            let canManualPiP = hasMediaSource && !playback.official && playback.error == nil
            if possible != canManualPiP { possible = canManualPiP }
            if playback.isPiPPossible != false { playback.isPiPPossible = false }
            return
        }

        #if canImport(Libmpv)
        if let engine = playback.mpv {
            let engineID = ObjectIdentifier(engine)
            if bindingKind != .sampleBuffer(engineID) {
                teardownControllerOnly()
                bindSampleBuffer(surface.pipSampleLayer, playback: playback, engine: engine)
                bindingKind = .sampleBuffer(engineID)
            }
            seedSampleLayerIfNeeded(surface.pipSampleLayer, playback: playback)
            syncSampleTimebase(surface.pipSampleLayer, playback: playback)
            updateAutomaticPiPPolicy(playback: playback)
            return
        }
        #endif

        if playback.av.currentItem != nil {
            if bindingKind != .avPlayer {
                teardownControllerOnly()
                bindPlayerLayer(surface.playerLayer, playback: playback)
                bindingKind = .avPlayer
            }
            updateAutomaticPiPPolicy(playback: playback)
        } else if bindingKind != .none {
            teardownControllerOnly()
        }
    }

    private func observePlaybackSignalsIfNeeded(_ playback: Playback) {
        let id = ObjectIdentifier(playback)
        guard observedPlaybackID != id else { return }
        observedPlaybackID = id
        seededSize = .zero
        playbackSubscriptions.removeAll()
        removeLifecycleTokens()

        // React synchronously when backgroundPlayback mode, play intent, duration, or error mutates,
        // even before SwiftUI schedules UIViewRepresentable.updateUIView.
        playback.$preferences
            .sink { [weak self, weak playback] prefs in
                guard let self, let playback else { return }
                if prefs.backgroundPlayback != .pip, !self.active, self.manualStartTask == nil {
                    if self.controller != nil {
                        self.teardownControllerOnly()
                    }
                    let hasMedia = (playback.mpv != nil || playback.av.currentItem != nil) && !playback.official && playback.error == nil
                    if self.possible != hasMedia { self.possible = hasMedia }
                    playback.isPiPPossible = false
                } else if let surface = self.boundSurface {
                    self.synchronize(surface: surface, playback: playback)
                }
            }
            .store(in: &playbackSubscriptions)

        playback.$intended
            .sink { [weak self, weak playback] intended in
                guard let self, let playback else { return }
                self.delegateProxy?.updateCachedState(
                    duration: playback.duration,
                    isLive: playback.clip.isLive || playback.movie?.live == true,
                    isPaused: !intended
                )
                self.applyAutomaticPiPPolicy(
                    mode: playback.preferences.backgroundPlayback,
                    intended: intended,
                    hasError: playback.error != nil,
                    official: playback.official
                )
                self.controller?.invalidatePlaybackState()
            }
            .store(in: &playbackSubscriptions)

        playback.$duration
            .sink { [weak self, weak playback] dur in
                guard let self, let playback else { return }
                self.delegateProxy?.updateCachedState(
                    duration: dur,
                    isLive: playback.clip.isLive || playback.movie?.live == true,
                    isPaused: !playback.intended
                )
            }
            .store(in: &playbackSubscriptions)

        let center = NotificationCenter.default
        let bg = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAVPlayerBackgroundTransition(enteringBackground: true)
            }
        }
        let fg = center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAVPlayerBackgroundTransition(enteringBackground: false)
            }
        }
        lifecycleTokens = [bg, fg]
    }

    private func handleAVPlayerBackgroundTransition(enteringBackground: Bool) {
        guard let playback = boundPlayback, let surface = boundSurface, playback.mpv == nil else { return }
        if enteringBackground {
            if !active && playback.preferences.backgroundPlayback != .off && playback.intended {
                surface.playerLayer.player = nil
            }
        } else if surface.playerLayer.player !== playback.av {
            surface.playerLayer.player = playback.av
        }
    }

    private func updateAutomaticPiPPolicy(playback: Playback) {
        applyAutomaticPiPPolicy(
            mode: playback.preferences.backgroundPlayback,
            intended: playback.intended,
            hasError: playback.error != nil,
            official: playback.official
        )
    }

    private func applyAutomaticPiPPolicy(mode: BackgroundPlaybackMode, intended: Bool, hasError: Bool, official: Bool) {
        guard let controller else { return }
        let allowAuto = MobileBackgroundPolicy.allowsAutomaticPiP(
            mode: mode,
            intended: intended,
            hasError: hasError,
            official: official
        )
        if controller.canStartPictureInPictureAutomaticallyFromInline != allowAuto {
            controller.canStartPictureInPictureAutomaticallyFromInline = allowAuto
        }
    }

    private func bindPlayerLayer(_ layer: AVPlayerLayer, playback: Playback) {
        guard let ctrl = AVPictureInPictureController(playerLayer: layer) else { return }
        let proxy = SampleBufferPiPProxy(owner: self)
        proxy.updateCachedState(
            duration: playback.duration,
            isLive: playback.clip.isLive || playback.movie?.live == true,
            isPaused: !playback.intended
        )
        ctrl.delegate = proxy
        delegateProxy = proxy
        controller = ctrl
        observePossibility(of: ctrl, playback: playback)
    }

    #if canImport(Libmpv)
    private func bindSampleBuffer(_ sampleLayer: AVSampleBufferDisplayLayer, playback: Playback, engine: MPVSession) {
        var tb: CMTimebase?
        if sampleLayer.controlTimebase == nil,
           CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb) == noErr,
           let tb {
            CMTimebaseSetTime(tb, time: CMTime(seconds: max(0, playback.position), preferredTimescale: 600))
            CMTimebaseSetRate(tb, rate: playback.intended ? playback.effectiveSpeed : 0)
            sampleLayer.controlTimebase = tb
        }
        seededSize = .zero
        seedSampleLayerIfNeeded(sampleLayer, playback: playback)
        let proxy = SampleBufferPiPProxy(owner: self)
        proxy.updateCachedState(
            duration: playback.duration,
            isLive: playback.clip.isLive || playback.movie?.live == true,
            isPaused: !playback.intended
        )
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: sampleLayer,
            playbackDelegate: proxy
        )
        let ctrl = AVPictureInPictureController(contentSource: source)
        ctrl.delegate = proxy
        ctrl.requiresLinearPlayback = false
        delegateProxy = proxy
        controller = ctrl
        observePossibility(of: ctrl, playback: playback)
        ctrl.invalidatePlaybackState()
    }

    private func seedSampleLayerIfNeeded(_ sampleLayer: AVSampleBufferDisplayLayer, playback: Playback) {
        guard !active else { return }
        let size = playback.videoSize.width > 0 && playback.videoSize.height > 0
            ? playback.videoSize
            : CGSize(width: 1280, height: 720)
        guard seededSize != size else { return }
        if sampleLayer.status == .failed {
            sampleLayer.sampleBufferRenderer.flush()
        }
        guard let seed = MPVPiPRenderBridge.makeSeedSampleBuffer(videoSize: size) else { return }
        sampleLayer.sampleBufferRenderer.enqueue(seed)
        seededSize = size
        controller?.invalidatePlaybackState()
    }

    private func syncSampleTimebase(_ sampleLayer: AVSampleBufferDisplayLayer, playback: Playback) {
        guard let tb = sampleLayer.controlTimebase else { return }
        let pos = max(0, playback.position.isFinite ? playback.position : 0)
        let rate = (playback.intended && !playback.loading && playback.error == nil) ? playback.effectiveSpeed : 0
        let currentTB = CMTimebaseGetTime(tb).seconds
        let dur = playback.duration.isFinite ? playback.duration : 0
        let drifted = !currentTB.isFinite || abs(currentTB - pos) > 0.45
        let rateChanged = abs(lastSyncedRate - rate) > 0.01
        let durChanged = abs(lastSyncedDuration - dur) > 0.5
        if drifted {
            CMTimebaseSetTime(tb, time: CMTime(seconds: pos, preferredTimescale: 600))
        }
        if rateChanged {
            CMTimebaseSetRate(tb, rate: rate)
            lastSyncedRate = rate
        }
        if durChanged {
            lastSyncedDuration = dur
        }
        if drifted || rateChanged || durChanged {
            controller?.invalidatePlaybackState()
        }
    }
    #endif

    private func observePossibility(of ctrl: AVPictureInPictureController, playback: Playback) {
        observation = ctrl.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self, weak playback] value, _ in
            let isPossible = value.isPictureInPicturePossible
            DispatchQueue.main.async {
                self?.possible = isPossible
                playback?.isPiPPossible = isPossible
            }
        }
    }

    fileprivate func handleWillStartPiP() {
        active = true
        boundPlayback?.isPiPActive = true
        #if canImport(Libmpv)
        if let engine = boundPlayback?.mpv, let sampleLayer = boundSurface?.pipSampleLayer {
            boundSurface?.setMetalHidden(true)
            engine.startPiPRendering { [weak sampleLayer] sample in
                DispatchQueue.main.async {
                    guard let sampleLayer else { return }
                    if sampleLayer.status == .failed {
                        sampleLayer.sampleBufferRenderer.flush()
                    }
                    if sampleLayer.sampleBufferRenderer.isReadyForMoreMediaData {
                        sampleLayer.sampleBufferRenderer.enqueue(sample)
                    }
                }
            }
        }
        #endif
        controller?.invalidatePlaybackState()
    }

    fileprivate func handleDidStopPiP() {
        active = false
        guard let playback = boundPlayback else { return }
        playback.isPiPActive = false
        let inForeground = UIApplication.shared.applicationState != .background
        #if canImport(Libmpv)
        if let engine = playback.mpv {
            engine.stopPiPRendering(restoreMetal: inForeground, resumePlayback: playback.intended)
            if let surface = boundSurface {
                surface.setMetalHidden(false)
                if inForeground {
                    surface.pipSampleLayer.sampleBufferRenderer.flush()
                    seededSize = .zero
                    seedSampleLayerIfNeeded(surface.pipSampleLayer, playback: playback)
                }
            }
        }
        #endif
        if !inForeground && playback.preferences.backgroundPlayback == .off && playback.intended {
            playback.setPlayingFromSystem(false)
        }
        if playback.preferences.backgroundPlayback != .pip, let surface = boundSurface {
            synchronize(surface: surface, playback: playback)
        } else {
            controller?.invalidatePlaybackState()
        }
    }

    fileprivate func handleRenderSize(_ dimensions: CMVideoDimensions) {
        #if canImport(Libmpv)
        if dimensions.width > 0 {
            boundPlayback?.mpv?.updatePiPRenderSize(width: Int(dimensions.width))
        }
        #endif
    }

    fileprivate func handleSetPlaying(_ playing: Bool) {
        guard let playback = boundPlayback else { return }
        playback.setPlayingFromSystem(playing)
        delegateProxy?.updateCachedState(
            duration: playback.duration,
            isLive: playback.clip.isLive || playback.movie?.live == true,
            isPaused: !playback.intended
        )
        if let sampleLayer = boundSurface?.pipSampleLayer {
            #if canImport(Libmpv)
            syncSampleTimebase(sampleLayer, playback: playback)
            #endif
        }
        controller?.invalidatePlaybackState()
    }

    fileprivate func handleSkip(seconds: Double, completion: @escaping () -> Void) {
        guard let playback = boundPlayback else {
            completion()
            return
        }
        playback.skip(seconds)
        if let sampleLayer = boundSurface?.pipSampleLayer {
            #if canImport(Libmpv)
            syncSampleTimebase(sampleLayer, playback: playback)
            #endif
        }
        controller?.invalidatePlaybackState()
        completion()
    }

    private func removeLifecycleTokens() {
        for token in lifecycleTokens {
            NotificationCenter.default.removeObserver(token)
        }
        lifecycleTokens.removeAll()
    }

    private func teardownControllerOnly() {
        observation?.invalidate()
        observation = nil
        if let controller, controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        }
        controller = nil
        delegateProxy = nil
        bindingKind = .none
        possible = false
        active = false
        seededSize = .zero
        boundPlayback?.isPiPPossible = false
        boundPlayback?.isPiPActive = false
    }

    func teardownController() {
        manualStartTask?.cancel()
        manualStartTask = nil
        playbackSubscriptions.removeAll()
        removeLifecycleTokens()
        observedPlaybackID = nil
        teardownControllerOnly()
    }
    #endif

    func bind(_ layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        self.controller = controller
        observation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] value, _ in
            DispatchQueue.main.async { self?.possible = value.isPictureInPicturePossible }
        }
    }

    func toggle() {
        #if os(iOS)
        if let controller {
            if controller.isPictureInPictureActive {
                controller.stopPictureInPicture()
            } else if controller.isPictureInPicturePossible {
                controller.startPictureInPicture()
            }
            return
        }
        // On-demand manual PiP activation when backgroundPlayback mode is `.audio` or `.off`.
        guard let surface = boundSurface, let playback = boundPlayback else { return }
        manualStartTask?.cancel()
        manualStartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.manualStartTask = nil }
            #if canImport(Libmpv)
            if let engine = playback.mpv {
                self.bindSampleBuffer(surface.pipSampleLayer, playback: playback, engine: engine)
                self.bindingKind = .sampleBuffer(ObjectIdentifier(engine))
                self.syncSampleTimebase(surface.pipSampleLayer, playback: playback)
            } else if playback.av.currentItem != nil {
                self.bindPlayerLayer(surface.playerLayer, playback: playback)
                self.bindingKind = .avPlayer
            }
            #else
            if playback.av.currentItem != nil {
                self.bindPlayerLayer(surface.playerLayer, playback: playback)
                self.bindingKind = .avPlayer
            }
            #endif
            self.applyAutomaticPiPPolicy(mode: .off, intended: playback.intended, hasError: playback.error != nil, official: playback.official)
            for _ in 0..<15 {
                if Task.isCancelled { return }
                if let ctrl = self.controller, ctrl.isPictureInPicturePossible {
                    ctrl.startPictureInPicture()
                    return
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        #else
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
        else if controller.isPictureInPicturePossible { controller.startPictureInPicture() }
        #endif
    }
}

#if os(iOS)
/// Lock-protected delegate proxy that never performs `DispatchQueue.main.sync`, preventing AVKit lock-order deadlocks.
private final class SampleBufferPiPProxy: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate, @unchecked Sendable {
    weak var owner: PictureWindow?
    private let stateLock = NSLock()
    private var cachedDuration: Double = 0
    private var cachedIsLive = false
    private var cachedIsPaused = false

    init(owner: PictureWindow) {
        self.owner = owner
    }

    func updateCachedState(duration: Double, isLive: Bool, isPaused: Bool) {
        stateLock.lock()
        cachedDuration = duration
        cachedIsLive = isLive
        cachedIsPaused = isPaused
        stateLock.unlock()
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { owner?.handleWillStartPiP() }
        } else {
            Task { @MainActor [weak owner] in owner?.handleWillStartPiP() }
        }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { owner?.handleDidStopPiP() }
        } else {
            Task { @MainActor [weak owner] in owner?.handleDidStopPiP() }
        }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor [weak owner] in owner?.handleDidStopPiP() }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        stateLock.lock()
        cachedIsPaused = !playing
        stateLock.unlock()
        Task { @MainActor [weak owner] in owner?.handleSetPlaying(playing) }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        stateLock.lock()
        let isLive = cachedIsLive
        let duration = cachedDuration
        stateLock.unlock()
        if isLive || !duration.isFinite || duration <= 0 {
            return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
        }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: max(1, duration), preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cachedIsPaused
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        Task { @MainActor [weak owner] in owner?.handleRenderSize(newRenderSize) }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        let delta = skipInterval.seconds
        Task { @MainActor [weak owner] in
            if let owner {
                owner.handleSkip(seconds: delta, completion: completionHandler)
            } else {
                completionHandler()
            }
        }
    }
}
#endif

struct PlaybackSurface: UIViewRepresentable {
    @ObservedObject var playback: Playback
    @ObservedObject var picture: PictureWindow
    var fill = false
    var backgroundMode: BackgroundPlaybackMode = .pip

    func makeUIView(context: Context) -> AVSurfaceView {
        let surface = AVSurfaceView()
        surface.backgroundColor = .black
        surface.playerLayer.player = playback.av
        #if os(iOS)
        surface.ensurePiPSampleLayer(fill: fill)
        picture.synchronize(surface: surface, playback: playback)
        #else
        picture.bind(surface.playerLayer)
        #endif
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        surface.configure(playback.mpv, fill: fill, videoSize: playback.videoSize, hideMetalForPiP: picture.active)
        #endif
        surface.observeReadyForDisplay(for: playback)
        return surface
    }

    func updateUIView(_ view: AVSurfaceView, context: Context) {
        view.observeReadyForDisplay(for: playback)
        #if os(iOS)
        if playback.isBackgroundAudioOnly && playback.mpv == nil {
            if view.playerLayer.player != nil { view.playerLayer.player = nil }
        } else if view.playerLayer.player !== playback.av {
            view.playerLayer.player = playback.av
        }
        view.ensurePiPSampleLayer(fill: fill)
        picture.synchronize(surface: view, playback: playback)
        #else
        if view.playerLayer.player !== playback.av { view.playerLayer.player = playback.av }
        #endif
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        view.configure(playback.mpv, fill: fill, videoSize: playback.videoSize, hideMetalForPiP: picture.active)
        #endif
    }

    static func dismantleUIView(_ view: AVSurfaceView, coordinator: ()) {
        view.firstFrame?.invalidate()
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        view.attachMPVLayer(nil)
        #endif
        view.playerLayer.player = nil
    }
}

struct PlayerLayers: View {
    @EnvironmentObject private var model: VerbaModel
    let clip: Clip
    @ObservedObject var playback: Playback
    @ObservedObject var picture: PictureWindow
    let fill: Bool
    var controlsHeight: CGFloat = 0
    var hideCaptions = false
    var overlayStats = true
    var showInlineCaptionDebug = true
    var debugTopInset: CGFloat = 0
    var debugSideInset: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 960
            let v = g.size.height / 540
            ZStack(alignment: .topLeading) {
                PlaybackSurface(
                    playback: playback,
                    picture: picture,
                    fill: fill,
                    backgroundMode: model.prefs.backgroundPlayback
                )
                #if os(tvOS)
                if !playback.firstFrame {
                    OpeningScene(title: clip.title.simplified(model.prefs.language), channel: clip.channel.simplified(model.prefs.language))
                        .transition(.opacity)
                }
                if (playback.loading || !playback.firstFrame) && playback.error == nil {
                    BufferIndicator(player: playback, live: clip.isLive, unit: u)
                        .offset(x: (playback.firstFrame ? 33 : 62)*u, y: (playback.firstFrame ? 26 : 325)*v)
                }
                let captionsSuppressed = hideCaptions
                #else
                if !playback.firstFrame {
                    ZStack {
                        Color.black
                        if playback.position <= 0.25 {
                            ClipArt(clip: clip)
                                .opacity(0.24)
                                .blur(radius: 16)
                                .clipped()
                        }
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
                if (playback.loading || !playback.firstFrame) && playback.error == nil {
                    VStack {
                        Spacer(minLength: 0)
                        ProgressView()
                            .tint(Color(rgb: 0x54DEC7))
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                            .opacity(playback.firstFrame ? 0.85 : 0.92)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                }
                let captionsSuppressed = hideCaptions || playback.captionsMuted
                #endif
                if playback.firstFrame && !captionsSuppressed {
                    CaptionSurface(profile: model.profile, source: playback.source, target: playback.translation, controlsHeight: controlsHeight, preview: true)
                }
                if playback.showDiagnostics && overlayStats {
                    StreamStatsOverlay(playback: playback, size: g.size)
                }
                if playback.firstFrame && playback.showCaptionDebug && showInlineCaptionDebug && !hideCaptions {
                    let right = (playback.showDiagnostics && overlayStats) || playback.loading
                    let topCaptions = model.profile.style.placement == 4
                        || (model.profile.style.avoidControls && controlsHeight > g.size.height / 4)
                    CaptionDebugOverlay(info: playback.captionDebug, unit: max(0.87, u))
                        .padding(.horizontal, max(debugSideInset, 24*u))
                        .padding(.top, max(debugTopInset, 20*v))
                        .padding(.bottom, max(20*v, controlsHeight + 6*u))
                        .frame(width: g.size.width, height: g.size.height,
                               alignment: topCaptions ? (right ? .bottomTrailing : .bottomLeading)
                                  : (right ? .topTrailing : .topLeading))
                }
                if let notice = playback.notice, !notice.isEmpty {
                    Text(notice).font(.system(size: max(13, 14*u), weight: .medium)).foregroundStyle(Color(rgb: 0xE4FCF7))
                        .padding(.horizontal, max(12, 16*u)).padding(.vertical, max(6, 8*u))
                        .background(Color.ink.opacity(0.86), in: Capsule())
                        .frame(maxWidth: .infinity).padding(.top, 22*v).allowsHitTesting(false)
                }
            }.animation(.easeInOut(duration: 0.22), value: playback.firstFrame)
        }
    }
}

struct CaptionDebugOverlay: View {
    let info: CaptionDebugInfo
    let unit: CGFloat
    var maxBadgeWidth: CGFloat? = nil
    var inlineCard = false

    var body: some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 1 * unit) {
            Text(info.current)
                .font(.system(size: 12 * unit, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
            if let progress = info.progress {
                Text(progress).font(.system(size: 11 * unit, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color(rgb: 0xB1EEE5))
            }
            Text(info.detail)
                .font(.system(size: 11 * unit, weight: .medium).monospacedDigit())
                .foregroundStyle(info.warning ? Color(rgb: 0xFFDB8F) : .white.opacity(0.8))
        }
        .lineLimit(1).fixedSize()
        .shadow(color: .black.opacity(0.65), radius: unit, y: unit / 2)
        .padding(.horizontal, 7 * unit).padding(.vertical, 4 * unit)
        .frame(minWidth: 128 * unit, minHeight: 40 * unit, alignment: .leading)
        .background(.black.opacity(0.44), in: RoundedRectangle(cornerRadius: 4 * unit))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.captionDebugOverlay")
        #else
        VStack(alignment: .leading, spacing: inlineCard ? 4 : 1.5 * unit) {
            Text(info.current)
                .font(.system(size: inlineCard ? 12.5 : 12 * unit, weight: .semibold))
                .foregroundStyle(inlineCard ? Color.seaGlass : .white.opacity(0.92))
            if let progress = info.progress {
                Text(progress)
                    .font(.system(size: inlineCard ? 11.5 : 11 * unit, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color(rgb: 0xB1EEE5))
            }
            Text(info.detail)
                .font(.system(size: inlineCard ? 11.5 : 11 * unit, weight: .medium).monospacedDigit())
                .foregroundStyle(info.warning ? Color(rgb: 0xFFDB8F) : .white.opacity(0.82))
        }
        .lineLimit(1)
        .minimumScaleFactor(maxBadgeWidth != nil || inlineCard ? 0.78 : 1.0)
        .fixedSize(horizontal: maxBadgeWidth == nil && !inlineCard, vertical: true)
        .shadow(color: inlineCard ? .clear : .black.opacity(0.65), radius: unit, y: unit / 2)
        .padding(.horizontal, inlineCard ? 12 : 8 * unit)
        .padding(.vertical, inlineCard ? 8 : 5 * unit)
        .frame(
            minWidth: inlineCard ? nil : min(maxBadgeWidth ?? .greatestFiniteMagnitude, 128 * unit),
            maxWidth: inlineCard ? .infinity : maxBadgeWidth,
            minHeight: inlineCard ? nil : 38 * unit,
            alignment: .leading
        )
        .background(
            inlineCard ? Color.edge.opacity(0.55) : Color.black.opacity(0.62),
            in: RoundedRectangle(cornerRadius: inlineCard ? 8 : 6 * unit)
        )
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.captionDebugOverlay")
        #endif
    }
}
