import Foundation

/// The main actor owns job transitions only. Network and journal I/O run off the UI actor.
@MainActor final class TranslationJob {
    let video: String
    let kind: String
    let profile: Profile
    let cues: [Cue]
    let review: Bool
    var lines: [Phrase?]
    var pending: IndexSet
    var journal: Journal?
    var batchSize: Int
    var attempts = Set<Int>()
    var position = 0
    var entered = Date()
    var expires = Date.distantFuture
    var ready = Date.distantPast
    var failures = 0
    var separateBatches = 0
    var retained = false
    var cancelled = false
    var rejected = false
    var stopped = false
    var fromDisk = false
    private(set) var cachedIndices = IndexSet()
    private(set) var received = 0
    private var requestStarted: TimeInterval?
    private var translationTime: TimeInterval = 0
    private var failureCode: Int?
    var complete = false
    var task: Task<Void, Never>?
    var flight: Range<Int>?
    var generation = 0

    init(_ video: String, _ kind: String, _ profile: Profile, _ cues: [Cue], review: Bool) {
        self.video = video
        self.kind = kind
        self.profile = profile
        self.cues = cues
        self.review = review
        batchSize = review ? 8 : 16
        lines = Array(repeating: nil, count: cues.count)
        pending = IndexSet(cues.indices.filter { cues[$0].text.utf16.count <= 4000 })
    }
    func restore() async {
        let (journal, cached) = await CaptionDisk.shared.open(video, kind, profile, cues, review: review)
        guard !cancelled else { return }
        self.journal = journal
        lines = cached
        cachedIndices = IndexSet(lines.indices.filter { lines[$0] != nil })
        pending.subtract(cachedIndices)
        fromDisk = !lines.contains(nil)
        complete = fromDisk
        if review { ready = entered.addingTimeInterval(2.2) }
    }

    func cancel() {
        cancelled = true
        cancelFlight()
    }
    func cancelFlight() {
        generation += 1
        task?.cancel()
        task = nil
        flight = nil
        requestStarted = nil
    }
    func enqueue(urgent: Bool = false) {
        guard !cancelled, !stopped, !complete, task == nil, journal != nil, ready <= Date(),
            !TranslationQueue.shared.throttled
        else { return }
        guard let first = pending.integerGreaterThanOrEqualTo(position) ?? (review ? pending.first : nil),
            review || first < position + 4
        else { return }
        var count = 0
        var chars = 0
        let maxCount = urgent ? min(3, batchSize) : batchSize
        while count < maxCount, pending.contains(first + count), review || first + count < position + 8 {
            chars += cues[first + count].text.utf16.count
            if chars > 6000 { break }
            count += 1
        }
        guard count > 0 else { return }
        flight = first..<(first + count)
        let batch = TranslationBatch(cues: cues, first: first, count: count, review: review, allowMerges: separateBatches == 0)
        let epoch = generation
        requestStarted = ProcessInfo.processInfo.systemUptime
        task = Task {
            defer {
                if epoch == generation {
                    task = nil
                    flight = nil
                    requestStarted = nil
                }
            }
            do {
                let translated = try await batch.translate(profile)
                guard !cancelled, epoch == generation else { return }
                if separateBatches > 0 { separateBatches -= 1 }
                accept(first, translated)
                failures = 0
                batchSize = min(review ? 8 : 16, batchSize + 2)
            } catch {
                guard !cancelled, epoch == generation, !Task.isCancelled else { return }
                failed(error, batch)
            }
        }
    }

    func accept(_ first: Int, _ result: [Phrase?]) {
        if let journal { Task { await CaptionDisk.shared.append(journal, first: first, phrases: result) } }
        let before = received
        for (offset, phrase) in result.enumerated() where phrase != nil && pending.contains(first + offset) {
            lines[first + offset] = phrase
            pending.remove(first + offset)
            received += 1
        }
        if received > before, let requestStarted {
            translationTime += ProcessInfo.processInfo.systemUptime - requestStarted
        }
        // A permanently skipped entry must not turn an incomplete proof into a completed one.
        complete = pending.isEmpty && !lines.contains(nil)
    }

    func failed(_ error: Error, _ batch: TranslationBatch) {
        var delay = Double(2 << min(failures, 5))
        failureCode = (error as? HTTPFailure)?.status
        failures += 1
        if let invalid = error as? InvalidReply {
            if review && ["unsafe_merge", "invalid_span", "non_adjacent"].contains(where: invalid.reason.hasPrefix) {
                separateBatches = 4
            }
            if let partial = invalid.partial { accept(batch.first, partial) }
            if batch.count == 1, !attempts.insert(batch.first).inserted { pending.remove(batch.first) }
            batchSize = review ? max(1, batch.count / 2) : failures == 1 ? min(2, max(1, batchSize / 2)) : 1
            delay = review ? 0.6 : 0.45 * Double(1 << min(failures - 1, 4))
        } else {
            let http = error as? HTTPFailure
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

    func debugInfo(current: String) -> CaptionDebugInfo {
        guard !cues.isEmpty, journal != nil else { return CaptionDebugInfo(current, "读取缓存") }
        let done = cachedIndices.count + received
        let percent = done * 100 / cues.count
        if pending.isEmpty {
            return CaptionDebugInfo(current, complete ? "完成" : "\(cues.count - done)句原文", percent, warning: !complete)
        }
        let reason = failureCode.map(String.init) ?? "中断"
        if stopped { return CaptionDebugInfo(current, reason + " 已停", percent, warning: true) }
        let limit = TranslationQueue.shared.cooldown.timeIntervalSinceNow
        let wait = max(limit, failures > 0 ? ready.timeIntervalSinceNow : 0)
        if wait > 0 {
            let code = limit > 0 ? "429" : reason
            return CaptionDebugInfo(current, "\(code) \(Int(ceil(wait)))秒重试", percent, warning: true)
        }
        let waiting = requestStarted.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
        let eta = Self.estimate(elapsed: translationTime, received: received, remaining: pending.count, waiting: waiting)
        return CaptionDebugInfo(current, eta, percent)
    }

    // 仅用实际收到新译文的请求计时，不把缓存、后台排队或限流冷却算进速度。
    static func estimate(elapsed: TimeInterval, received: Int, remaining: Int, waiting: TimeInterval) -> String {
        if waiting > 15 { return "等待返回" }
        guard received >= 3, elapsed >= 1 else { return "估算中" }
        let seconds = Int(ceil(elapsed * Double(remaining) / Double(received) - waiting))
        if seconds <= 0 { return "等待返回" }
        if seconds >= 3600 { return "约剩\((seconds + 59) / 60)分" }
        return String(format: "约剩 %d:%02d", seconds / 60, seconds % 60)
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
            && a.key == b.key && a.language == b.language
    }

    // Swift tracks are values. Only reuse an active job when every source cue and time matches.
    @discardableResult
    func focus(_ candidate: TranslationJob) -> TranslationJob {
        let time = Date()
        let job = jobs.first {
            $0.video == candidate.video && $0.kind == candidate.kind && !$0.cancelled && !$0.stopped
                && !$0.complete && $0.expires > time && matches($0.profile, candidate.profile)
                && $0.cues == candidate.cues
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
            if job.journal == nil || (time >= cooldown && job.ready <= time) { return job }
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
