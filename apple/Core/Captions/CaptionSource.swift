import Foundation

struct Cue: Codable, Equatable {
    struct Cut: Codable, Equatable {
        let at: Int
        let left: String
        let right: String
    }
    var origin = -1
    var through = -1
    var estimated = false
    var boundary = false
    var cut: Cut?
    var spokenEnd: Int?
    var finish: Int { spokenEnd ?? end }
    let start: Int
    var end: Int
    var text: String
    init(_ start: Int, _ end: Int, _ text: String) {
        self.start = start
        self.end = end
        self.text = text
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
    init?(_ track: JSON) {
        let id = track.str("vssId").lowercased()
        let code = track.str("languageCode")
        language =
            code.isEmpty
            ? String(id.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first ?? "") : code
        asr = track.str("kind").lowercased() == "asr" || id.hasPrefix("a.")
        let label = track.object("name").plain
        name = label.isEmpty ? language + (asr ? " · 自动" : "") : label
        let raw = track.str("baseUrl")
        guard let parts = URLComponents(string: raw), parts.scheme == "https", let host = parts.host?.lowercased(),
            ["youtube.com", "youtube-nocookie.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
            parts.percentEncodedPath == "/api/timedtext", parts.user == nil, parts.password == nil,
            parts.fragment == nil,
            parts.port == nil || parts.port == 443
        else { return nil }
        let params = parts.queryItems ?? []
        guard !params.contains(where: { $0.name.lowercased() == "tlang" }) else { return nil }
        if Self.isEnglish(language),
            params.contains(where: { $0.name.lowercased() == "lang" && !Self.isEnglish($0.value ?? "") })
        {
            return nil
        }
        let ext =
            params.contains { $0.name.lowercased() == "fmt" }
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
    private static let markup = #"(?i)</?(?:b|i|u|c|v|lang|ruby|rt|font)(?:[.\s][^<>]*)?>|<\d[\d:.]*>"#
    static let maxTime = Int.max / 4
    static func parse(_ raw: String, asr: Bool) throws -> [Cue] {
        guard raw.utf16.count <= 8 * 1024 * 1024 else { throw VerbaError("字幕文件过大。") }
        let text = raw.trimmed.replacingPattern("^\u{feff}", "").trimmed
        var lines = [Cue]()
        if text.hasPrefix("{") {
            guard let events = Data(text.utf8).json["events"] as? [JSON] else { throw VerbaError("字幕 JSON 格式有误。") }
            for event in events {
                guard event["tStartMs"] != nil else { continue }
                let start = event.num("tStartMs")
                let dur = event.num("dDurationMs")
                guard start >= 0, start < maxTime else { continue }
                var at = start
                var body = ""
                for part in event.rows("segs") {
                    let piece = part.str("utf8")
                    let offset = part.num("tOffsetMs")
                    if asr, offset > at - start, offset < dur, dur < maxTime, !piece.trimmed.isEmpty,
                        !body.trimmed.isEmpty
                    {
                        add(&lines, at, start + offset - at, body)
                        body = ""
                        at = start + offset
                    }
                    body += piece
                }
                add(&lines, at, dur > 0 ? dur - (at - start) : 0, body)
            }
        } else if text.hasPrefix("<") {
            guard !text.contains("<!DOCTYPE") else { throw VerbaError("不支持含 DTD 的字幕。") }
            let parser = XMLParser(data: Data(text.utf8))
            let reader = TimedXML()
            parser.delegate = reader
            parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw VerbaError("字幕 XML 格式有误。") }
            lines = reader.lines
        } else if text.hasPrefix("WEBVTT") {
            lines = vtt(text, asr)
        } else {
            throw VerbaError("无法识别字幕格式。")
        }
        lines.sort { $0.start < $1.start }
        var output = [Cue]()
        var i = 0
        while i < lines.count {
            var current = lines[i]
            i += 1
            while i < lines.count, lines[i].start == current.start {
                current.end = max(current.end, lines[i].end)
                if lines[i].text != lines[i - 1].text { current.text += "\n" + lines[i].text }
                i += 1
            }
            let next = i < lines.count ? lines[i].start : maxTime
            if current.end <= current.start { current.end = min(current.start + 4000, next) }
            if asr { current.end = min(current.end, next) }
            output.append(current)
        }
        return output
    }

    static func add(_ lines: inout [Cue], _ start: Int, _ dur: Int, _ raw: String) {
        guard start >= 0, start < maxTime, !raw.trimmed.isEmpty else { return }
        var text = raw.replacingPattern(markup)
        let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        let pattern = #"&(amp|lt|gt|quot|apos|nbsp|#(?:[0-9]{1,7}|[xX][a-fA-F0-9]{1,6}));"#
        if text.contains("&"), let exp = try? NSRegularExpression(pattern: pattern) {
            let original = text as NSString
            for hit in exp.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
                let entity = original.substring(with: hit.range(at: 1))
                let hex = entity.lowercased().hasPrefix("#x")
                let value = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                let decoded = entities[entity] ?? value.flatMap(UnicodeScalar.init).map(String.init) ?? ""
                text = (text as NSString).replacingCharacters(in: hit.range, with: decoded)
            }
        }
        if !text.trimmed.isEmpty {
            lines.append(Cue(start, dur > 0 && dur < maxTime ? start + dur : start, text.trimmed))
        }
    }

    static func stamp(_ string: String) -> Int {
        let blocks = string.split(separator: ":")
        guard (2...3).contains(blocks.count), let seconds = Double(blocks.last!), seconds >= 0, seconds < 60,
            let min = Int(blocks[blocks.count - 2]), (0..<60).contains(min)
        else { return -1 }
        let hour = blocks.count == 3 ? Int(blocks[0]) ?? -1 : 0
        guard (0...999999).contains(hour) else { return -1 }
        return (hour * 60 + min) * 60000 + Int((seconds * 1000).rounded())
    }
    private static func vtt(_ text: String, _ asr: Bool) -> [Cue] {
        let rows = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let word = try! NSRegularExpression(pattern: #"<((?:\d{1,6}:)?\d{2}:\d{2}\.\d{3})>"#)
        var output = [Cue]()
        var previous = ""
        var i = 1
        while i < rows.count {
            let pair = rows[i].trimmed.components(separatedBy: " --> ")
            i += 1
            guard pair.count == 2, let right = pair[1].split(separator: " ").first else { continue }
            var start = stamp(pair[0].trimmed)
            let end = stamp(String(right))
            var buffer = ""
            var last = ""
            while i < rows.count, !rows[i].trimmed.isEmpty {
                let row = rows[i]
                i += 1
                let clean = row.replacingPattern(markup).trimmed
                if asr, buffer.isEmpty, clean == previous, i < rows.count, !rows[i].trimmed.isEmpty { continue }
                if !buffer.isEmpty { buffer += "\n" }
                if asr {
                    var cursor = 0
                    let ns = row as NSString
                    for match in word.matches(in: row, range: NSRange(location: 0, length: ns.length)) {
                        buffer += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                        let t = stamp(ns.substring(with: match.range(at: 1)))
                        if t > start, t < end, !buffer.replacingPattern(markup).trimmed.isEmpty {
                            add(&output, start, t - start, buffer)
                            start = t
                            buffer = ""
                        }
                        cursor = NSMaxRange(match.range)
                    }
                    buffer += ns.substring(from: cursor)
                } else {
                    buffer += clean
                }
                last = clean
            }
            previous = last
            if end > start { add(&output, start, end - start, buffer) }
        }
        return output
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
        return scaled >= 0 && scaled < Double(CaptionParser.maxTime) ? Int(scaled.rounded()) : -1
    }
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes a: [String: String]
    ) {
        if name == "br" {
            body += "\n"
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
