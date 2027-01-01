import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

enum MobileStageHUD: Equatable {
    case brightness(Double)
    case volume(Double)
    case speedHold(Double)
    case seekStep(Int)
    case aspectFill(Bool)

    var icon: String {
        switch self {
        case .brightness(let v):
            return v < 0.35 ? "sun.min.fill" : "sun.max.fill"
        case .volume(let v):
            if v <= 0.01 { return "speaker.slash.fill" }
            if v < 0.35 { return "speaker.wave.1.fill" }
            if v < 0.70 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .speedHold:
            return "forward.fill"
        case .seekStep(let seconds):
            return seconds < 0 ? "gobackward" : "goforward"
        case .aspectFill(let filled):
            return filled ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"
        }
    }

    var title: String {
        switch self {
        case .brightness(let v):
            return "亮度 \(Int((min(1, max(0, v)) * 100).rounded()))%"
        case .volume(let v):
            return "音量 \(Int((min(1, max(0, v)) * 100).rounded()))%"
        case .speedHold(let rate):
            return String(format: "%.1f× 倍速播放中", rate)
        case .seekStep(let seconds):
            return seconds < 0 ? "后退 \(abs(seconds)) 秒" : "前进 \(seconds) 秒"
        case .aspectFill(let filled):
            return filled ? "画面已铺满全屏" : "已恢复原始比例"
        }
    }

    var fraction: Double? {
        switch self {
        case .brightness(let v), .volume(let v):
            return min(1, max(0, v))
        case .speedHold, .seekStep, .aspectFill:
            return nil
        }
    }

    var accessibilityID: String {
        switch self {
        case .speedHold:
            return "player.speedHoldHUD"
        case .brightness, .volume, .seekStep, .aspectFill:
            return "player.gestureHUD"
        }
    }
}

struct MobileGestureHUDView: View {
    let hud: MobileStageHUD

    private var shortKindLabel: String? {
        switch hud {
        case .brightness: return "亮度"
        case .volume: return "音量"
        case .speedHold, .seekStep, .aspectFill: return nil
        }
    }

    private var percentageText: String? {
        guard let fraction = hud.fraction else { return nil }
        return "\(Int((min(1, max(0, fraction)) * 100).rounded()))%"
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: hud.icon)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(Color.mobileAccent)
                .frame(width: 18, height: 18)

            if let kind = shortKindLabel, let fraction = hud.fraction, let pct = percentageText {
                Text(kind)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.snow)
                    .fixedSize()

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.20))
                    Capsule().fill(Color.mobileAccent)
                        .frame(width: max(3, 64 * CGFloat(fraction)))
                }
                .frame(width: 64, height: 5)

                Text(pct)
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.snow.opacity(0.92))
                    .frame(width: 38, alignment: .trailing)
            } else {
                Text(hud.title)
                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.snow)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color(rgb: 0x070C13, alpha: 0.68)))
        }
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hud.title)
        .accessibilityIdentifier(hud.accessibilityID)
    }
}

/// Dedicated UIKit stage gesture recognizer view mounted behind interactive header/transport/timeline controls.
/// Eliminates double-tap button delays, prevents nested menu hit-test conflicts, and drives public brightness/volume APIs.
struct PlayerStageGestureOverlay: UIViewRepresentable {
    let fullscreen: Bool
    let isFilled: Bool
    let controlsVisible: Bool
    let scrubbing: Bool
    let safeInsets: MobileEdgeInsets
    let seekStep: Int
    let canHoldSpeed: Bool
    let onSingleTap: () -> Void
    let onDoubleTapLeft: () -> Void
    let onDoubleTapCenter: () -> Void
    let onDoubleTapRight: () -> Void
    let onEnterFullscreen: () -> Void
    let onSetFill: (Bool) -> Void
    let onHoldSpeedChanged: (Bool) -> Void
    let onHUDChanged: (MobileStageHUD?, Bool) -> Void
    let onUnmuteForVolume: () -> Void

    func makeUIView(context: Context) -> StageGestureView {
        let view = StageGestureView()
        view.configure(with: self)
        return view
    }

    func updateUIView(_ uiView: StageGestureView, context: Context) {
        uiView.configure(with: self)
    }

    final class StageGestureView: UIView, UIGestureRecognizerDelegate {
        private var config: PlayerStageGestureOverlay?
        private let volumeHost = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        private var panLock: MobileStageGestureArbitrator.PanLock = .undecided
        private var panStartPoint: CGPoint = .zero
        private var initialLevel: Double = 0.5
        private var simulatedVolume: Double = Double(AVAudioSession.sharedInstance().outputVolume)
        private var holdActive = false
        private var pinchCommitted = false
        private let feedback = UIImpactFeedbackGenerator(style: .light)
        private let zoomFeedback = UIImpactFeedbackGenerator(style: .medium)

        private lazy var singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        private lazy var doubleTap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            tap.numberOfTapsRequired = 2
            return tap
        }()
        private lazy var longPress: UILongPressGestureRecognizer = {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            press.minimumPressDuration = 0.36
            press.allowableMovement = 14
            return press
        }()
        private lazy var verticalPan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            return pan
        }()
        private lazy var pinchZoom = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isOpaque = false

            // Public MPVolumeView mounted invisibly inside window bounds suppresses duplicate system volume overlay
            // and exposes the public UISlider for hardware media volume control without appearing in VoiceOver.
            volumeHost.alpha = 0.01
            volumeHost.isUserInteractionEnabled = false
            volumeHost.isAccessibilityElement = false
            volumeHost.accessibilityElementsHidden = true
            volumeHost.clipsToBounds = true
            addSubview(volumeHost)

            singleTap.delegate = self
            doubleTap.delegate = self
            longPress.delegate = self
            verticalPan.delegate = self
            pinchZoom.delegate = self
            singleTap.require(toFail: doubleTap)
            singleTap.require(toFail: longPress)
            doubleTap.require(toFail: longPress)

            addGestureRecognizer(doubleTap)
            addGestureRecognizer(singleTap)
            addGestureRecognizer(longPress)
            addGestureRecognizer(verticalPan)
            addGestureRecognizer(pinchZoom)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func configure(with overlay: PlayerStageGestureOverlay) {
            config = overlay
            if (!overlay.canHoldSpeed || overlay.scrubbing) && holdActive {
                endHoldIfNeeded()
            }
        }

        private var systemVolumeSlider: UISlider? {
            volumeHost.subviews.compactMap { $0 as? UISlider }.first
        }

        private var activeScreen: UIScreen {
            window?.windowScene?.screen ?? UIScreen.main
        }

        private func currentVolumeLevel() -> Double {
            if let slider = systemVolumeSlider {
                return min(1, max(0, Double(slider.value)))
            }
            return min(1, max(0, simulatedVolume))
        }

        private func applyVolumeLevel(_ value: Double) {
            let clamped = min(1, max(0, value))
            simulatedVolume = clamped
            if let slider = systemVolumeSlider {
                slider.setValue(Float(clamped), animated: false)
                slider.sendActions(for: .valueChanged)
            }
            if clamped > 0.01 {
                config?.onUnmuteForVolume()
            }
        }

        @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, !holdActive, config?.scrubbing == false else { return }
            config?.onSingleTap()
        }

        @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, !holdActive, let cfg = config, !cfg.scrubbing else { return }
            let x = gesture.location(in: self).x
            let w = max(1, bounds.width)
            if x < w * 0.38 {
                cfg.onDoubleTapLeft()
                cfg.onHUDChanged(.seekStep(-cfg.seekStep), true)
            } else if x > w * 0.62 {
                cfg.onDoubleTapRight()
                cfg.onHUDChanged(.seekStep(cfg.seekStep), true)
            } else {
                cfg.onDoubleTapCenter()
            }
        }

        @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard let cfg = config else { return }
            switch gesture.state {
            case .began:
                guard cfg.canHoldSpeed, !cfg.scrubbing else { return }
                let point = gesture.location(in: self)
                let leftGuard = MobileStageGestureArbitrator.leftEdgeBackWidth(safe: cfg.safeInsets)
                guard point.x > leftGuard else { return }
                holdActive = true
                feedback.impactOccurred()
                cfg.onHoldSpeedChanged(true)
            case .ended, .cancelled, .failed:
                endHoldIfNeeded()
            default:
                break
            }
        }

        private func endHoldIfNeeded() {
            guard holdActive else { return }
            holdActive = false
            config?.onHoldSpeedChanged(false)
        }

        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let cfg = config, !cfg.scrubbing else { return }
            if holdActive { endHoldIfNeeded() }
            switch gesture.state {
            case .began:
                pinchCommitted = false
            case .changed:
                guard !pinchCommitted else { return }
                if cfg.fullscreen {
                    if gesture.scale >= 1.14 && !cfg.isFilled {
                        pinchCommitted = true
                        zoomFeedback.impactOccurred()
                        cfg.onSetFill(true)
                        cfg.onHUDChanged(.aspectFill(true), true)
                    } else if gesture.scale <= 0.88 && cfg.isFilled {
                        pinchCommitted = true
                        zoomFeedback.impactOccurred()
                        cfg.onSetFill(false)
                        cfg.onHUDChanged(.aspectFill(false), true)
                    }
                } else if gesture.scale >= 1.20 {
                    pinchCommitted = true
                    zoomFeedback.impactOccurred()
                    cfg.onEnterFullscreen()
                }
            case .ended, .cancelled, .failed:
                pinchCommitted = false
            default:
                break
            }
        }

        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let cfg = config, !holdActive else { return }
            switch gesture.state {
            case .began:
                panStartPoint = gesture.location(in: self)
                panLock = .undecided
            case .changed:
                let translation = gesture.translation(in: self)
                if panLock == .undecided {
                    panLock = MobileStageGestureArbitrator.lockPan(
                        start: panStartPoint,
                        translation: translation,
                        stageSize: bounds.size,
                        safe: cfg.safeInsets,
                        fullscreen: cfg.fullscreen,
                        controlsVisible: cfg.controlsVisible,
                        scrubbing: cfg.scrubbing
                    )
                    if case .vertical(let side) = panLock {
                        initialLevel = side == .brightness
                            ? min(1, max(0, Double(activeScreen.brightness)))
                            : currentVolumeLevel()
                    }
                }
                guard case .vertical(let side) = panLock else { return }
                // Subtract initial 12pt lock threshold so level changes smoothly without an initial jump.
                let effectiveDY = translation.y > 0
                    ? max(0, translation.y - MobileStageGestureArbitrator.directionThreshold)
                    : min(0, translation.y + MobileStageGestureArbitrator.directionThreshold)
                let level = MobileStageGestureArbitrator.adjustedLevel(
                    initial: initialLevel,
                    deltaY: effectiveDY,
                    stageHeight: max(1, bounds.height)
                )
                switch side {
                case .brightness:
                    activeScreen.brightness = CGFloat(level)
                    cfg.onHUDChanged(.brightness(level), false)
                case .volume:
                    applyVolumeLevel(level)
                    cfg.onHUDChanged(.volume(level), false)
                }
            case .ended:
                let translation = gesture.translation(in: self)
                if panLock == .enterFullscreen, !cfg.fullscreen,
                   translation.y <= -48, abs(translation.y) > 1.5 * abs(translation.x) {
                    cfg.onEnterFullscreen()
                } else if case .vertical(let side) = panLock {
                    let current = side == .brightness
                        ? min(1, max(0, Double(activeScreen.brightness)))
                        : currentVolumeLevel()
                    cfg.onHUDChanged(side == .brightness ? .brightness(current) : .volume(current), true)
                }
                panLock = .undecided
            case .cancelled, .failed:
                if case .vertical = panLock {
                    cfg.onHUDChanged(nil, true)
                }
                panLock = .undecided
            default:
                break
            }
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let cfg = config, !cfg.scrubbing else { return false }
            let loc = gestureRecognizer.location(in: self)
            let leftEdge = MobileStageGestureArbitrator.leftEdgeBackWidth(safe: cfg.safeInsets)
            // Never compete with the native left-edge back gesture.
            if gestureRecognizer === verticalPan || gestureRecognizer === longPress {
                if loc.x <= leftEdge { return false }
            }
            if gestureRecognizer === verticalPan {
                let vel = verticalPan.velocity(in: self)
                if abs(vel.x) > 40 && abs(vel.x) > abs(vel.y) * 1.35 {
                    return false
                }
                if cfg.fullscreen {
                    return MobileStageGestureArbitrator.fullscreenVerticalZone(
                        at: loc, stageSize: bounds.size, safe: cfg.safeInsets,
                        controlsVisible: cfg.controlsVisible, scrubbing: cfg.scrubbing
                    ) != nil
                }
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

/// Attaches a genuine left-edge swipe-right back recognizer to the hosting UIKit container.
/// Pops `UINavigationController` subpages first when inside a navigation stack (`depth > 1`),
/// and invokes `onBack` when at the root of a player, sheet, fullscreen cover, or secondary browse route.
private struct EdgeBackSwipeInstaller: UIViewRepresentable {
    let enabled: Bool
    let prefersNavigationPop: Bool
    let onBack: () -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.update(enabled: enabled, prefersNavigationPop: prefersNavigationPop, onBack: onBack)
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.update(enabled: enabled, prefersNavigationPop: prefersNavigationPop, onBack: onBack)
    }

    final class ProbeView: UIView, UIGestureRecognizerDelegate {
        private var enabled = true
        private var prefersNavigationPop = true
        private var onBack: (() -> Void)?
        private weak var attachedHost: UIView?
        private weak var attachedWindow: UIWindow?
        private lazy var edgePan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            return pan
        }()
        private lazy var bezelPan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleBezelPan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            return pan
        }()

        deinit {
            attachedHost?.removeGestureRecognizer(edgePan)
            attachedWindow?.removeGestureRecognizer(bezelPan)
        }

        func update(enabled: Bool, prefersNavigationPop: Bool, onBack: @escaping () -> Void) {
            self.enabled = enabled
            self.prefersNavigationPop = prefersNavigationPop
            self.onBack = onBack
            edgePan.isEnabled = enabled
            bezelPan.isEnabled = enabled
            attachIfNeeded()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                attachedHost?.removeGestureRecognizer(edgePan)
                attachedHost = nil
                attachedWindow?.removeGestureRecognizer(bezelPan)
                attachedWindow = nil
            } else {
                attachIfNeeded()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attachIfNeeded()
        }

        private func enclosingViewController() -> UIViewController? {
            var responder: UIResponder? = self
            var best: UIViewController?
            while let current = responder {
                if let vc = current as? UIViewController {
                    best = vc
                    break
                }
                responder = current.next
            }
            return best
        }

        private func isTopMostActiveContext() -> Bool {
            guard let ownVC = enclosingViewController(), let win = window, var top = win.rootViewController else {
                return false
            }
            while let presented = top.presentedViewController, !presented.isBeingDismissed {
                top = presented
            }
            if top === ownVC { return true }
            var cursor: UIViewController? = ownVC
            while let current = cursor {
                if current === top { return true }
                cursor = current.parent
            }
            return findNavigationController(from: top) === findNavigationController(from: ownVC) && findNavigationController(from: top) != nil
        }

        private func findNavigationController(from root: UIViewController?) -> UINavigationController? {
            guard let root else { return nil }
            if let nav = root as? UINavigationController { return nav }
            if let nav = root.navigationController { return nav }
            for child in root.children {
                if let found = findNavigationController(from: child) {
                    return found
                }
            }
            return nil
        }

        private func resolveHostView() -> UIView? {
            guard window != nil else { return nil }
            if let nav = findNavigationController(from: enclosingViewController()) {
                return nav.view
            }
            return enclosingViewController()?.view ?? superview
        }

        private func activeNavigationController() -> UINavigationController? {
            findNavigationController(from: enclosingViewController())
        }

        private func attachIfNeeded() {
            guard let win = window, let target = resolveHostView() else { return }
            if attachedHost !== target {
                attachedHost?.removeGestureRecognizer(edgePan)
                target.addGestureRecognizer(edgePan)
                attachedHost = target
            }
            // On iPad form/page sheets, the modal card is inset from the window's left bezel.
            // Attach bezelPan on the window so swiping from the physical iPad left bezel also navigates back.
            if attachedWindow !== win {
                attachedWindow?.removeGestureRecognizer(bezelPan)
                win.addGestureRecognizer(bezelPan)
                attachedWindow = win
            }
            edgePan.isEnabled = enabled
            bezelPan.isEnabled = enabled
        }

        private func performBack() {
            if prefersNavigationPop,
               let nav = activeNavigationController(),
               nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
                return
            }
            onBack?()
        }

        @objc private func handleEdgePan(_ gesture: UIPanGestureRecognizer) {
            guard enabled, isTopMostActiveContext(), let host = attachedHost else { return }
            if gesture.state == .ended {
                let translation = gesture.translation(in: host)
                let velocity = gesture.velocity(in: host)
                guard MobileStageGestureArbitrator.shouldCommitLeftEdgeBack(
                    translation: translation, velocityX: velocity.x
                ) else { return }
                performBack()
            }
        }

        @objc private func handleBezelPan(_ gesture: UIPanGestureRecognizer) {
            guard enabled, isTopMostActiveContext(), let win = attachedWindow else { return }
            if gesture.state == .ended {
                let translation = gesture.translation(in: win)
                let velocity = gesture.velocity(in: win)
                guard MobileStageGestureArbitrator.shouldCommitLeftEdgeBack(
                    translation: translation, velocityX: velocity.x
                ) else { return }
                performBack()
            }
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, isTopMostActiveContext() else { return false }
            if gestureRecognizer === edgePan, let host = attachedHost {
                let location = edgePan.location(in: host)
                let safe = host.safeAreaInsets
                let edgeLimit = max(28, safe.left + 20)
                guard location.x >= 0, location.x <= edgeLimit else { return false }
                if let hit = host.hitTest(location, with: nil), isInsideSlider(hit) {
                    return false
                }
                let velocity = edgePan.velocity(in: host)
                let trans = edgePan.translation(in: host)
                if abs(velocity.x) < 1 && abs(velocity.y) < 1 {
                    return trans.x >= 0 && trans.x >= abs(trans.y)
                }
                return velocity.x > 0 && velocity.x > abs(velocity.y) * 1.15
            }
            if gestureRecognizer === bezelPan, let win = attachedWindow {
                // Only needed when the active modal card does not already start at the window's left edge.
                if let host = attachedHost {
                    let hostOriginX = host.convert(CGPoint.zero, to: win).x
                    if hostOriginX <= 8 { return false }
                }
                let location = bezelPan.location(in: win)
                let edgeLimit = max(30, win.safeAreaInsets.left + 20)
                guard location.x >= 0, location.x <= edgeLimit else { return false }
                if let hit = win.hitTest(location, with: nil), isInsideSlider(hit) {
                    return false
                }
                let velocity = bezelPan.velocity(in: win)
                let trans = bezelPan.translation(in: win)
                if abs(velocity.x) < 1 && abs(velocity.y) < 1 {
                    return trans.x >= 0 && trans.x >= abs(trans.y)
                }
                return velocity.x > 0 && velocity.x > abs(velocity.y) * 1.15
            }
            return false
        }

        private func isInsideSlider(_ hit: UIView) -> Bool {
            var cursor: UIView? = hit
            while let view = cursor {
                if view is UISlider { return true }
                cursor = view.superview
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard enabled, gestureRecognizer.numberOfTouches > 0, isTopMostActiveContext() else { return false }
            if gestureRecognizer === edgePan, let host = attachedHost {
                let loc = edgePan.location(in: host)
                let edgeLimit = max(28, host.safeAreaInsets.left + 20)
                if loc.x >= 0 && loc.x <= edgeLimit, otherGestureRecognizer !== bezelPan,
                   otherGestureRecognizer is UIPanGestureRecognizer {
                    return true
                }
            }
            if gestureRecognizer === bezelPan, let win = attachedWindow {
                let loc = bezelPan.location(in: win)
                let edgeLimit = max(30, win.safeAreaInsets.left + 20)
                if loc.x >= 0 && loc.x <= edgeLimit, otherGestureRecognizer !== edgePan,
                   otherGestureRecognizer is UIPanGestureRecognizer {
                    return true
                }
            }
            return false
        }
    }
}

extension View {
    func mobileEdgeBack(enabled: Bool = true, prefersNavigationPop: Bool = true, action: @escaping () -> Void) -> some View {
        background(EdgeBackSwipeInstaller(enabled: enabled, prefersNavigationPop: prefersNavigationPop, onBack: action))
    }
}
