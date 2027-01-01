import Foundation

struct Cue: Codable, Equatable {
    struct Cut: Codable, Equatable {
        let at: Int
        let left: String
        let right: String
    }
    enum Event: String, Codable, Equatable {
        case fragment, timed, hold, carried
    }
    var origin = -1
    var through = -1
    var estimated = false
    var boundary = false
    var cut: Cut?
    var spokenEnd: Int?
    var event: Event = .fragment
    var interiorWord = false
    var inlineMusicBefore = false
    var carriedWindow: Bool { event == .carried }
    var finish: Int { spokenEnd ?? end }
    let start: Int
    var end: Int
    var text: String

    init(_ start: Int, _ end: Int, _ text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    static func == (lhs: Cue, rhs: Cue) -> Bool {
        lhs.start == rhs.start && lhs.end == rhs.end && lhs.spokenEnd == rhs.spokenEnd
            && lhs.text == rhs.text && lhs.origin == rhs.origin && lhs.through == rhs.through
            && lhs.estimated == rhs.estimated && lhs.boundary == rhs.boundary
            && lhs.cut == rhs.cut && lhs.inlineMusicBefore == rhs.inlineMusicBefore
    }

    static func timed(_ start: Int, _ end: Int, _ text: String) -> Cue {
        var cue = Cue(start, end, text)
        cue.event = .timed
        return cue
    }

    static func interior(_ start: Int, _ end: Int, _ text: String) -> Cue {
        var cue = Cue(start, end, text)
        cue.event = .timed
        cue.interiorWord = true
        return cue
    }

    static func hold(_ source: Cue) -> Cue {
        var cue = Cue(source.start, source.end, source.text)
        cue.event = .hold
        return cue
    }

    static func carried(_ source: Cue) -> Cue {
        var cue = Cue(source.start, source.end, source.text)
        cue.event = .carried
        return cue
    }

    func withInlineMusic() -> Cue {
        var copy = self
        copy.inlineMusicBefore = true
        return copy
    }
}

struct CaptionSource {
    let name: String
    let language: String
    let asr: Bool
    let url: URL
    var english: Bool { Self.isEnglish(language) }
    var identity: String { language + (asr ? "/asr" : "/manual") }

    static func isEnglish(_ text: String) -> Bool {
        let code = text.lowercased().replacingOccurrences(of: "_", with: "-")
        return code == "en" || code.hasPrefix("en-")
    }

    private static func automatic(_ track: JSON, vss: String) -> Bool {
        let rawKind = (track["kind"] as? String)?.trimmed ?? ""
        if !rawKind.isEmpty && rawKind.lowercased() != "asr" { return false }
        if vss.isEmpty { return !rawKind.isEmpty }
        return vss.matchesPattern(#"^a\.[a-z]{2,3}(?:[-_](?:[a-z]{2}|[a-z]{4}|[0-9]{3}))?(?:\..+)?$"#)
    }

    init?(_ track: JSON) {
        let id = track.str("vssId").lowercased()
        let code = track.str("languageCode")
        language = code.isEmpty
            ? String(id.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first ?? "") : code
        let rawKind = (track["kind"] as? String)?.trimmed ?? ""
        if !rawKind.isEmpty && rawKind.lowercased() != "asr" && id.hasPrefix("a.") {
            return nil
        }
        asr = Self.automatic(track, vss: id)
        let label = track.object("name").plain
        name = label.isEmpty ? language + (asr ? " · 自动" : "") : label
        let raw = track.str("baseUrl")
        guard let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(),
              ["youtube.com", "youtube-nocookie.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              parts.percentEncodedPath == "/api/timedtext", parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.port == nil || parts.port == 443
        else { return nil }
        let params = parts.queryItems ?? []
        guard !params.contains(where: { $0.name.lowercased() == "tlang" }) else { return nil }
        if Self.isEnglish(language),
           params.contains(where: { $0.name.lowercased() == "lang" && !Self.isEnglish($0.value ?? "") }) {
            return nil
        }
        let ext = params.contains { $0.name.lowercased() == "fmt" }
            ? "" : (parts.query == nil ? "?" : parts.query == "" ? "" : "&") + "fmt=json3"
        guard let endpoint = URL(string: raw + ext) else { return nil }
        url = endpoint
    }

    func load() async throws -> [Cue] {
        let request = try Transport.request(url.absoluteString, agent: YouTube.agent)
        let data = try await Transport.fetch(request, limit: 8 * 1024 * 1024)
        let result = try CaptionParser.parse(data.string, asr: asr)
        try Task.checkCancellation()
        return result
    }

    static func select(_ list: [CaptionSource], manual: String?) async throws -> (CaptionSource, [Cue])? {
        var tried = Set<URL>()
        let choices = list.filter { manual == nil ? $0.english : $0.name == manual }.sorted { !$0.asr && $1.asr }
        for track in choices where tried.insert(track.url).inserted {
            try Task.checkCancellation()
            if let lines = try? await track.load(), !lines.isEmpty { return (track, lines) }
        }
        try Task.checkCancellation()
        if !tried.isEmpty { throw VerbaError("字幕暂时无法读取，请重试。") }
        return nil
    }
}

enum CaptionParser {
    private static let vttClock = #"(?:[0-9]{1,11}:)?[0-5][0-9]:[0-5][0-9]\.[0-9]{3}"#
    private static let vttSpace = #"[ \t\f]"#
    private static let timingExp = try! NSRegularExpression(
        pattern: "^" + vttSpace + "*(" + vttClock + ")" + vttSpace + "*-->" + vttSpace + "*(" + vttClock + ").*$",
        options: [.dotMatchesLineSeparators])
    private static let wordTimeExp = try! NSRegularExpression(pattern: "<(" + vttClock + ")>")
    private static let voiceExp = try! NSRegularExpression(pattern: #"<(?:/)?v(?:[.\s>])"#, options: [.caseInsensitive])
    private static let markupExp = try! NSRegularExpression(
        pattern: #"</?(?:b|i|u|c|v|lang|ruby|rt|font)(?:[.\s][^<>]*)?>|<\d[\d:.]*>"#,
        options: [.caseInsensitive])
    private static let entityExp = try! NSRegularExpression(
        pattern: #"&(amp|lt|gt|quot|apos|nbsp|#(?:[0-9]{1,7}|[xX][a-fA-F0-9]{1,6}));"#)
    static let maxTime = Int.max / 4

    static func stripMarkup(_ s: String) -> String {
        let ns = s as NSString
        return markupExp.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    static func parse(_ raw: String, asr: Bool) throws -> [Cue] {
        guard raw.utf16.count <= 8 * 1024 * 1024 else { throw VerbaError("字幕文件过大。") }
        var data = raw.trimmed
        if data.hasPrefix("\u{feff}") { data = String(data.dropFirst()).trimmed }
        var lines = [Cue]()
        if data.hasPrefix("{") {
            try parseJson(data, into: &lines, asr: asr)
        } else if data.hasPrefix("<") {
            guard !data.contains("<!DOCTYPE") else { throw VerbaError("不支持含 DTD 的字幕。") }
            let parser = XMLParser(data: Data(data.utf8))
            let reader = TimedXML()
            parser.delegate = reader
            parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw VerbaError("字幕 XML 格式有误。") }
            lines = reader.lines
        } else if data.hasPrefix("WEBVTT") {
            parseVtt(raw, into: &lines, asr: asr)
        } else {
            throw VerbaError("无法识别字幕格式。")
        }
        // Preserve relative order of equal-start events just like Java Collections.sort (TimSort).
        let indexed = lines.enumerated().sorted { a, b in
            a.element.start != b.element.start ? a.element.start < b.element.start : a.offset < b.offset
        }
        lines = indexed.map(\.element)
        var output = [Cue]()
        output.reserveCapacity(lines.count)
        var i = 0
        while i < lines.count {
            let first = lines[i]
            var end = first.end
            var text = first.text
            var mergedSameStart = false
            while asr, i + 1 < lines.count, lines[i + 1].start == first.start {
                i += 1
                let sameTime = lines[i]
                end = max(end, sameTime.end)
                text += "\n" + sameTime.text
                mergedSameStart = true
            }
            var next = i + 1 < lines.count ? lines[i + 1].start : maxTime
            if end <= first.start {
                if next <= first.start { next = first.start + 4000 }
                end = min(first.start + 4000, next)
            }
            if asr { end = min(end, next) }
            if end == first.end && !mergedSameStart {
                output.append(first)
            } else {
                output.append(Cue.timed(first.start, end, text))
            }
            i += 1
        }
        return output
    }

    private static func parseJson(_ data: String, into lines: inout [Cue], asr: Bool) throws {
        guard let root = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? JSON,
              let events = root["events"] as? [Any] else {
            throw VerbaError("字幕 JSON 格式有误。")
        }
        var priorFrom = 0
        var priorWindow = -1
        for rawEvent in events {
            guard let event = rawEvent as? JSON, let segs = event["segs"] as? [Any] else { continue }
            let start = event["tStartMs"] != nil ? event.num("tStartMs") : -1
            let dur = event.num("dDurationMs")
            guard start >= 0, start < maxTime else { continue }
            let window = event["wWinId"] != nil ? event.num("wWinId") : -1
            let from = lines.count
            var at = start
            var body = ""
            for rawSeg in segs {
                guard let part = rawSeg as? JSON, !(part["utf8"] is NSNull), let piece = part["utf8"] as? String else { continue }
                let offset = part["tOffsetMs"] != nil ? part.num("tOffsetMs") : -1
                if asr, offset > at - start, offset < dur, dur < maxTime,
                   !piece.trimmed.isEmpty, !body.trimmed.isEmpty {
                    add(&lines, at, start + offset - at, body, interior: at > start)
                    body = ""
                    at = start + offset
                }
                body += piece
            }
            add(&lines, at, dur - (at - start), body, interior: at > start)
            if lines.count == from { continue }
            let appendBool = (event["aAppend"] as? Bool) == true
            let appendInt = event.num("aAppend")
            let update = asr && window >= 0 && priorWindow == window && !appendBool && appendInt == 0
            priorFrom = update ? reconcileWindow(&lines, prior: priorFrom, from: from) : from
            priorWindow = window
        }
    }

    private static func reconcileWindow(_ rows: inout [Cue], prior: Int, from: Int) -> Int {
        if prior >= from || from + 1 >= rows.count { return from }
        let first = rows[from].start, last = rows[from - 1].start
        if first >= last { return from }
        var begin = from - 1
        while begin > prior && rows[begin].start > first && from - begin < 128 { begin -= 1 }
        if rows[begin].start != first || from - begin < 2 { return from }
        var fresh = from
        while fresh < rows.count && rows[fresh].start <= last { fresh += 1 }
        if fresh == rows.count { return from }
        var suffix = "", prefix = ""
        var old = begin
        func appendMatch(_ out: inout String, _ cue: Cue) -> Bool {
            let word = Speech.clean(cue.text)
            if word.isEmpty || word.utf16.count + out.utf16.count > 4096 || Speech.speaker(word) { return false }
            if !out.isEmpty { out += " " }
            out += word
            return true
        }
        for i in from..<fresh {
            let next = rows[i]
            while old < from && rows[old].start < next.start {
                if !appendMatch(&suffix, rows[old]) { return from }
                old += 1
            }
            if old >= from || next.start != rows[old].start || suffix.utf16.count != prefix.utf16.count
                || !appendMatch(&prefix, next) {
                return from
            }
        }
        while old < from {
            if !appendMatch(&suffix, rows[old]) { return from }
            old += 1
        }
        if suffix != prefix { return from }
        rows.removeSubrange(from..<fresh)
        return begin
    }

    private struct VttBlocks {
        let rows: [String]
        private var next = 1
        var from = 0, until = 0, start = -1, end = -1

        init(_ raw: String) {
            var data = raw
            if data.hasPrefix("\u{feff}") { data = String(data.dropFirst()) }
            data = data.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\0", with: "\u{fffd}")
            rows = data.components(separatedBy: "\n")
            if !rows.isEmpty && rows[0] != "WEBVTT" && !rows[0].hasPrefix("WEBVTT ") && !rows[0].hasPrefix("WEBVTT\t") {
                next = rows.count
            }
        }

        mutating func read() -> Bool {
            while next < rows.count {
                let row = rows[next]
                next += 1
                if !row.contains("-->") { continue }
                let ns = row as NSString
                guard let hit = CaptionParser.timingExp.firstMatch(in: row, range: NSRange(location: 0, length: ns.length))
                else { continue }
                start = CaptionParser.vttTime(ns.substring(with: hit.range(at: 1)))
                end = CaptionParser.vttTime(ns.substring(with: hit.range(at: 2)))
                from = next
                while next < rows.count && !rows[next].isEmpty && !rows[next].contains("-->") {
                    next += 1
                }
                until = next
                return true
            }
            return false
        }
    }

    private static func hasMatch(_ exp: NSRegularExpression, in s: String) -> Bool {
        let ns = s as NSString
        return exp.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func parseVtt(_ data: String, into lines: inout [Cue], asr: Bool) {
        var block = VttBlocks(data)
        var previousLine = ""
        var previousEnd = -1
        var possibleCarry = -1
        var previousBlankBottom = false, previousVoice = false, previousTimed = false
        while block.read() {
            var start = block.start
            let end = block.end
            if end <= start || end >= maxTime {
                previousLine = ""
                previousEnd = -1
                possibleCarry = -1
                continue
            }
            var text = ""
            var lastLine = ""
            let adjacent = previousEnd >= 0 && abs(start - previousEnd) <= 100
            var restated = false, voice = false, timed = false
            let before = lines.count
            var nonEmpty = 0
            for i in block.from..<block.until {
                let row = block.rows[i]
                if row.trimmed.isEmpty { continue }
                nonEmpty += 1
                let line = stripMarkup(row).trimmed
                voice = hasMatch(voiceExp, in: row)
                timed = hasMatch(wordTimeExp, in: row)
                let untimedTop = asr && i == block.from && adjacent && !line.isEmpty && !timed && !voice && !previousVoice
                let sameTop = untimedTop && line == previousLine
                let clippedTop = untimedTop && possibleCarry >= 0 && start == previousEnd
                    && i + 1 < block.until && hasMatch(wordTimeExp, in: block.rows[i + 1])
                    && !Speech.speaker(line) && line.dropFirst().contains(" ") && previousLine.hasSuffix(" " + line)
                let updatedLower = i + 1 < block.until && !block.rows[i + 1].trimmed.isEmpty
                    && (previousBlankBottom || hasMatch(wordTimeExp, in: block.rows[i + 1]))
                if (sameTop || clippedTop) && updatedLower {
                    if possibleCarry >= 0 && start == previousEnd {
                        lines[possibleCarry] = Cue.carried(lines[possibleCarry])
                    }
                    continue
                }
                restated = sameTop && start == previousEnd
                if !text.isEmpty { text += "\n" }
                if asr {
                    let ns = row as NSString
                    var cursor = 0
                    for hit in wordTimeExp.matches(in: row, range: NSRange(location: 0, length: ns.length)) {
                        text += ns.substring(with: NSRange(location: cursor, length: hit.range.location - cursor))
                        let t = vttTime(ns.substring(with: hit.range(at: 1)))
                        if t > start && t < end && !stripMarkup(text).trimmed.isEmpty {
                            add(&lines, start, t - start, text, interior: start > block.start)
                            start = t
                            text = ""
                        }
                        cursor = NSMaxRange(hit.range)
                    }
                    text += ns.substring(from: cursor)
                } else {
                    text += line
                }
                lastLine = line
            }
            previousLine = lastLine
            previousEnd = end
            add(&lines, start, end - start, text, interior: start > block.start)
            previousBlankBottom = nonEmpty == 1 && block.until >= block.from + 2
                && block.rows[block.until - 1].trimmed.isEmpty
            possibleCarry = restated && previousBlankBottom && end - block.start <= 80
                && lines.count == before + 1 ? before : -1
            if possibleCarry >= 0 && previousTimed {
                lines[before] = Cue.hold(lines[before])
            }
            previousVoice = voice
            previousTimed = timed
        }
    }

    static func vttTime(_ stamp: String) -> Int {
        let parts = stamp.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard parts.count >= 3, let millis = Int(parts.last!) else { return -1 }
        var seconds = 0
        for part in parts.dropLast() {
            guard let v = Int(part) else { return -1 }
            seconds = seconds * 60 + v
        }
        return seconds * 1000 + millis
    }

    static func stamp(_ string: String) -> Int {
        let blocks = string.split(separator: ":")
        guard (2...3).contains(blocks.count), let seconds = Double(blocks.last!), seconds >= 0, seconds < 60,
              let min = Int(blocks[blocks.count - 2]), (0..<60).contains(min)
        else { return -1 }
        let hour = blocks.count == 3 ? Int(blocks[0]) ?? -1 : 0
        guard (0...999999).contains(hour) else { return -1 }
        return (hour * 60 + min) * 60000 + Int((seconds * 1000).rounded(.toNearestOrAwayFromZero))
    }

    static func add(_ lines: inout [Cue], _ start: Int, _ dur: Int, _ raw: String, interior: Bool = false) {
        guard start >= 0, start < maxTime, !raw.trimmed.isEmpty else { return }
        var text = stripMarkup(raw)
        let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        if text.contains("&") {
            let original = text as NSString
            for hit in entityExp.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
                let entity = original.substring(with: hit.range(at: 1))
                let decoded: String
                if let known = entities[entity] {
                    decoded = known
                } else {
                    let hex = entity.lowercased().hasPrefix("#x")
                    if let cp = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                       let scalar = UnicodeScalar(cp) {
                        decoded = String(scalar)
                    } else {
                        decoded = ""
                    }
                }
                text = (text as NSString).replacingCharacters(in: hit.range, with: decoded)
            }
        }
        let clean = text.trimmed
        if !clean.isEmpty {
            let end = dur > 0 && dur < maxTime ? start + dur : start
            lines.append(interior ? Cue.interior(start, end, clean) : Cue.timed(start, end, clean))
        }
    }
}

private final class TimedXML: NSObject, XMLParserDelegate {
    var lines = [Cue]()
    private var tag = "", body = "", start = -1, duration = -1
    private func time(_ input: String?, seconds: Bool = false) -> Int {
        guard let s = input else { return -1 }
        if s.contains(":") { return CaptionParser.stamp(s) }
        let ms = s.hasSuffix("ms")
        let sec = !ms && s.hasSuffix("s")
        guard let n = Double(s.dropLast(ms ? 2 : sec ? 1 : 0)) else { return -1 }
        let scaled = n * ((sec || seconds) && !ms ? 1000 : 1)
        return scaled >= 0 && scaled < Double(CaptionParser.maxTime)
            ? Int(scaled.rounded(.toNearestOrAwayFromZero)) : -1
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes a: [String: String]) {
        if name == "br" {
            if !tag.isEmpty { body += "\n" }
            return
        }
        guard name == "text" || name == "p" else { return }
        tag = name
        body = ""
        if let begin = a["begin"] {
            start = time(begin)
            duration = a["end"] == nil ? time(a["dur"]) : time(a["end"]) - start
        } else {
            start = time(a[name == "text" ? "start" : "t"], seconds: name == "text")
            duration = time(a[name == "text" ? "dur" : "d"], seconds: name == "text")
        }
    }
    func parser(_ parser: XMLParser, foundCharacters value: String) { if !tag.isEmpty { body += value } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == tag {
            CaptionParser.add(&lines, start, duration, body)
            tag = ""
        }
    }
}
