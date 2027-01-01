import SwiftUI

struct MobileHome: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @Environment(\.scenePhase) private var phase
    @Binding var panel: MobilePanel?
    @State private var loading = true
    @State private var lastHome: Date?
    @State private var loadedRevision: Int?
    @State private var error: String?
    @FocusState private var typing: Bool

    private var guest: Bool { model.profile.owner == "guest" }
    private var route: BrowseRoute { browse.route }

    private enum PrimaryTab: String, CaseIterable, Identifiable {
        case home, subscriptions, search, library
        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "首页"
            case .subscriptions: return "订阅"
            case .search: return "搜索"
            case .library: return "媒体库"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house"
            case .subscriptions: return "play.square.stack"
            case .search: return "magnifyingglass"
            case .library: return "books.vertical"
            }
        }

        var activeIcon: String {
            switch self {
            case .home: return "house.fill"
            case .subscriptions: return "play.square.stack.fill"
            case .search: return "magnifyingglass"
            case .library: return "books.vertical.fill"
            }
        }
    }

    private static let libraryKeys: Set<String> = [
        "history", "watchLater", "library", "playlists", "uploads", "queue", "blocked"
    ]

    private var activeTab: PrimaryTab {
        if route.key == "subscriptions" { return .subscriptions }
        if route.key == "search" { return .search }
        if Self.libraryKeys.contains(route.key) { return .library }
        return .home
    }

    private var discoveryPills: [BrowseRoute] {
        let excluded: Set<String> = ["subscriptions", "search", "history", "watchLater", "library", "playlists", "uploads", "queue", "blocked"]
        let items = browse.options.visible.filter { !excluded.contains($0.key) }
        return items.isEmpty ? [.home] : items
    }

    private var librarySubRoutes: [BrowseRoute] {
        let candidates: [BrowseRoute] = [
            .init("history", "历史记录", "clock.arrow.circlepath"),
            .init("watchLater", "稍后观看", "clock"),
            .init("playlists", "播放列表", "list.bullet.rectangle"),
            .init("library", "云端媒体库", "books.vertical"),
            .init("queue", "播放队列", "text.line.first.and.arrowtriangle.forward"),
            .init("blocked", "已屏蔽频道", "eye.slash")
        ]
        return candidates
    }

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let useSideRail = w >= 780 && h >= 440
            let contentWidth = useSideRail ? max(320, w - 196) : w
            let groups = browse.shelves(model)
            let welcome = !loading && guest && (route.requiresAccount || (route == .home && groups.isEmpty))

            ZStack(alignment: .bottom) {
                Color.mobileCanvas.ignoresSafeArea()

                HStack(spacing: 0) {
                    if useSideRail {
                        ipadSideRail
                        Divider().overlay(Color.mobileStroke)
                    }

                    VStack(spacing: 0) {
                        header(width: contentWidth, useSideRail: useSideRail)

                        if browse.expanded == nil && !browse.hasParent {
                            if activeTab == .home && discoveryPills.count > 1 && !welcome {
                                categoryStrip(routes: discoveryPills, horizontalMargin: contentWidth > 680 ? 28 : 16)
                            } else if activeTab == .library {
                                categoryStrip(routes: librarySubRoutes, horizontalMargin: contentWidth > 680 ? 28 : 16)
                            }
                        }

                        ZStack(alignment: .top) {
                            if welcome {
                                MobileGuest(panel: $panel, message: route == .home ? model.error : nil)
                            } else {
                                VStack(spacing: 0) {
                                    if route.key == "search" { searchBar }
                                    if loading && groups.isEmpty && route.key != "blocked" && route != .search {
                                        MobileFeedSkeleton(width: contentWidth)
                                    } else if route.key == "blocked" {
                                        blocked
                                    } else if route == .search {
                                        searchGuide
                                    } else if groups.isEmpty {
                                        empty
                                    } else {
                                        content(groups, available: contentWidth, height: h, bottomInset: useSideRail ? 28 : 88)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .frame(width: contentWidth, height: h, alignment: .top)
                }
                .frame(width: w, height: h, alignment: .topLeading)

                if !useSideRail {
                    iphoneBottomTabBar
                }
            }
        }
        .foregroundStyle(Color.snow)
        .mobileEdgeBack(
            enabled: panel == nil && model.active == nil && (browse.expanded != nil || browse.canGoBack),
            prefersNavigationPop: false
        ) {
            switch MobileBackNavigation.homeAction(
                hasExpandedShelf: browse.expanded != nil,
                canGoBack: browse.canGoBack,
                hasActiveModal: panel != nil || model.active != nil
            ) {
            case .popExpandedShelf:
                browse.expanded = nil
            case .popBrowseRoute:
                browse.back()
            default:
                break
            }
        }
        .task(id: browse.revision) { await load() }
        .onChange(of: model.accountRevision) { _, _ in browse.refresh() }
        .onChange(of: phase) { _, value in
            if value == .active, panel == nil, model.active == nil, route == .home, let lastHome,
               Date().timeIntervalSince(lastHome) > 10_800 { browse.refresh() }
        }
        .onChange(of: model.error) { _, value in
            if panel == nil, model.active == nil, !model.sections.isEmpty { error = value }
        }
        .alert("Verba TV", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func load() async {
        let revision = browse.revision
        guard loadedRevision != revision else { return }
        loading = true
        await browse.load(model)
        guard !Task.isCancelled, revision == browse.revision else { return }
        loadedRevision = revision
        if route == .home { lastHome = Date() }
        loading = false
        if browse.shelves(model).isEmpty {
            MobileHomeReceipt.capture(model, browse: browse, phase: phase, mounted: false)
        }
        typing = route == .search
    }

    private func selectPrimaryTab(_ tab: PrimaryTab) {
        browse.expanded = nil
        switch tab {
        case .home:
            browse.show(.home)
        case .subscriptions:
            browse.show(.init("subscriptions", "订阅", "rectangle.stack"))
        case .search:
            browse.show(.search)
        case .library:
            if !Self.libraryKeys.contains(route.key) {
                browse.show(.init("history", "历史记录", "clock.arrow.circlepath"))
            }
        }
    }

    // MARK: - Editorial Top Header (Left-aligned title, clean trailing actions, zero centered floating circles)

    private func header(width: CGFloat, useSideRail: Bool) -> some View {
        let margin: CGFloat = width > 680 ? 28 : 16
        return HStack(spacing: 8) {
            if let expanded = browse.expanded, let row = browse.shelves(model).first(where: { $0.id == expanded }) {
                backToolbarButton { browse.expanded = nil }
                Text(row.title.simplified(model.prefs.language))
                    .font(.system(size: 19, weight: .bold))
                    .lineLimit(1)
            } else if browse.hasParent {
                backToolbarButton { browse.back() }
                Text(route.title.simplified(model.prefs.language))
                    .font(.system(size: 19, weight: .bold))
                    .lineLimit(1)
            } else {
                if !useSideRail {
                    Button { panel = .sidebar } label: {
                        HStack(spacing: 7) {
                            VerbaMark().frame(width: 24, height: 24)
                            Text(route == .home ? "Verba" : route.title)
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.snow)
                                .lineLimit(1)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                    .accessibilityLabel("栏目")
                } else {
                    Text(route.title)
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)
                    Button { panel = .sidebar } label: {
                        Image(systemName: "slider.horizontal.below.square.filled.and.square")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.mobileMuted)
                            .frame(width: 38, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("栏目")
                }
            }

            Spacer(minLength: 8)

            if route.key != "search" {
                headerIconButton("magnifyingglass", label: "搜索") {
                    browse.show(.search)
                }
            }

            if browse.options.captionsButton && (width > 345 || route.key == "search") {
                Button { panel = .studio } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12.5, weight: .semibold))
                        if width >= 385 {
                            Text(model.profile.configured ? "双语" : "字幕")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .foregroundStyle(Color.mobileAccent)
                    .padding(.horizontal, width >= 385 ? 10 : 9)
                    .frame(height: 30)
                    .background(Color.mobileAccent.opacity(0.13), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.mobileAccent.opacity(0.32), lineWidth: 0.8))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle())
                .accessibilityLabel("AI 双语字幕")
            }

            Button {
                panel = guest && model.accounts.isEmpty ? .login : .accounts
            } label: {
                Group {
                    if guest {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Color.snow)
                    } else {
                        MobileChannelAvatar(name: model.account, size: 28)
                    }
                }
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(MobileTactileButtonStyle())
            .accessibilityLabel("账号")

            headerIconButton("gearshape", label: "设置") {
                panel = .settings
            }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 4)
    }

    private func backToolbarButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                Text("返回")
                    .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(Color.mobileAccent)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle())
        .accessibilityLabel("返回")
    }

    private func headerIconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.snow.opacity(0.92))
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle())
        .accessibilityLabel(label)
    }

    // MARK: - Horizontal Category Filter Pills

    private func categoryStrip(routes: [BrowseRoute], horizontalMargin: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(routes) { item in
                    let selected = route.id == item.id
                    let title = item == .home ? "推荐" : item.title
                    Button {
                        if route.id != item.id {
                            browse.show(item)
                        }
                    } label: {
                        Text(title)
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.mobileCanvas : Color.mobileMuted)
                            .padding(.horizontal, 13)
                            .frame(height: 31)
                            .background(
                                selected ? Color.snow : Color.mobileSurface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(selected ? .clear : Color.mobileStroke, lineWidth: 0.8)
                            )
                            .frame(minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                }
            }
            .padding(.horizontal, horizontalMargin)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Native Translucent iPhone Bottom Tab Bar & iPad Side Rail

    private var iphoneBottomTabBar: some View {
        HStack(spacing: 0) {
            ForEach(PrimaryTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    selectPrimaryTab(tab)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? tab.activeIcon : tab.icon)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.mobileAccent : Color.mobileMuted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle())
                .accessibilityIdentifier("tab." + tab.rawValue)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.mobileCanvas.opacity(0.76))
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.6)
        }
    }

    private var ipadSideRail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VerbaMark().frame(width: 26, height: 26)
                Text("Verba")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(PrimaryTab.allCases) { tab in
                        let selected = activeTab == tab
                        Button {
                            selectPrimaryTab(tab)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? tab.activeIcon : tab.icon)
                                    .font(.system(size: 15, weight: .medium))
                                    .frame(width: 20)
                                Text(tab.title)
                                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(selected ? Color.mobileAccent : Color.snow.opacity(0.84))
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(
                                selected ? Color.mobileAccent.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Divider()
                        .overlay(Color.mobileStroke)
                        .padding(.vertical, 8)

                    Text("发现分类")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.mobileMuted)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 2)

                    ForEach(discoveryPills.filter { $0 != .home }) { item in
                        let selected = route.id == item.id
                        Button { browse.show(item) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 14))
                                    .frame(width: 20)
                                Text(item.title)
                                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(selected ? Color.mobileAccent : Color.mobileMuted)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(
                                selected ? Color.mobileSurface : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
        }
        .frame(width: 196)
        .background(Color(rgb: 0x0B1018))
    }

    // MARK: - Search, Empty & Blocked States (Left-aligned editorial styling)

    private var searchBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.mobileMuted)
                TextField("搜索视频、频道或播放列表", text: $browse.query)
                    .focused($typing)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { browse.search(browse.query) }
                if !browse.query.isEmpty {
                    Button { browse.search("") } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.mobileMuted)
                            .frame(width: 38, height: 44)
                    }
                    .accessibilityLabel("清空")
                }
                Button { typing = false; panel = .filters } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(browse.filters.active ? Color.mobileAccent : Color.snow)
                        .frame(width: 40, height: 44)
                }
                .accessibilityLabel("筛选")
                Button("搜索") {
                    typing = false
                    browse.search(browse.query)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.mobileAccent)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )

            if browse.filters.active {
                HStack {
                    Text(browse.filters.summary)
                        .font(.footnote)
                        .foregroundStyle(Color.mobileMuted)
                        .lineLimit(2)
                    Spacer()
                    Button("重置") { browse.apply(SearchFilters()) }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.mobileAccent)
                        .frame(minWidth: 48, minHeight: 36)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var searchGuide: some View {
        ScrollView {
            if !browse.options.recent.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("最近搜索")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.mobileMuted)
                        Spacer()
                        Button("清空记录") { browse.options.recent = [] }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color.mobileAccent)
                    }
                    .padding(.bottom, 6)

                    ForEach(browse.options.recent, id: \.self) { term in
                        Button {
                            typing = false
                            browse.search(term)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(Color.mobileMuted)
                                Text(term)
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color.snow)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.left")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.mobileSubtle)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("清除此项", role: .destructive) {
                                browse.options.recent.removeAll { $0 == term }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 92)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    SearchWave()
                        .frame(width: 96, height: 40)
                    Text("搜索公开视频、创作者或播放列表")
                        .font(.title3.weight(.semibold))
                    Text("支持直接输入关键词、视频 ID 或使用键盘听写，搭配右上角筛选精准定位 4K / HDR 片源。")
                        .font(.subheadline)
                        .foregroundStyle(Color.mobileMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var blocked: some View {
        List {
            if browse.options.blocked.isEmpty {
                Text("当前没有已屏蔽的频道")
                    .foregroundStyle(Color.mobileMuted)
            }
            ForEach(browse.options.blocked.keys.sorted(), id: \.self) { id in
                HStack {
                    Text(browse.options.blocked[id] ?? id)
                    Spacer()
                    Button("解除屏蔽") { browse.options.blocked[id] = nil }
                        .foregroundStyle(Color.mobileAccent)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.mobileMuted)
            Text(model.error ?? model.feedNotice ?? "此栏目下暂无内容")
                .font(.headline)
                .foregroundStyle(Color.snow)
            HStack(spacing: 12) {
                Button("刷新") { browse.refresh() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.mobileAccent)
                    .foregroundStyle(Color.mobileCanvas)
                if !route.isOffline && model.canLoadMore {
                    Button("加载更多") { Task { await model.more() } }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func content(_ groups: [Shelf], available w: CGFloat, height h: CGFloat, bottomInset: CGFloat) -> some View {
        MobileShelves(
            groups: groups,
            width: w,
            height: h,
            bottomInset: bottomInset,
            panel: $panel,
            expanded: $browse.expanded
        )
        .id(route.id)
        .onChange(of: model.isLoading, initial: true) { _, busy in
            if !busy { MobileHomeReceipt.capture(model, browse: browse, phase: phase, mounted: true) }
        }
    }
}
