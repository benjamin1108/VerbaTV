#if os(iOS)
import AVFoundation
import MediaPlayer
import UIKit

/// Manages iOS `AVAudioSession`, Lock Screen / Control Center `MPNowPlayingInfoCenter`,
/// `MPRemoteCommandCenter`, audio interruptions, and headphone/Bluetooth route disconnects.
@MainActor
final class MobileMediaSession {
    static let shared = MobileMediaSession()

    private weak var activePlayback: Playback?
    private var commandTokens = [(MPRemoteCommand, Any)]()
    private var notificationTokens = [NSObjectProtocol]()
    private var interruption = MobileBackgroundPolicy.InterruptionTracker()
    private var artworkClipID: String?
    private var artworkImage: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var lastPublishedPosition: Double = -10
    private var lastPublishedPlaying: Bool?
    private var lastPublishedSpeed: Double = -1

    var onNextTrack: (() -> Void)?
    var onPreviousTrack: (() -> Void)?

    private var isUITestMuted: Bool {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["VERBA_UI_TEST_MUTE"] == "1"
        #else
        return false
        #endif
    }

    func attach(_ playback: Playback) {
        if activePlayback !== playback {
            detachCurrentCommands()
            activePlayback = playback
            interruption.reset()
            lastPublishedPosition = -10
            lastPublishedPlaying = nil
            lastPublishedSpeed = -1
            configureAudioSession()
            installObservers()
            installRemoteCommands()
            loadArtworkIfNeeded(for: playback.clip)
        }
        publishNowPlaying(for: playback, force: true)
    }

    func detach(_ playback: Playback? = nil) {
        if let playback, activePlayback !== playback { return }
        activePlayback = nil
        interruption.reset()
        artworkTask?.cancel()
        artworkTask = nil
        artworkClipID = nil
        artworkImage = nil
        detachCurrentCommands()
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if !isUITestMuted {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    func configureAudioSession() {
        guard !isUITestMuted else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormAudio)
        try? session.setActive(true)
    }

    func publishNowPlaying(for playback: Playback, force: Bool = false) {
        guard activePlayback === playback else { return }
        let speed = playback.effectiveSpeed
        let playing = playback.intended && !playback.loading && playback.error == nil
        let pos = max(0, playback.position.isFinite ? playback.position : 0)
        if !force,
           lastPublishedPlaying == playing,
           abs(lastPublishedSpeed - speed) < 0.01,
           abs(lastPublishedPosition - pos) < 1.0 {
            return
        }
        lastPublishedPlaying = playing
        lastPublishedSpeed = speed
        lastPublishedPosition = pos

        var info = [String: Any]()
        info[MPMediaItemPropertyTitle] = playback.clip.title.simplified(playback.preferences.language)
        if !playback.clip.channel.isEmpty {
            info[MPMediaItemPropertyArtist] = playback.clip.channel.simplified(playback.preferences.language)
        }
        if playback.duration.isFinite && playback.duration > 0 && !playback.clip.isLive {
            info[MPMediaItemPropertyPlaybackDuration] = playback.duration
            info[MPNowPlayingInfoPropertyIsLiveStream] = false
        } else if playback.clip.isLive || playback.movie?.live == true {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = pos
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? speed : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playback.preferences.speed
        if let artworkImage, artworkClipID == playback.clip.id {
            info[MPMediaItemPropertyArtwork] = artworkImage
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        let step = NSNumber(value: max(5, playback.preferences.seekStep))
        let center = MPRemoteCommandCenter.shared()
        if center.skipForwardCommand.preferredIntervals != [step] {
            center.skipForwardCommand.preferredIntervals = [step]
        }
        if center.skipBackwardCommand.preferredIntervals != [step] {
            center.skipBackwardCommand.preferredIntervals = [step]
        }
        let seekable = playback.duration.isFinite && playback.duration > 0 && !playback.clip.isLive
        center.changePlaybackPositionCommand.isEnabled = seekable
        center.skipForwardCommand.isEnabled = seekable
        center.skipBackwardCommand.isEnabled = seekable
    }

    private func installObservers() {
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()

        let center = NotificationCenter.default
        let interruptionToken = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                self?.handleInterruption(typeRaw: typeRaw, optionsRaw: optRaw)
            }
        }

        let routeToken = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleRouteChange(reasonRaw: reasonRaw)
            }
        }
        notificationTokens = [interruptionToken, routeToken]
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt) {
        guard let playback = activePlayback,
              let typeRaw,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            if interruption.began(currentlyIntended: playback.intended) {
                playback.setPlayingFromSystem(false)
            }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            if interruption.ended(shouldResume: options.contains(.shouldResume)) {
                configureAudioSession()
                playback.setPlayingFromSystem(true)
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        guard let playback = activePlayback,
              let reasonRaw,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
        if MobileBackgroundPolicy.shouldPauseOnRouteChange(
            oldDeviceUnavailable: reason == .oldDeviceUnavailable,
            intended: playback.intended
        ) {
            playback.setPlayingFromSystem(false)
        }
    }

    private func installRemoteCommands() {
        detachCurrentCommands()
        let center = MPRemoteCommandCenter.shared()

        func bind(_ command: MPRemoteCommand, enabled: Bool = true, handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            command.isEnabled = enabled
            let token = command.addTarget(handler: handler)
            commandTokens.append((command, token))
        }

        bind(center.playCommand) { [weak self] _ in
            guard let playback = self?.activePlayback else { return .noActionableNowPlayingItem }
            self?.configureAudioSession()
            playback.setPlayingFromSystem(true)
            return .success
        }
        bind(center.pauseCommand) { [weak self] _ in
            guard let playback = self?.activePlayback else { return .noActionableNowPlayingItem }
            playback.setPlayingFromSystem(false)
            return .success
        }
        bind(center.togglePlayPauseCommand) { [weak self] _ in
            guard let playback = self?.activePlayback else { return .noActionableNowPlayingItem }
            if !playback.intended { self?.configureAudioSession() }
            playback.setPlayingFromSystem(!playback.intended)
            return .success
        }
        bind(center.skipForwardCommand) { [weak self] event in
            guard let playback = self?.activePlayback else { return .noActionableNowPlayingItem }
            let delta = (event as? MPSkipIntervalCommandEvent)?.interval ?? Double(playback.preferences.seekStep)
            playback.skip(abs(delta))
            self?.publishNowPlaying(for: playback, force: true)
            return .success
        }
        bind(center.skipBackwardCommand) { [weak self] event in
            guard let playback = self?.activePlayback else { return .noActionableNowPlayingItem }
            let delta = (event as? MPSkipIntervalCommandEvent)?.interval ?? Double(playback.preferences.seekStep)
            playback.skip(-abs(delta))
            self?.publishNowPlaying(for: playback, force: true)
            return .success
        }
        bind(center.changePlaybackPositionCommand) { [weak self] event in
            guard let playback = self?.activePlayback,
                  let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .noActionableNowPlayingItem
            }
            playback.seek(posEvent.positionTime)
            self?.publishNowPlaying(for: playback, force: true)
            return .success
        }
        bind(center.nextTrackCommand) { [weak self] _ in
            guard let next = self?.onNextTrack else { return .commandFailed }
            next()
            return .success
        }
        bind(center.previousTrackCommand) { [weak self] _ in
            guard let prev = self?.onPreviousTrack else { return .commandFailed }
            prev()
            return .success
        }
    }

    private func detachCurrentCommands() {
        for (command, token) in commandTokens {
            command.removeTarget(token)
            command.isEnabled = false
        }
        commandTokens.removeAll()
    }

    private func loadArtworkIfNeeded(for clip: Clip) {
        artworkTask?.cancel()
        guard let url = clip.thumbnail, url.scheme == "https" else {
            artworkClipID = nil
            artworkImage = nil
            return
        }
        let clipID = clip.id
        artworkTask = Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  !Task.isCancelled,
                  let image = UIImage(data: data) else { return }
            guard let self, self.activePlayback?.clip.id == clipID else { return }
            self.artworkClipID = clipID
            self.artworkImage = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            if let current = self.activePlayback {
                self.publishNowPlaying(for: current, force: true)
            }
        }
    }
}
#endif
