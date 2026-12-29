import SwiftUI
import UIKit

/// SwiftUI's touch long-press gesture and a tvOS Button can both resolve as
/// a click on release. Recognize the physical Select press and consume its click.
struct TVSelectButton<Label: View>: View {
    @Environment(\.isEnabled) private var enabled
    let focused: Bool
    let action: () -> Void
    let hold: (() -> Void)?
    @ViewBuilder let label: () -> Label
    @State private var consumed = false

    var body: some View {
        Button {
            guard !consumed else { return }
            action()
        } label: { label() }
        .background {
            if focused && enabled, let hold {
                SelectHold(phase: { state in
                    switch state {
                    case .began: consumed = true
                    case .ended:
                        guard consumed else { return }
                        // Let the original SwiftUI button receive its release before
                        // navigation disables the row. Otherwise it stays pressed.
                        DispatchQueue.main.async { hold() }
                    case .cancelled, .failed: consumed = false
                    default: break
                    }
                })
            }
        }
        .onChange(of: focused && enabled) { _, active in if active { consumed = false } }
    }
}

private struct SelectHold: UIViewRepresentable {
    let phase: (UIGestureRecognizer.State) -> Void

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var phase: ((UIGestureRecognizer.State) -> Void)?
        private lazy var recognizer: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
            gesture.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            gesture.allowedTouchTypes = []
            gesture.minimumPressDuration = 0.55
            gesture.cancelsTouchesInView = false
            gesture.delegate = self
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if recognizer.view !== window {
                recognizer.view?.removeGestureRecognizer(recognizer)
                window?.addGestureRecognizer(recognizer)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc private func pressed() {
            guard let window, window.isKeyWindow,
                  window.rootViewController?.presentedViewController == nil else { return }
            phase?(recognizer.state)
        }

        func detach() {
            recognizer.view?.removeGestureRecognizer(recognizer)
            phase = nil
        }
    }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.phase = phase
        return view
    }
    func updateUIView(_ uiView: Anchor, context: Context) { uiView.phase = phase }
    static func dismantleUIView(_ uiView: Anchor, coordinator: ()) { uiView.detach() }
}
