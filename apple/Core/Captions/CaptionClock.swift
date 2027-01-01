import Foundation

struct CaptionDebugInfo: Equatable {
    let current: String
    let detail: String
    let progress: String?
    let warning: Bool

    init(_ current: String, _ detail: String, progress: String? = nil, warning: Bool = false) {
        self.current = current
        self.detail = detail
        self.progress = progress
        self.warning = warning
    }
}

struct Timeline {
    let cues: [Cue]
    private let prefix: [Int]
    init(_ cues: [Cue]) {
        self.cues = cues
        var end = 0
        prefix = cues.map {
            end = max(end, $0.end)
            return end
        }
    }
    func lookup(_ ms: Int) -> (visible: Int?, following: Int) {
        var low = 0
        var high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= ms { low = mid + 1 } else { high = mid }
        }
        var i = low - 1
        while i >= 0, prefix[i] > ms, cues[i].end <= ms { i -= 1 }
        return (i >= 0 && cues[i].end > ms ? i : nil, low)
    }

    func frame(_ ms: Int, lines: [Phrase?]?, joined: Bool) -> (String, String) {
        let (visible, following) = lookup(ms)
        if joined, let lines, following > 0 {
            var head = visible ?? following - 1
            while head > 0 && lines[head]?.width == 0 { head -= 1 }
            if let phrase = lines[head], phrase.width > 1,
               head + phrase.width <= cues.count, ms < cues[head + phrase.width - 1].end {
                let text = Speech.clean(cues[head..<(head + phrase.width)].map(\.text).joined(separator: " "))
                return (text, phrase.text)
            }
        }
        guard let i = visible else { return ("", "") }
        return (cues[i].text, lines?[i]?.text ?? "")
    }
}

/// 1:1 @MainActor port of Android 0.3.14 CaptionTranslator.
@MainActor final class CaptionClock {
    private static let halfHourMs = 30 * 60 * 1000
    private static let startIntervalSec: TimeInterval = 2.0
    private static let parallelLimit = 6
    private static let landingMs = 150
    private static let firstDraftMs = 750
    private static let openingMaxMs = 1000
    private static let openingReadMs = 1200.0
    private static let maxContextChars = 2_000_000
    private static let reviewTailThreshold = 24
    private static let localDraftBatch = 96

    private final class Segment {
        let start: Int
        let end: Int
        var next: Int
        var failures = 0
        var limit: Int
        var httpCode = 0
        var stopped = false
        var local = false
        var checklist = false
        var separate = IndexSet()
        var retryAt = Date.distantPast
        var waitSince = Date.distantPast
        var error = ""
        var client: CaptionService?
        var task: Task<Void, Never>?

        init(start: Int, end: Int) {
            self.start = start
            self.end = end
            self.next = start
            self.limit = end - start
        }
    }

    let timeline: Timeline
    private var window: CaptionWindow
    private let screens = CaptionPatch.Screens()
    private let session: URLSession
    private let cacheDirectory: URL?

    private var videoId = ""
    private var trackKind = ""
    private var title = ""
    private var channel = ""
    private var profile = Profile()
    private var enabled = false
    private var sparse = false
    private var longContext = false
    private var urgent = false
    private var queueEpoch: UInt64 = 0

    private var segments = [Segment]()
    private var draftJournal: DraftJournal?
    private var translations: [String?]
    private var pending = IndexSet()
    private var provisional = IndexSet()
    private var cachedIndices = IndexSet()
    private var completed = 0
    private var tooLong = 0
    private var running = 0
    private var draftRequests = 0

    private var changes: CaptionPatch.Result?
    private var patchCached = false
    private var patchChecked = false
    private var reviewClient: CaptionService?
    private var reviewTask: Task<Void, Never>?
    private var reviewWaitSince = Date.distantPast
    private var reviewStopped = false
    private var reviewError = ""

    private var stopped = false
    private var credentialsRejected = false
    private var cooldownUntil = Date.distantPast
    private var nextStart = Date.distantPast
    private var lastPosition = -1
    private var activeIndex: Int?
    private var precedingIndex = -1
    private var shown: CaptionWindow.Line?
    private var speed = 1.0

    private var firstDeadlineMs = 0
    private var firstRequestMs = 0
    private var landing = false
    private var firstPair = false
    private var announced = false
    private var closed = false
    private var lastFrame: (String, String) = ("", "")
    private var visibleFrame: (String, String) = ("", "")
    private var wakeTask: Task<Void, Never>?

    init(_ cues: [Cue], session: URLSession = Transport.session, cacheDirectory: URL? = nil) {
        self.session = session
        self.cacheDirectory = cacheDirectory
        self.timeline = Timeline(cues)
        self.window = CaptionWindow(timeline)
        self.translations = Array(repeating: nil, count: cues.count)
    }

    private static func monotonicMs() -> Int {
        Int((ProcessInfo.processInfo.systemUptime * 1000).rounded())
    }

    func begin(_ id: String, kind: String, p: Profile, title: String = "", channel: String = "") async {
        wakeTask?.cancel()
        wakeTask = nil
        self.videoId = id
        self.trackKind = kind
        self.profile = p
        self.title = title
        self.channel = channel
        self.closed = false
        self.queueEpoch = TranslationQueue.shared.epoch

        let cues = timeline.cues
        guard p.configured, !cues.isEmpty else {
            enabled = false
            syncBackgroundPriority()
            return
        }
        enabled = true
        sparse = p.reviewEnabled
        translations = Array(repeating: nil, count: cues.count)
        pending.removeAll()
        provisional.removeAll()
        cachedIndices.removeAll()
        segments.removeAll()
        completed = 0
        tooLong = 0
        let duration = cues.last?.end ?? 0
        var start = 0
        var textSize = 0
        for (i, cue) in cues.enumerated() {
            textSize += cue.text.utf16.count
            if cue.text.utf16.count <= CaptionService.maxCueChars {
                pending.insert(i)
            } else {
                tooLong += 1
            }
            if duration > 2 * Self.halfHourMs && (cue.start / Self.halfHourMs) != (cues[start].start / Self.halfHourMs) {
                segments.append(Segment(start: start, end: i))
                start = i
            }
        }
        segments.append(Segment(start: start, end: cues.count))
        longContext = textSize + 40 * cues.count > Self.maxContextChars
        urgent = textSize + 12 * cues.count >= 96_000

        // Immediately preempt any active background review so foreground owns network bandwidth.
        syncBackgroundPriority()

        let (journal, saved) = await CaptionDisk.shared.openDrafts(id, kind, p, cues, directory: cacheDirectory)
        guard !closed, !Task.isCancelled, queueEpoch == TranslationQueue.shared.epoch else { return }
        self.draftJournal = journal
        for (i, text) in saved.enumerated() {
            if let text, pending.contains(i) {
                cachedIndices.insert(i)
                store(i, text)
            }
        }
        if sparse, pending.isEmpty, tooLong == 0, completed == cues.count,
           let plan = try? CaptionPatch.create(cues: cues, drafts: translations, language: p.language,
                                               title: title, channel: channel) {
            let store = PatchStore(id, kind, p, plan: plan, directory: cacheDirectory)
            if let cachedResult = await CaptionDisk.shared.loadPatch(store) {
                guard !closed, !Task.isCancelled, queueEpoch == TranslationQueue.shared.epoch else { return }
                self.changes = cachedResult
                self.patchCached = true
                self.patchChecked = true
            }
        }
        syncBackgroundPriority()
        if lastPosition >= 0 {
            _ = update(lastPosition)
        }
    }

    func leave() {
        guard !closed else { return }
        closed = true
        wakeTask?.cancel()
        wakeTask = nil
        cancelAll()
        // Clear foreground busy state BEFORE handing off this departing track (0.3.14 race fix).
        TranslationQueue.shared.setForeground(owner: profile.owner, video: "", busy: false)
        if enabled, sparse, tooLong == 0, changes == nil, !reviewStopped, !stopped, !credentialsRejected,
           !videoId.isEmpty, !timeline.cues.isEmpty, queueEpoch == TranslationQueue.shared.epoch {
            TranslationQueue.shared.enqueueBackground(
                BackgroundReviewTask(
                    video: videoId,
                    kind: trackKind,
                    cues: timeline.cues,
                    profile: profile,
                    title: title,
                    channel: channel,
                    epoch: queueEpoch,
                    session: session,
                    cacheDirectory: cacheDirectory
                )
            )
        }
    }

    private func syncBackgroundPriority() {
        guard queueEpoch == TranslationQueue.shared.epoch else { return }
        if closed || !enabled || stopped || credentialsRejected {
            TranslationQueue.shared.setForeground(owner: profile.owner, video: "", busy: false)
            return
        }
        let busy = !pending.isEmpty || running > 0 || (sparse && changes == nil && !reviewStopped)
        TranslationQueue.shared.setForeground(owner: profile.owner, video: videoId, busy: busy)
    }

    private func cancelSegment(_ part: Segment) {
        clearPreviews(part)
        part.client?.cancel()
        part.task?.cancel()
        part.client = nil
        part.task = nil
        if running > 0 { running -= 1 }
    }

    private func cancelAll() {
        for part in segments where part.client != nil {
            cancelSegment(part)
        }
        if let rc = reviewClient {
            rc.cancel()
            reviewTask?.cancel()
            reviewClient = nil
            reviewTask = nil
            if running > 0 { running -= 1 }
        }
    }

    private func store(_ index: Int, _ text: String) {
        let wasPending = pending.contains(index)
        provisional.remove(index)
        translations[index] = text
        pending.remove(index)
        if wasPending { completed += 1 }
    }

    private func clearPreviews(_ part: Segment) {
        for i in part.start..<part.end where provisional.contains(i) {
            translations[i] = nil
            provisional.remove(i)
        }
    }

    private func transcriptHeader() -> String {
        "Video title: \(CaptionJSON.quote(String(title.prefix(300))))\n[ID,startMs,endMs,English,hardBreakBefore,estimatedStart]:\n"
    }

    private func fullTranscript() -> String {
        "Full transcript. " + transcriptHeader() + CaptionService.transcript(timeline.cues, start: 0, end: timeline.cues.count)
    }

    private func excerptTranscript(_ start: Int, _ end: Int) -> String {
        "Excerpt. " + transcriptHeader() + CaptionService.transcript(timeline.cues, start: start, end: end)
    }

    private func awaitFirstPair(_ positionMs: Int, nowMs: Int) -> Bool {
        guard firstPair, activeIndex == 0, sparse, profile.mode == .bilingual,
              pending.contains(0), !stopped, !credentialsRejected, draftRequests <= 1,
              !(draftJournal != nil && running == 0) else {
            return false
        }
        let opened = firstDeadlineMs - Self.landingMs
        let due = max(opened, firstRequestMs) + Self.firstDraftMs
        if nowMs >= min(opened + Self.openingMaxMs, due) { return false }
        let cues = timeline.cues
        let first = cues[0]
        let end = cues.count == 1 ? first.end : min(first.end, cues[1].start)
        return Double(end - positionMs) / speed > Self.openingReadMs
    }

    func nextWakeMs(_ positionMs: Int, speed: Double = 1, playing: Bool = true) -> Int {
        guard playing, positionMs >= 0, !timeline.cues.isEmpty else { return 100 }
        let rate = speed > 0 && speed <= 8 ? speed : 1.0
        var nearestMediaMs = Int.max
        if let shown, shown.cue.end > positionMs {
            nearestMediaMs = min(nearestMediaMs, shown.cue.end - positionMs)
        }
        let (visible, following) = timeline.lookup(positionMs)
        if following < timeline.cues.count {
            let toStart = timeline.cues[following].start - positionMs
            if toStart > 0 { nearestMediaMs = min(nearestMediaMs, toStart) }
        }
        if let active = visible, timeline.cues[active].end > positionMs {
            nearestMediaMs = min(nearestMediaMs, timeline.cues[active].end - positionMs)
        }
        var delay = 40
        if nearestMediaMs < Int.max {
            let wallMs = Int((Double(nearestMediaMs) / rate).rounded())
            delay = min(delay, max(8, wallMs))
        }
        if firstDeadlineMs > 0 {
            let toDeadline = firstDeadlineMs - Self.monotonicMs()
            if toDeadline > 0 { delay = min(delay, max(8, toDeadline)) }
        }
        return max(8, min(100, delay))
    }

    func armWake(positionMs: Int, speed: Double, playing: Bool, onWake: @escaping @MainActor () -> Void) {
        wakeTask?.cancel()
        wakeTask = nil
        guard !closed, playing, !timeline.cues.isEmpty else { return }
        let delay = nextWakeMs(positionMs, speed: speed, playing: true)
        guard delay < 95 else { return }
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self, !self.closed else { return }
            onWake()
        }
    }

    func read(_ ms: Int, speed: Double = 1) -> (String, String) {
        guard !timeline.cues.isEmpty else { return ("", "") }
        self.speed = speed > 0 && speed <= 8 ? speed : 1.0
        if !enabled {
            let frame = window.at(ms, preview: "", proof: nil, complete: false, speed: self.speed)
            if frame != lastFrame {
                lastFrame = frame
                visibleFrame = (Speech.display(frame.0), "")
            }
            return visibleFrame
        }
        let latestTranslation = update(ms)
        if draftJournal == nil { return ("", "") }
        let nowMs = Self.monotonicMs()
        if (firstDeadlineMs == 0 && activeIndex != nil) || (window.jumped(ms) && !landing) {
            firstPair = firstDeadlineMs == 0 && activeIndex == 0 && !window.jumped(ms)
            firstDeadlineMs = activeIndex == nil ? 0 : nowMs + Self.landingMs
            landing = true
            shown = nil
            screens.reset()
        }
        let readingReview = sparse && activeIndex != nil && cachedIndices.contains(activeIndex!)
            && pending.isEmpty && !patchChecked && !reviewStopped
        if let active = activeIndex,
           (nowMs < firstDeadlineMs || awaitFirstPair(ms, nowMs: nowMs)),
           (latestTranslation.isEmpty || readingReview),
           timeline.cues[active].end - ms > 400,
           (!window.started || landing) {
            return ("", "")
        }
        firstPair = false
        landing = false
        var line = window.atLine(ms, rawIndex: activeIndex, preceding: precedingIndex,
                                 drafts: translations, cached: cachedIndices, speed: self.speed)
        if sparse {
            line = screens.present(line, changes: changes, drafts: translations, cacheHit: patchCached)
        }
        shown = line
        syncBackgroundPriority()
        let rawPair = (line?.cue.text ?? "", line?.text ?? "")
        if rawPair != lastFrame {
            lastFrame = rawPair
            visibleFrame = profile.mode == .off
                ? (Speech.display(rawPair.0), "")
                : (profile.mode == .translation && !rawPair.1.isEmpty ? "" : Speech.display(rawPair.0),
                   Speech.display(rawPair.1))
        }
        return visibleFrame
    }

    private func update(_ positionMs: Int) -> String {
        let cues = timeline.cues
        let (visible, following) = timeline.lookup(positionMs)
        activeIndex = visible
        precedingIndex = following - 1
        let priority = visible ?? min(following, cues.count - 1)
        let seek = lastPosition >= 0 && (positionMs < lastPosition - 150 || positionMs > lastPosition + 1500)
        if seek { urgent = true }
        let now = Date()
        if !closed, draftJournal != nil, !stopped, now >= cooldownUntil {
            if queueEpoch != TranslationQueue.shared.epoch {
                stopped = true
                cancelAll()
            } else {
                let missing = pending.integerGreaterThanOrEqualTo(priority)
                let urgentNow = urgent && (missing != nil && missing! <= priority + 3)
                if !pending.isEmpty && (urgentNow || now >= nextStart) {
                    scheduleDraft(priority: urgentNow ? missing! : priority, seek: urgentNow, now: now)
                }
                urgent = false
                if sparse {
                    schedulePatch(now: now)
                }
            }
        }
        lastPosition = positionMs
        syncBackgroundPriority()
        return visible.flatMap { translations[$0] } ?? ""
    }

    private func scheduleDraft(priority: Int, seek: Bool, now: Date) {
        var startSeg = 0
        while startSeg + 1 < segments.count && segments[startSeg].end <= priority { startSeg += 1 }
        let current = segments[startSeg]
        if seek, pending.contains(priority), !provisional.contains(priority) {
            if current.client != nil && current.next != priority {
                cancelSegment(current)
            }
            if current.client == nil && running >= Self.parallelLimit {
                for n in stride(from: segments.count - 1, through: 1, by: -1) {
                    let other = segments[(startSeg + n) % segments.count]
                    if other.client != nil {
                        cancelSegment(other)
                        break
                    }
                }
            }
        }
        guard (seek || now >= nextStart), running < Self.parallelLimit else { return }
        let maxScan = seek ? 1 : segments.count
        for n in 0..<maxScan {
            let part = segments[(startSeg + n) % segments.count]
            if part.client != nil || part.stopped || now < part.retryAt { continue }
            guard let low = pending.integerGreaterThanOrEqualTo(part.start), low < part.end else { continue }
            let from = part === current ? pending.integerGreaterThanOrEqualTo(priority) : low
            let first = (from == nil || from! >= part.end) ? low : from!
            var ids = pending.filteredIndexSet(in: part.start..<part.end)
            let local = seek || longContext || part.local
            if local {
                let limit = min(part.end, first + min(seek ? 4 : Self.localDraftBatch, part.limit))
                ids = ids.filteredIndexSet(in: first..<max(first, limit))
            } else if low < first && part.end - first <= Self.reviewTailThreshold {
                ids = ids.filteredIndexSet(in: first..<part.end)
            }
            if part.separate.contains(first) {
                ids = IndexSet(integer: first)
            } else {
                ids.subtract(part.separate)
            }
            guard !ids.isEmpty else { continue }
            let client = CaptionService(cues: timeline.cues, recovering: part.checklist)
            part.client = client
            part.next = first
            part.waitSince = now
            running += 1
            if draftRequests == 0 { firstRequestMs = Self.monotonicMs() }
            draftRequests += 1
            nextStart = now.addingTimeInterval(Self.startIntervalSec)
            let around = seek ? 3 : 12
            let upper = (ids.last ?? first) + 1
            let source = local
                ? excerptTranscript(max(0, first - around), min(timeline.cues.count, upper + around))
                : fullTranscript()
            let prof = profile
            let sess = session
            let journal = draftJournal
            let epoch = queueEpoch
            part.task = Task { [weak self] in
                await self?.runDraft(part: part, client: client, profile: prof, source: source,
                                     ids: ids, first: first, local: local, urgent: seek,
                                     session: sess, journal: journal, epoch: epoch)
            }
            return
        }
    }

    private func runDraft(
        part: Segment,
        client: CaptionService,
        profile: Profile,
        source: String,
        ids: IndexSet,
        first: Int,
        local: Bool,
        urgent: Bool,
        session: URLSession,
        journal: DraftJournal?,
        epoch: UInt64
    ) async {
        var deliveredCount = 0
        var persisted = [(Int, String)]()
        var failure: Error?
        do {
            try await client.streamDrafts(
                profile,
                source: source,
                targets: ids,
                first: first,
                session: session,
                preview: { [weak self] id, text in
                    guard let self, !self.closed, part.client === client,
                          epoch == TranslationQueue.shared.epoch else {
                        throw CancellationError()
                    }
                    self.translations[id] = text
                    self.provisional.insert(id)
                    part.waitSince = Date()
                },
                sink: { [weak self] id, text in
                    guard let self, !self.closed, part.client === client,
                          epoch == TranslationQueue.shared.epoch else {
                        throw CancellationError()
                    }
                    self.store(id, text)
                    part.waitSince = Date()
                    deliveredCount += 1
                    persisted.append((id, text))
                    part.next = self.pending.integerGreaterThan(id) ?? -1
                    part.failures = 0
                    part.error = ""
                }
            )
        } catch {
            failure = error
        }
        if let journal, !persisted.isEmpty {
            await CaptionDisk.shared.appendDrafts(journal, entries: persisted)
        }

        guard !closed, part.client === client else { return }
        clearPreviews(part)
        part.client = nil
        part.task = nil
        if running > 0 { running -= 1 }
        if client.needsDraftChecklist {
            part.checklist = true
            part.local = true
            part.limit = min(part.limit, DraftSequence.checklistSize)
        }
        if !client.separate.isEmpty {
            part.separate.formUnion(client.separate)
            nextStart = .distantPast
        } else if let failure, !(failure is CancellationError) {
            handleDraftFailure(part: part, failure: failure, progress: deliveredCount > 0, local: local)
        } else if urgent {
            nextStart = .distantPast
        }
        if !closed && lastPosition >= 0 {
            _ = update(lastPosition)
        } else {
            syncBackgroundPriority()
        }
    }

    private func handleDraftFailure(part: Segment, failure: Error, progress: Bool, local: Bool) {
        part.error = "部分字幕尚未返回"
        let http = failure as? HTTPFailure
        part.httpCode = http?.status ?? 0
        if progress && part.httpCode == 0 {
            nextStart = .distantPast
            return
        }
        part.failures += 1
        var delay = Self.startIntervalSec * Double(1 << min(part.failures - 1, 5))
        if queueEpoch != TranslationQueue.shared.epoch {
            stopped = true
        } else if let http {
            let code = http.status
            if code == 401 || code == 403 {
                stopped = true
                credentialsRejected = true
            } else if code == 429 {
                delay = max(30, Double(http.retry))
                let until = Date().addingTimeInterval(delay)
                if until > cooldownUntil { cooldownUntil = until }
                TranslationQueue.shared.cooldown = until
            } else if (code == 400 || code == 413) && (!local || part.limit > 1) {
                part.local = true
                part.limit = max(1, min(Self.localDraftBatch, part.limit) / 2)
                delay = 0.2
            } else if code < 500 && code != 408 {
                stopped = true
            }
        }
        if stopped { cancelAll() }
        part.stopped = part.failures >= 5
        part.retryAt = Date().addingTimeInterval(delay)
    }

    private func schedulePatch(now: Date) {
        guard pending.isEmpty, running == 0, changes == nil, !reviewStopped, reviewClient == nil else { return }
        let cues = timeline.cues
        if tooLong > 0 || completed != cues.count {
            reviewStopped = true
            reviewError = "初翻不完整，保留已有字幕"
            syncBackgroundPriority()
            return
        }
        let client = CaptionService()
        reviewClient = client
        reviewWaitSince = now
        running += 1
        let prof = profile
        let vid = videoId
        let knd = trackKind
        let ttl = title
        let ch = channel
        let draftsSnapshot = translations
        let sess = session
        let dir = cacheDirectory
        let epoch = queueEpoch
        reviewTask = Task { [weak self] in
            await self?.runPatch(client: client, video: vid, kind: knd, profile: prof,
                                 cues: cues, drafts: draftsSnapshot, title: ttl, channel: ch,
                                 session: sess, directory: dir, epoch: epoch)
        }
    }

    private func runPatch(
        client: CaptionService,
        video: String,
        kind: String,
        profile: Profile,
        cues: [Cue],
        drafts: [String?],
        title: String,
        channel: String,
        session: URLSession,
        directory: URL?,
        epoch: UInt64
    ) async {
        var result: CaptionPatch.Result?
        var hitCache = false
        var reason = ""
        var message = "精校结果未通过校验，保留初翻"
        do {
            guard epoch == TranslationQueue.shared.epoch else { throw CaptionTransportError.superseded }
            let plan = try CaptionPatch.create(cues: cues, drafts: drafts, language: profile.language,
                                               title: title, channel: channel)
            let store = PatchStore(video, kind, profile, plan: plan, directory: directory)
            if let loaded = await CaptionDisk.shared.loadPatch(store) {
                result = loaded
                hitCache = true
            } else {
                guard !closed, reviewClient === client, epoch == TranslationQueue.shared.epoch else { return }
                patchChecked = true
                let computed = try await client.patch(profile, plan: plan, session: session)
                guard !closed, reviewClient === client, epoch == TranslationQueue.shared.epoch else { return }
                _ = await CaptionDisk.shared.savePatch(store, result: computed)
                result = computed
            }
        } catch let invalid as CaptionPatch.Invalid {
            reason = invalid.reason
            if reason == "context" { message = "全片超过精校容量，保留初翻" }
        } catch let http as HTTPFailure {
            reason = "http_\(http.status)"
            message = Self.failureLabel(stage: "精校", code: http.status) + "，保留初翻"
        } catch is CancellationError {
            return
        } catch {
            reason = String(describing: type(of: error))
            message = "精校中断，保留初翻"
        }

        guard !closed, reviewClient === client else { return }
        reviewClient = nil
        reviewTask = nil
        if running > 0 { running -= 1 }
        guard epoch == TranslationQueue.shared.epoch else { return }
        if let result, reason.isEmpty {
            changes = result
            patchCached = hitCache
            patchChecked = true
        } else {
            reviewError = message
            reviewStopped = true
        }
        syncBackgroundPriority()
    }

    private static func failureLabel(stage: String, code: Int) -> String {
        if code == 401 || code == 403 { return "密钥或权限异常（\(code)）" }
        if code == 429 { return "请求过多（429）" }
        if code >= 500 { return "\(stage)服务暂时不可用（\(code)）" }
        return stage + (code == 0 ? "中断" : "请求失败（\(code)）")
    }

    private static func waitingLabel(stage: String, since: Date) -> String {
        let secs = Int(-since.timeIntervalSinceNow)
        return "等待\(stage)结果" + (secs >= 1 ? "，已等 \(secs) 秒" : "")
    }

    func notice() -> String? {
        if sparse, changes != nil {
            guard shown?.reviewed == true, !visibleFrame.0.isEmpty || !visibleFrame.1.isEmpty,
                  !announced, !patchCached else { return nil }
            announced = true
            return "字幕精校完成"
        }
        if !announced, (stopped || segments.contains(where: \.stopped)) {
            announced = true
            return credentialsRejected ? "请检查 AI 字幕的账号与密钥" : "部分字幕暂用原文"
        }
        return nil
    }

    func debugInfo() -> CaptionDebugInfo {
        let cues = timeline.cues
        guard !cues.isEmpty else { return CaptionDebugInfo("暂无字幕", "无可用台词") }
        guard enabled else {
            return CaptionDebugInfo(visibleFrame.0.isEmpty ? "字幕间隙" : "原文", "原生字幕")
        }
        var current: String
        if let line = shown, !visibleFrame.1.isEmpty {
            let stage = line.reviewed ? "精校" : "初翻"
            let source = line.mixed ? " · 部分来自缓存" : (line.cached ? " · 来自缓存" : "")
            let dense = CaptionRhythm.units(line.text) * 1000 * speed > 9 * Double(line.cue.end - line.cue.start)
                ? " · 本句字数较多" : ""
            current = "当前显示\(stage)字幕" + source + dense
        } else {
            current = visibleFrame.0.isEmpty ? "字幕间隙" : "当前显示原文"
        }
        if trackKind.contains("/asr") || trackKind.hasPrefix("asr") {
            current += " · 英文自动识别"
        } else if trackKind.contains("/manual") || trackKind == "manual" {
            current += " · 人工英文字幕"
        }

        let total = cues.count
        let translated = min(total, completed + provisional.count)
        let reviewedCount = changes != nil ? completed : 0
        let changeCount = changes?.count ?? 0
        let progress = sparse
            ? "已翻译 \(translated)/\(total) 条　已核对 \(reviewedCount) 条　修订 \(changeCount) 条"
            : "已翻译 \(translated)/\(total) 条　仅初翻"

        if draftJournal == nil && !pending.isEmpty {
            return CaptionDebugInfo(current, "正在读取初翻缓存", progress: progress)
        }
        if credentialsRejected {
            return CaptionDebugInfo(current, "初翻授权失败，请检查密钥", progress: progress, warning: true)
        }
        if !sparse && pending.isEmpty {
            let summary = tooLong == 0 ? "全片初翻完成" : "\(tooLong) 条过长，保留原文"
            return CaptionDebugInfo(current, summary, progress: progress, warning: tooLong > 0)
        }
        if sparse && reviewStopped {
            return CaptionDebugInfo(current, reviewError, progress: progress, warning: true)
        }
        if sparse && changes != nil {
            return CaptionDebugInfo(current, "全片精校完成", progress: progress)
        }
        let now = Date()
        let throttle = max(cooldownUntil.timeIntervalSince(now), TranslationQueue.shared.cooldown.timeIntervalSince(now))
        if throttle > 0 {
            return CaptionDebugInfo(current, "请求过于频繁，\(Int(ceil(throttle))) 秒后重试",
                                    progress: progress, warning: true)
        }
        for part in segments where !part.error.isEmpty {
            let reason = Self.failureLabel(stage: "初翻", code: part.httpCode)
            if part.stopped || stopped {
                return CaptionDebugInfo(current, "\(reason)，已停止重试", progress: progress, warning: true)
            }
            let wait = part.retryAt.timeIntervalSince(now)
            if wait > 0 {
                return CaptionDebugInfo(current, "\(reason)，\(Int(ceil(wait))) 秒后重试",
                                        progress: progress, warning: true)
            }
        }
        if sparse, reviewClient != nil {
            return CaptionDebugInfo(current, Self.waitingLabel(stage: "全片精校", since: reviewWaitSince),
                                    progress: progress)
        }
        if let activeSeg = segments.first(where: { $0.client != nil }) {
            if completed == 0 || (activeIndex != nil && pending.contains(activeIndex!))
                || -activeSeg.waitSince.timeIntervalSince(now) >= 15 {
                return CaptionDebugInfo(current, Self.waitingLabel(stage: "初翻", since: activeSeg.waitSince),
                                        progress: progress)
            }
        }
        return CaptionDebugInfo(current, "正在翻译后续字幕", progress: progress)
    }
}

extension IndexSet {
    func filteredIndexSet(in range: Range<Int>) -> IndexSet {
        guard !range.isEmpty else { return IndexSet() }
        return intersection(IndexSet(integersIn: range))
    }
}
