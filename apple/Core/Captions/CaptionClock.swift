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
                head + phrase.width <= cues.count, ms < cues[head + phrase.width - 1].end
            {
                let text = Speech.clean(cues[head..<(head + phrase.width)].map(\.text).joined(separator: " "))
                return (text, phrase.text)
            }
        }
        guard let i = visible else { return ("", "") }
        return (cues[i].text, lines?[i]?.text ?? "")
    }
}

@MainActor final class CaptionClock {
    let timeline: Timeline
    private var preview: TranslationJob?
    private var proof: TranslationJob?
    private var prior = -1
    private var announced = false
    private var mode: CaptionMode = .off
    private var lastFrame: (String, String) = ("", "")
    private var visibleFrame: (String, String) = ("", "")
    private var window: CaptionWindow
    private let session: URLSession
    init(_ cues: [Cue], session: URLSession = Transport.session) {
        self.session = session
        timeline = Timeline(cues)
        window = CaptionWindow(timeline)
    }
    func begin(_ id: String, kind: String, p: Profile, title: String = "") async {
        guard p.configured, !timeline.cues.isEmpty else { return }
        mode = p.mode
        let fast = TranslationJob(id, kind, p, timeline.cues, review: false, title: title)
        fast.session = session
        preview = fast
        await fast.restore()
        guard preview === fast, !Task.isCancelled else { return }
        if p.reviewEnabled {
            let final = TranslationJob(id, kind, p, timeline.cues, review: true, title: title)
            final.session = session
            final.draft = fast
            proof = TranslationQueue.shared.focus(final)
            proof?.draft = fast
        }
    }
    func leave() {
        preview?.cancel()
        if let proof { TranslationQueue.shared.leave(proof) }
        preview = nil
        proof = nil
    }

    func debugInfo() -> CaptionDebugInfo {
        guard !timeline.cues.isEmpty else { return CaptionDebugInfo("暂无字幕", "无可用台词") }
        guard let fast = preview else {
            return CaptionDebugInfo(visibleFrame.0.isEmpty ? "字幕间隙" : "原文", "原生字幕")
        }
        var current: String
        if let index = window.displayedIndex, !visibleFrame.1.isEmpty {
            let job = window.reviewing ? proof : fast
            let kind = window.reviewing ? (window.local ? "局部精校" : "精校") : "初翻"
            current = "当前显示\(kind)字幕" + (job?.cachedIndices.contains(index) == true ? " · 来自缓存" : "")
        } else { current = visibleFrame.0.isEmpty ? "字幕间隙" : "当前显示原文" }
        if fast.kind.hasSuffix("/asr") { current += " · 英文自动识别" }
        if fast.kind.hasSuffix("/manual") { current += " · 人工英文字幕" }
        let progress = "已翻译 \(fast.done)/\(fast.cues.count) 条" + (proof.map { "　已精校 \($0.done) 条" } ?? "　仅初翻")
        let job = fast.stopped || fast.done == 0 || fast.status.warning ? fast : (proof ?? fast)
        let status = job.status
        let detail = job === proof && !job.canWork && !fast.complete && !status.warning ? fast.status.text : status.text
        return CaptionDebugInfo(current, detail, progress: progress, warning: status.warning)
    }
    func notice() -> String? {
        if let proof, proof.complete {
            guard window.reviewing, !visibleFrame.0.isEmpty || !visibleFrame.1.isEmpty, !announced, !proof.fromDisk else { return nil }
            announced = true
            return "字幕精校完成"
        }
        if !announced, preview?.stopped == true {
            announced = true
            return preview?.rejected == true ? "请检查 AI 字幕的账号与密钥" : "部分字幕暂用原文"
        }
        return nil
    }
    func read(_ ms: Int, speed: Double = 1) -> (String, String) {
        let (visible, following) = timeline.lookup(ms)
        if let fast = preview {
            let seek = prior >= 0 && (ms < prior-150 || ms > prior+1500)
            let pos = visible ?? (following < timeline.cues.count ? following : 0)
            fast.position = pos
            fast.speed = speed
            proof?.position = pos
            proof?.speed = speed
            if fast.journal == nil { return ("","") }
            let largeStart = prior < 0 && fast.urgentStart
            fast.enqueue(urgent: (seek || largeStart) && fast.pending.contains(pos))
            prior = ms
            if let proof, proof.journal == nil, -proof.entered.timeIntervalSinceNow < 0.15,
               !window.started { return ("","") }
        }
        let words = visible.flatMap { preview?.lines[$0]?.text } ?? ""
        let frame = window.at(ms, preview: words, proof: proof?.lines, complete: proof?.complete == true,
                              drafts: preview?.lines, speed: speed)
        if frame != lastFrame {
            lastFrame = frame
            visibleFrame = mode == .off ? (frame.0, "") :
                (mode == .translation && !frame.1.isEmpty ? "" : Speech.display(frame.0), Speech.display(frame.1))
        }
        return visibleFrame
    }
}
