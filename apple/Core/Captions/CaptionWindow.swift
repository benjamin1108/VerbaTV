import Foundation

/// The clock holds a chosen sentence stable until a media boundary.
/// Proof work can finish out of order, so only consecutive speech counts towards the lead.
struct CaptionWindow {
    struct Line: Equatable {
        let index: Int
        let last: Int
        let cue: Cue
        let text: String
        let reviewed: Bool
        let cached: Bool
        let mixed: Bool
        let half: Bool

        var screenKey: String { "\(index):\(last):\(cue.start):\(cue.end):\(half ? 1 : 0)" }

        func combine(_ next: Line) -> Line {
            Line(
                index: index,
                last: next.last,
                cue: Cue(cue.start, next.cue.end, Speech.clean(cue.text + " " + next.cue.text)),
                text: CaptionRhythm.join(text, next.text),
                reviewed: reviewed,
                cached: cached && next.cached,
                mixed: mixed || (cached != next.cached),
                half: next.half
            )
        }
    }

    let timeline: Timeline
    private let stabilizeEdges: Bool
    private static let bridgeLimitMs = 160
    private var held: Cue?
    private var heldIndex: Int?
    private var heldLine: Line?
    private var text = ""
    private var previous = -1
    private var coveredUntil = -1
    private var merged = false
    private var skipUntil = -1
    private var half = false
    private(set) var local = false
    private(set) var reviewing = false
    private(set) var buffered = 0
    var started: Bool { previous >= 0 }
    var displayedIndex: Int? { heldLine?.index ?? heldIndex }

    init(_ timeline: Timeline) {
        self.init(timeline, stabilizeEdges: true)
    }

    init(_ timeline: Timeline, stabilizeEdges: Bool) {
        self.timeline = timeline
        self.stabilizeEdges = stabilizeEdges
    }

    func jumped(_ position: Int) -> Bool {
        previous >= 0 && (position < previous - 150 || position > previous + 1500)
    }

    // MARK: - 0.3.14 sparse review & simultaneous-speaker window

    mutating func atLine(
        _ position: Int,
        rawIndex: Int?,
        preceding: Int,
        drafts: [String?],
        cached: IndexSet,
        speed: Double = 1
    ) -> Line? {
        let cues = timeline.cues
        let raw = rawIndex.map { cues[$0] }
        let discontinuity = jumped(position)
        let landing = !started || discontinuity
        if !discontinuity && position <= previous { return heldLine }
        previous = position
        if discontinuity {
            heldLine = nil
            skipUntil = -1
        }
        if position < skipUntil { return nil }
        if let current = heldLine, position < current.cue.end,
           (rawIndex == nil || rawIndex! <= current.last) {
            return current
        }
        if !discontinuity, let current = heldLine, position >= current.cue.end,
           (raw == nil || raw!.start < current.cue.start) {
            var until = preceding + 1 < cues.count ? cues[preceding + 1].start : Int.max
            if let raw { until = min(until, raw.end) }
            if until != Int.max, until - current.cue.end <= CaptionRhythm.bridgeMs,
               preceding + 1 < cues.count,
               !cues[preceding + 1].boundary,
               !Speech.speaker(cues[preceding + 1].text) {
                return current
            }
        }
        guard let rawIndex, let raw else {
            heldLine = nil
            return nil
        }
        if landing && position > raw.start + 350 && Double(raw.end - position) / speed < 650 {
            skipUntil = raw.end
            heldLine = nil
            return nil
        }
        // Independent speakers starting at the exact same millisecond share one multi-line screen.
        if raw.boundary && rawIndex > 0 && cues[rawIndex - 1].start == raw.start {
            if let together = simultaneous(last: rawIndex, position: position, drafts: drafts, cached: cached) {
                heldLine = together
                return together
            }
        }
        var parts = [Line]()
        for i in rawIndex..<min(cues.count, rawIndex + 12) {
            let cue = cues[i]
            let value = drafts[i]
            let inline = cue.inlineMusicBefore && i == rawIndex + 1 && position < raw.finish
            if i != rawIndex && ((cue.boundary && !inline) || cue.start - position >= 12000 || value == nil) {
                break
            }
            guard let value else {
                let fallback = Line(index: i, last: i, cue: cue, text: "", reviewed: false,
                                    cached: false, mixed: false, half: false)
                heldLine = fallback
                return fallback
            }
            parts.append(Line(index: i, last: i, cue: cue, text: value, reviewed: false,
                              cached: cached.contains(i), mixed: false, half: false))
        }
        let planned = planLines(parts, now: position, speed: speed)
        heldLine = planned
        return planned
    }

    private func simultaneous(last: Int, position: Int, drafts: [String?], cached: IndexSet) -> Line? {
        let cues = timeline.cues
        let current = cues[last]
        var end = current.end
        var first = last
        while first > 0 {
            let other = cues[first - 1]
            if other.start != current.start || other.end <= position { break }
            end = min(end, other.end)
            first -= 1
        }
        if first == last { return nil }
        var english = "", target = ""
        var complete = true
        var allCached = true
        for i in first...last {
            if i != first { english += "\n"; target += "\n" }
            english += cues[i].text
            if let d = drafts[i] { target += d } else { complete = false }
            if !cached.contains(i) { allCached = false }
        }
        return Line(index: first, last: last, cue: Cue(current.start, end, english),
                    text: complete ? target : "", reviewed: false, cached: allCached, mixed: false, half: false)
    }

    private func planLines(_ parts: [Line], now: Int, speed: Double) -> Line {
        var selected = parts[0]
        var costs = [Double](repeating: .infinity, count: parts.count + 1)
        costs[parts.count] = 0
        for i in parts.indices.reversed() {
            var screen = parts[i]
            for j in i..<parts.count {
                if j > i {
                    let more = parts[j]
                    let prevCue = timeline.cues[screen.last]
                    guard (0...CaptionRhythm.bridgeMs).contains(more.cue.start - prevCue.finish),
                          more.cue.end - screen.cue.start <= CaptionRhythm.maxMs,
                          !Speech.endsSentence(screen.cue.text),
                          !Speech.speaker(more.cue.text) else { break }
                    screen = screen.combine(more)
                }
                let ms = Double(max(1, screen.cue.end - max(now, screen.cue.start))) / speed
                let size = CaptionRhythm.units(screen.text)
                let cps = size * 1000 / ms
                var cost = costs[j + 1] + CaptionRhythm.cost(ms) + pow(max(0, cps - CaptionRhythm.rate(screen.text)), 2)
                if cps > 9 { cost += 30 }
                if size > 40 || screen.cue.text.utf16.count > 100 { cost += CaptionRhythm.overflowPenalty }
                if screen.half { cost += 4 }
                if cost < costs[i] {
                    costs[i] = cost
                    if i == 0 { selected = screen }
                }
            }
        }
        return selected
    }

    // MARK: - Legacy tuple API (retained for existing reading & TV edge checks)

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

    mutating func at(_ now: Int, preview: String, proof: [Phrase?]?, complete: Bool,
                     drafts: [Phrase?]? = nil, speed: Double = 1) -> (String, String) {
        let (raw, following) = timeline.lookup(now)
        let before = previous
        let discontinuity = previous >= 0 && (now < previous - 150 || now > previous + 1500)
        if stabilizeEdges, !discontinuity {
            if now < previous {
                guard let held else { return ("", "") }
                return (held.text, text)
            }
            if let held, bridges(now, held: held, raw: raw, following: following),
               drafts == nil || (following < timeline.cues.count && !timeline.cues[following].boundary
                    && !Speech.speaker(timeline.cues[following].text)) {
                previous = now
                return (held.text, text)
            }
        }
        previous = now
        if discontinuity {
            skipUntil = -1
            half = false
            if drafts != nil { held = nil; heldIndex = nil }
        }
        if now < skipUntil { return ("", "") }
        if let held, now >= held.start, now < held.end, merged || heldIndex == raw {
            let minimum = max(1200, min(2600, 65 * preview.utf16.count))
            if drafts == nil, !reviewing, text.isEmpty, !preview.isEmpty, held.end - now >= minimum { text = preview }
            return (held.text, text)
        }
        if discontinuity { reviewing = false; coveredUntil = -1 }
        let previousIndex = heldIndex
        held = nil
        heldIndex = nil
        let index = raw ?? (following - 1)
        guard index >= 0 else { return ("", "") }
        let group = groupAt(now, index, proof)
        if let drafts {
            let landing = discontinuity || before < 0
            func flash(_ cue: Cue) -> Bool {
                landing && now > cue.start + 350 && Double(cue.end - now) / speed < 650
            }
            if let group, let line = proof?[index],
               landing || (before < group.start && group.start >= coveredUntil),
               CaptionRhythm.units(line.text) * 1000 * speed <= 9 * Double(group.end - group.start) {
                if flash(group) { skipUntil = group.end; return ("", "") }
                var head = index
                while head > 0 && proof?[head]?.width == 0 { head -= 1 }
                let end = head + (proof?[head]?.width ?? 1) - 1
                return hold(group, line.text, head, end, true, line.local, false)
            }
            guard let raw else { return ("", "") }
            let cue = timeline.cues[raw]
            if flash(cue) { skipUntil = cue.end; return ("", "") }
            if proof?[raw]?.width == 0 && now >= cue.finish { return ("", "") }
            let reviewed = proof?[raw]?.width == 1
            let consumed = half && (previousIndex == raw || coveredUntil == now) && !discontinuity
            let planned = plan(now, raw, drafts, proof, reviewed, consumed, speed)
            return hold(planned.cue, planned.text, raw, planned.last, reviewed, planned.local, planned.half)
        }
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
        guard let a = group.first, let b = group.last, now >= a.start, now < b.finish else { return nil }
        return Cue(a.start, b.finish, Speech.clean(group.map(\.text).joined(separator: " ")))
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

    private mutating func hold(_ cue: Cue, _ value: String, _ first: Int, _ last: Int, _ reviewed: Bool,
                               _ local: Bool, _ half: Bool) -> (String, String) {
        held = cue
        heldIndex = first
        coveredUntil = cue.end
        reviewing = reviewed
        self.local = local
        self.half = half
        merged = last > first
        text = value
        return (cue.text, value)
    }

    private struct Part {
        var cue: Cue
        var text: String
        var last: Int
        var local: Bool
        var half: Bool
    }

    private func plan(_ now: Int, _ raw: Int, _ drafts: [Phrase?], _ proof: [Phrase?]?,
                      _ reviewed: Bool, _ consumed: Bool, _ speed: Double) -> Part {
        var parts = [Part]()
        for i in raw..<min(raw + 12, timeline.cues.count) {
            let cue = timeline.cues[i], approved = proof?[i]
            let single = approved?.width == 1
            let row = single ? approved : drafts[i]
            if i > raw && (cue.boundary || cue.start - now >= 12000 || reviewed != single || row == nil
                || (!reviewed && (approved != nil || proof?[raw] != nil))) { break }
            let value = row?.text ?? ""
            let local = single && row?.local == true
            if single, let cut = cue.cut, let p = value.firstIndex(of: "|") {
                if i != raw || (!consumed && now < cut.at) {
                    parts.append(Part(cue: Cue(cue.start, cut.at, cut.left), text: String(value[..<p]),
                                      last: i, local: local, half: true))
                }
                parts.append(Part(cue: Cue(cut.at, cue.finish, cut.right), text: String(value[value.index(after: p)...]),
                                  last: i, local: local, half: false))
            } else {
                parts.append(Part(cue: cue, text: value, last: i, local: local, half: false))
            }
            if value.isEmpty { break }
        }
        var selected = parts[0]
        var costs = [Double](repeating: .infinity, count: parts.count + 1)
        costs[parts.count] = 0
        for i in parts.indices.reversed() {
            var screen = parts[i]
            for j in i..<parts.count {
                if j > i {
                    let more = parts[j]
                    guard (0...160).contains(more.cue.start - screen.cue.finish),
                          more.cue.end - screen.cue.start <= 4200, !Speech.endsSentence(screen.cue.text),
                          !Speech.speaker(more.cue.text), more.local == screen.local else { break }
                    let space = screen.text.last?.isASCII == true && more.text.first?.isASCII == true
                    screen.text += (space ? " " : "") + more.text
                    screen.cue = Cue(screen.cue.start, more.cue.end, Speech.clean(screen.cue.text + " " + more.cue.text))
                    screen.last = more.last
                    screen.half = more.half
                }
                let ms = Double(max(1, screen.cue.end - max(now, screen.cue.start))) / speed
                let size = CaptionRhythm.units(screen.text)
                let cps = size * 1000 / ms
                var cost = costs[j + 1] + CaptionRhythm.cost(ms) + pow(max(0, cps - CaptionRhythm.rate(screen.text)), 2)
                if cps > 9 { cost += 30 }
                if size > 40 || screen.cue.text.utf16.count > 100 { cost += 160 }
                if screen.half { cost += 4 }
                if cost < costs[i] {
                    costs[i] = cost
                    if i == 0 { selected = screen }
                }
            }
        }
        return selected
    }
}
