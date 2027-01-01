import SwiftUI
import UIKit

/// Lives for the whole player presentation. Changing tracks, clips or presenting
/// the subtitle editor must not undo an explicit fullscreen choice.
@MainActor
final class PlaybackOrientation: ObservableObject {
    @Published private(set) var isFullscreen = false
    @Published private(set) var windowSafeInsets = EdgeInsets()
    private weak var scene: UIWindowScene?
    private var wasWide: Bool?
    private var returnTo: UIInterfaceOrientationMask?
    private var requestID = UUID()

    fileprivate func update(window: UIWindow) {
        guard let current = window.windowScene, !window.bounds.isEmpty else { return }
        scene = current
        let uiInsets = window.safeAreaInsets
        let isRTL = window.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let mapped = EdgeInsets(
            top: uiInsets.top,
            leading: isRTL ? uiInsets.right : uiInsets.left,
            bottom: uiInsets.bottom,
            trailing: isRTL ? uiInsets.left : uiInsets.right
        )
        if windowSafeInsets != mapped {
            windowSafeInsets = mapped
        }

        // Use the actual player window. A narrow iPad window can be on a
        // landscape display, and showing controls changes the safe area.
        let wide = window.bounds.width > window.bounds.height
        guard wasWide != wide else { return }
        wasWide = wide
        if isFullscreen != wide { isFullscreen = wide }
        if !wide { returnTo = nil }
    }

    func enterFullscreen() {
        guard !isFullscreen else { return }
        isFullscreen = true
        guard let scene, wasWide == false else { return }
        let current = scene.effectiveGeometry.interfaceOrientation
        guard current.isPortrait else { return }
        returnTo = current == .portraitUpsideDown ? .portraitUpsideDown : .portrait
        request(.landscape)
    }

    func exitFullscreen() {
        guard isFullscreen else { return }
        isFullscreen = false
        if let returnTo {
            request(returnTo)
        } else if scene?.traitCollection.userInterfaceIdiom == .phone, wasWide == true {
            request(.portrait)
        }
        returnTo = nil
    }

    func restore() {
        if let returnTo { request(returnTo) }
        scene = nil
        wasWide = nil
        isFullscreen = false
        returnTo = nil
    }

    private func request(_ mask: UIInterfaceOrientationMask) {
        // One geometry request, never a persistent app-wide orientation lock.
        // If a windowing mode disallows rotation, keep the selected layout
        // within that window and don't try to rotate the device on dismissal.
        let id = UUID()
        requestID = id
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self] _ in
            guard let self, self.requestID == id else { return }
            self.returnTo = nil
        }
    }
}

struct PlaybackWindowReader: UIViewRepresentable {
    let orientation: PlaybackOrientation

    func makeUIView(context: Context) -> Reader {
        let view = Reader()
        view.isUserInteractionEnabled = false
        view.orientation = orientation
        return view
    }

    func updateUIView(_ view: Reader, context: Context) {}

    final class Reader: UIView {
        weak var orientation: PlaybackOrientation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportGeometry()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportGeometry()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            reportGeometry()
        }

        private func reportGeometry() {
            // Publish after the current SwiftUI layout pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.orientation?.update(window: window)
            }
        }
    }
}
