import SwiftUI

struct MobileShelves: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    let groups: [Shelf]
    let width: CGFloat
    let height: CGFloat
    @Binding var panel: MobilePanel?
    @Binding var expanded: String?
    @State private var chosenID: String?
    @State private var scrollRow: String?
    @State private var positioned = false

    private var margin: CGFloat { width > 680 ? 32 : 16 }
    private var home: Bool { browse.route == .home }
    private var subscription: Bool { browse.route.key == "subscriptions" }
    private var preview: Clip? {
        guard home && browse.options.spotlight else { return nil }
        if let chosenID, let chosen = groups.lazy.flatMap(\.items).first(where: { $0.id == chosenID && $0.hasVideoID }) {
            return chosen
        }
        return groups.lazy.flatMap(\.items).first(where: \.hasVideoID)
    }
    private var selected: Shelf? { groups.first { $0.id == expanded } }

    // Keep channel navigation reachable while the subscription grid grows.
    private var ordered: [Shelf] {
        guard subscription else { return groups }
        return groups.filter { $0.id == "subscriptions" } + groups.filter { $0.id != "subscriptions" }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if let clip = preview {
                        Button { browse.open(clip, model: model) } label: {
                            MobileSpotlight(clip: clip, width: width)
                                .frame(width: width, height: min(max(width * 0.37, 196), max(210, height * 0.37)))
                                .clipped().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("播放，" + clip.title)
                        .accessibilityIdentifier("home.featured")
                        .observeTitle(clip, model: model)
                        .contextMenu {
                            Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
                            if let url = clip.shareURL {
                                ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                            }
                        }
                        .id("featured")
                    }
                    if let message = model.feedNotice {
                        HStack {
                            Text(message).font(.subheadline).foregroundStyle(Color.secondaryText)
                            Spacer()
                            Button("重试") { browse.refresh() }
                                .foregroundStyle(Color.seaGlass).frame(minWidth: 54, minHeight: 44)
                        }.padding(.horizontal, margin)
                    }
                    ForEach(ordered) { row in
                        let horizontal = home || (subscription && row.id == "subscriptions")
                        VStack(alignment: .leading, spacing: 10) {
                            if horizontal { heading(row) }
                            else if !row.title.isEmpty && row.title != browse.route.title {
                                Text(row.title.simplified(model.prefs.language)).font(.headline).padding(.horizontal, margin)
                            }
                            if row.id == "subscriptions" { channels(row) }
                            else if horizontal { strip(row) }
                            else { grid(row) }
                        }.id(row.id)
                    }
                    if model.isLoading { ProgressView().frame(maxWidth: .infinity) }
                }.scrollTargetLayout().padding(.bottom, 32)
            }
            .scrollPosition(id: $scrollRow, anchor: .top)
            .scrollDismissesKeyboard(.immediately)
            .scrollBounceBehavior(.always, axes: .vertical)
            .refreshable { await browse.refreshFromPull(model) }
            .allowsHitTesting(selected == nil)
            .accessibilityHidden(selected != nil)
            if let row = selected {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack { grid(row) }.padding(.bottom, 32)
                    }
                    .accessibilityIdentifier("home.expanded")
                    .task(id: row.id) {
                        guard !positioned, let card = browse.returnCard,
                              row.items.contains(where: { $0.id == card }) else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        reader.scrollTo(card, anchor: .center)
                        positioned = true
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.ink)
            }
        }
        .onAppear {
            if let card = browse.returnCard {
                scrollRow = expanded ?? ordered.first { $0.items.contains { $0.id == card } }?.id
            }
        }
        .onChange(of: selected?.id) { _, current in if current == nil { expanded = nil } }
        .onChange(of: preview?.id) { _, id in if chosenID != nil && chosenID != id { chosenID = nil } }
    }

    private func heading(_ row: Shelf) -> some View {
        Button { expanded = row.id } label: {
            HStack {
                Text(row.title.simplified(model.prefs.language)).font(.title3.weight(.bold))
                    .foregroundStyle(Color.snow).lineLimit(1)
                Spacer()
                HStack(spacing: 5) {
                    Text("查看全部")
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.font(.subheadline.weight(.medium)).foregroundStyle(Color.seaGlass)
            }.padding(.horizontal, margin).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("expand." + row.id)
    }

    private func channels(_ row: Shelf) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(row.items) { clip in
                    Button { browse.open(clip, model: model) } label: {
                        VStack(spacing: 8) {
                            ClipArt(clip: clip).frame(width: 66, height: 66).clipShape(Circle())
                            Text(clip.title.simplified(model.prefs.language))
                                .font(.subheadline.weight(.medium)).lineLimit(1)
                        }.frame(width: 94).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("clip." + clip.id)
                    .contextMenu {
                        Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
                        if let url = clip.shareURL { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
                    }
                    .onAppear {
                        guard model.canLoadMore(row.id), row.items.last?.id == clip.id else { return }
                        Task { await model.more(in: row.id) }
                    }
                }
                if row.next != nil { more(row).frame(width: 122, height: 94) }
            }.padding(.horizontal, margin)
        }.accessibilityIdentifier("shelf.subscriptions")
    }

    private func strip(_ row: Shelf) -> some View {
        let cardWidth = width > 680 ? min(316, (width - margin * 2 - 30) / 2.65) : min(width * 0.76, 300)
        let featured = preview?.id
        let initialRow = groups.first { $0.items.contains { $0.id == featured } }
        let cards = row.items.count > 1 && row.id == initialRow?.id && row.id != "recent-local"
            ? row.items.filter { $0.id != featured } : row.items
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(cards) { clip in
                    tile(clip, width: cardWidth, tall: false, row: row)
                }
                if row.next != nil { more(row).frame(width: 140, height: cardWidth * 0.55 + 52) }
            }.scrollTargetLayout().padding(.horizontal, margin)
        }.scrollTargetBehavior(.viewAligned)
        .accessibilityIdentifier("shelf." + row.id)
    }

    @ViewBuilder private func grid(_ row: Shelf) -> some View {
        let tall = browse.route.key == "shorts"
        let count = max(1, Int((width - 2 * margin + 14) / (tall ? 161 : 258)))
        let cardWidth = max(1, (width - 2 * margin - 14 * CGFloat(count - 1)) / CGFloat(count))
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: 14), count: count), spacing: 18) {
            ForEach(row.items) { clip in tile(clip, width: cardWidth, tall: tall, row: row).id(clip.id) }
        }.padding(.horizontal, margin)
        if row.next != nil { more(row).frame(maxWidth: .infinity) }
    }

    @ViewBuilder private func more(_ row: Shelf) -> some View {
        if model.loadingRows.contains(row.id) { ProgressView().frame(minHeight: 44) }
        else {
            Button("加载更多") { Task { await model.more(in: row.id) } }
                .frame(minHeight: 44).buttonStyle(.bordered).disabled(!model.canLoadMore(row.id))
                .accessibilityIdentifier("more." + row.id)
        }
    }

    private func tile(_ clip: Clip, width: CGFloat, tall: Bool, row: Shelf) -> some View {
        Button { browse.open(clip, model: model) } label: {
            ClipCard(clip: clip, language: model.prefs.language, progress: model.watched(clip),
                     width: width, tall: tall, multiline: browse.options.multiline, unit: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("clip." + clip.id)
        .observeTitle(clip, model: model)
        .overlay(alignment: .topTrailing) {
            Button { panel = .menu(clip) } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                    .frame(width: 32, height: 32).background(Color.ink.opacity(0.85), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("更多操作")
        }
        .contextMenu {
            if home && browse.options.spotlight && clip.hasVideoID {
                Button("在首页预览", systemImage: "photo") {
                    chosenID = clip.id
                    expanded = nil
                    withAnimation { scrollRow = "featured" }
                }
            }
            Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
            if let url = clip.shareURL { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
        }
        .onAppear {
            guard model.canLoadMore(row.id), row.items.last?.id == clip.id else { return }
            Task { await model.more(in: row.id) }
        }
    }
}
