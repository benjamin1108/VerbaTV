import SwiftUI

/// Shows the operation confirmed by the service without taking focus from the
/// current card or intercepting playback gestures. VerbaModel owns the timeout.
struct AccountNotice: View {
    let message: String?
    #if os(tvOS)
    private let unit: CGFloat = 2
    #else
    private let unit: CGFloat = 1
    #endif

    var body: some View {
        Group {
            if let message, !message.isEmpty {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 15 * unit, weight: .semibold))
                    .foregroundStyle(Color.seaGlass)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .padding(.horizontal, 18 * unit).padding(.vertical, 10 * unit)
                    .background(Color.ink.opacity(0.96), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.seaGlass.opacity(0.5), lineWidth: unit))
                    .padding(.horizontal, 12 * unit).padding(.top, 6 * unit)
                    .accessibilityElement(children: .combine)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.16), value: message)
    }
}
