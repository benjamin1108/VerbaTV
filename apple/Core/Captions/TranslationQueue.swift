import Foundation

/// All state transitions run on the main actor. Networking, transcript encoding and disk I/O do not.
@MainActor final class TranslationJob {
    let video: String, kind: String, profile: Profile, cues: [Cue], review: Bool
    let title: String, tooLarge: Bool, urgentStart: Bool
    var session = Transport.session
    var draft: TranslationJob?
    var speed = 1.0
    var lines: [Phrase?]
    var pending: IndexSet
    var journal: Journal?
    var batchSize: Int
    var position = 0, failures = 0, separateBatches = 0
    var entered = Date(), expires = Date.distantFuture, ready = Date.distantPast
    var retained = false, cancelled = false, rejected = false, stopped = false
    var fromDisk = false, complete = false
    private(set) var cachedIndices = IndexSet()
    private var available = IndexSet(), repairs = IndexSet()
    private var attempts = [Int: Int]()
    private var failureCode: Int?
    private var glossary = [String]()
    private var local = false
    private var collecting: (id: Int, until: Date)?
    private var nextStart = Date.distantPast
    private struct Flight {
        let task: Task<Void, Never>
        let targets: Range<Int>
        let start: Date
    }
    private var flights = [Int: Flight]()
    private var serial = 0
    var task: Task<Void, Never>? { flights.values.first?.task }
    var done: Int { available.count }
    var canWork: Bool {
        !review || draft.map { !pending.intersection($0.available).isEmpty } == true
    }

    init(_ video: String, _ kind: String, _ profile: Profile, _ cues: [Cue], review: Bool, title: String = "") {
        self.video = video
        self.kind = kind
        self.profile = profile
        self.cues = cues
        self.review = review
        self.title = title
        let chars = cues.reduce(0) { $0 + $1.text.utf16.count }
        tooLarge = chars + cues.count*40 > 2_000_000
        urgentStart = chars + cues.count*12 >= 96_000
        batchSize = review ? 24 : 360
        lines = Array(repeating: nil, count: cues.count)
        pending = IndexSet(cues.indices.filter { cues[$0].text.utf16.count <= 4000 })
    }

    func restore() async {
        guard !review || profile.reviewEnabled else { return }
        let (journal, cached) = await CaptionDisk.shared.open(video, kind, profile, cues, review: review, drafts: draft?.lines ?? [])
        guard !cancelled else { return }
        self.journal = journal
        lines = cached
        cachedIndices = IndexSet(lines.indices.filter { lines[$0] != nil })
        available = cachedIndices
        pending.subtract(cachedIndices)
        fromDisk = !lines.contains(nil)
        complete = fromDisk
        if review {
            ready = entered.addingTimeInterval(2.2)
            if !complete { glossary = await Task.detached { [cues] in CaptionReview.glossary(cues) }.value }
        }
    }

    func cancel() {
        cancelled = true
        for id in Array(flights.keys) { cancelFlight(id) }
    }
    private func cancelFlight(_ id: Int) {
        guard let flight = flights.removeValue(forKey: id) else { return }
        flight.task.cancel()
        persist(flight.targets)
    }

    // At most one stream per half hour, starting at playback and wrapping to the start.
    func batch(urgent: Bool, now: Date) -> TranslationBatch? {
        guard !cancelled, !stopped, !complete, journal != nil, ready <= now,
              !TranslationQueue.shared.throttled, !pending.isEmpty else { return nil }
        var ids = pending
        if review {
            guard profile.reviewEnabled, let draft, flights.isEmpty else { return nil }
            ids.formIntersection(draft.available)
        } else {
            if urgent, ids.contains(position) {
                if let existing = flights.first(where: { $0.value.targets.contains(position) }),
                   existing.value.targets.first(where: pending.contains) == position { return nil }
                for (id, flight) in flights where segment(flight.targets.lowerBound) == segment(position) { cancelFlight(id) }
                if flights.count == 6, let far = flights.keys.min() { cancelFlight(far) }
            }
            guard flights.count < 6, urgent || now >= nextStart else { return nil }
            for flight in flights.values {
                let span = segment(flight.targets.lowerBound)
                ids.remove(integersIn: span)
            }
        }
        guard let first = ids.integerGreaterThanOrEqualTo(position) ?? ids.first else { return nil }
        let excerpt = tooLarge || local || urgent
        let limit = review ? min(24,batchSize) : min(urgent ? 4 : excerpt ? 96 : 360, batchSize)
        let end = min(first+limit, review ? cues.count : segment(first).upperBound)
        var last = first, chars = 0
        while last < end && ids.contains(last) {
            chars += cues[last].text.utf16.count
            if chars > (review ? 6000 : 40000) { break }
            last += 1
        }
        guard last > first else { return nil }
        if review && last < end && pending.contains(last) && draft?.pending.contains(last) == true {
            if collecting?.id != first { collecting = (first, now.addingTimeInterval(2)) }
            if let collecting, now < collecting.until { return nil }
        }
        collecting = nil
        return TranslationBatch(cues: cues, first: first, count: last-first, review: review,
            allowMerges: separateBatches == 0, title: title, local: excerpt, speed: speed,
            drafts: draft?.lines ?? [], approved: review ? lines : [], glossary: glossary, repair: repairs)
    }

    private func segment(_ index: Int) -> Range<Int> {
        if (cues.last?.end ?? 0) <= 3_600_000 { return cues.indices }
        let part = cues[index].start / 1_800_000
        var start = index, end = index+1
        while start > 0 && cues[start-1].start / 1_800_000 == part { start -= 1 }
        while end < cues.count && cues[end].start / 1_800_000 == part { end += 1 }
        return start..<end
    }

    func enqueue(urgent: Bool = false) {
        let now = Date()
        guard let batch = batch(urgent: urgent, now: now) else { return }
        serial += 1
        let id = serial
        if !review { nextStart = now.addingTimeInterval(2) }
        let task = Task {
            defer {
                if flights.removeValue(forKey: id) != nil { persist(batch.targets) }
            }
            do {
                let translated = try await batch.translate(profile, session: session) { [self] start, lines in
                    guard self.flights[id] != nil else { return }
                    self.accept(start, lines)
                }
                guard flights[id] != nil else { return }
                if separateBatches > 0 { separateBatches -= 1 }
                accept(batch.first, translated)
                failures = 0
                failureCode = nil
                batchSize = min(review ? 24 : 360, batchSize * 2)
            } catch {
                guard flights[id] != nil, !Task.isCancelled else { return }
                failed(error, batch)
            }
        }
        flights[id] = Flight(task: task, targets: batch.targets, start: now)
    }

    private func persist(_ range: Range<Int>) {
        guard let journal else { return }
        let phrases = Array(lines[range])
        let drafts = draft?.lines ?? []
        Task { await CaptionDisk.shared.append(journal, first: range.lowerBound, phrases: phrases, drafts: drafts) }
    }
    func accept(_ first: Int, _ result: [Phrase?]) {
        for (offset, phrase) in result.enumerated() where phrase != nil && pending.contains(first+offset) {
            let i = first+offset
            lines[i] = phrase
            available.insert(i)
            pending.remove(i)
        }
        complete = done == cues.count
    }

    func failed(_ error: Error, _ batch: TranslationBatch) {
        var delay = Double(2 << min(failures, 5))
        failureCode = (error as? HTTPFailure)?.status
        failures += 1
        if let invalid = error as? InvalidReply {
            if review && ["unsafe_merge", "invalid_span", "non_adjacent"].contains(where: invalid.reason.hasPrefix) {
                separateBatches = 4
            }
            if let partial = invalid.partial {
                for (offset, row) in partial.enumerated() where row == nil {
                    let id = batch.first + offset
                    lines[id] = nil
                    available.remove(id)
                    pending.insert(id)
                }
                accept(batch.first, partial)
            }
            for i in batch.targets where pending.contains(i) {
                attempts[i, default: 0] += 1
                if review { repairs.insert(i) }
                if attempts[i, default: 0] >= 3 { pending.remove(i) }
            }
            batchSize = review ? max(1, batch.count / 2) : failures == 1 ? min(2, max(1, batchSize / 2)) : 1
            delay = review ? 0.6 : 0.45 * Double(1 << min(failures-1, 4))
            if done == cues.count { complete = true }
        } else {
            let http = error as? HTTPFailure
            if !batch.local, http?.status == 400 || http?.status == 413 {
                local = true
                if !review { batchSize = min(batchSize, 48) }
                ready = .distantPast
                return
            }
            rejected = http?.status == 401 || http?.status == 403
            if http?.permanent == true { stopped = true }
            if http?.status == 429 {
                delay = max(30, Double(http?.retry ?? 0))
                TranslationQueue.shared.cooldown = Date().addingTimeInterval(delay)
            }
            if review || http == nil { batchSize = max(1, batchSize / 2) }
        }
        if failures >= (review ? 6 : 5) { stopped = true }
        ready = Date().addingTimeInterval(delay)
    }

    var status: (text: String, warning: Bool) {
        let name = review ? (local || tooLarge ? "局部精校" : "精校") : "初翻"
        if journal == nil { return ("正在读取\(name)缓存", false) }
        if complete { return ("全片\(name)完成", false) }
        let fallback = review ? "保留初翻" : "保留原文"
        if pending.isEmpty { return ("\(name)结束，\(cues.count-done) 条\(fallback)", true) }
        if rejected { return ("\(name)授权失败，请检查密钥", true) }
        if stopped { return ("\(name)已停止，\(fallback)", true) }
        let throttle = TranslationQueue.shared.cooldown.timeIntervalSinceNow
        let wait = max(throttle, failures > 0 ? ready.timeIntervalSinceNow : 0)
        if wait > 0 {
            let reason = throttle > 0 ? "请求过于频繁" : "服务暂时不可用"
            return ("\(name)\(reason)，\(Int(ceil(wait))) 秒后重试", true)
        }
        if let flight = flights.values.min(by: { $0.start < $1.start }) {
            let seconds = Int(-flight.start.timeIntervalSinceNow)
            if seconds >= 15 || done == 0 {
                return ("等待\(name)结果" + (seconds > 0 ? "，已等 \(seconds) 秒" : ""), false)
            }
        }
        if review && !canWork { return (draft?.complete == true ? "精校结束，部分保留初翻" : "等待下一批初翻", false) }
        return (review ? "正在\(name)后续字幕" : "正在翻译后续字幕", false)
    }
}

@MainActor final class TranslationQueue {
    static let shared = TranslationQueue()
    private(set) var jobs = [TranslationJob]()
    private var pump: Task<Void, Never>?
    private weak var foreground: TranslationJob?
    var cooldown = Date.distantPast
    var throttled: Bool { cooldown > Date() }

    func reset() {
        jobs.forEach { $0.cancel() }
        jobs.removeAll()
        foreground = nil
        cooldown = .distantPast
        pump?.cancel()
        pump = nil
    }

    private func matches(_ a: Profile, _ b: Profile) -> Bool {
        a.owner == b.owner && a.provider == b.provider && a.model == b.model
            && a.key == b.key && a.language == b.language && a.reviewEnabled == b.reviewEnabled
    }

    // Swift tracks are values. Only reuse an active job when every source cue and time matches.
    @discardableResult
    func focus(_ candidate: TranslationJob) -> TranslationJob {
        let time = Date()
        let job = jobs.first {
            $0.video == candidate.video && $0.kind == candidate.kind && !$0.cancelled && !$0.stopped
                && !$0.complete && $0.expires > time && matches($0.profile, candidate.profile)
                && $0.cues == candidate.cues && $0.title == candidate.title
                && $0.draft?.lines == candidate.draft?.lines
        } ?? candidate
        if let old = foreground, old !== job { leave(old, at: time) }
        jobs.removeAll { old in
            if old === job { return true }
            let remove = old.video == job.video || old.cancelled || old.expires <= time
                || !matches(old.profile, job.profile)
            if remove { old.cancel() }
            return remove
        }
        job.entered = time
        job.expires = .distantFuture
        foreground = job
        jobs.insert(job, at: 0)
        while jobs.count > 5 { jobs.removeLast().cancel() }
        if pump == nil {
            pump = Task {
                while !Task.isCancelled {
                    jobs.removeAll {
                        guard $0.expires <= Date() || $0.cancelled else { return false }
                        $0.cancel()
                        return true
                    }
                    if jobs.isEmpty {
                        pump = nil
                        return
                    }
                    if let job = nextJob(at: Date()) {
                        if job.journal == nil {
                            await job.restore()
                            continue
                        }
                        job.enqueue()
                        if let task = job.task {
                            await task.value
                            continue
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(160))
                }
            }
        }
        return job
    }

    func nextJob(at time: Date) -> TranslationJob? {
        for job in jobs where !job.complete && !job.stopped && !job.cancelled && !job.pending.isEmpty {
            if job.journal == nil || (time >= cooldown && job.ready <= time && (job.draft == nil || job.canWork)) { return job }
            // Let the foreground player load its first segments and caption preview.
            if job === foreground && time.timeIntervalSince(job.entered) < 2.2 { return nil }
        }
        return nil
    }

    func leave(_ job: TranslationJob, at time: Date = Date()) {
        guard job === foreground else { return }
        foreground = nil
        job.expires = time.addingTimeInterval(600)
        job.retained = job.retained || time.timeIntervalSince(job.entered) >= 15
        if !job.retained || job.complete {
            jobs.removeAll { $0 === job }
            job.cancel()
        }
    }
}
