import SwiftUI

@main
struct VerbaTVApp: App {
    @StateObject private var model = VerbaModel()
    var body: some Scene {
        WindowGroup {
            TVRoot(owner: model.profile.owner)
                .id(model.profile.owner)
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(.seaGlass)
        }
    }
}

enum TVPanel: Equatable {
    case sidebar, studio, settings, filters, accounts, login, menu(Clip), share(Clip), comments(Clip), details(Clip)
}

@MainActor
final class TVNavigation: ObservableObject {
    @Published private(set) var stack: [TVPanel] = []
    var panel: TVPanel? { stack.last }
    private var returnID: String?
    var playbackOrigin: String?
    var browseOrigin: String? { returnID ?? playbackOrigin }

    func dismissStaleVideoPanel(for active: String) {
        switch stack.first {
        case .menu(let clip), .share(let clip), .details(let clip), .comments(let clip):
            if clip.id != active { clear() }
        default: break
        }
    }
    func push(_ next: TVPanel, returningTo target: String? = nil) {
        if stack.isEmpty { returnID = target }
        stack.append(next)
    }
    func takeReturnID() -> String? {
        defer { returnID = nil }
        return returnID
    }
    func pop() { if !stack.isEmpty { stack.removeLast() } }
    func clear() { stack.removeAll() }
}

struct TVRoot: View {
    @EnvironmentObject private var model: VerbaModel
    @StateObject private var browse: BrowseState
    @StateObject private var nav = TVNavigation()
    @State private var showingError = false

    init(owner: String) {
        _browse = StateObject(wrappedValue: BrowseState(owner: owner))
    }

    var body: some View {
        ZStack {
            Color.ink.ignoresSafeArea()
            TVHome()
                .disabled(nav.panel != nil || model.active != nil)
                .accessibilityHidden(nav.panel != nil || model.active != nil)
            if let clip = model.active, let player = model.player {
                TVPlayer(clip: clip, playback: player)
                    .id(ObjectIdentifier(player))
                    .disabled(nav.panel != nil)
                    .accessibilityHidden(nav.panel != nil)
            }
            if let panel = nav.panel {
                presented(panel)
            }
        }
        .overlay(alignment: .top) { AccountNotice(message: model.notice) }
        .environmentObject(nav)
        .environmentObject(browse)
        .foregroundStyle(Color.snow)
        .onChange(of: model.active?.id) { previous, id in
            if previous != nil, let id { nav.dismissStaleVideoPanel(for: id) }
        }
        .onChange(of: model.error) { _, error in
            showingError = error != nil && nav.panel != .login && (model.active != nil || !model.sections.isEmpty)
        }
        .alert("Verba TV", isPresented: $showingError) {
            Button("好") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    @ViewBuilder
    private func presented(_ panel: TVPanel) -> some View {
        switch panel {
        case .sidebar: TVSidebar()
        case .filters: TVSearchFilters(browse.filters)
        case .studio: TVStudio(model: model, close: nav.pop)
        case .settings: TVSettings()
        case .accounts: TVAccounts()
        case .login: TVLogin()
        case .menu(let clip): TVClipMenu(clip: clip)
        case .comments(let clip): TVClipText(clip: clip, comments: true)
        case .details(let clip): TVClipText(clip: clip, comments: false)
        case .share(let clip): TVShare(clip: clip)
        }
    }
}

struct TVSheet<Content: View>: View {
    let title: String
    var subtitle = ""
    var width: CGFloat = 1000
    var focusCloseOnAppear = false
    @FocusState private var closeFocused: Bool
    var close: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.78).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 20) {
                    Text(title).lineLimit(2).font(.system(size: 42, weight: .semibold))
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark").frame(width: 70, height: 70)
                    }.verbaButton(.orb).accessibilityLabel("关闭")
                        .focused($closeFocused)
                        .task {
                            guard focusCloseOnAppear else { return }
                            await Task.yield()
                            if !Task.isCancelled { closeFocused = true }
                        }
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 28)).foregroundStyle(Color.secondaryText).lineLimit(3)
                }
                content()
            }
            .padding(42).frame(width: width)
            .background(Color(rgb: 0x101C29), in: RoundedRectangle(cornerRadius: 40))
            .overlay(RoundedRectangle(cornerRadius: 40).stroke(Color(rgb: 0x34475B), lineWidth: 2))
        }.tvBackAction(close)
    }
}

struct TVRow: View {
    let label: String
    var icon = ""
    var value = ""
    var selected = false
    var action: () -> Void
    init(_ label: String, icon: String = "", value: String = "", selected: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.icon = icon
        self.value = value
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 20) {
                if !icon.isEmpty { Image(systemName: icon).frame(width: 46) }
                Text(label)
                Spacer()
                if !value.isEmpty { Text(value).font(.system(size: 27)).foregroundStyle(Color.secondaryText) }
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.seaGlass) }
            }.padding(.horizontal, 24).frame(height: 78)
        }.verbaButton(.row, selected: selected)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
