import Foundation

/// The clock holds a chosen sentence stable until a media boundary.
/// Proof work can finish out of order, so only consecutive speech counts towards the lead.
struct CaptionWindow {
    let timeline: Timeline
    private var held: Cue?
    private var heldIndex: Int?
    private var text = ""
    private var previous = -1
    private var coveredUntil = -1
    private var merged = false
    private(set) var reviewing = false
    private(set) var buffered = 0
    var started: Bool { previous >= 0 }
    var displayedIndex: Int? { heldIndex }
    init(_ timeline: Timeline) { self.timeline = timeline }

    mutating func at(_ now: Int, preview: String, proof: [Phrase?]?, complete: Bool) -> (String, String) {
        let (raw, following) = timeline.lookup(now)
        let discontinuity = previous >= 0 && (now < previous - 150 || now > previous + 1500)
        if !discontinuity, now < previous { return held.map { ($0.text, text) } ?? ("", "") }
        previous = now
        // 只跨过有明确终点的短空隙或旧句短尾。片尾和主动跳转不延长。
        if !discontinuity, let held, now >= held.end,
           raw.map({ timeline.cues[$0].start < held.start }) ?? true {
            let next = following < timeline.cues.count ? timeline.cues[following].start : Int.max
            let until = min(next, raw.map { timeline.cues[$0].end } ?? Int.max)
            if until - held.end <= 160 { return (held.text, text) }
        }
        if let held, now >= held.start, now < held.end, merged || heldIndex == raw {
            let minimum = max(1200, min(2600, 65 * preview.utf16.count))
            if !reviewing, text.isEmpty, !preview.isEmpty, held.end - now >= minimum { text = preview }
            return (held.text, text)
        }
        if discontinuity { reviewing = false; coveredUntil = -1 }
        held = nil
        heldIndex = nil
        let index = raw ?? (following - 1)
        guard index >= 0 else { return ("", "") }
        let group = groupAt(now, index, proof)
        guard raw != nil || group != nil else { return ("", "") }
        let repeats = group.map { $0.start < coveredUntil } ?? false
        if repeats && raw == nil { return ("", "") }
        buffered = lead(now, index, proof)
        let available = proof?[index] != nil
        reviewing = available && !repeats && (complete || buffered >= (reviewing ? 8000 : 30000))
        guard raw != nil || reviewing else { return ("", "") }
        merged = reviewing && group != nil
        let cue = (merged ? group : nil) ?? timeline.cues[index]
        held = cue
        heldIndex = index
        coveredUntil = cue.end
        text = reviewing ? (proof?[index]?.text ?? "") : preview
        return (cue.text, text)
    }

    private func groupAt(_ now: Int, _ index: Int, _ proof: [Phrase?]?) -> Cue? {
        guard let proof, proof[index] != nil else { return nil }
        var first = index
        while first > 0 && proof[first]?.width == 0 { first -= 1 }
        guard let width = proof[first]?.width, width > 1, index < first + width,
              first + width <= timeline.cues.count else { return nil }
        let group = timeline.cues[first..<(first + width)]
        guard let a = group.first, let b = group.last, now >= a.start, now < b.end else { return nil }
        return Cue(a.start, b.end, Speech.clean(group.map(\.text).joined(separator: " ")))
    }

    private func lead(_ now: Int, _ index: Int, _ lines: [Phrase?]?) -> Int {
        guard let lines else { return 0 }
        var speech = 0
        var end = now
        for i in index..<timeline.cues.count {
            guard lines[i]?.text.isEmpty == false, speech < 30000 else { break }
            let cue = timeline.cues[i]
            speech += max(0, cue.end - max(end, cue.start))
            end = max(end, cue.end)
        }
        return speech
    }
}
