import Combine
import Foundation

struct Bookmark: Codable {
    let seconds: Double
    let duration: Double
    var progress: Double { duration > 0 ? min(1, max(0, seconds / duration)) : 0 }
}

@MainActor
final class VerbaModel: ObservableObject {
    @Published var sections = [Shelf]()
    @Published var isLoading = false
    @Published var error: String?
    @Published var active: Clip?
    @Published var player: Playback?
    @Published var profile = Profile()
    @Published var account = "访客"
    @Published var accounts = Store.read("accounts", [Account]())
    @Published var login: LoginCode?
    @Published var update: String?
    @Published var subscriptions = [String: Bool]()
    @Published var ratings = [String: String]()
    @Published var notice: String?
    var pendingInteractions = Set<String>()
    var noticeTask: Task<Void, Never>?
    @Published var prefs = Store.read("preferences", Preferences()) {
        didSet {
            Store.save("preferences." + owner, prefs)
            player?.preferences = prefs
        }
    }
    @Published var queue = [Clip]()
    @Published var later = [Clip]()
    @Published var history = [Clip]()
    private var bookmarks = [String: Bookmark]()
    private var played = [Clip]()
    private var incognito = false
    private var removedDuringPlayback = false
    var canLoadMore: Bool { cursor != nil && !isLoading }
    private var page = "", query = "", cursor: String?
    private var request = UUID()
    private var loginID = UUID()
    private var automaticCheck: Task<Void, Never>?
    private var lastSave = Date.distantPast
    private var api: YouTube { YouTube(prefs: prefs, owner: profile.owner) }
    private var owner: String { profile.owner }

    init() {
        #if os(tvOS)
        if (try? GoogleAuth.client()) != nil { LoginReceipt.ready.save() }
        #if VERBA_PLAYER_QA
        DispatchQueue.main.async { self.reviewPlayerIfRequested() }
        #endif
        #endif
        let selected = Store.read("active", "guest")
        switchAccount(accounts.contains { $0.id == selected } ? selected : "guest")
        #if DEBUG && targetEnvironment(simulator)
            simulateIfRequested()
        #endif
    }

    private func localShelf(_ items: [Clip], _ label: String) -> [Shelf] {
        items.isEmpty ? [] : [Shelf(id: page, title: label, items: items)]
    }
    func load(_ page: String, query: String = "", searchParams: String? = nil) async {
        let id = UUID()
        request = id
        isLoading = true
        defer { if id == request { isLoading = false } }
        self.page = page
        self.query = query
        sections = []
        cursor = nil
        error = nil
        if page == "history" {
            sections = localShelf(history, "本机历史记录")
            return
        }
        if page == "watchLater" {
            sections = localShelf(later, "本机稍后观看")
            return
        }
        if page == "search" && query.trimmed.isEmpty { return }
        do {
            let feed = try await api.feed(page, query: query, searchParams: searchParams)
            guard id == request, !Task.isCancelled else { return }
            sections = feed.shelves
            for shelf in sections where shelf.id == "subscriptions" {
                for item in shelf.items { subscriptions[item.channelID] = true }
            }
            cursor = feed.token
            if page == "home" {
                if !history.isEmpty {
                    let recent = Shelf(id: "recent-local", title: "继续观看", items: Array(history.prefix(20)))
                    sections.insert(recent, at: 0)
                }
                scheduleUpdate()
            }
        } catch {
            guard id == request, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    func more() async {
        guard !isLoading, let next = cursor else { return }
        let id = request
        isLoading = true
        defer { if request == id { isLoading = false } }
        do {
            let result = try await api.feed(page, query: query, token: next)
            guard id == request, !Task.isCancelled else { return }
            var seen = Set(sections.flatMap { $0.items.map(\.id) })
            let extra = result.items.filter { seen.insert($0.id).inserted }
            cursor = extra.isEmpty ? nil : result.token
            if sections.isEmpty { sections = result.shelves }
            else { sections[sections.count - 1].items += extra }
        } catch {
            if request == id, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
    func cancelLogin() {
        loginID = UUID()
        login = nil
    }
    func signIn() async -> String? {
        cancelLogin()
        let id = loginID
        defer { if id == loginID { login = nil } }
        do {
            let identity = try await GoogleAuth.shared.authorize { [weak self] code in
                if self?.loginID == id { self?.login = code }
            }
            guard id == loginID, !Task.isCancelled else { return "已取消登录。" }
            accounts.removeAll { $0.id == identity.id }
            accounts.append(identity)
            Store.save("accounts", accounts)
            let sameAccount = identity.id == owner
            switchAccount(identity.id)
            LoginReceipt.authorized.save()
            if sameAccount { await load("home") }
            return nil
        } catch {
            guard id == loginID, !Task.isCancelled else { return "已取消登录。" }
            LoginReceipt.failed.save()
            return error.localizedDescription
        }
    }
    func switchAccount(_ id: String) {
        guard id == "guest" || accounts.contains(where: { $0.id == id }) else { return }
        closePlayer()
        cancelLogin()
        TranslationQueue.shared.reset()
        automaticCheck?.cancel()
        request = UUID()
        sections = []
        isLoading = false
        error = nil
        cursor = nil
        played = []
        account = accounts.first { $0.id == id }?.name ?? "访客"
        profile = Profile(owner: id)
        let fallback = id == "guest" ? Store.read("preferences", Preferences()) : Preferences()
        prefs = Store.read("preferences." + id, fallback)
        pendingInteractions.removeAll()
        noticeTask?.cancel()
        notice = nil
        subscriptions = [:]
        ratings = [:]
        do {
            if let loaded = try Vault.read("profile." + id, as: Profile.self), loaded.owner == id { profile = loaded }
        } catch { self.error = error.localizedDescription }
        queue = Store.read("queue." + id, [])
        later = Store.read("later." + id, [])
        history = Store.read("history." + id, [])
        bookmarks = Store.read("bookmarks." + id, [:])
        Store.save("active", id)
    }

    func removeAccount(_ id: String) {
        guard id != "guest" else { return }
        do {
            if id == owner { switchAccount("guest") }
            try Vault.delete("auth." + id)
            try Vault.delete("profile." + id)
            accounts.removeAll { $0.id == id }
            Store.save("accounts", accounts)
            for key in ["queue.", "later.", "history.", "bookmarks.", "verba.browse.v1.", "preferences."] {
                UserDefaults.standard.removeObject(forKey: key + id)
            }
        } catch { self.error = error.localizedDescription }
    }

    func models(_ p: Profile) async throws -> [String] {
        guard p.owner == owner else { throw CancellationError() }
        let ids = try await ModelDirectory.fetch(p)
        guard p.owner == owner else { throw CancellationError() }
        return ids
    }

    func save(_ p: Profile) throws {
        guard p.owner == owner else { throw VerbaError("账号已切换，请重新打开字幕设置。") }
        if !p.key.isEmpty && !ModelDirectory.validKey(p.key) { throw VerbaError("请填写有效的 API 密钥。") }
        if !p.key.isEmpty && !ModelDirectory.valid(p.model, p.provider) { throw VerbaError("请先选择模型。") }
        try Vault.save(p, id: "profile." + owner)
        let changed =
            profile.provider != p.provider || profile.model != p.model || profile.key != p.key
            || profile.language != p.language || profile.mode != p.mode
        profile = p
        if changed {
            TranslationQueue.shared.reset()
            player?.applyProfile(p)
        }
    }

    func enqueue(_ clip: Clip) {
        removeQueued(clip)
        queue.append(clip)
        if queue.count > 200 { queue.removeFirst() }
        Store.save("queue." + owner, queue)
    }
    func removeQueued(_ clip: Clip) {
        queue.removeAll { $0.id == clip.id }
        Store.save("queue." + owner, queue)
    }
    func toggleLater(_ clip: Clip) {
        if later.contains(where: { $0.id == clip.id }) {
            later.removeAll { $0.id == clip.id }
        } else {
            later.insert(clip, at: 0)
        }
        later = Array(later.prefix(250))
        Store.save("later." + owner, later)
        if page == "watchLater" { sections = localShelf(later, "本机稍后观看") }
    }
    func forget(_ clip: Clip) {
        if active?.id == clip.id { removedDuringPlayback = true }
        bookmarks[clip.id] = nil
        history.removeAll { $0.id == clip.id }
        saveHistory()
    }
    private func saveHistory() {
        Store.save("bookmarks." + owner, bookmarks)
        Store.save("history." + owner, history)
        if page == "history" { sections = localShelf(history, "本机历史记录") }
    }

    func watched(_ clip: Clip) -> Double { bookmarks[clip.id]?.progress ?? 0 }
    func play(_ clip: Clip) { begin(clip) }
    func playFromStart(_ clip: Clip) { begin(clip, restart: true) }
    func playPrivate(_ clip: Clip) { begin(clip, privateSession: true) }
    private func begin(_ clip: Clip, restart: Bool = false, privateSession: Bool = false, back: Bool = false) {
        if let active, !back, !incognito { played.append(active) }
        closePlayer()
        incognito = privateSession
        removedDuringPlayback = false
        let old = bookmarks[clip.id]
        let restore = prefs.rememberPosition && !restart && !privateSession && !clip.isLive
        let position = restore ? old?.seconds ?? 0 : 0
        let session = Playback(clip: clip, prefs: prefs, profile: profile)
        player = session
        active = clip
        lastSave = .distantPast
        session.onProgress = { [weak self, weak session] in
            guard let self, session === self.player, Date().timeIntervalSince(self.lastSave) >= 10 else { return }
            self.record()
        }
        session.onEnd = { [weak self, weak session] in
            guard let self, session === self.player else { return }
            self.record()
            if self.prefs.loop && session?.official == true {
                self.begin(clip,restart:true,privateSession:self.incognito,back:true)
            } else if self.prefs.loop {
                session?.seek(0)
                session?.resume()
            } else if self.prefs.autoplay || !self.queue.isEmpty {
                self.next()
            }
        }
        session.start(at: position)
    }
    func next() {
        let list = sections.flatMap(\.items).filter { !$0.id.contains(":") }
        let pos = list.firstIndex { $0.id == active?.id }
        let next = queue.first ?? pos.flatMap { $0 + 1 < list.count ? list[$0 + 1] : nil } ?? player?.related.first
        if let next {
            if queue.first?.id == next.id { removeQueued(next) }
            begin(next, privateSession: incognito)
        } else {
            player?.show("已到列表末尾")
        }
    }
    func previous() {
        if let last = played.popLast() { begin(last, privateSession: incognito, back: true) } else { player?.seek(0) }
    }
    private func record() {
        guard !incognito, !removedDuringPlayback, let active, let player, player.position >= 1, player.firstFrame else { return }
        lastSave = Date()
        let length = player.duration
        let reset = active.isLive || length - player.position < 3 || (!prefs.rememberShort && length < 360)
        bookmarks[active.id] = Bookmark(seconds: reset ? 0 : player.position, duration: length)
        history.removeAll { $0.id == active.id }
        history.insert(active, at: 0)
        while history.count > 250 { bookmarks[history.removeLast().id] = nil }
        saveHistory()
    }
    func closePlayer() {
        record()
        player?.stop()
        player = nil
        active = nil
        incognito = false
    }

    func reloadSubscriptionsIfVisible() async {
        if page == "subscriptions" || page == "home" { await load(page) }
    }
    func comments(_ clip: Clip) async throws -> [String] {
        let service = api
        var result = [String]()
        var cursor: String?
        for _ in 0..<3 {
            let page = try await service.comments(clip.id, continuation: cursor)
            result += page.lines
            if page.next?.isEmpty != false || cursor == page.next { break }
            cursor = page.next
        }
        return result
    }

    private func scheduleUpdate() {
        automaticCheck?.cancel()
        guard prefs.autoUpdate, Date().timeIntervalSince1970 - Store.read("last.check", 0.0) > 21600 else { return }
        automaticCheck = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, active == nil, prefs.autoUpdate else { return }
            await checkUpdate(automatic: true)
        }
    }
    func checkUpdate(automatic: Bool = false) async {
        do {
            let newer = try await AppRelease.latest()
            Store.save("last.check", Date().timeIntervalSince1970)
            update = newer.map { "发现新版 \($0)，请从对应平台的 GitHub Release 获取并重新签名。" } ?? "已是最新版本"
        } catch {
            if !automatic { update = "无法检查更新，请稍后再试。" }
        }
    }
}
