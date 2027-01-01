#if os(iOS)
import AVFoundation
import Foundation
import UIKit

enum MobileSubtitleDisplayMode: Equatable {
    case aiBilingual
    case nativeTrack
    case hidden
}

extension Playback {
    var mobileSubtitleMode: MobileSubtitleDisplayMode {
        if captionsMuted { return .hidden }
        if selectedTrack != nil { return .nativeTrack }
        return .aiBilingual
    }

    func selectMobileSubtitleMode(_ mode: MobileSubtitleDisplayMode, fallbackTrack: String?) {
        switch mode {
        case .hidden:
            captionsMuted = true
        case .aiBilingual:
            captionsMuted = false
            if selectedTrack != nil {
                selectTrack(nil)
            }
        case .nativeTrack:
            captionsMuted = false
            if selectedTrack == nil {
                if let fallbackTrack {
                    selectTrack(fallbackTrack)
                }
            }
        }
    }

    var isHoldingTemporarySpeed: Bool {
        temporarySpeedState.isActive
    }

    @discardableResult
    func beginTemporarySpeed(_ rate: Double = TemporarySpeedState.defaultHoldRate, scrubbing: Bool = false) -> Bool {
        guard temporarySpeedState.activate(
            rate: rate,
            intended: intended,
            firstFrame: firstFrame,
            hasError: error != nil,
            official: official,
            scrubbing: scrubbing
        ) else {
            return false
        }
        applyEffectiveSpeed()
        return true
    }

    @discardableResult
    func endTemporarySpeed() -> Bool {
        guard temporarySpeedState.deactivate() else { return false }
        applyEffectiveSpeed()
        return true
    }

    func applyEffectiveSpeed() {
        let rate = effectiveSpeed
        #if canImport(Libmpv)
        mpv?.setSpeed(rate)
        #endif
        if let store = stream?.store {
            Task { await store.setPlaybackRate(rate) }
        }
        if intended && av.currentItem != nil {
            av.rate = Float(rate)
        }
        renderCaptions()
        MobileMediaSession.shared.publishNowPlaying(for: self, force: true)
    }

    func setPlayingFromSystem(_ shouldPlay: Bool) {
        if shouldPlay {
            guard error == nil, !official else { return }
            if !intended {
                resume()
            }
        } else {
            _ = endTemporarySpeed()
            if intended {
                toggle()
            }
        }
        MobileMediaSession.shared.publishNowPlaying(for: self, force: true)
    }

    func installMobileLifecycleObservers() {
        removeMobileLifecycleObservers()
        MobileMediaSession.shared.attach(self)
        let center = NotificationCenter.default
        let resign = center.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.endTemporarySpeed()
            }
        }
        let bg = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMobileEnterBackground()
            }
        }
        let fg = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMobileEnterForeground()
            }
        }
        mobileLifecycleTokens = [resign, bg, fg]
        if UIApplication.shared.applicationState == .background {
            handleMobileEnterBackground()
        }
    }

    func removeMobileLifecycleObservers() {
        for token in mobileLifecycleTokens {
            NotificationCenter.default.removeObserver(token)
        }
        mobileLifecycleTokens.removeAll()
    }

    private func handleMobileEnterBackground() {
        _ = endTemporarySpeed()
        let transition = MobileBackgroundPolicy.onEnterBackground(
            mode: preferences.backgroundPlayback,
            intended: intended,
            pipActive: isPiPActive,
            pipPossible: isPiPPossible
        )
        switch transition {
        case .keepVideoForPiP:
            isBackgroundAudioOnly = false
            // If system auto-PiP did not claim the session yet (e.g. direct lock-screen press),
            // suspend Metal vo_gpu_next immediately so no Metal command buffer runs in background.
            // If PiP starts right after, startPiPRendering activates CPU/IOSurface vo=libmpv safely.
            #if canImport(Libmpv)
            if !isPiPActive {
                mpv?.suspendVideoKeepAudio()
            }
            #endif
        case .continueAudioDisableVideo:
            isBackgroundAudioOnly = true
            #if canImport(Libmpv)
            if !isPiPActive {
                mpv?.suspendVideoKeepAudio()
            }
            #endif
            MobileMediaSession.shared.configureAudioSession()
        case .pauseAndDisableVideo:
            isBackgroundAudioOnly = false
            if intended {
                setPlayingFromSystem(false)
            }
            #if canImport(Libmpv)
            if !isPiPActive {
                mpv?.enterBackground()
            }
            #endif
        }
        onProgress?()
        MobileMediaSession.shared.publishNowPlaying(for: self, force: true)
    }

    private func handleMobileEnterForeground() {
        isBackgroundAudioOnly = false
        #if canImport(Libmpv)
        if !isPiPActive {
            mpv?.restoreMetalVideo(resumePlayback: intended, inForeground: true)
        }
        #endif
        if intended && av.currentItem != nil && av.timeControlStatus != .playing {
            av.playImmediately(atRate: Float(effectiveSpeed))
        }
        renderCaptions()
        MobileMediaSession.shared.publishNowPlaying(for: self, force: true)
    }
}
#endif
