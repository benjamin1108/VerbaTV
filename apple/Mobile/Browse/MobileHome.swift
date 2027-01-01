import SwiftUI

struct MobileHome: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @Environment(\.scenePhase) private var phase
    @Binding var panel: MobilePanel?
    @State private var loading = true
    @State private var showDots = false
    @State private var lastHome: Date?
    @State private var loadedRevision: Int?
    @State private var error: String?
    @FocusState private var typing: Bool

    private var guest: Bool { model.profile.owner == "guest" }
    private var route: BrowseRoute { browse.route }

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let groups = browse.shelves(model)
            let welcome = !loading && guest && (route.requiresAccount || (route == .home && groups.isEmpty))
            ZStack(alignment: .top) {
                Color.ink.ignoresSafeArea()
                if welcome {
                    MobileGuest(panel: $panel, message: route == .home ? model.error : nil)
                }
                VStack(spacing: 0) {
                    header(w)
                    if !welcome {
                        if route.key == "search" { searchBar }
                        if loading && groups.isEmpty {
                            ZStack {
                                if showDots { WaitingDots(unit: 1.25, small: false) }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if route.key == "blocked" { blocked }
                        else if route == .search { searchGuide }
                        else if groups.isEmpty { empty }
                        else { content(groups, available: w, height: h) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
        showDots = false
        let timer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { showDots = true }
        }
        defer { timer.cancel() }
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

    private func header(_ width: CGFloat) -> some View {
        HStack(spacing: width > 680 ? 10 : 2) {
            if let expanded = browse.expanded, let row = browse.shelves(model).first(where: { $0.id == expanded }) {
                RoundAction("chevron.left", "返回") { browse.expanded = nil }
                Text(row.title).font(.headline).lineLimit(1)
            } else {
                if browse.canGoBack {
                    RoundAction("chevron.left", "返回") { browse.back() }
                }
                RoundAction("line.3.horizontal", "栏目") { panel = .sidebar }
                if width > 680 {
                    Text(route.title).font(.headline).lineLimit(1).padding(.horizontal, 6)
                } else if route == .home {
                    VerbaBrand(unit: width > 370 ? 0.80 : 0.67).padding(.leading, 4)
                } else {
                    Text(route.title).font(.headline).lineLimit(1).padding(.leading, 5)
                }
            }
            Spacer(minLength: 0)
            if route.key != "search" {
                RoundAction("magnifyingglass", "搜索") { browse.show(.search) }
            }
            if width > 350 || route.key == "search" || route == .home {
                RoundAction("person.crop.circle", "账号") {
                    panel = guest && model.accounts.isEmpty ? .login : .accounts
                }
            }
            if browse.options.captionsButton && (width > 350 || route.key == "search") { RoundAction("sparkles", "AI 双语字幕", highlighted: true) { panel = .studio } }
            RoundAction("gearshape", "设置") { panel = .settings }
            if width > 680 {
                Spacer(minLength: 0)
                if browse.options.showClock {
                    TimelineView(.periodic(from: .now, by: 30)) { c in Text(c.date, style: .time).font(.headline) }
                }
                VerbaBrand(unit: 1.12)
            }
        }
        .padding(.horizontal, width > 680 ? 32 : 12).padding(.vertical, width > 680 ? 16 : 6)
    }

    private var searchBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet)
                TextField("搜索视频、频道或播放列表", text: $browse.query)
                    .focused($typing).submitLabel(.search).autocorrectionDisabled()
                    .onSubmit { browse.search(browse.query) }
                if !browse.query.isEmpty {
                    Button { browse.search("") } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.quiet).frame(width: 44, height: 44)
                    }.accessibilityLabel("清空")
                }
                Button { typing = false; panel = .filters } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(browse.filters.active ? Color.seaGlass : Color.snow)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("筛选")
                Button("搜索") { typing = false; browse.search(browse.query) }.foregroundStyle(Color.seaGlass)
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(Color.videoTile, in: RoundedRectangle(cornerRadius: 14))
            if browse.filters.active {
                HStack {
                    Text(browse.filters.summary).font(.subheadline).lineLimit(2)
                    Spacer()
                    Button("重置") { browse.apply(SearchFilters()) }
                        .foregroundStyle(Color.seaGlass).frame(minWidth: 52, minHeight: 44)
                }
            }
        }.padding(.horizontal, 16).padding(.bottom, 12)
    }

    private var searchGuide: some View {
        ScrollView {
            if !browse.options.recent.isEmpty {
                VStack(spacing: 2) {
                    HStack {
                        Text("最近搜索").font(.headline)
                        Spacer()
                        Button("清空记录") { browse.options.recent = [] }.foregroundStyle(Color.seaGlass)
                    }.padding(.bottom, 8)
                    ForEach(browse.options.recent, id: \.self) { term in
                        Button { typing = false; browse.search(term) } label: {
                            HStack { Image(systemName: "clock"); Text(term).lineLimit(1); Spacer() }.frame(minHeight: 44)
                        }
                        .contextMenu {
                            Button("清除此项", role: .destructive) { browse.options.recent.removeAll { $0 == term } }
                        }
                    }
                }.padding(.horizontal, 22)
            } else {
                VStack(spacing: 16) {
                    SearchWave().frame(width: 128, height: 54)
                    Text("搜索视频、频道或播放列表").font(.headline)
                    Text("在搜索框中输入文字，或使用系统听写。").font(.subheadline).foregroundStyle(Color.quiet)
                }.padding(.top, 72)
            }
        }.scrollDismissesKeyboard(.interactively)
    }

    private var blocked: some View {
        List {
            if browse.options.blocked.isEmpty { Text("尚未屏蔽频道") }
            ForEach(browse.options.blocked.keys.sorted(), id: \.self) { id in
                HStack {
                    Text(browse.options.blocked[id] ?? id)
                    Spacer()
                    Button("解除屏蔽") { browse.options.blocked[id] = nil }
                }
            }
        }.scrollContentBackground(.hidden)
    }

    private var empty: some View {
        VStack(spacing: 22) {
            Text(model.error ?? model.feedNotice ?? "此栏目暂无内容").font(.headline).multilineTextAlignment(.center)
            Button("刷新") { browse.refresh() }.buttonStyle(.bordered)
            if !route.isOffline && model.canLoadMore {
                Button("加载更多") { Task { await model.more() } }.buttonStyle(.bordered)
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func content(_ groups: [Shelf], available w: CGFloat, height h: CGFloat) -> some View {
        MobileShelves(groups: groups, width: w, height: h, panel: $panel, expanded: $browse.expanded)
            .id(route.id)
            .onChange(of: model.isLoading, initial: true) { _, busy in
                if !busy { MobileHomeReceipt.capture(model, browse: browse, phase: phase, mounted: true) }
            }
    }
}
