import Foundation

/// The source track owns every boundary. A model can select an existing cut, never supply a clock.
enum CaptionRhythm {
    private static let bound = Set("a an the to of for from with and or but if as at by in on is was are were my our your their this that will have has can not no never mr. ms. mrs. dr. prof. $ € £ ¥ + -".components(separatedBy: " "))
    private static let clauses = Set("and or so but if because when which while then before after although unless".components(separatedBy: " "))
    private static let replies = Set("yes no okay ok yeah nope right sure thanks".components(separatedBy: " "))
    static func units(_ s: String) -> Double {
        s.unicodeScalars.reduce(0.0) { $0 + ($1.properties.isWhitespace || $1 == "|" ? 0 : $1.isASCII ? 0.5 : 1) }
    }
    static func rate(_ s: String) -> Double { s.matchesPattern(#"\d|[A-Z]{2,}|[%％]"#) ? 5.5 : 6.5 }
    static func cost(_ ms: Double) -> Double {
        8 + pow((ms - 2650) / 490, 2) + (ms < 1200 ? 65 : ms < 1800 ? 8 : ms > 3500 ? 5 : 0)
    }

    private static func anchors(_ raw: [Cue], asr: Bool) -> [Cue] {
        var output = [Cue](), sentence = [Cue]()
        var recent = "", previous = "", end = -1
        func flush() {
            if asr { Speech.deduplicate(&sentence) }
            output += sentence
            sentence.removeAll(keepingCapacity: true)
        }
        for (id, cue) in raw.enumerated() {
            if Task.isCancelled { return [] }
            var text = Speech.clean(cue.text)
            if text.isEmpty { continue }
            let original = text, turn = Speech.speaker(text)
            let sound = text.matchesPattern(#"^(?:\[[^\]]+\]|\([^)]*\)|♪+)$"#) && Speech.speech(text).isEmpty
            let gap = cue.start - end
            if turn || sound || gap >= 740 { flush() }
            if turn || sound || abs(gap) > 100 { recent = "" }
            if asr, !turn, !sound, cue.end - cue.start <= 80, text.contains(" "), recent.hasSuffix(" " + text) { continue }
            if asr, !turn, !sound, gap <= 100, !previous.isEmpty {
                if previous.contains(" "), text.lowercased().hasPrefix(previous.lowercased() + " ") {
                    text = String(text.dropFirst(previous.count)).trimmed
                } else if let suffix = Speech.novelSuffix(previous, text) {
                    text = suffix
                } else if let line = cue.text.firstIndex(of: "\n") {
                    let prefix = Speech.clean(String(cue.text[..<line]))
                    if !prefix.isEmpty, previous.hasSuffix(prefix), text.hasPrefix(prefix + " ") {
                        text = String(text.dropFirst(prefix.count)).trimmed
                    }
                }
            }
            end = cue.end
            previous = sound ? "" : original
            if sound { output.append(Cue(cue.start, cue.end, text)); continue }
            if asr {
                recent += " " + text
                if recent.utf16.count > 512 { recent = String(recent.suffix(256)) }
            }
            var offset = 0
            let length = text.utf16.count
            func time() -> Int {
                cue.start + Int((Double(cue.end - cue.start) * (Double(offset) / Double(length))).rounded())
            }
            for word in text.split(separator: " ") {
                let start = time(), estimated = offset > 0
                offset = min(length, offset + word.utf16.count + 1)
                var token = Cue(start, time(), String(word))
                token.origin = id
                token.estimated = estimated
                sentence.append(token)
                if sentence.count >= 120 || Speech.endsSentence(token.text) { flush() }
            }
        }
        flush()
        return output
    }

    private static func penalty(_ a: Cue, _ b: Cue) -> Int {
        let s = a.text, t = b.text, lower = s.lowercased()
        if bound.contains(lower) || lower.hasSuffix("n't") || lower.hasSuffix("n’t")
            || t.first.map({ "'’,.:;!?%".contains($0) }) == true
            || (s.matchesPattern(#"\d[,.]?$"#) && t.matchesPattern(#"(?i)^(?:[kmgpt]?[bhw]z?|[kmgpt]?bps|[kmgpt]?b|[kcm]?m|ms|s|kg|%|percent|dollars?|million|billion|seconds?|minutes?|hours?|days?|years?|degrees?)$"#))
            || (s.first?.isUppercase == true && t.first?.isUppercase == true && !s.hasSuffix(",")) { return 1000 }
        if s.last.map({ ",;:".contains($0) }) == true { return -12 }
        if clauses.contains(t.lowercased()) { return -8 }
        return b.estimated ? 10 : 0
    }

    private static func segment(_ words: [Cue], hard: Bool, asr: Bool, into result: inout [Cue]) {
        let n = words.count
        guard n > 0 else { return }
        let whole = Speech.endsSentence(words[n-1].text) && words[n-1].end - words[0].start <= 4500
        var next = [Int](repeating: 0, count: n), cuts = [Int](repeating: 0, count: n+1)
        var costs = [Double](repeating: .infinity, count: n+1)
        costs[n] = 0
        for i in (0..<n).reversed() {
            if i > 0 { cuts[i] = penalty(words[i-1], words[i]) }
            var width = -1
            for j in i..<n {
                width += 1 + words[j].text.utf16.count
                let ms = words[j].end - words[i].start
                let entire = whole && i == 0 && width <= 90
                if j > i && (ms > 4200 || (width > 78 && cuts[j] < 1000) || width > 140) && !entire { break }
                var value = costs[j+1] + cost(Double(ms)) + Double(cuts[j+1] + max(0, width - 55))
                if asr, i > 0, i == j, j == n-1, words[i].start - words[i-1].end <= 160 { value += 100 }
                if value < costs[i] || (entire && j == n-1) { costs[i] = value; next[i] = j+1 }
            }
        }
        func text(_ range: Range<Int>) -> String { Speech.speech(Speech.clean(words[range].map(\.text).joined(separator: " "))) }
        var i = 0
        while i < n {
            let stop = next[i], first = words[i], last = words[stop-1]
            var cue = Cue(first.start, max(first.start+1, last.end), text(i..<stop))
            cue.origin = first.origin
            cue.through = last.origin
            cue.estimated = first.estimated
            cue.boundary = hard && i == 0
            var best = Double.infinity
            for k in (i+1)..<stop {
                if asr && k == stop-1 { continue }
                let at = words[k].start
                guard (0...160).contains(at - words[k-1].end), at - first.start >= 1000,
                      last.end - at >= 1000, cuts[k] < 1000 else { continue }
                let score = Double(cuts[k]) + Double(abs(2*at - first.start - last.end)) / 100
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

    static func prepare(_ raw: [Cue], asr: Bool) -> [Cue] {
        let words = anchors(raw, asr: asr)
        var result = [Cue](), start = 0, hard = true
        func boundary(_ a: Cue, _ b: Cue) -> Bool {
            if a.origin == b.origin { return false }
            let gap = b.start - a.end, text = raw[b.origin].text
            return gap >= (asr ? 740 : 161) || gap < (asr ? -100 : 0) || b.end <= a.start || Speech.speaker(text)
                || (!asr && (replies.contains(text.lowercased()) || replies.contains(raw[a.origin].text.lowercased())))
        }
        for (i, word) in words.enumerated() {
            if Task.isCancelled { return [] }
            let sound = word.origin < 0
            let stop = sound || (i > start && boundary(words[i-1], word))
            if stop || (i > start && Speech.endsSentence(words[i-1].text)) {
                segment(Array(words[start..<i]), hard: hard, asr: asr, into: &result)
                start = sound ? i+1 : i
                hard = stop
            }
        }
        segment(Array(words[start...]), hard: hard, asr: asr, into: &result)
        for i in result.indices.dropLast() {
            let a = result[i], b = result[i+1], gap = b.start - a.end
            guard gap > 0, a.end-a.start < 1200, b.origin <= a.through+1, !Speech.speaker(b.text) else { continue }
            let end = min(a.start+1200, a.end + (gap <= 160 ? gap : min(450, gap-200)))
            if end > a.end { result[i].spokenEnd = a.end; result[i].end = end }
        }
        return result
    }

    static func canMerge(_ cues: [Cue], _ first: Int, _ last: Int) -> Bool {
        guard first >= 0, last > first, last < cues.count, cues[last].finish - cues[first].start <= 4500,
              last+1 >= cues.count || cues[last+1].start >= cues[last].finish else { return false }
        for i in (first+1)...last {
            let a = cues[i-1], b = cues[i]
            if b.boundary || Speech.speaker(b.text) || !(0...160).contains(b.start-a.finish)
                || b.finish <= b.start || (Speech.endsSentence(a.text) && a.finish-a.start >= 1200) { return false }
        }
        return true
    }
}
