import CoreGraphics
import Foundation

/// Pure, platform-agnostic mobile lifecycle, gesture arbitration, and layout policies.
/// Compiled on macOS (`check.sh`) and iOS so every edge case is deterministically verified.
enum MobileBackgroundPolicy {
    enum Transition: Equatable {
        case keepVideoForPiP
        case continueAudioDisableVideo
        case pauseAndDisableVideo
    }

    static func onEnterBackground(
        mode: BackgroundPlaybackMode,
        intended: Bool,
        pipActive: Bool,
        pipPossible: Bool
    ) -> Transition {
        if pipActive {
            return intended ? .keepVideoForPiP : .keepVideoForPiP
        }
        guard intended else {
            return .pauseAndDisableVideo
        }
        switch mode {
        case .pip:
            return pipPossible ? .keepVideoForPiP : .continueAudioDisableVideo
        case .audio:
            return .continueAudioDisableVideo
        case .off:
            return .pauseAndDisableVideo
        }
    }

    static func allowsAutomaticPiP(mode: BackgroundPlaybackMode, intended: Bool, hasError: Bool, official: Bool) -> Bool {
        mode == .pip && intended && !hasError && !official
    }

    static func shouldPauseOnRouteChange(oldDeviceUnavailable: Bool, intended: Bool) -> Bool {
        oldDeviceUnavailable && intended
    }

    struct InterruptionTracker: Equatable {
        private(set) var resumeAfterInterruption = false

        mutating func began(currentlyIntended: Bool) -> Bool {
            resumeAfterInterruption = currentlyIntended
            return currentlyIntended
        }

        mutating func ended(shouldResume: Bool) -> Bool {
            let restore = resumeAfterInterruption && shouldResume
            resumeAfterInterruption = false
            return restore
        }

        mutating func reset() {
            resumeAfterInterruption = false
        }
    }
}

struct TemporarySpeedState: Equatable {
    static let defaultHoldRate = 2.0
    private(set) var activeRate: Double?

    var isActive: Bool { activeRate != nil }

    mutating func activate(
        rate: Double = TemporarySpeedState.defaultHoldRate,
        intended: Bool,
        firstFrame: Bool,
        hasError: Bool,
        official: Bool,
        scrubbing: Bool
    ) -> Bool {
        guard intended && firstFrame && !hasError && !official && !scrubbing else {
            return false
        }
        let clamped = max(0.25, min(rate, 4.0))
        guard activeRate != clamped else { return false }
        activeRate = clamped
        return true
    }

    mutating func deactivate() -> Bool {
        guard activeRate != nil else { return false }
        activeRate = nil
        return true
    }

    func effectiveSpeed(base: Double) -> Double {
        activeRate ?? base
    }
}

struct MobileEdgeInsets: Equatable {
    var top: CGFloat = 0
    var leading: CGFloat = 0
    var bottom: CGFloat = 0
    var trailing: CGFloat = 0
}

enum MobileBackNavigation {
    enum Action: Equatable {
        case exitFullscreen
        case closePlayer
        case popExpandedShelf
        case popBrowseRoute
        case popNavigationStack
        case dismissModal
        case none
    }

    static func playerAction(isFullscreen: Bool) -> Action {
        isFullscreen ? .exitFullscreen : .closePlayer
    }

    static func homeAction(hasExpandedShelf: Bool, canGoBack: Bool, hasActiveModal: Bool) -> Action {
        guard !hasActiveModal else { return .none }
        if hasExpandedShelf { return .popExpandedShelf }
        if canGoBack { return .popBrowseRoute }
        return .none
    }

    static func modalAction(navigationDepth: Int) -> Action {
        navigationDepth > 1 ? .popNavigationStack : .dismissModal
    }
}

enum MobileStageGestureArbitrator {
    enum VerticalSide: Equatable {
        case brightness
        case volume
    }

    enum PanLock: Equatable {
        case undecided
        case vertical(VerticalSide)
        case enterFullscreen
        case rejected
    }

    static let directionThreshold: CGFloat = 12
    static let directionRatio: CGFloat = 1.45

    static func leftEdgeBackWidth(safe: MobileEdgeInsets) -> CGFloat {
        max(26, safe.leading + 18)
    }

    static func canStartLeftEdgeBack(
        at point: CGPoint,
        stageSize: CGSize,
        safe: MobileEdgeInsets,
        fullscreen: Bool,
        controlsVisible: Bool,
        scrubbing: Bool
    ) -> Bool {
        guard !scrubbing, stageSize.width > 0, stageSize.height > 0 else { return false }
        guard point.x >= 0, point.x <= leftEdgeBackWidth(safe: safe) else { return false }
        let topLimit: CGFloat = fullscreen && controlsVisible ? safe.top + 48 : max(safe.top, 8)
        let bottomLimit: CGFloat = fullscreen && controlsVisible
            ? stageSize.height - (safe.bottom + 54)
            : stageSize.height - max(safe.bottom, 12)
        return point.y >= topLimit && point.y <= max(topLimit, bottomLimit)
    }

    static func shouldCommitLeftEdgeBack(translation: CGPoint, velocityX: CGFloat) -> Bool {
        guard translation.x > 0, translation.x > abs(translation.y) * 1.35 else { return false }
        return translation.x >= 56 || (translation.x >= 26 && velocityX >= 420)
    }

    static func fullscreenVerticalZone(
        at start: CGPoint,
        stageSize: CGSize,
        safe: MobileEdgeInsets,
        controlsVisible: Bool,
        scrubbing: Bool
    ) -> VerticalSide? {
        guard !scrubbing, stageSize.width > 120, stageSize.height > 120 else { return nil }
        let leftGuard = max(leftEdgeBackWidth(safe: safe) + 4, 30)
        let rightGuard = stageSize.width - max(safe.trailing + 12, 22)
        let topGuard = max(safe.top + (controlsVisible ? 52 : 28), 34)
        let bottomGuard = stageSize.height - max(safe.bottom + (controlsVisible ? 58 : 32), 38)
        guard start.x >= leftGuard, start.x <= rightGuard,
              start.y >= topGuard, start.y <= bottomGuard else {
            return nil
        }
        return start.x < stageSize.width * 0.5 ? .brightness : .volume
    }

    static func lockPan(
        start: CGPoint,
        translation: CGPoint,
        stageSize: CGSize,
        safe: MobileEdgeInsets,
        fullscreen: Bool,
        controlsVisible: Bool,
        scrubbing: Bool
    ) -> PanLock {
        guard !scrubbing else { return .rejected }
        let dx = abs(translation.x)
        let dy = abs(translation.y)
        guard max(dx, dy) >= directionThreshold else { return .undecided }
        guard dy > dx * directionRatio else { return .rejected }
        if fullscreen {
            guard let side = fullscreenVerticalZone(
                at: start, stageSize: stageSize, safe: safe,
                controlsVisible: controlsVisible, scrubbing: scrubbing
            ) else {
                return .rejected
            }
            return .vertical(side)
        } else {
            // In inline mode, only an upward swipe enters fullscreen; downward drags never trigger brightness/volume.
            let leftGuard = leftEdgeBackWidth(safe: safe)
            guard start.x > leftGuard else { return .rejected }
            return translation.y < 0 ? .enterFullscreen : .rejected
        }
    }

    static func verticalSpan(for stageHeight: CGFloat) -> CGFloat {
        max(170, min(310, stageHeight * 0.62))
    }

    static func adjustedLevel(initial: Double, deltaY: CGFloat, stageHeight: CGFloat) -> Double {
        let span = verticalSpan(for: stageHeight)
        let raw = initial - Double(deltaY / span)
        return min(1.0, max(0.0, raw))
    }
}

struct MobileStageZones: Equatable {
    let header: CGRect
    let transport: CGRect
    let timeline: CGRect
    let captionDebug: CGRect?
    let streamStats: CGRect?
    let gestureHUD: CGRect?

    /// Computes explicit non-overlapping stage rects for fullscreen and inline video stage.
    /// In inline mode (`!fullscreen`), `captionDebug` and `streamStats` dock below the video stage
    /// (`captionDebug == nil`, `streamStats == nil` on stage) so compact 16:9 stages never collide.
    static func compute(
        stageSize: CGSize,
        safe: MobileEdgeInsets,
        fullscreen: Bool,
        showingControls: Bool,
        showCaptionDebug: Bool,
        showStats: Bool,
        hasActiveHUD: Bool,
        topCaptions: Bool
    ) -> MobileStageZones {
        let w = max(1, stageSize.width)
        let h = max(1, stageSize.height)
        let headerHeight: CGFloat = 48
        let timelineHeight: CGFloat = 52
        let headerRect = showingControls
            ? CGRect(x: safe.leading, y: safe.top, width: max(1, w - safe.leading - safe.trailing), height: headerHeight)
            : .zero
        let timelineRect = fullscreen && showingControls
            ? CGRect(x: safe.leading, y: max(0, h - safe.bottom - timelineHeight),
                     width: max(1, w - safe.leading - safe.trailing), height: timelineHeight)
            : .zero

        let wide = w >= 560
        let transportW: CGFloat = wide ? 344 : 208
        let transportH: CGFloat = wide ? 68 : 56
        // When an active gesture/scrub/2x HUD is displayed in compact height, center transport hides cleanly.
        let showTransport = showingControls && !hasActiveHUD
        let transportRect = showTransport
            ? CGRect(x: (w - transportW) / 2, y: (h - transportH) / 2, width: transportW, height: transportH)
            : .zero

        let hudW: CGFloat = min(210, max(136, w * 0.26))
        let hudH: CGFloat = 36
        let topShelfY: CGFloat = safe.top + (showingControls ? headerHeight + 6 : 12)

        guard fullscreen else {
            let inlineHud: CGRect? = hasActiveHUD
                ? CGRect(x: (w - hudW) / 2, y: max(headerRect.maxY + 6, (h - hudH) / 2), width: hudW, height: hudH)
                : nil
            return MobileStageZones(
                header: headerRect,
                transport: transportRect,
                timeline: timelineRect,
                captionDebug: nil,
                streamStats: nil,
                gestureHUD: inlineHud
            )
        }

        let sidePad = max(safe.leading, safe.trailing) + 12
        let availHorizontal = max(120, w - sidePad * 2)
        // On narrow Split View / Slide Over widths (< 540pt), give Gesture HUD its own vertical band
        // so left/right telemetry columns and HUD never collide horizontally.
        let splitRowsForHUD = hasActiveHUD && availHorizontal < (hudW + 250)
        let centerGap = (hasActiveHUD && !splitRowsForHUD && !topCaptions) ? (hudW + 20) : 14
        let columnCap = max(84, (availHorizontal - centerGap) / 2)
        let badgeW = min(310, columnCap)

        let hudY: CGFloat = {
            if topCaptions {
                // Keep HUD out of top captions and above bottom telemetry shelf.
                return max(topShelfY + 48, (h - hudH) / 2)
            }
            return topShelfY
        }()
        let hudRect: CGRect? = hasActiveHUD
            ? CGRect(x: (w - hudW) / 2, y: hudY, width: hudW, height: hudH)
            : nil

        let telemetryTopY: CGFloat = (splitRowsForHUD && !topCaptions) ? (hudY + hudH + 6) : topShelfY
        let topBandMaxBottom = showTransport ? max(telemetryTopY + 28, transportRect.minY - 8) : (h - safe.bottom - 64)
        let bottomBandMinTop = showTransport
            ? min(h - safe.bottom - 90, transportRect.maxY + 8)
            : (hasActiveHUD && topCaptions ? hudY + hudH + 8 : safe.top + 60)
        let bottomShelfBottom = (showingControls ? timelineRect.minY : (h - safe.bottom)) - 8

        let placeAtBottom = topCaptions && (bottomShelfBottom - bottomBandMinTop >= 38)
        let badgeH: CGFloat = min(50, max(32, placeAtBottom ? (bottomShelfBottom - bottomBandMinTop) : (topBandMaxBottom - telemetryTopY)))
        let badgeY: CGFloat = placeAtBottom ? (bottomShelfBottom - badgeH) : telemetryTopY

        let debugRect = showCaptionDebug
            ? CGRect(x: sidePad, y: badgeY, width: badgeW, height: badgeH)
            : nil
        let statsRect = showStats
            ? CGRect(x: max(sidePad, w - sidePad - badgeW), y: badgeY, width: badgeW, height: badgeH)
            : nil

        return MobileStageZones(
            header: headerRect,
            transport: transportRect,
            timeline: timelineRect,
            captionDebug: debugRect,
            streamStats: statsRect,
            gestureHUD: hudRect
        )
    }
}
