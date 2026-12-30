import SwiftUI

// A video can be visible in several rows at once. Give each occurrence
// its own focus value without changing the public accessibility identifier.
extension Shelf {
    func focusKey(_ item: Clip) -> String { "card.\(id.utf8.count).\(id).\(item.id)" }
    func item(forFocus key: String) -> Clip? {
        guard key.hasPrefix("card.\(id.utf8.count).\(id).") else { return nil }
        return items.first { focusKey($0) == key }
    }
}

/// Materialize the source shelf before it can scroll its own horizontal list.
/// Lazy stacks use the IDs of their ForEach data, not the composite focus keys.
struct TVRowReturn: ViewModifier {
    @EnvironmentObject private var browse: BrowseState
    let groups: [Shelf]

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content.task(id: browse.returnCard) {
                guard let key = browse.returnCard,
                      let shelf = groups.first(where: { $0.item(forFocus: key) != nil }) else { return }
                await Task.yield()
                guard !Task.isCancelled, browse.returnCard == key else { return }
                reader.scrollTo(shelf.id, anchor: .center)
            }
        }
    }
}

struct TVShelf: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    @EnvironmentObject private var browse: BrowseState
    let shelf: Shelf
    var tall = false
    let focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(shelf.title.simplified(model.prefs.language)).font(.system(size: 34, weight: .semibold))
                .lineLimit(1).padding(.horizontal, 110)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    cards
                }
                .task(id: browse.returnCard) {
                    guard let key = browse.returnCard, let clip = shelf.item(forFocus: key) else { return }
                    await Task.yield()
                    guard !Task.isCancelled, browse.returnCard == key else { return }
                    reader.scrollTo(clip.id, anchor: .center)
                }
            }
        }.focusSection()
    }

    private var cards: some View {
        LazyHStack(spacing: 30) {
            ForEach(shelf.items) { clip in
                let target = shelf.focusKey(clip)
                TVSelectButton(focused: focus.wrappedValue == target,
                               action: {
                    if let route = clip.linkedRoute { browse.show(route, push: true, from: target) }
                    else { browse.open(clip, model: model) }
                }, hold: { nav.push(.menu(clip), returningTo: target) }) {
                    ClipCard(clip: clip, language: model.prefs.language, progress: model.watched(clip),
                             width: tall ? 240 : 400, tall: tall, multiline: browse.options.multiline)
                }
                .verbaButton(.clear).focused(focus, equals: target)
                .accessibilityIdentifier("clip." + clip.id)
                .accessibilityValue(shelf.title.simplified(model.prefs.language))
                .observeTitle(clip, model: model)
                .task(id: browse.returnCard == target) {
                    guard browse.returnCard == target else { return }
                    // A card may be pre-rendered below the viewport. Wait for both
                    // scroll readers and the tvOS focus environment to commit.
                    try? await Task.sleep(for: .milliseconds(90))
                    guard !Task.isCancelled, browse.returnCard == target,
                          nav.panel == nil, model.active == nil else { return }
                    focus.wrappedValue = target
                    browse.didRestoreFocus(target)
                }
                .onAppear {
                    if model.canLoadMore(shelf.id), !browse.route.isOffline, shelf.items.last?.id == clip.id {
                        Task { await model.more(in: shelf.id) }
                    }
                }
            }
            if shelf.next != nil && !browse.route.isOffline {
                Button { Task { await model.more(in: shelf.id) } } label: {
                    Text(model.loadingRows.contains(shelf.id) ? "正在加载…" : "加载更多")
                        .frame(width: 240, height: 78)
                }.verbaButton(.secondary).disabled(!model.canLoadMore(shelf.id))
            }
        }.padding(.horizontal, 110).padding(.vertical, 6)
    }
}

struct TVSpotlight: View {
    let clip: Clip
    let language: String
    @State private var picked: Clip?

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Color.ink
                ZStack {
                    if let picked { ClipArt(clip: picked, spotlight: true) }
                    LinearGradient(colors: [.ink, Color.ink.opacity(0.875), Color.ink.opacity(0.333), .clear, .clear],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .frame(width: area.size.width * 0.62)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.ink.opacity(0.91), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 192)
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.ink, .clear], startPoint: .bottom, endPoint: .top)
                        .frame(height: 144)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(clip.title.simplified(language))
                        .font(.system(size: 44, weight: .bold)).lineLimit(2)
                    Text([clip.cardType, clip.duration, clip.subtitle].filter { !$0.isEmpty }.joined(separator: "   ·   ").simplified(language))
                        .font(.system(size: 28, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Color(rgb: 0xB4C4D3))
                }
                .padding(.leading, 110).padding(.top, 146).padding(.bottom, 12)
                .frame(width: area.size.width * 0.56, alignment: .leading)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: clip.id) {
            try? await Task.sleep(for: .milliseconds(130))
            guard !Task.isCancelled else { return }
            picked = clip
        }
    }
}

struct TVGuest: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    @EnvironmentObject private var browse: BrowseState
    let message: String?
    let focus: FocusState<String?>.Binding

    var body: some View {
        ZStack(alignment: .leading) {
            VerbaArtwork()
            LinearGradient(stops: [.init(color: .ink.opacity(0.97), location: 0),
                                   .init(color: .ink.opacity(0.60), location: 0.42),
                                   .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.ink.opacity(0.75), .clear, .ink.opacity(0.44)],
                           startPoint: .bottom, endPoint: .top)
            VStack(alignment: .leading, spacing: 0) {
                Text("想看点什么？").font(.system(size: 76, weight: .bold))
                Text("直接搜索公开视频，或登录查看推荐与订阅。")
                    .font(.system(size: 32)).foregroundStyle(Color(rgb: 0xC3D2DE)).padding(.top, 22)
                HStack(spacing: 24) {
                    Button { browse.show(.search) } label: { Text("搜索视频").frame(width: 278, height: 92) }
                        .verbaButton(.chip).focused(focus, equals: "#guest-search")
                    Button { nav.push(model.accounts.isEmpty ? .login : .accounts, returningTo: "#guest-account") } label: { Text(model.accounts.isEmpty ? "登录账号" : "切换账号").frame(width: 256, height: 92) }
                        .verbaButton(.chip).focused(focus, equals: "#guest-account").accessibilityIdentifier("guest.account")
                    Button { nav.push(.studio, returningTo: "#guest-studio") } label: { Text("AI 双语字幕").frame(width: 298, height: 92) }
                        .verbaButton(.chip)
                        .accessibilityLabel("打开 AI 双语字幕工作台")
                        .focused(focus, equals: "#guest-studio").accessibilityIdentifier("guest.studio")
                }.accessibilityElement(children: .contain).focusSection().padding(.top, 56)
                if let message {
                    HStack(spacing: 20) {
                        Text(message).foregroundStyle(Color.secondaryText).font(.system(size: 26)).lineLimit(2)
                        Button { browse.refresh() } label: { Text("重试").frame(width: 148, height: 66) }.verbaButton(.chip)
                    }.padding(.top, 30)
                }
            }.padding(.leading, 110).padding(.top, 64)
        }
        .onAppear { DispatchQueue.main.async { focus.wrappedValue = "#guest-search" } }
    }
}

struct TVSearch: View {
    @EnvironmentObject private var nav: TVNavigation
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var model: VerbaModel
    let groups: [Shelf]
    let focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 20) {
                TextField("搜索视频、频道或播放列表", text: $browse.query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                    .focused(focus, equals: "#query")
                    .onSubmit { browse.search(browse.query) }
                Button { browse.search(browse.query) } label: { Text("搜索").frame(width: 188, height: 86) }
                    .verbaButton(.primary)
                Button { nav.push(.filters) } label: {
                    Label("筛选", systemImage: "slider.horizontal.3").frame(width: 198, height: 86)
                }.verbaButton(.secondary, selected: browse.filters.active)
            }.padding(.horizontal, 110)
            if browse.filters.active {
                HStack(spacing: 20) {
                    Text(browse.filters.summary).lineLimit(1).font(.system(size: 30)).foregroundStyle(Color.seaGlass)
                    Button { browse.apply(SearchFilters()) } label: {
                        Text("重置").frame(width: 144, height: 60)
                    }.verbaButton(.chip)
                }.padding(.horizontal, 110)
            }
            if browse.route.query.isEmpty {
                if !browse.options.recent.isEmpty { recent }
                guide
            } else {
                if groups.isEmpty {
                    VStack(spacing: 22) {
                        Text(model.error ?? "当前结果中没有符合条件的内容。").foregroundStyle(Color.secondaryText)
                        if model.isLoading { ProgressView() }
                        else if model.canLoadMore {
                            Button { Task { await model.more() } } label: {
                                Text("加载更多").frame(width: 232, height: 78)
                            }.verbaButton(.secondary)
                        } else if model.error != nil {
                            Button { browse.refresh() } label: {
                                Text("重试").frame(width: 232, height: 78)
                            }.verbaButton(.secondary)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 24) {
                            ForEach(groups) { TVShelf(shelf: $0, focus: focus) }
                        }.padding(.bottom, 60)
                    }.modifier(TVRowReturn(groups: groups))
                }
            }
        }
        .padding(.top, 158)
        .onAppear {
            let first = groups.first.flatMap { row in row.items.first.map(row.focusKey) }
            let target = browse.returnCard ?? first ?? "#query"
            DispatchQueue.main.async { focus.wrappedValue = target }
        }
    }

    private var recent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(browse.options.recent, id: \.self) { term in
                    TVSelectButton(focused: focus.wrappedValue == "#term-" + term,
                                   action: { browse.search(term) },
                                   hold: { browse.options.recent.removeAll { $0 == term } }) {
                        Text(term).lineLimit(1).padding(.horizontal, 24).frame(height: 68)
                    }.verbaButton(.chip).focused(focus, equals: "#term-" + term)
                }
                Button { browse.options.recent.removeAll() } label: {
                    Text("清空记录").padding(.horizontal, 24).frame(height: 68)
                }.verbaButton(.secondary)
            }.padding(.horizontal, 110)
        }
    }
    private var guide: some View {
        VStack(spacing: 18) {
            SearchWave().frame(width: 256, height: 108).padding(.bottom, 24)
            Text("搜索视频、频道或播放列表").font(.system(size: 46, weight: .medium))
            Text("使用遥控器听写关键词，或在搜索框中输入文字。")
                .font(.system(size: 30)).foregroundStyle(Color.quiet)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [Color(rgb: 0x143544, alpha: 0.66), .clear],
                                   center: .center, startRadius: 0, endRadius: 730))
    }
}
