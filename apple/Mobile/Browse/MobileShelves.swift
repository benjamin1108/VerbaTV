import SwiftUI

struct MobileShelves: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    let groups: [Shelf]
    let width: CGFloat
    let height: CGFloat
    var bottomInset: CGFloat = 88
    @Binding var panel: MobilePanel?
    @Binding var expanded: String?
    @State private var chosenID: String?
    @State private var scrollRow: String?
    @State private var positioned = false

    private var margin: CGFloat { width > 680 ? 28 : 16 }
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

    private var ordered: [Shelf] {
        guard subscription else { return groups }
        return groups.filter { $0.id == "subscriptions" } + groups.filter { $0.id != "subscriptions" }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let clip = preview {
                        let heroWidth = max(220, width - margin * 2)
                        let heroHeight = min(max(heroWidth * 0.50, 188), 268)
                        Button { browse.open(clip, model: model) } label: {
                            MobileSpotlight(clip: clip, width: heroWidth)
                                .frame(width: heroWidth, height: heroHeight)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(MobileTactileButtonStyle(scale: 0.99))
                        .padding(.horizontal, margin)
                        .padding(.top, 4)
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
                        HStack(spacing: 10) {
                            Text(message)
                                .font(.subheadline)
                                .foregroundStyle(Color.mobileMuted)
                            Spacer()
                            Button("重试") { browse.refresh() }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.mobileAccent)
                                .frame(minWidth: 54, minHeight: 44)
                        }
                        .padding(.horizontal, margin)
                    }

                    ForEach(ordered) { row in
                        let horizontal = home || (subscription && row.id == "subscriptions")
                        VStack(alignment: .leading, spacing: 12) {
                            if horizontal {
                                heading(row)
                            } else if !row.title.isEmpty && row.title != browse.route.title {
                                Text(row.title.simplified(model.prefs.language))
                                    .font(.system(size: 18, weight: .bold))
                                    .padding(.horizontal, margin)
                            }
                            if row.id == "subscriptions" {
                                channels(row)
                            } else if horizontal {
                                strip(row)
                            } else {
                                grid(row)
                            }
                        }
                        .id(row.id)
                    }

                    if model.isLoading {
                        ProgressView()
                            .tint(Color.mobileAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                }
                .scrollTargetLayout()
                .padding(.bottom, bottomInset)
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
                        VStack(alignment: .leading, spacing: 16) {
                            grid(row)
                        }
                        .padding(.top, 6)
                        .padding(.bottom, bottomInset)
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
                .background(Color.mobileCanvas)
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
                Text(row.title.simplified(model.prefs.language))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.snow)
                    .lineLimit(1)
                Spacer()
                HStack(spacing: 4) {
                    Text("查看全部")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.mobileAccent)
            }
            .padding(.horizontal, margin)
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("expand." + row.id)
    }

    private func channels(_ row: Shelf) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(row.items) { clip in
                    Button { browse.open(clip, model: model) } label: {
                        VStack(spacing: 8) {
                            ClipArt(clip: clip)
                                .frame(width: 60, height: 60)
                                .clipShape(Circle())
                                .overlay(Circle().strokeBorder(Color.mobileStroke, lineWidth: 0.8))
                            Text(clip.title.simplified(model.prefs.language))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.snow.opacity(0.92))
                                .lineLimit(1)
                        }
                        .frame(width: 82)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                    .accessibilityIdentifier("clip." + clip.id)
                    .contextMenu {
                        Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
                        if let url = clip.shareURL {
                            ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                        }
                    }
                    .onAppear {
                        guard model.canLoadMore(row.id), row.items.last?.id == clip.id else { return }
                        Task { await model.more(in: row.id) }
                    }
                }
                if row.next != nil { more(row).frame(width: 116, height: 84) }
            }
            .padding(.horizontal, margin)
        }
        .accessibilityIdentifier("shelf.subscriptions")
    }

    private func strip(_ row: Shelf) -> some View {
        let featured = preview?.id
        let initialRow = groups.first { $0.items.contains { $0.id == featured } }
        let cards = row.items.count > 1 && row.id == initialRow?.id && row.id != "recent-local"
            ? row.items.filter { $0.id != featured }
            : row.items
        let cardWidth: CGFloat = {
            if width > 980 { return min(348, (width - margin * 2 - 32) / 2.75) }
            if width > 640 { return min(332, (width - margin * 2 - 16) / 2.12) }
            let fullRow = max(250, width - margin * 2)
            return cards.count <= 1 ? fullRow : max(250, fullRow - 26)
        }()

        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(cards) { clip in
                    tile(clip, width: cardWidth, tall: false, row: row)
                }
                if row.next != nil {
                    more(row).frame(width: 132, height: cardWidth * 9.0 / 16.0)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, margin)
        }
        .scrollTargetBehavior(.viewAligned)
        .accessibilityIdentifier("shelf." + row.id)
    }

    /// Full-width single-column 16:9 editorial feed on iPhone Portrait; 2–4 column adaptive gallery on iPad & Landscape!
    @ViewBuilder
    private func grid(_ row: Shelf) -> some View {
        let tall = browse.route.key == "shorts"
        let available = max(180, width - 2 * margin)
        let count: Int = {
            if tall {
                return max(2, Int((available + 12) / 168))
            }
            if width < 560 {
                return 1
            }
            return max(2, Int((available + 16) / 296))
        }()
        let spacing: CGFloat = tall ? 12 : 16
        let cardWidth = max(1, (available - spacing * CGFloat(count - 1)) / CGFloat(count))

        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: spacing), count: count),
            spacing: tall ? 18 : 22
        ) {
            ForEach(row.items) { clip in
                tile(clip, width: cardWidth, tall: tall, row: row)
                    .id(clip.id)
            }
        }
        .padding(.horizontal, margin)

        if row.next != nil {
            more(row)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
        }
    }

    @ViewBuilder
    private func more(_ row: Shelf) -> some View {
        if model.loadingRows.contains(row.id) {
            ProgressView()
                .tint(Color.mobileAccent)
                .frame(minHeight: 44)
        } else {
            Button("加载更多") { Task { await model.more(in: row.id) } }
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
                .buttonStyle(.bordered)
                .disabled(!model.canLoadMore(row.id))
                .accessibilityIdentifier("more." + row.id)
        }
    }

    private func tile(_ clip: Clip, width: CGFloat, tall: Bool, row: Shelf) -> some View {
        MobileEditorialVideoCard(
            clip: clip,
            language: model.prefs.language,
            progress: model.watched(clip),
            width: width,
            tall: tall,
            showAvatar: !tall
        ) {
            browse.open(clip, model: model)
        } onMoreTap: {
            panel = .menu(clip)
        }
        .observeTitle(clip, model: model)
        .contextMenu {
            if home && browse.options.spotlight && clip.hasVideoID {
                Button("设为顶部精选", systemImage: "photo") {
                    chosenID = clip.id
                    expanded = nil
                    withAnimation { scrollRow = "featured" }
                }
            }
            Button("稍后观看", systemImage: "clock") { model.toggleLater(clip) }
            Button("加入播放队列", systemImage: "text.badge.plus") { model.enqueue(clip) }
            Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
            if let url = clip.shareURL {
                ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
            }
        }
        .onAppear {
            guard model.canLoadMore(row.id), row.items.last?.id == clip.id else { return }
            Task { await model.more(in: row.id) }
        }
    }
}
