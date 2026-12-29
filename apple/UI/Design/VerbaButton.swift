import SwiftUI

enum VerbaButtonKind {
    case primary, secondary, chip, orb, tab, row, tile, clear
}

struct VerbaButtonStyle: ButtonStyle {
    var kind: VerbaButtonKind = .secondary
    var selected = false
    var unit: CGFloat = 2
    func makeBody(configuration: Configuration) -> some View {
        VerbaButtonSurface(label: configuration.label, pressed: configuration.isPressed,
                           kind: kind, selected: selected, unit: unit)
    }
}

private struct VerbaButtonSurface<Content: View>: View {
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    let label: Content
    let pressed: Bool
    let kind: VerbaButtonKind
    let selected: Bool
    let unit: CGFloat
    var radius: CGFloat {
        switch kind {
        case .chip, .orb: return 48 * unit
        case .tab: return 9 * unit
        case .tile: return 12 * unit
        default: return 11 * unit
        }
    }

    var tint: Color {
        if kind == .primary || (focused && ![.tile, .clear, .row].contains(kind)) { return .ink }
        return selected || (kind == .row && focused) ? .seaGlass : .snow
    }

    var background: Color {
        switch kind {
        case .primary: return focused ? .snow : .seaGlass
        case .secondary: return focused ? .snow : Color(rgb: 0x192638)
        case .chip, .orb: return focused ? .seaGlass : Color(rgb: 0x1B3041, alpha: 0.89)
        case .tab: return focused ? .seaGlass : selected ? Color(rgb: 0x213945) : .clear
        case .row: return focused ? Color(rgb: 0x15363E) : .clear
        case .tile: return focused ? Color(rgb: 0x163A40) : Color(rgb: 0x112032)
        case .clear: return .clear
        }
    }
    var edge: Color {
        if kind == .clear { return .clear }
        if focused { return [.tile,.row].contains(kind) ? .seaGlass : .clear }
        if kind == .tile { return Color(rgb: 0x25384D) }
        if kind == .chip || kind == .orb { return Color(rgb: 0x445B6C) }
        return .clear
    }

    var body: some View {
        label
            .font(.system(size: 16 * unit, weight: .medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .background(background, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius)
                .strokeBorder(edge, lineWidth: (focused && kind == .tile ? 2 : 1) * unit))
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(pressed ? 0.966 : focused ? (kind == .row ? 1 : 1.018) : (kind == .row ? 0.986 : 1))
            .animation(.easeInOut(duration: 0.125), value: focused)
    }
}

extension View {
    func verbaButton(_ kind: VerbaButtonKind = .secondary, selected: Bool = false, unit: CGFloat = 2) -> some View {
        buttonStyle(VerbaButtonStyle(kind: kind, selected: selected, unit: unit))
    }
}
