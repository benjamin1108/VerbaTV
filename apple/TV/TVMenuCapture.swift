import SwiftUI
import UIKit

/// A foreground screen can appear before the focus engine selects a button.
/// Scope Menu to its window until a child surface or a system dialog takes over.
struct TVMenuCapture: UIViewRepresentable {
    let enabled: Bool
    let action: () -> Void

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var action: (() -> Void)?
        private lazy var menu: UITapGestureRecognizer = {
            let gesture = UITapGestureRecognizer(target: self, action: #selector(pressed))
            gesture.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            gesture.allowedTouchTypes = []
            gesture.delegate = self
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            connect()
        }

        func connect() {
            let desired = action == nil ? nil : window
            guard menu.view !== desired else { return }
            menu.view?.removeGestureRecognizer(menu)
            desired?.addGestureRecognizer(menu)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            guard let window, window.isKeyWindow, action != nil else { return false }
            return window.rootViewController?.presentedViewController == nil
        }

        @objc private func pressed() {
            guard menu.state == .ended, let window, window.isKeyWindow,
                  window.rootViewController?.presentedViewController == nil else { return }
            action?()
        }
    }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ uiView: Anchor, context: Context) {
        uiView.action = enabled ? action : nil
        uiView.connect()
    }

    static func dismantleUIView(_ uiView: Anchor, coordinator: ()) {
        uiView.action = nil
        uiView.connect()
    }
}

typealias TVPlayerExit = TVMenuCapture

private struct TVBackResponder: ViewModifier {
    let enabled: Bool
    let action: () -> Void
    @State private var lastMenu: TimeInterval = 0

    func body(content: Content) -> some View {
        content
            .background { TVMenuCapture(enabled: enabled, action: handle) }
            .onExitCommand(perform: handle)
    }

    private func handle() {
        // UIKit and the current SwiftUI focus chain may observe the same release.
        let now = ProcessInfo.processInfo.systemUptime
        guard enabled, now - lastMenu > 0.12 else { return }
        lastMenu = now
        action()
    }
}

extension View {
    func tvBackAction(enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        modifier(TVBackResponder(enabled: enabled, action: action))
    }
}
