import SwiftUI

@main
struct VerbaMobileApp: App {
    @StateObject private var model = VerbaModel()

    var body: some Scene {
        WindowGroup {
            MobileRoot(owner: model.profile.owner)
                .id(model.profile.owner)
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(.seaGlass)
        }
    }
}

enum MobilePanel: Identifiable {
    case studio, settings, filters, accounts, login, sidebar, queue, related, menu(Clip), comments(Clip), details(Clip), share(Clip)
    var id: String {
        switch self {
        case .studio: return "studio"
        case .settings: return "settings"
        case .filters: return "filters"
        case .accounts: return "accounts"
        case .login: return "login"
        case .sidebar: return "sidebar"
        case .queue: return "queue"
        case .related: return "related"
        case .menu(let clip): return "menu-" + clip.id
        case .comments(let clip): return "comments-" + clip.id
        case .details(let clip): return "details-" + clip.id
        case .share(let clip): return "share-" + clip.id
        }
    }
}

private struct MobileRoot: View {
    @EnvironmentObject private var model: VerbaModel
    @StateObject private var browse: BrowseState
    @StateObject private var orientation = PlaybackOrientation()
    @State private var panel: MobilePanel?

    init(owner: String) {
        _browse = StateObject(wrappedValue: BrowseState(owner: owner))
    }

    var body: some View {
        MobileHome(panel: $panel)
            .overlay(alignment: .top) { AccountNotice(message: model.notice) }
            .modifier(MobilePresentation(panel: $panel))
            .fullScreenCover(
                isPresented: Binding(get: { model.active != nil }, set: { if !$0 { model.closePlayer() } }),
                onDismiss: orientation.restore
            ) {
                if let clip = model.active, let playback = model.player {
                    MobilePlayer(clip: clip, playback: playback)
                        .overlay(alignment: .top) { AccountNotice(message: model.notice) }
                        .id(ObjectIdentifier(playback))
                        .environmentObject(orientation)
                        .background(PlaybackWindowReader(orientation: orientation))
                        .preferredColorScheme(.dark)
                }
            }
            .environmentObject(browse)
    }
}

/// Only the editor needs the whole window. A clip action starts playback once the
/// system has dismissed the sheet, never during its presentation transition.
struct MobilePresentation: ViewModifier {
    @Binding var panel: MobilePanel?
    @State private var deferred: (() -> Void)?
    private var studio: Bool { if case .studio = panel { return true }; return false }

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(get: { studio }, set: { if !$0 { panel = nil } })) {
                MobileSheet(item: .studio, deferred: $deferred)
            }
            .sheet(item: Binding(get: { studio ? nil : panel }, set: { panel = $0 }), onDismiss: {
                let action = deferred
                deferred = nil
                action?()
            }) { item in
                MobileSheet(item: item, deferred: $deferred).presentationBackground(Color.ink)
            }
    }
}

struct MobileSheet: View {
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var model: VerbaModel
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?
    let item: MobilePanel
    @Binding var deferred: (() -> Void)?
    var body: some View {
        switch item {
        case .studio:
            MobileStudio(model: model) { dismiss() }
        case .filters:
            MobileSearchFilters(browse.filters)
                .mobileEdgeBack(enabled: true, prefersNavigationPop: true) { dismiss() }
        case .login:
            MobileLogin(model: model) { dismiss() }
                .mobileEdgeBack(enabled: true, prefersNavigationPop: true) { dismiss() }
        default:
            NavigationStack {
                Group {
                    switch item {
                    case .settings: MobileSettings()
                    case .accounts: MobileAccounts()
                    case .sidebar: MobileSidebar()
                    case .queue: MobileQueue(deferred: $deferred)
                    case .related:
                        if let player = model.player { MobileRecommendations(player: player, deferred: $deferred) }
                    case .menu(let clip): MobileClipActions(clip: clip, deferred: $deferred)
                    case .comments(let clip): MobileClipInfo(clip: clip, comments: true)
                    case .details(let clip): MobileClipInfo(clip: clip, comments: false)
                    case .share(let clip): MobileShare(clip: clip)
                    case .login, .studio, .filters: EmptyView()
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
            }
            .mobileEdgeBack(enabled: true, prefersNavigationPop: true) { dismiss() }
            .onChange(of: model.error) { _, error in issue = error }
            .alert("Verba TV", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好") { issue = nil; model.error = nil }
            } message: { Text(issue ?? "") }
            .scrollContentBackground(.hidden)
            .background(Color.ink)
        }
    }
}

struct RoundAction: View {
    let name: String
    let label: String
    var highlighted = false
    let action: () -> Void
    init(_ name: String, _ label: String, highlighted: Bool = false, action: @escaping () -> Void) {
        self.name = name
        self.label = label
        self.highlighted = highlighted
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 18, weight: .medium))
                .foregroundStyle(highlighted ? Color.seaGlass : Color.snow)
                .frame(width: 40, height: 40)
                .background(Color(rgb: 0x1B3041, alpha: 0.86), in: Circle())
                .overlay(Circle().strokeBorder(Color(rgb: 0x445B6C), lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}
