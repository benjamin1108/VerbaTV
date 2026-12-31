import Foundation

/// The clock holds a chosen sentence stable until a media boundary.
/// Proof work can finish out of order, so only consecutive speech counts towards the lead.
struct CaptionWindow {
    let timeline: Timeline
    private let stabilizeEdges: Bool
    private static let bridgeLimitMs = 160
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
    init(_ timeline: Timeline) {
        #if os(tvOS)
        self.init(timeline, stabilizeEdges: true)
        #else
        self.init(timeline, stabilizeEdges: true)
        #endif
    }

    init(_ timeline: Timeline, stabilizeEdges: Bool) {
        self.timeline = timeline
        self.stabilizeEdges = stabilizeEdges
    }

    // A tiny clock correction must not redisplay the preceding line. Only
    // bridge to a known boundary, so real silence and the track end stay clear.
    private func bridges(_ now: Int, held: Cue, raw: Int?, following: Int) -> Bool {
        guard now >= held.end else { return false }
        let cues = timeline.cues
        var boundary = following < cues.count ? cues[following].start : Int.max
        if let raw {
            guard cues[raw].start < held.start else { return false }
            boundary = min(boundary, cues[raw].end)
        }
        return boundary != Int.max && boundary - held.end <= Self.bridgeLimitMs
    }

    mutating func at(_ now: Int, preview: String, proof: [Phrase?]?, complete: Bool) -> (String, String) {
        let (raw, following) = timeline.lookup(now)
        let discontinuity = previous >= 0 && (now < previous - 150 || now > previous + 1500)
        if stabilizeEdges, !discontinuity {
            if now < previous {
                guard let held else { return ("", "") }
                return (held.text, text)
            }
            if let held, bridges(now, held: held, raw: raw, following: following) {
                previous = now
                return (held.text, text)
            }
        }
        previous = now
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
