import Foundation

struct CaptionDebugInfo: Equatable {
    let current: String
    let detail: String
    let percent: Int?
    let warning: Bool

    init(_ current: String, _ detail: String, _ percent: Int? = nil, warning: Bool = false) {
        self.current = current
        self.detail = detail
        self.percent = percent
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
    private var prior = -1, previousVisible = -1
    private var replay = false, announced = false
    private var initialized = false
    private var mode: CaptionMode = .off
    private var lastFrame: (String, String) = ("", "")
    private var visibleFrame: (String, String) = ("", "")
    private var window: CaptionWindow
    init(_ cues: [Cue]) {
        timeline = Timeline(cues)
        window = CaptionWindow(timeline)
    }
    func begin(_ id: String, kind: String, p: Profile) async {
        guard p.configured, !timeline.cues.isEmpty else { return }
        mode = p.mode
        let fast = TranslationJob(id, kind, p, timeline.cues, review: false)
        let final = TranslationJob(id, kind, p, timeline.cues, review: true)
        preview = fast
        proof = TranslationQueue.shared.focus(final)
        await fast.restore()
        guard preview === fast, !Task.isCancelled else { return }
        replay = fast.lines.contains { $0 != nil }
        initialized = true
    }
    func leave() {
        preview?.cancel()
        if let proof { TranslationQueue.shared.leave(proof) }
        preview = nil
        proof = nil
    }
    func debugInfo() -> CaptionDebugInfo {
        guard !timeline.cues.isEmpty else { return CaptionDebugInfo("暂无字幕", "无可用台词") }
        guard let proof, let preview else {
            return CaptionDebugInfo(visibleFrame.0.isEmpty ? "字幕间隙" : "原文", "原生字幕")
        }
        let current: String
        if let index = window.displayedIndex, !visibleFrame.1.isEmpty {
            let job = window.reviewing ? proof : preview
            let origin = job.cachedIndices.contains(index) ? "本地缓存" : "在线"
            current = (window.reviewing ? "精翻" : "初翻") + " · " + origin
        } else {
            current = visibleFrame.0.isEmpty ? "字幕间隙" : "原文"
        }
        let status = proof.debugInfo(current: current)
        if preview.stopped, !visibleFrame.0.isEmpty, visibleFrame.1.isEmpty, !status.warning, !proof.complete {
            return CaptionDebugInfo(current, preview.rejected ? "初翻授权失败" : "初翻已停", status.percent, warning: true)
        }
        return status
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
    func read(_ ms: Int) -> (String, String) {
        if let fast = preview, let proof, initialized, !proof.complete {
            let (visible, following) = timeline.lookup(ms)
            let count = timeline.cues.count
            let pos = visible ?? (following < count ? following : 0)
            fast.position = pos
            proof.position = pos
            let seek = prior >= 0 && abs(ms - prior) > 5000
            if seek || (visible != nil && visible! < previousVisible && ms < prior) { replay = true }
            if let visible {
                previousVisible = visible
                if fast.pending.contains(visible) { replay = false }
            }
            if seek, fast.pending.contains(pos), fast.flight?.contains(pos) == false { fast.cancelFlight() }
            let covered = window.reviewing && window.buffered > 16000 && proof.lines[pos] != nil && abs(ms - prior) < 1500
            if !replay, !covered, proof.journal != nil || -proof.entered.timeIntervalSinceNow > 0.3 {
                fast.enqueue(urgent: seek || fast.pending.count == count)
            }
            prior = ms
        }
        let complete = proof?.complete == true
        let active = timeline.lookup(ms).visible
        if let proof, proof.journal == nil, !proof.cancelled, -proof.entered.timeIntervalSinceNow < 0.15,
           let active, timeline.cues[active].end - ms > 400, !window.started { return ("", "") }
        let words = active.flatMap { preview?.lines[$0]?.text } ?? ""
        let frame = window.at(ms, preview: words, proof: proof?.lines, complete: complete)
        if frame != lastFrame {
            lastFrame = frame
            visibleFrame =
                mode == .off
                ? (frame.0, "")
                : (mode == .translation && !frame.1.isEmpty ? "" : Speech.display(frame.0), Speech.display(frame.1))
        }
        return visibleFrame
    }
}
