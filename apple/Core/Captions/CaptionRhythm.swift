import Foundation

/// The source track owns every boundary. A model can select an existing cut, never supply a clock.
enum CaptionRhythm {
    static let maxMs = 4200
    static let bridgeMs = 160
    static let sentenceMs = 4500
    static let overflowPenalty = 160.0

    struct PreparedTrack {
        let cues: [Cue]
        let kind: String
        let removedRollups: Int
        var cacheKind: String { removedRollups == 0 ? kind : kind + "-speech-v1" }
    }

    private static let bound = Set("a an the to of for from with and or but if as at by in on is was are were my our your their this that will have has can not no never mr. ms. mrs. dr. prof. $ € £ ¥ + -".components(separatedBy: " "))
    private static let clauses = Set("and or so but if because when which while then before after although unless".components(separatedBy: " "))
    private static let replies = Set("yes no okay ok yeah nope right sure thanks".components(separatedBy: " "))
    private static let modalPattern = #"(?i)\b(?:can|could|may|might|shall|should|will|would|must|ought)(?:n['’]t| not)?$"#
    private static let unitPattern = #"(?i)^(?:[kmgpt]?[bhw]z?|[kmgpt]?bps|[kmgpt]?b|[kcm]?m|ms|s|kg|%|percent|dollars?|million|billion|seconds?|minutes?|hours?|days?|years?|degrees?)$"#

    static func units(_ s: String) -> Double {
        s.unicodeScalars.reduce(0.0) { $0 + ($1.properties.isWhitespace || $1 == "|" ? 0 : $1.value < 128 ? 0.5 : 1) }
    }
    static func rate(_ s: String) -> Double { s.matchesPattern(#"\d|[A-Z]{2,}|[%％]"#) ? 5.5 : 6.5 }
    static func cost(_ ms: Double) -> Double {
        8 + pow((ms - 2650) / 490, 2) + (ms < 1200 ? 65 : ms < 1800 ? 8 : ms > 3500 ? 5 : 0)
    }
    static func join(_ a: String, _ b: String) -> String {
        guard let last = a.unicodeScalars.last, let first = b.unicodeScalars.first else { return a + b }
        let asciiAlnum = { (u: UnicodeScalar) -> Bool in
            u.value < 128 && (CharacterSet.alphanumerics.contains(u) || u.properties.isAlphabetic)
        }
        return a + (asciiAlnum(last) && asciiAlnum(first) ? " " : "") + b
    }

    private static func isAnswer(_ text: String) -> Bool {
        text.utf16.count <= 6 && replies.contains(text.lowercased())
    }

    private static func penalty(_ a: Cue, _ b: Cue) -> Int {
        let s = a.text, t = b.text, lower = s.lowercased()
        let ns = s as NSString
        var endIdx = ns.length - 1
        if endIdx > 0 && (s.hasSuffix(",") || s.hasSuffix(".")) { endIdx -= 1 }
        let endDigit = endIdx >= 0 && (48...57).contains(ns.character(at: endIdx))
        if bound.contains(lower) || lower.hasSuffix("n't") || lower.hasSuffix("n’t")
            || t.first.map({ "'’,.:;!?%".contains($0) }) == true
            || (endDigit && t.matchesPattern(unitPattern))
            || (s.first?.isUppercase == true && t.first?.isUppercase == true && !s.hasSuffix(",")) {
            return 1000
        }
        if s.last.map({ ",;:".contains($0) }) == true { return -12 }
        if clauses.contains(t.lowercased()) { return -8 }
        return b.estimated ? 10 : 0
    }

    private static func segment(_ words: [Cue], hard: Bool, asr: Bool, into result: inout [Cue]) {
        let n = words.count
        guard n > 0 else { return }
        let whole = Speech.endsSentence(words[n - 1].text) && words[n - 1].end - words[0].start <= sentenceMs
        var next = [Int](repeating: 0, count: n), cuts = [Int](repeating: 0, count: n + 1)
        var costs = [Double](repeating: .infinity, count: n + 1)
        costs[n] = 0
        for i in (0..<n).reversed() {
            if i > 0 { cuts[i] = penalty(words[i - 1], words[i]) }
            var width = -1
            for j in i..<n {
                width += 1 + words[j].text.utf16.count
                let ms = words[j].end - words[i].start
                let entire = whole && i == 0 && width <= 90
                if j > i && (ms > maxMs || (width > 78 && cuts[j] < 1000) || width > 140) && !entire { break }
                var value = costs[j + 1] + cost(Double(ms)) + Double(cuts[j + 1] + max(0, width - 55))
                if asr, i > 0, i == j, j == n - 1, words[i].start - words[i - 1].end <= bridgeMs { value += 100 }
                if value < costs[i] || (entire && j == n - 1) { costs[i] = value; next[i] = j + 1 }
            }
        }
        func text(_ range: Range<Int>) -> String {
            Speech.speech(Speech.clean(words[range].map(\.text).joined(separator: " ")))
        }
        var i = 0
        while i < n {
            let stop = next[i], first = words[i], last = words[stop - 1]
            var cue = Cue(first.start, max(first.start + 1, last.end), text(i..<stop))
            cue.origin = first.origin
            cue.through = last.origin
            cue.estimated = first.estimated
            cue.boundary = hard && i == 0
            var best = Double.infinity
            for k in (i + 1)..<stop {
                if asr && k == stop - 1 { continue }
                let at = words[k].start
                guard (0...bridgeMs).contains(at - words[k - 1].end), at - first.start >= 1000,
                      last.end - at >= 1000, cuts[k] < 1000 else { continue }
                let score = Double(cuts[k]) + Double(abs(2 * at - first.start - last.end)) / 100
                if score < best {
                    best = score
                    let left = text(i..<k), right = text(k..<stop)
                    cue.cut = left.isEmpty || right.isEmpty ? nil : Cue.Cut(at: at, left: left, right: right)
                }
            }
            if !cue.text.isEmpty { result.append(cue) }
            i = stop
        }
    }

    private static func attachesTail(_ a: Cue, _ b: Cue, _ raw: [Cue]) -> Bool {
        if b.finish - b.start <= maxMs || b.estimated || b.boundary || b.origin != b.through
            || a.through + 1 != b.origin || b.origin < 0 || b.origin >= raw.count || !raw[b.origin].interiorWord
            || a.finish != b.start || a.finish - a.start > maxMs || !a.text.contains(" ")
            || b.text.contains(" ") || a.text.utf16.count + b.text.utf16.count + 1 > 78
            || Speech.endsSentence(a.text) || Speech.speaker(b.text) {
            return false
        }
        let word = b.text.lowercased().replacingPattern("[^a-z0-9]", "")
        if word.isEmpty || isAnswer(word) || clauses.contains(word) { return false }
        return !bound.contains(word) || (word == "have" && a.text.matchesPattern(modalPattern))
    }

    private static func restoreBriefUtterances(_ out: inout [Cue], _ raw: [Cue]) {
        var write = 0
        for index in 0..<out.count {
            let b = out[index]
            let a = write > 0 ? out[write - 1] : nil
            if let a, attachesTail(a, b, raw) {
                var merged = Cue(a.start, b.end, Speech.clean(a.text + " " + b.text))
                merged.origin = a.origin
                merged.through = b.through
                merged.estimated = a.estimated
                merged.boundary = a.boundary
                merged.spokenEnd = b.finish == b.end ? nil : b.finish
                out[write - 1] = merged
                continue
            }
            if let a, a.finish - a.start < 600, b.finish - a.start <= maxMs,
               a.text.utf16.count + 1 + b.text.utf16.count <= 78,
               a.through >= 0, a.through + 2 == b.origin, b.through + 1 < raw.count,
               !Speech.endsSentence(a.text), !Speech.speaker(b.text) {
                let mark = raw[a.through + 1], hold = raw[b.through + 1]
                if hold.carriedWindow && hold.start == b.finish && mark.start == a.finish
                    && mark.end == b.start && mark.end - mark.start < 740
                    && Speech.speech(mark.text).isEmpty
                    && Speech.clean(hold.text) == Speech.clean(a.text + " " + mark.text + " " + b.text) {
                    var merged = Cue(a.start, b.end, Speech.clean(a.text + " " + b.text))
                    merged.origin = a.origin
                    merged.through = b.through
                    merged.estimated = a.estimated
                    merged.boundary = a.boundary
                    merged.spokenEnd = b.finish == b.end ? nil : b.finish
                    out[write - 1] = merged
                    continue
                }
            }
            out[write] = b
            write += 1
        }
        if write < out.count { out.removeSubrange(write..<out.count) }
    }

    private static func inlineMusic(_ a: Cue, _ b: Cue, _ raw: [Cue]) -> Bool {
        guard b.boundary, !a.estimated, !b.estimated, a.through >= 0,
              b.origin > a.through + 1, b.origin <= a.through + 3, b.origin < raw.count,
              b.start > a.finish, b.start - a.finish < 740,
              b.end - a.start <= sentenceMs,
              min(a.finish - a.start, b.finish - b.start) < 1000,
              !Speech.endsSentence(a.text), !Speech.speaker(b.text),
              let firstScalar = b.text.unicodeScalars.first, firstScalar.properties.isLowercase,
              !isAnswer(b.text.replacingPattern("[.!?…]+$", ""))
        else { return false }
        var carry = false
        var music: Cue?
        var at = a.finish
        for k in (a.through + 1)..<b.origin {
            let event = raw[k]
            if event.start != at || event.end <= at { return false }
            at = event.end
            if event.carriedWindow { carry = true }
            else if music == nil && Speech.musicOnly(event.text) { music = event }
            else { return false }
        }
        return at == b.start && music != nil && (carry || (music!.interiorWord && raw[b.origin].interiorWord))
    }

    static func prepareTrack(_ raw: [Cue], kind: String) -> PreparedTrack {
        let asr = kind.hasSuffix("asr") || kind == "asr" || kind == "asr-translated"
        let anchored = Speech.anchors(raw, asr: asr)
        let words = anchored.cues
        var result = [Cue](), start = 0, hard = true
        func boundary(_ a: Cue, _ b: Cue) -> Bool {
            if a.origin == b.origin { return false }
            if !asr && (a.boundary || b.boundary) { return true }
            let gap = b.start - a.end, next = raw[b.origin].text
            return gap >= (asr ? 740 : bridgeMs + 1) || gap < (asr ? -100 : 0) || b.end <= a.start
                || Speech.speaker(next)
                || (!asr && (isAnswer(next) || isAnswer(raw[a.origin].text)))
        }
        for (i, word) in words.enumerated() {
            if Task.isCancelled { return PreparedTrack(cues: [], kind: kind, removedRollups: 0) }
            let sound = word.origin < 0
            let stop = sound || (i > start && boundary(words[i - 1], word))
            if stop || (i > start && Speech.endsSentence(words[i - 1].text)) {
                segment(Array(words[start..<i]), hard: hard, asr: asr, into: &result)
                start = sound ? i + 1 : i
                hard = stop
            }
        }
        segment(Array(words[start...]), hard: hard, asr: asr, into: &result)
        if asr { restoreBriefUtterances(&result, raw) }
        for i in result.indices.dropLast() {
            let a = result[i], b = result[i + 1], gap = b.start - a.end
            guard gap > 0, a.end - a.start < 1200, b.origin <= a.through + 1, !Speech.speaker(b.text) else { continue }
            let end = min(a.start + 1200, a.end + (gap <= bridgeMs ? gap : min(450, gap - 200)))
            if end > a.end {
                let prevFinish = a.finish
                result[i].spokenEnd = prevFinish
                result[i].end = end
            }
        }
        if asr && result.count > 1 {
            for i in 1..<result.count where inlineMusic(result[i - 1], result[i], raw) {
                result[i] = result[i].withInlineMusic()
            }
        }
        return PreparedTrack(cues: result, kind: kind, removedRollups: anchored.removedRollups)
    }

    static func prepare(_ raw: [Cue], asr: Bool) -> [Cue] {
        prepareTrack(raw, kind: asr ? "asr" : "manual").cues
    }

    static func canMerge(_ cues: [Cue], _ first: Int, _ last: Int) -> Bool {
        guard first >= 0, last > first, last < cues.count, cues[last].finish - cues[first].start <= sentenceMs,
              last + 1 >= cues.count || cues[last + 1].start >= cues[last].finish else { return false }
        for i in (first + 1)...last {
            let a = cues[i - 1], b = cues[i]
            if b.boundary || Speech.speaker(b.text) || !(0...bridgeMs).contains(b.start - a.finish)
                || b.finish <= b.start || (Speech.endsSentence(a.text) && a.finish - a.start >= 1200) { return false }
        }
        return true
    }
}
