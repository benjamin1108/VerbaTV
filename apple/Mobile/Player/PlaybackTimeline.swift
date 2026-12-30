import SwiftUI
import UIKit

/// Keep UIKit's adjustable accessibility control and let touch start anywhere on the rail.
/// The displayed thumb follows the finger. A drag only asks the player to seek on release.
struct PlaybackTimeline: UIViewRepresentable {
    let position: Double
    let duration: Double
    let buffered: Double
    let chapters: [Chapter]
    @Binding var draft: Double?
    let commit: (Double) -> Void

    func makeUIView(context: Context) -> Rail {
        let rail = Rail()
        rail.accessibilityLabel = "播放位置"
        rail.addTarget(rail, action: #selector(Rail.adjusted), for: .valueChanged)
        return rail
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Rail, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: 44)
    }

    func updateUIView(_ rail: Rail, context: Context) {
        rail.preview = { draft = $0 }
        rail.seek = commit
        rail.end = duration
        rail.played = position
        rail.buffered = buffered
        if rail.chapters != chapters { rail.chapters = chapters }
        if !rail.dragging {
            rail.value = Float(rail.fraction(position))
            rail.accessibilityValue = position.mediaTime + " / " + duration.mediaTime
        }
        rail.setNeedsLayout()
    }

    final class Rail: UISlider {
        var preview: ((Double?) -> Void)?
        var seek: ((Double) -> Void)?
        var end = 0.0
        var played = 0.0
        var buffered = 0.0
        var chapters = [Chapter]()
        private(set) var dragging = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            minimumTrackTintColor = .clear
            maximumTrackTintColor = .clear
            let thumb = UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14)).image { _ in
                UIColor(Color.seaGlass).setFill()
                UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 14, height: 14)).fill()
            }
            setThumbImage(thumb, for: .normal)
            setThumbImage(thumb, for: .highlighted)
            isOpaque = false
            // UISlider owns private thumb tracking. One continuous recognizer
            // covers taps and drags starting anywhere on the rail, including
            // releases outside it. VoiceOver remains a native slider action.
            let touch = UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:)))
            touch.minimumPressDuration = 0
            touch.allowableMovement = .greatestFiniteMagnitude
            addGestureRecognizer(touch)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func fraction(_ seconds: Double) -> CGFloat {
            guard seconds.isFinite, end.isFinite, end > 0 else { return 0 }
            return min(1, max(0, seconds / end))
        }

        private var rail: CGRect {
            let track = trackRect(forBounds: bounds)
            let start = thumbRect(forBounds: bounds, trackRect: track, value: 0).midX
            let finish = thumbRect(forBounds: bounds, trackRect: track, value: 1).midX
            let h: CGFloat = dragging ? 7 : 4
            return CGRect(x: start, y: bounds.midY - h / 2, width: max(1, finish - start), height: h)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            let bar = rail
            let mask = UIBezierPath(roundedRect: bar, cornerRadius: bar.height / 2)
            mask.addClip()
            UIColor.white.withAlphaComponent(0.24).setFill()
            mask.fill()
            func paint(_ amount: CGFloat, _ color: UIColor) {
                color.setFill()
                UIRectFill(CGRect(x: bar.minX, y: bar.minY, width: bar.width * amount, height: bar.height))
            }
            paint(fraction(played + max(0, buffered)), .white.withAlphaComponent(0.58))
            paint(CGFloat(value), UIColor(Color.seaGlass))
            UIColor(Color.ink).setFill()
            var previous = bar.minX
            for chapter in chapters {
                let x = bar.minX + bar.width * fraction(chapter.time)
                if x - previous >= 6, bar.maxX - x >= 6 {
                    UIRectFill(CGRect(x: x - 1, y: bar.minY, width: 2, height: bar.height))
                    previous = x
                }
            }
        }

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { false }

        @objc private func scrub(_ gesture: UILongPressGestureRecognizer) {
            let bar = rail
            let x = gesture.location(in: self).x
            let fraction = min(1, max(0, (x - bar.minX) / bar.width))
            switch gesture.state {
            case .began, .changed:
                dragging = true
                value = Float(fraction)
                accessibilityValue = (fraction * end).mediaTime + " / " + end.mediaTime
                preview?(fraction * end)
            case .ended:
                dragging = false
                value = Float(fraction)
                preview?(nil)
                seek?(fraction * end)
            case .cancelled, .failed:
                dragging = false
                preview?(nil)
                value = Float(self.fraction(played))
            default: return
            }
            setNeedsDisplay()
        }

        // VoiceOver and keyboard adjustments do not produce touch events.
        @objc func adjusted() {
            if !dragging { seek?(Double(value) * end) }
        }
    }
}
