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
    @Published var loadingRows = Set<String>()
    @Published var feedNotice: String?
    @Published private(set) var accountRevision = 0
    var page = "", query = "", searchParams: String?
    var pager = ShelfPager()
    var browseEpoch = UUID()
    let visibleTitles = VisibleTitles()
    var request = UUID()
    var viewing = ViewingSuggestions()
    var blockedChannels = Set<String>()
    #if os(macOS) || (DEBUG && targetEnvironment(simulator))
    var sourceOverride: HomeSources?
    #endif
    private var loginID = UUID()
    private var automaticCheck: Task<Void, Never>?
    private var lastSave = Date.distantPast
    var api: YouTube { YouTube(prefs: prefs, owner: profile.owner) }
    private var owner: String { profile.owner }

    #if os(macOS)
    // Core checks must not open the keychain or initialize an actual account.
    init(testSources: HomeSources) {
        profile = Profile(owner: "isolated-tests")
        prefs = Preferences(autoUpdate: false)
        sourceOverride = testSources
    }
    #endif

    init() {
        #if os(tvOS)
        if (try? GoogleAuth.client()) != nil { LoginReceipt.ready.save() }
        #if VERBA_PLAYER_QA
        DispatchQueue.main.async {
            if ProcessInfo.processInfo.arguments.contains("--verba-render-check") {
                if !ProcessInfo.processInfo.arguments.contains("--verba-render-clean") { self.incognito = true }
                self.reviewRenderer()
            } else {
                self.reviewPlayerIfRequested()
            }
        }
        #endif
        #endif
        let selected = Store.read("active", "guest")
        switchAccount(accounts.contains { $0.id == selected } ? selected : "guest")
        #if DEBUG && targetEnvironment(simulator)
            #if os(iOS)
            configureReviewAccount()
            #elseif os(tvOS)
            configureTVReview()
            #endif
            simulateIfRequested()
        #endif
    }

    func localShelf(_ items: [Clip], _ label: String) -> [Shelf] {
        items.isEmpty ? [] : [Shelf(id: page, title: label, items: items)]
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
            if sameAccount { accountRevision &+= 1 }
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
        clearPage()
        browseEpoch = UUID()
        blockedChannels = []
        #if os(macOS) || (DEBUG && targetEnvironment(simulator))
        sourceOverride = nil
        #endif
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
        viewing = Store.read("viewing." + id, ViewingSuggestions())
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
            for key in ["queue.", "later.", "history.", "bookmarks.", "viewing.", "verba.browse.v1.", "preferences."] {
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
            || profile.language != p.language || profile.mode != p.mode || profile.reviewEnabled != p.reviewEnabled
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
        viewing.forget(clip.id)
        Store.save("viewing." + owner, viewing)
        bookmarks[clip.id] = nil
        history.removeAll { $0.id == clip.id }
        saveHistory()
        updateLocalRows()
    }
    private func saveHistory() {
        Store.save("bookmarks." + owner, bookmarks)
        Store.save("history." + owner, history)
        if page == "history" { sections = localShelf(history, "本机历史记录") }
    }

    func watched(_ clip: Clip) -> Double { bookmarks[clip.id]?.progress ?? 0 }
    func play(_ clip: Clip) { begin(clip, privateSession: incognito) }
    func playFromStart(_ clip: Clip) { begin(clip, restart: true, privateSession: incognito) }
    func playPrivate(_ clip: Clip) { begin(clip, privateSession: true) }
    private func begin(_ clip: Clip, restart: Bool = false, privateSession: Bool = false, back: Bool = false) {
        if privateSession != incognito { played.removeAll() }
        if let active, !back, !incognito, !privateSession { played.append(active) }
        finishPlayback(refresh: false)
        incognito = privateSession
        removedDuringPlayback = false
        let old = bookmarks[clip.id]
        let restore = prefs.rememberPosition && !restart && !privateSession && !clip.isLive
        let position = restore ? old?.seconds ?? 0 : 0
        let session = Playback(clip: clip, prefs: prefs, profile: profile)
        player = session
        active = clip
        #if os(iOS)
        MobileMediaSession.shared.onNextTrack = { [weak self] in self?.next() }
        MobileMediaSession.shared.onPreviousTrack = { [weak self] in self?.previous() }
        #endif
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
            } else {
                self.advance(automatic: true)
            }
        }
        session.start(at: position)
    }
    func next() { advance(automatic: false) }

    private func advance(automatic: Bool) {
        let next = PlaybackOrder.next(after: active?.id, queue: queue, list: sections.flatMap(\.items),
                                      related: player?.related ?? [], blocked: blockedChannels,
                                      autoplay: !automatic || prefs.autoplay)
        if let next {
            if queue.contains(where: { $0.id == next.id }) { removeQueued(next) }
            begin(next, privateSession: incognito)
        } else if !automatic || prefs.autoplay {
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
        finishPlayback(refresh: true)
        played.removeAll()
    }

    private func finishPlayback(refresh: Bool) {
        guard let player else { return }
        record()
        if !incognito, !removedDuringPlayback, player.firstFrame, player.position >= 1,
           !player.related.isEmpty, let active, history.contains(where: { $0.id == active.id }) {
            viewing.remember(player.related, after: active.id)
            Store.save("viewing." + owner, viewing)
        }
        player.stop(deactivateSession: refresh)
        #if os(iOS)
        if refresh {
            MobileMediaSession.shared.onNextTrack = nil
            MobileMediaSession.shared.onPreviousTrack = nil
            MobileMediaSession.shared.detach()
        }
        #endif
        self.player = nil
        active = nil
        incognito = false
        if refresh { updateLocalRows() }
    }

    func reloadSubscriptionsIfVisible() async {
        if page == "subscriptions" || page == "home" { await load(page) }
    }
    func comments(_ clip: Clip) async throws -> [String] {
        let service = api
        let live = isLivePlayback(clip)
        var result = [String]()
        var cursor: String?
        for _ in 0..<3 {
            let page = try await service.comments(clip.id, continuation: cursor, live: live)
            guard !Task.isCancelled, profile.owner == service.owner else { throw CancellationError() }
            result += page.lines
            if page.next?.isEmpty != false || cursor == page.next { break }
            cursor = page.next
        }
        return result
    }

    func scheduleUpdate() {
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
            #if os(tvOS)
            update = newer.map { "发现 tvOS 公开版本 \($0)，请从 GitHub 获取并签名。" }
                ?? "未发现更高的 tvOS 公开版本。本机签名的构建需单独核对。"
            #else
            update = newer.map { "发现新版 \($0)，请从对应平台的 GitHub Release 获取并重新签名。" } ?? "已是最新版本"
            #endif
        } catch {
            if !automatic { update = "无法检查更新，请稍后再试。" }
        }
    }
}
