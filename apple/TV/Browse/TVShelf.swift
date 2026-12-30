import SwiftUI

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
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                    ForEach(shelf.items) { clip in
                        TVSelectButton(focused: focus.wrappedValue == clip.id,
                                       action: { browse.open(clip, model: model) },
                                       hold: { nav.push(.menu(clip), returningTo: clip.id) }) {
                            ClipCard(clip: clip, language: model.prefs.language, progress: model.watched(clip),
                                     width: tall ? 240 : 400, tall: tall, multiline: browse.options.multiline)
                        }
                        .verbaButton(.clear).focused(focus, equals: clip.id)
                        .accessibilityIdentifier("clip." + clip.id)
                        .observeTitle(clip, model: model)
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
        }.focusSection()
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
                        .focused(focus, equals: "#guest-search")
                    Button { nav.push(model.accounts.isEmpty ? .login : .accounts, returningTo: "#guest-account") } label: { Text(model.accounts.isEmpty ? "登录账号" : "切换账号").frame(width: 256, height: 92) }
                        .focused(focus, equals: "#guest-account").accessibilityIdentifier("guest.account")
                    Button { nav.push(.studio, returningTo: "#guest-studio") } label: { Text("AI 双语字幕").frame(width: 298, height: 92) }
                        .focused(focus, equals: "#guest-studio").accessibilityIdentifier("guest.studio")
                }.verbaButton(.chip).padding(.top, 56)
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
                    }
                }
            }
        }
        .padding(.top, 158)
        .onAppear { DispatchQueue.main.async { focus.wrappedValue = groups.first?.items.first?.id ?? "#query" } }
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
