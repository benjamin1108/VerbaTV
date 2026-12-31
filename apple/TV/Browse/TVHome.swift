import SwiftUI

struct TVHome: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    @EnvironmentObject private var browse: BrowseState
    @State private var preview: Clip?
    @State private var showDots = false
    @State private var loading = true
    @State private var previous = ""
    @State private var presentedRevision: Int?
    @State private var playbackOrigin: String?
    @FocusState private var focus: String?
    @Environment(\.scenePhase) private var phase
    @State private var lastHome: Date?
    private var guest: Bool { model.profile.owner == "guest" }
    private var route: BrowseRoute { browse.route }
    private var spotlight: Bool { route.key == "home" && browse.options.spotlight }

    var body: some View {
        let groups = browse.shelves(model)
        ZStack(alignment: .top) {
            Color.ink
            if loading && !(route == .home && groups.contains { !$0.items.isEmpty }) {
                if showDots { WaitingDots(unit: 2, small: false).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else if route.key == "blocked" {
                blocked
            } else if route.key == "search" {
                TVSearch(groups: groups, focus: $focus)
            } else if guest && (route.requiresAccount || (route.key == "home" && groups.isEmpty)) {
                TVGuest(message: route.key == "home" ? model.error : nil, focus: $focus)
            } else if !groups.isEmpty {
                shelves(groups)
                    .onAppear { present(groups) }
                    .onChange(of: groups.first?.items.first?.id) { _, _ in present(groups) }
            } else {
                empty
            }
            header
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .defaultFocus($focus, playbackOrigin ?? (previous.isEmpty ? nil : previous), priority: .userInitiated)
        .task(id: browse.revision) {
            preview = nil
            loading = true
            showDots = false
            let timer = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { showDots = true }
            }
            defer { timer.cancel() }
            await browse.load(model)
            guard !Task.isCancelled else { return }
            if route.key == "home" { lastHome = Date() }
            loading = false
            if route.key != "search" { present(browse.shelves(model)) }
        }
        .onChange(of: model.accountRevision) { _, _ in browse.refresh() }
        .onChange(of: phase) { _, value in
            if value == .active, model.active == nil, nav.panel == nil, route == .home,
               let lastHome, Date().timeIntervalSince(lastHome) > 10_800 { browse.refresh() }
        }
        .onChange(of: focus) { _, f in
            if let f, nav.panel == nil, model.active == nil { previous = f }
        }
        .onChange(of: model.active) { old, active in
            if old == nil, let active {
                // Keep the launch card across automatic next/previous changes.
                let rows = browse.shelves(model)
                let origin = nav.browseOrigin ?? previous
                if rows.contains(where: { $0.item(forFocus: origin)?.id == active.id }) {
                    playbackOrigin = origin
                } else {
                    playbackOrigin = rows.first { row in row.items.contains { $0.id == active.id } }?.focusKey(active) ?? origin
                }
                nav.playbackOrigin = playbackOrigin
            } else if active == nil {
                nav.playbackOrigin = nil
                restoreFocus(to: playbackOrigin)
                playbackOrigin = nil
            }
        }
        .onChange(of: nav.panel) { _, panel in
            if panel == nil { restoreFocus(to: nav.takeReturnID()) }
            else { focus = nil }
        }
        .modifier(BrowseBack(enabled: browse.canGoBack) { if model.active == nil && nav.panel == nil { browse.back() } })
    }

    // Present the first completed source immediately. Subsequent sources may
    // add rows but must not take focus from the user's current selection.
    private func present(_ groups: [Shelf]) {
        let version = browse.revision
        guard presentedRevision != version, let row = groups.first(where: { !$0.items.isEmpty }),
              let first = row.items.first else { return }
        presentedRevision = version
        let target = browse.returnCard ?? row.focusKey(first)
        preview = groups.first?.item(forFocus: target)
        guard nav.panel == nil, model.active == nil else { return }
        DispatchQueue.main.async {
            guard version == browse.revision, nav.panel == nil, model.active == nil else { return }
            focus = target
        }
    }

    private func restoreFocus(to explicitID: String? = nil) {
        let destination = explicitID ?? previous
        guard !destination.isEmpty, model.active == nil, nav.panel == nil else { return }
        let version = browse.revision
        Task { @MainActor in
            // Let the focus engine commit the removal of the modal hierarchy first.
            try? await Task.sleep(for: .milliseconds(90))
            guard version == browse.revision, model.active == nil, nav.panel == nil,
                  !loading || presentedRevision == version else { return }
            focus = destination
        }
    }

    private var header: some View {
        HStack(spacing: 24) {
            Button { nav.push(.sidebar, returningTo: "#menu") } label: {
                HStack(spacing: 18) {
                    Image(systemName: "line.3.horizontal")
                    Text(route.title).lineLimit(1).frame(maxWidth: 320).fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 32).frame(height: 76)
            }.verbaButton(.chip).focused($focus, equals: "#menu")
            orb("magnifyingglass", "搜索") { browse.show(.search) }
            orb("person.crop.circle", "账号") { nav.push(guest && model.accounts.isEmpty ? .login : .accounts, returningTo: "#person.crop.circle") }
            if browse.options.captionsButton { orb("sparkles", "AI 双语字幕") { nav.push(.studio, returningTo: "#sparkles") } }
            orb("gearshape", "设置") { nav.push(.settings, returningTo: "#gearshape") }
            Spacer()
            if browse.options.showClock {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(context.date, style: .time).font(.system(size: 34, weight: .semibold))
                }
            }
            VerbaBrand(unit: 2)
        }.padding(.horizontal, 110).padding(.top, 42)
        .accessibilityElement(children: .contain)
        .focusSection()
    }

    private func orb(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 34, weight: .medium)).frame(width: 76, height: 76)
        }.verbaButton(.orb, selected: icon == "sparkles")
            .accessibilityLabel(label).focused($focus, equals: "#" + icon)
    }

    private func shelves(_ groups: [Shelf]) -> some View {
        let expanded = spotlight && preview != nil
        return VStack(spacing: 0) {
            if expanded, let preview {
                TVSpotlight(clip: preview, language: model.prefs.language)
                    .frame(height: 367).transition(.move(edge: .top).combined(with: .opacity))
            } else { Color.clear.frame(height: 155) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if let message = model.feedNotice {
                        HStack(spacing: 18) {
                            Text(message).font(.system(size: 27)).foregroundStyle(Color.secondaryText)
                            Button { browse.refresh() } label: { Text("重试").frame(width: 162, height: 72) }
                                .verbaButton(.secondary)
                        }.padding(.horizontal, 110)
                    }
                    ForEach(groups) { shelf in
                        TVShelf(shelf: shelf, tall: route.key == "shorts", focus: $focus)
                            .onChange(of: focus) { _, id in
                                guard let id, let item = shelf.item(forFocus: id) else { return }
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    preview = shelf.id == groups.first?.id ? item : nil
                                }
                            }
                    }
                }.padding(.bottom, 74)
            }.modifier(TVRowReturn(groups: groups))
        }
    }

    private var blocked: some View {
        VStack {
            if browse.options.blocked.isEmpty { Text("尚未屏蔽频道").foregroundStyle(Color.secondaryText) }
            else {
                ScrollView {
                    ForEach(browse.options.blocked.keys.sorted(), id: \.self) { id in
                        TVRow(browse.options.blocked[id] ?? id, value: "解除屏蔽") { browse.options.blocked[id] = nil }
                    }
                }
            }
        }.frame(width: 1200).padding(.top, 205)
    }

    private var empty: some View {
        VStack(spacing: 36) {
            Text(model.error ?? model.feedNotice ?? "此栏目暂无内容").font(.system(size: 34))
            Button { browse.refresh() } label: { Text("刷新").frame(width: 260, height: 86) }.verbaButton(.primary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BrowseBack: ViewModifier {
    let enabled: Bool
    let goBack: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.onExitCommand(perform: goBack) } else { content }
    }
}

struct TVSidebar: View {
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var nav: TVNavigation
    @FocusState private var current: String?
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 30) {
                VerbaBrand(unit: 2).padding(.leading, 20)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(browse.options.visible) { item in
                                TVRow(item.title, icon: item.icon, selected: browse.route == item) {
                                    browse.show(item)
                                    nav.clear()
                                }.focused($current, equals: item.id).id(item.id)
                            }
                            TVRow("AI 双语字幕", icon: "sparkles") { nav.push(.studio) }
                            TVRow("设置", icon: "gearshape") { nav.push(.settings) }
                        }
                    }.onAppear {
                        proxy.scrollTo(browse.route.id, anchor: .center)
                        DispatchQueue.main.async { current = browse.route.id }
                    }
                }
            }
            .padding(.leading, 72).padding(.trailing, 30).padding(.vertical, 60)
            .frame(width: 530)
            .background(Color.ink)
            Spacer()
        }
        .background(Color.black.opacity(0.65))
        .ignoresSafeArea()
        .tvBackAction(nav.pop)
    }
}
