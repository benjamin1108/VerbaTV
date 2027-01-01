import CoreGraphics
import Foundation

extension Checks {
    static func mobileInteractions() throws {
        // 1. Backward-compatible Preferences decoding & BackgroundPlaybackMode persistence.
        let legacyData = Data(#"{"autoplay":true,"rememberPosition":true,"rememberShort":true,"autoUpdate":true,"speed":1.25,"quality":0,"language":"zh-CN","region":"US","sponsorSkip":false,"deArrow":false,"seekStep":10,"loop":false}"#.utf8)
        var decoded = try JSONDecoder().decode(Preferences.self, from: legacyData)
        require(decoded.backgroundPlayback == .pip && !decoded.fullscreenFill && decoded.speed == 1.25, "legacy Preferences defaults to PiP & fit")
        decoded.fullscreenFill = true
        let fillEncoded = try JSONEncoder().encode(decoded)
        require(try JSONDecoder().decode(Preferences.self, from: fillEncoded).fullscreenFill == true, "persist fullscreenFill edge-to-edge mode")
        decoded.backgroundPlayback = .audio
        let audioEncoded = try JSONEncoder().encode(decoded)
        require(try JSONDecoder().decode(Preferences.self, from: audioEncoded).backgroundPlayback == .audio, "persist audio-only mode")
        decoded.backgroundPlayback = .off
        let offEncoded = try JSONEncoder().encode(decoded)
        require(try JSONDecoder().decode(Preferences.self, from: offEncoded).backgroundPlayback == .off, "persist off mode")

        // 2. Background transition, interruption & headphone route-change state machine.
        require(
            MobileBackgroundPolicy.onEnterBackground(mode: .pip, intended: true, pipActive: false, pipPossible: true) == .keepVideoForPiP,
            "PiP mode keeps video active when PiP is possible"
        )
        require(
            MobileBackgroundPolicy.onEnterBackground(mode: .pip, intended: true, pipActive: false, pipPossible: false) == .continueAudioDisableVideo,
            "PiP mode falls back to background audio when PiP is temporarily unavailable"
        )
        require(
            MobileBackgroundPolicy.onEnterBackground(mode: .audio, intended: true, pipActive: false, pipPossible: true) == .continueAudioDisableVideo,
            "Audio mode disables Metal video and continues audio"
        )
        require(
            MobileBackgroundPolicy.onEnterBackground(mode: .off, intended: true, pipActive: false, pipPossible: true) == .pauseAndDisableVideo,
            "Off mode pauses playback on background"
        )
        require(
            MobileBackgroundPolicy.onEnterBackground(mode: .audio, intended: false, pipActive: false, pipPossible: true) == .pauseAndDisableVideo,
            "Paused session never resumes audio on entering background"
        )
        require(
            MobileBackgroundPolicy.shouldPauseOnRouteChange(oldDeviceUnavailable: true, intended: true)
            && !MobileBackgroundPolicy.shouldPauseOnRouteChange(oldDeviceUnavailable: false, intended: true)
            && !MobileBackgroundPolicy.shouldPauseOnRouteChange(oldDeviceUnavailable: true, intended: false),
            "Unplugging headphones pauses only active playback"
        )
        var interruption = MobileBackgroundPolicy.InterruptionTracker()
        require(interruption.began(currentlyIntended: true) == true, "playing session pauses on interruption")
        require(interruption.ended(shouldResume: true) == true, "resumes when system sets shouldResume")
        require(interruption.ended(shouldResume: true) == false, "duplicate interruption end never re-triggers resume")
        require(interruption.began(currentlyIntended: false) == false, "already paused session stays paused")
        require(interruption.ended(shouldResume: true) == false, "paused session before call never auto-resumes after call")

        // 3. Temporary 2x hold speed preservation & unconditional restoration.
        var hold = TemporarySpeedState()
        require(!hold.activate(intended: false, firstFrame: true, hasError: false, official: false, scrubbing: false), "no 2x when paused")
        require(!hold.activate(intended: true, firstFrame: false, hasError: false, official: false, scrubbing: false), "no 2x before first frame")
        require(!hold.activate(intended: true, firstFrame: true, hasError: false, official: false, scrubbing: true), "no 2x while scrubbing")
        require(hold.activate(intended: true, firstFrame: true, hasError: false, official: false, scrubbing: false), "activates 2x while playing")
        require(hold.isActive && hold.effectiveSpeed(base: 1.25) == 2.0, "effective speed becomes 2.0 without mutating 1.25 base")
        require(hold.deactivate() && !hold.isActive && hold.effectiveSpeed(base: 1.25) == 1.25, "release restores exact 1.25 base speed")
        require(!hold.deactivate(), "idempotent deactivate")

        // 4. Native left-edge swipe back & fullscreen brightness/volume gesture arbitration.
        let phoneLandscape = CGSize(width: 852, height: 393)
        let phoneSafe = MobileEdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        require(
            MobileStageGestureArbitrator.canStartLeftEdgeBack(
                at: CGPoint(x: 18, y: 196), stageSize: phoneLandscape, safe: phoneSafe,
                fullscreen: true, controlsVisible: true, scrubbing: false
            ),
            "left screen edge triggers back swipe"
        )
        require(
            !MobileStageGestureArbitrator.canStartLeftEdgeBack(
                at: CGPoint(x: 140, y: 196), stageSize: phoneLandscape, safe: phoneSafe,
                fullscreen: true, controlsVisible: true, scrubbing: false
            ),
            "interior horizontal drag never triggers back swipe"
        )
        require(
            !MobileStageGestureArbitrator.canStartLeftEdgeBack(
                at: CGPoint(x: 18, y: 365), stageSize: phoneLandscape, safe: phoneSafe,
                fullscreen: true, controlsVisible: true, scrubbing: false
            ),
            "timeline bottom band excluded from back swipe"
        )
        require(
            MobileStageGestureArbitrator.shouldCommitLeftEdgeBack(translation: CGPoint(x: 72, y: 10), velocityX: 180)
            && !MobileStageGestureArbitrator.shouldCommitLeftEdgeBack(translation: CGPoint(x: 72, y: 65), velocityX: 600),
            "back swipe requires dominant rightward vector"
        )
        require(MobileBackNavigation.playerAction(isFullscreen: true) == .exitFullscreen, "fullscreen back exits to inline first")
        require(MobileBackNavigation.playerAction(isFullscreen: false) == .closePlayer, "inline back closes player")
        require(MobileBackNavigation.homeAction(hasExpandedShelf: true, canGoBack: true, hasActiveModal: false) == .popExpandedShelf, "expanded shelf pops before route")
        require(MobileBackNavigation.homeAction(hasExpandedShelf: false, canGoBack: false, hasActiveModal: false) == .none, "root home never exits app")

        require(
            MobileStageGestureArbitrator.lockPan(
                start: CGPoint(x: 210, y: 190), translation: CGPoint(x: 4, y: -40),
                stageSize: phoneLandscape, safe: phoneSafe, fullscreen: true, controlsVisible: true, scrubbing: false
            ) == .vertical(.brightness),
            "fullscreen left half locks to brightness"
        )
        require(
            MobileStageGestureArbitrator.lockPan(
                start: CGPoint(x: 640, y: 190), translation: CGPoint(x: -5, y: 44),
                stageSize: phoneLandscape, safe: phoneSafe, fullscreen: true, controlsVisible: true, scrubbing: false
            ) == .vertical(.volume),
            "fullscreen right half downward drag locks to volume without exiting fullscreen"
        )
        require(
            MobileStageGestureArbitrator.lockPan(
                start: CGPoint(x: 640, y: 14), translation: CGPoint(x: 0, y: 44),
                stageSize: phoneLandscape, safe: phoneSafe, fullscreen: true, controlsVisible: false, scrubbing: false
            ) == .rejected,
            "top system Control Center edge excluded from volume gesture"
        )
        require(
            MobileStageGestureArbitrator.lockPan(
                start: CGPoint(x: 640, y: 190), translation: CGPoint(x: 40, y: 32),
                stageSize: phoneLandscape, safe: phoneSafe, fullscreen: true, controlsVisible: false, scrubbing: false
            ) == .rejected,
            "diagonal/horizontal pan rejected by direction lock"
        )
        require(
            MobileStageGestureArbitrator.adjustedLevel(initial: 0.5, deltaY: -500, stageHeight: 393) == 1.0
            && MobileStageGestureArbitrator.adjustedLevel(initial: 0.5, deltaY: 500, stageHeight: 393) == 0.0,
            "brightness and volume strictly clamp to [0, 1]"
        )

        // 5. Exhaustive multi-device & split-view non-overlapping overlay geometry verification.
        let viewports: [(CGSize, MobileEdgeInsets, Bool)] = [
            (CGSize(width: 375, height: 211), MobileEdgeInsets(), false),                                      // iPhone SE inline
            (CGSize(width: 393, height: 221), MobileEdgeInsets(), false),                                      // iPhone 17 inline
            (CGSize(width: 667, height: 375), MobileEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0), true), // iPhone SE landscape
            (CGSize(width: 852, height: 393), phoneSafe, true),                                                // iPhone 17 landscape
            (CGSize(width: 956, height: 440), MobileEdgeInsets(), true),                                       // iPhone 17 PM landscape
            (CGSize(width: 320, height: 568), MobileEdgeInsets(), true),                                       // iPad 1/3 Split View / Slide Over
            (CGSize(width: 375, height: 820), MobileEdgeInsets(), true),                                       // iPad narrow Split View fullscreen
            (CGSize(width: 500, height: 820), MobileEdgeInsets(), true),                                       // iPad medium Split View fullscreen
            (CGSize(width: 1194, height: 834), MobileEdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), true), // iPad Pro 11"
            (CGSize(width: 1366, height: 1024), MobileEdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), true) // iPad Pro 13"
        ]
        for (size, safe, fs) in viewports {
            for controls in [false, true] {
                for hud in [false, true] {
                    for topCap in [false, true] {
                        let zones = MobileStageZones.compute(
                            stageSize: size, safe: safe, fullscreen: fs, showingControls: controls,
                            showCaptionDebug: true, showStats: true, hasActiveHUD: hud, topCaptions: topCap
                        )
                        func disjoint(_ a: CGRect?, _ b: CGRect?) -> Bool {
                            guard let a, let b, !a.isEmpty, !b.isEmpty else { return true }
                            return !a.insetBy(dx: 0.5, dy: 0.5).intersects(b.insetBy(dx: 0.5, dy: 0.5))
                        }
                        require(disjoint(zones.captionDebug, zones.transport), "captionDebug never overlaps transport at \(size)")
                        require(disjoint(zones.captionDebug, zones.header), "captionDebug never overlaps header at \(size)")
                        require(disjoint(zones.captionDebug, zones.timeline), "captionDebug never overlaps timeline at \(size)")
                        require(disjoint(zones.captionDebug, zones.streamStats), "captionDebug never overlaps streamStats at \(size)")
                        require(disjoint(zones.captionDebug, zones.gestureHUD), "captionDebug never overlaps gestureHUD at \(size)")
                        require(disjoint(zones.streamStats, zones.transport), "streamStats never overlaps transport at \(size)")
                        require(disjoint(zones.streamStats, zones.gestureHUD), "streamStats never overlaps gestureHUD at \(size)")
                        require(disjoint(zones.gestureHUD, zones.transport), "gestureHUD never overlaps transport at \(size)")
                        if let hudRect = zones.gestureHUD {
                            require(
                                abs(hudRect.midX - size.width * 0.5) < 0.01 && abs(hudRect.midY - size.height * 0.5) < 0.01,
                                "gestureHUD strictly dead-centered at physical (w/2, h/2) for \(size), got (\(hudRect.midX), \(hudRect.midY))"
                            )
                        }
                        if !zones.transport.isEmpty {
                            require(
                                abs(zones.transport.midX - size.width * 0.5) < 0.01 && abs(zones.transport.midY - size.height * 0.5) < 0.01,
                                "transport strictly dead-centered at physical (w/2, h/2) for \(size)"
                            )
                        }
                    }
                }
            }
        }
        print("PASS mobile background lifecycle, 2x hold speed, edge-back, fullscreen brightness/volume arbitration and zero-overlap geometry")
    }
}
