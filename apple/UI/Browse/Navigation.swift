import SwiftUI

struct BrowseRoute: Identifiable, Equatable, Codable, Hashable {
    let key: String
    var title: String
    var icon: String
    var query: String
    var id: String { key + ":" + query }

    init(_ key: String, _ title: String, _ icon: String, query: String = "") {
        self.key = key
        self.title = title
        self.icon = icon
        self.query = query
    }
    static let home = BrowseRoute("home", "首页", "house")
    static let search = BrowseRoute("search", "搜索", "magnifyingglass")
    static let defaults: [BrowseRoute] = [
        .home, .init("shorts", "Shorts", "play.rectangle.on.rectangle"),
        .init("trending", "热门", "flame"), .init("kids", "儿童", "figure.2.and.child.holdinghands"),
        .init("sports", "体育", "sportscourt"), .init("live", "直播", "dot.radiowaves.left.and.right"),
        .init("gaming", "游戏", "gamecontroller"), .init("news", "新闻", "newspaper"),
        .init("music", "音乐", "music.note"), .init("subscriptions", "订阅", "rectangle.stack"),
        .init("history", "历史记录", "clock.arrow.circlepath"), .init("library", "媒体库", "books.vertical"),
        .init("blocked", "已屏蔽频道", "eye.slash"),
        .init("playlists", "播放列表", "list.bullet.rectangle"), .init("uploads", "我的视频", "person.crop.rectangle"),
        .init("watchLater", "稍后观看", "clock"), .init("queue", "播放队列", "text.line.first.and.arrowtriangle.forward")
    ]

    var requiresAccount: Bool { ["subscriptions", "library", "uploads", "playlists"].contains(key) }
    var isOffline: Bool { key == "queue" || key == "blocked" }
    static func search(_ term: String) -> Self {
        .init("search", "搜索", "magnifyingglass", query: term)
    }
}

extension Clip {
    var isChannelCard: Bool { id.hasPrefix("channel:") }
    var isPlaylistCard: Bool { id.hasPrefix("playlist:") }
    var isVideoCard: Bool { !isChannelCard && !isPlaylistCard }
    var cardType: String { isLive ? "直播" : isChannelCard ? "频道" : isPlaylistCard ? "播放列表" : "视频" }
    var subtitle: String { [channel,detail].filter { !$0.isEmpty }.joined(separator: "   ·   ") }
    var channelRoute: BrowseRoute? {
        guard !channelID.isEmpty else { return nil }
        return .init("channel", isChannelCard ? title : channel.isEmpty ? "频道" : channel, "person.crop.circle", query: channelID)
    }
    var linkedRoute: BrowseRoute? {
        if isChannelCard { return channelRoute }
        if isPlaylistCard { return .init("playlist", title, "list.bullet.rectangle", query: playlist) }
        return nil
    }
    var shareURL: URL? {
        if isChannelCard { return URL(string: "https://www.youtube.com/channel/" + channelID) }
        if isPlaylistCard { return URL(string: "https://www.youtube.com/playlist?list=" + playlist) }
        return URL(string: "https://youtu.be/" + id)
    }
}

struct BrowseOptions: Codable {
    var order = BrowseRoute.defaults
    var hidden: Set<String> = ["trending:", "queue:", "blocked:"]
    var boot = BrowseRoute.home.id
    var recent: [String] = []
    var blocked: [String:String] = [:]
    var multiline = false
    var spotlight = true
    var rememberQueries = true
    var showClock = false
    var autoHide = 5
    var captionsButton = true
    var visible: [BrowseRoute] { order.filter { !hidden.contains($0.id) } }

    mutating func toggle(_ route: BrowseRoute) {
        if hidden.contains(route.id) { hidden.remove(route.id) }
        else if route != .home {
            hidden.insert(route.id)
            if boot == route.id { boot = BrowseRoute.home.id }
        }
    }
    mutating func pin(_ route: BrowseRoute) {
        if order.contains(where: { $0.id == route.id }) {
            order.removeAll { $0.id == route.id }
            if boot == route.id { boot = BrowseRoute.home.id }
        } else {
            order.insert(route, at: min(order.count, 1))
        }
        hidden.remove(route.id)
    }
    mutating func move(_ route: BrowseRoute, by amount: Int) {
        guard let i = order.firstIndex(where: { $0.id == route.id }), order.indices.contains(i + amount) else { return }
        order.swapAt(i, i + amount)
    }
}

@MainActor
final class BrowseState: ObservableObject {
    @Published var options: BrowseOptions {
        didSet {
            if options.blocked != oldValue.blocked, let model = boundModel, model.profile.owner == owner {
                model.blockedChannels = Set(options.blocked.keys)
                model.updateLocalRows()
                if options.blocked.count < oldValue.blocked.count && (route == .home || route.key == "subscriptions") {
                    refresh()
                }
            }
            guard let data = try? JSONEncoder().encode(options) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    @Published private(set) var route: BrowseRoute
    @Published private(set) var revision = 0
    @Published private(set) var filters = SearchFilters()
    @Published var query = ""
    private let key: String
    private let owner: String
    private weak var boundModel: VerbaModel?
    private var pull: Task<Void, Never>?
    private struct Parent {
        let route: BrowseRoute
        let filters: SearchFilters
        var snapshot: BrowseSnapshot?
        let expanded: String?
        let card: String?
    }
    @Published var expanded: String?
    private(set) var returnCard: String?
    private var returning: Parent?
    private var path: [Parent] = []
    var hasParent: Bool { !path.isEmpty }
    var canGoBack: Bool { hasParent || route != .home }

    init(owner: String) {
        let key = "verba.browse.v1." + owner
        self.key = key
        self.owner = owner
        let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(BrowseOptions.self, from: $0) }
        let current = saved ?? BrowseOptions()
        options = current
        route = current.visible.first { $0.id == current.boot } ?? .home
    }

    func show(_ next: BrowseRoute, push: Bool = false, from card: String? = nil) {
        if route != next && push {
            var snapshot: BrowseSnapshot?
            #if os(iOS) || os(tvOS)
            if let model = boundModel, model.profile.owner == owner, model.page == route.key,
               model.query == route.query { snapshot = BrowseSnapshot(model) }
            #endif
            path.append(Parent(route: route, filters: filters, snapshot: snapshot, expanded: expanded, card: card))
            if path.count > 3 { path[path.count - 4].snapshot = nil }
        }
        expanded = nil
        if !push { path.removeAll() }
        if route.key != "search" || next.key != "search" { filters = SearchFilters() }
        route = next
        query = next.query
        refresh()
    }

    func search(_ value: String) {
        let text = value.trimmed
        if options.rememberQueries && !text.isEmpty {
            var copy = options
            copy.recent.removeAll { $0 == text }
            copy.recent = Array(([text] + copy.recent).prefix(24))
            options = copy
        }
        show(.search(text))
    }

    func back() {
        let restored = path.popLast()
        route = restored?.route ?? .home
        query = route.query
        filters = restored?.filters ?? SearchFilters()
        expanded = nil
        refresh()
        returning = restored
    }

    func apply(_ draft: SearchFilters) {
        guard filters != draft else { return }
        filters = draft
        if route.key == "search" && !route.query.isEmpty { refresh() }
    }

    #if os(tvOS)
    func didRestoreFocus(_ key: String) {
        if returnCard == key { returnCard = nil }
    }
    #endif

    func refresh() {
        pull?.cancel()
        pull = nil
        returning = nil
        returnCard = nil
        revision &+= 1
    }

    /// SwiftUI can cancel a refresh action on its first observable state
    /// change. Own the request for this route, coalesce repeat pulls and
    /// cancel only when another navigation / refresh supersedes it.
    func refreshFromPull(_ model: VerbaModel) async {
        if let pull { await pull.value; return }
        let current = revision
        let operation = Task { @MainActor [weak self, weak model] in
            guard let self, let model, current == revision else { return }
            await load(model)
        }
        pull = operation
        await operation.value
        if current == revision { pull = nil }
    }

    func load(_ model: VerbaModel) async {
        guard model.profile.owner == owner, !Task.isCancelled else { return }
        boundModel = model
        model.blockedChannels = Set(options.blocked.keys)
        guard !route.isOffline, route != .search, !(route.requiresAccount && owner == "guest") else {
            model.clearPage()
            return
        }
        if let parent = returning {
            returning = nil
            if parent.route == route, parent.snapshot?.restore(to: model) == true {
                expanded = parent.expanded
                returnCard = parent.card
                return
            }
        }
        await model.load(route.key, query: route.query, searchParams: route.key == "search" ? filters.params : nil)
    }

    func shelves(_ model: VerbaModel) -> [Shelf] {
        if route.key == "queue" {
            return model.queue.isEmpty ? [] : [Shelf(id: "queue", title: route.title, items: model.queue)]
        }
        guard !route.isOffline, route != .search, model.profile.owner == owner, model.page == route.key,
              model.query == route.query else { return [] }
        return model.sections.compactMap { group in
            let items = group.items.filter {
                options.blocked[$0.channelID] == nil || route.key == "channel"
            }
            guard !items.isEmpty || group.next != nil else { return nil }
            return Shelf(id: group.id, title: group.title.isEmpty ? route.title : group.title, items: items, next: group.next)
        }
    }

    func open(_ clip: Clip, model: VerbaModel) {
        if let route = clip.linkedRoute { show(route, push: true, from: clip.id) }
        else if clip.isVideoCard { model.play(clip) }
    }
}
