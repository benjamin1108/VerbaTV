import Foundation

/// SpeechCues and CaptionText share Android's UTF-16 length units, including ASR word interpolation.
enum Speech {
    private static let sound =
        #"(?i)[\[(（【〈]\s*(?:(?:soft|loud|gentle|dramatic|upbeat|instrumental|background|intro|outro|ambient|suspenseful|cheerful|calm|piano|sad|tense|slow|rock|electronic|classical|theme|audience|crowd|people)\s+)*(?:music(?:al)?|applause|laugh(?:s|ter|ing)?|clapping|cheer(?:s|ing)?|inaudible|silence|sighs?|sound effects?|chuckles?|coughs?|gasps?|beep(?:s|ing)?|noise|singing|jingle|intro music|outro music)(?:\s+(?:plays?|playing|starts?|stops?|continues?|fades?(?: out| in)?|ends?|swells?|in the background))?\s*[.!]?[\])）】〉]|[\[(（【〈]\s*(?:背景|轻柔的?|轻快的?|舒缓的?|欢快的?|优美的?|观众|现场|片头|片尾|純|纯)?(?:音乐|音樂|乐曲|配乐|配樂|掌声|掌聲|鼓掌|笑声|笑聲|大笑|欢呼声?|歡呼聲?|静音|无声|音效|听不清|杂音)(?:声|聲|响起|響起|播放中?|渐弱|继续)?\s*[。！]?[\])）】〉]|[♪♫]"#
    private static let soundBlock = #"^(?:\[[^\]]+\]|\([^)]*\)|♪+)$"#
    private static let title =
        #"(?i)^(?:(?:[a-z]\.){1,5}|(?:mr|mrs|ms|dr|prof|sr|jr|st|vs|etc|no|fig|approx|inc)\.)$"#
    private static let clauses = Set(
        "and but so because when where while which although yet if then unless as since after before or how"
            .components(separatedBy: " "))
    private static let dangling = Set(
        "a an the that this these those to of for in at on from with your my our is was it would will have has had and or can"
            .components(separatedBy: " "))
    private static let spaces = #"[\s\u00a0\u200b]+"#

    static func speech(_ s: String) -> String {
        let text = s.replacingPattern(sound, " ").replacingPattern(spaces, " ").trimmed
        return text.matchesPattern(#"^[-–—>\s.,。…!?！？:：]*$"#) ? "" : text
    }

    static func musicOnly(_ value: String) -> Bool {
        if !speech(value).isEmpty { return false }
        let tag = value.lowercased()
        return tag.contains("music") || tag.contains("音乐") || tag.contains("音樂")
            || tag.contains("配乐") || tag.contains("配樂") || tag.contains("♪") || tag.contains("♫")
    }

    static func hasTranslation(_ value: String) -> Bool {
        if value.isEmpty || value.contains("|") { return false }
        let text = speech(value)
        return text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) || $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }

    private static func displayLine(_ s: String) -> String {
        let text = speech(s)
        if text.isEmpty || text.matchesPattern(#"(?:[A-Za-z]\.){2,}$"#) { return text }
        return text.replacingPattern(#"(?<![.。])[.。](?=[’”）\x22']*$)"#)
    }

    static func display(_ s: String) -> String {
        if !s.contains("\n") { return displayLine(s) }
        return s.components(separatedBy: "\n").map(displayLine).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func clean(_ text: String) -> String {
        text.replacingPattern(spaces, " ").trimmed.replacingPattern(#" +([,.:;?!%])"#, "$1")
            .replacingPattern(#"(?i) (['’](?:s|m|d|t|re|ve|ll)\b|n['’]t\b)"#, "$1")
    }

    static func speaker(_ s: String) -> Bool {
        s.matchesPattern(#"^(?:>>|[-–—]\s|[A-Z][\w.'-]*(?: [A-Z][\w.'-]*){0,2}:\s)"#)
    }

    static func endsSentence(_ s: String) -> Bool {
        let word = s.lastIndex(of: " ").map { String(s[s.index(after: $0)...]) } ?? s
        return word.matchesPattern(#"[.?!…][\x22’”')\]]*$"#) && !word.matchesPattern(title)
    }

    static func joinable(_ cues: [Cue], _ start: Int, _ last: Int) -> Bool {
        guard start >= 0, last > start, last < cues.count, last - start <= 2,
              cues[last].end - cues[start].start <= 6800
        else { return false }
        var length = cues[start].text.utf16.count
        for i in (start + 1)...last {
            let gap = cues[i].start - cues[i - 1].end
            guard (-100...550).contains(gap), cues[i].end > cues[i - 1].end,
                  !endsSentence(cues[i - 1].text), !speaker(cues[i].text) else {
                return false
            }
            length += 1 + cues[i].text.utf16.count
        }
        return length <= 82
    }

    private static func repeatsTail(_ recent: String, _ text: String) -> Bool {
        let nsRecent = recent as NSString
        let nsText = text as NSString
        let start = nsRecent.length - nsText.length
        if start < 0 || (start > 0 && nsRecent.character(at: start - 1) != 32) { return false }
        return nsRecent.substring(from: start) == text
    }

    private static func coversTurns(_ raw: [Cue], _ index: Int, _ text: String) -> Bool {
        let nsText = text as NSString
        var next = raw[index].start
        var remaining = nsText.length
        var i = index - 1
        while i >= 0 && remaining > 0 {
            let previous = raw[i]
            if previous.end != next || previous.start >= next { return false }
            let part = clean(previous.text)
            let nsPart = part as NSString
            let offset = remaining - nsPart.length
            if nsPart.length == 0 || offset < 0 || nsText.substring(with: NSRange(location: offset, length: nsPart.length)) != part {
                return false
            }
            if offset == 0 { return true }
            if nsText.character(at: offset - 1) != 32 { return false }
            next = previous.start
            remaining = offset - 1
            i -= 1
        }
        return false
    }

    private static func trimUTF16Suffix(_ s: String, keepLast count: Int) -> String {
        let ns = s as NSString
        if ns.length <= count { return s }
        return ns.substring(from: ns.length - count)
    }

    static func anchors(_ raw: [Cue], asr: Bool) -> (cues: [Cue], removedRollups: Int) {
        return reflow(raw, asr: asr, anchorsOnly: true)
    }

    static func prepare(_ raw: [Cue], asr: Bool) -> [Cue] {
        let lines = asr ? group(raw) : readable(raw, short: 600)
        return lines.compactMap {
            let s = speech($0.text)
            return s.isEmpty ? nil : Cue($0.start, $0.end, s)
        }
    }

    static func group(_ raw: [Cue]) -> [Cue] {
        return reflow(raw, asr: true, anchorsOnly: false).cues
    }

    private static func reflow(_ raw: [Cue], asr: Bool, anchorsOnly: Bool) -> (cues: [Cue], removedRollups: Int) {
        if !anchorsOnly && !asr {
            let lines = readable(raw, short: 600)
            return (lines.count == raw.count ? raw : lines, 0)
        }
        if (!asr && !anchorsOnly) || raw.isEmpty { return (raw, 0) }
        var fragments = asr && !anchorsOnly
        if fragments {
            for event in raw where event.event != .fragment {
                fragments = false
                break
            }
        }
        var output = [Cue]()
        var sentence = [Cue]()
        var previous = ""
        var recent = ""
        var removed = 0
        var lastEnd = -1
        for (origin, cue) in raw.enumerated() {
            if Task.isCancelled { return ([], 0) }
            var text = clean(cue.text)
            if text.isEmpty { continue }
            let fullWindow = text
            let turn = speaker(text)
            let isSound = (text.hasPrefix("[") || text.hasPrefix("(") || text.hasPrefix("♪"))
                && text.matchesPattern(soundBlock) && (!anchorsOnly || speech(text).isEmpty)
            let gap = cue.start - lastEnd
            if asr {
                // Keep sound inside the raw rolling window for exact comparison only.
                if gap < -100 || gap > 100 { recent = "" }
                let hold = cue.event == .hold || cue.carriedWindow
                if !isSound, cue.end > cue.start, cue.end - cue.start <= 80,
                   (!turn || cue.carriedWindow), (cue.carriedWindow || text.dropFirst().contains(" ")),
                   (hold || (cue.event == .fragment && origin >= 2
                       && clean(raw[origin - 1].text) != text && coversTurns(raw, origin, text))),
                   (repeatsTail(recent, text) || (cue.carriedWindow && coversTurns(raw, origin, text))) {
                    removed += 1
                    continue
                }
                if turn { recent = "" }
            }
            if turn || isSound || gap >= 740 {
                flush(&sentence, &output, anchorsOnly: anchorsOnly, fragments: fragments)
            }
            if fragments, !turn, !isSound, gap >= 0, gap <= 100, !previous.isEmpty {
                if previous.contains(" "), text.lowercased().hasPrefix(previous.lowercased() + " ") {
                    text = String(text.dropFirst(previous.count)).trimmed
                } else if let suffix = novelSuffix(previous, text) {
                    text = suffix
                } else if let line = cue.text.firstIndex(of: "\n") {
                    let prefix = clean(String(cue.text[..<line]))
                    if !prefix.isEmpty, previous.hasSuffix(prefix), text.hasPrefix(prefix + " ") {
                        text = String(text.dropFirst(prefix.count)).trimmed
                    }
                }
            }
            lastEnd = cue.end
            previous = isSound ? "" : fullWindow
            if text.isEmpty { continue }
            if asr {
                recent += " " + text
                if recent.utf16.count > 512 { recent = trimUTF16Suffix(recent, keepLast: 256) }
            }
            if isSound {
                output.append(Cue(cue.start, cue.end, text))
                continue
            }
            if anchorsOnly, !asr,
               ((origin + 1 < raw.count && raw[origin + 1].start < cue.end)
                || (origin > 0 && raw[origin - 1].end > cue.start)) {
                var unit = Cue(cue.start, cue.end, text)
                unit.origin = origin
                unit.through = origin
                unit.boundary = true
                output.append(unit)
                continue
            }
            let duration = cue.end - cue.start
            var offset = 0
            let pieces = text.components(separatedBy: " ")
            let turnGlyph = anchorsOnly && turn && pieces.count > 1
                && (pieces[0] == ">>" || (pieces[0].count == 1 && "-–—".contains(pieces[0])))
            let first = turnGlyph ? 1 : 0
            let letters = text.utf16.count - (turnGlyph ? pieces[0].utf16.count + 1 : 0)
            for i in first..<pieces.count {
                var token = pieces[i]
                let start = letters > 0
                    ? cue.start + Int((Double(duration) * (Double(offset) / Double(letters))).rounded(.toNearestOrAwayFromZero))
                    : cue.start
                offset = min(letters, offset + token.utf16.count + 1)
                let end = letters > 0
                    ? cue.start + Int((Double(duration) * (Double(offset) / Double(letters))).rounded(.toNearestOrAwayFromZero))
                    : cue.end
                if turnGlyph && i == first { token = pieces[0] + " " + token }
                if token.isEmpty { continue }
                var word = Cue(start, end, token)
                word.origin = origin
                word.through = origin
                word.estimated = i != first
                if anchorsOnly && !asr {
                    output.append(word)
                    continue
                }
                sentence.append(word)
                if endsSentence(token) || sentence.count >= 120 {
                    flush(&sentence, &output, anchorsOnly: anchorsOnly, fragments: fragments)
                }
            }
        }
        flush(&sentence, &output, anchorsOnly: anchorsOnly, fragments: fragments)
        return (anchorsOnly ? output : readable(output, short: 950), removed)
    }

    private static func readable(_ out: [Cue], short: Int) -> [Cue] {
        var readable = [Cue]()
        for next in out {
            if let last = readable.last, (0...160).contains(next.start - last.end),
               next.end - last.start <= 4500, min(next.end - next.start, last.end - last.start) < short,
               last.text.utf16.count + next.text.utf16.count + 1 <= 78,
               !last.text.matchesPattern(soundBlock), !next.text.matchesPattern(soundBlock), !speaker(next.text),
               !speech(last.text).isEmpty, !speech(next.text).isEmpty {
                readable[readable.count - 1] = Cue(last.start, next.end, last.text + " " + next.text)
            } else {
                readable.append(next)
            }
        }
        return readable
    }

    static func novelSuffix(_ prior: String, _ current: String) -> String? {
        guard prior.utf16.count >= 7, current.utf16.count >= 9,
              !prior.matchesPattern(#"[.?!…][\x22’”')\]]*$"#) else { return nil }
        let old = prior.lowercased().split(separator: " ")
        let words = current.split(separator: " ")
        let lower = current.lowercased().split(separator: " ")
        for n in stride(from: min(old.count, lower.count - 1, 32), through: 4, by: -1) {
            if old.suffix(n).elementsEqual(lower.prefix(n)) { return words.dropFirst(n).joined(separator: " ") }
        }
        return nil
    }

    static func deduplicate(_ words: inout [Cue]) {
        var i = 5
        while i + 5 < words.count {
            defer { i += 1 }
            if words[i].start - words[i - 1].end > 100 { continue }
            for n in stride(from: min(24, i, words.count - i - 1), through: 5, by: -1) {
                let repeated = words[i..<(i + n)].map { $0.text.lowercased() }
                if repeated == words[(i - n)..<i].map({ $0.text.lowercased() }),
                   Set(repeated).count >= 4, i != n,
                   (words[i].origin < 0 || words[i].origin != words[i - 1].origin) {
                    words.removeSubrange(i..<(i + n))
                    i -= 1
                    break
                }
            }
        }
    }

    private static func flush(_ words: inout [Cue], _ out: inout [Cue], anchorsOnly: Bool, fragments: Bool) {
        if fragments { deduplicate(&words) }
        let n = words.count
        guard n > 0 else { return }
        if anchorsOnly {
            out.append(contentsOf: words)
            words.removeAll(keepingCapacity: true)
            return
        }
        var next = Array(repeating: 0, count: n)
        var cost = Array(repeating: Double.infinity, count: n + 1)
        cost[n] = 0
        let titles = words.map { $0.text.matchesPattern(title) }
        for i in (0..<n).reversed() {
            var width = 0
            for j in i..<n {
                width += (j == i ? 0 : 1) + words[j].text.utf16.count
                let duration = words[j].end - words[i].start
                if j > i && (width > 78 || duration > 6200) { break }
                var score = cost[j + 1] + 100 + pow(Double(78 - width) / 13, 2)
                if duration < 1100 { score += 130 }
                if j == i { score += 55 }
                if j + 1 < n {
                    let before = words[j].text.lowercased()
                    if [",", ";", ":"].contains(where: before.hasSuffix) { score -= 38 }
                    if clauses.contains(words[j + 1].text.lowercased()) { score -= 21 }
                    if dangling.contains(before) || titles[j] { score += 45 }
                    if words[j + 1].start - words[j].end >= 280 { score -= 27 }
                }
                if score < cost[i] {
                    cost[i] = score
                    next[i] = j + 1
                }
            }
        }
        var i = 0
        while i < n {
            let j = next[i]
            let text = clean(words[i..<j].map(\.text).joined(separator: " "))
            out.append(Cue(words[i].start, max(words[i].start + 1, words[j - 1].end), text))
            i = j
        }
        words.removeAll(keepingCapacity: true)
    }
}
