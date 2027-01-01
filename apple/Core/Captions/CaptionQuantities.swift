import Foundation

/// Check a proposed line, never move numbers between cues or generate a replacement.
enum CaptionQuantities {
    private static let types: [String] = [
        #"(?i:fps|frames?\s+(?:per\s+second|/\s*s))|[帧幀]\s*/\s*秒"#,
        #"(?i:hertz|hz)|赫兹|赫茲"#,
        #"(?i:kilohertz|khz)|千赫兹|千赫茲"#,
        #"(?i:megahertz|mhz)|兆赫兹|兆赫茲"#,
        #"(?i:gigahertz|ghz)|吉赫兹|吉赫茲"#,
        #"(?i:milliseconds?|ms)|毫秒"#,
        #"(?i:seconds?|secs?)|秒"#,
        #"(?i:minutes?|mins?)|分钟|分鐘"#,
        #"(?i:hours?|hrs?)|小时|小時"#,
        #"(?i:kilograms?|kg)|公斤|千克"#,
        #"(?i:kilomet(?:er|re)s?|km)|公里|千米"#,
        #"MB|(?i:megabytes?)|兆字节|兆字節"#,
        #"GB|(?i:gigabytes?)|吉字节|吉字節"#,
        #"Mb|(?i:megabits?)|兆比特"#,
        #"Gb|(?i:gigabits?)|吉比特"#,
        #"Mbps|Mb/s|(?i:megabits? per second)"#,
        #"Gbps|Gb/s|(?i:gigabits? per second)"#,
    ]
    private static let amountExp = try! NSRegularExpression(pattern: #"[0-9]+(?:\.[0-9]+)?"#)
    private static let suffixes: [NSRegularExpression] = types.map {
        try! NSRegularExpression(pattern: #"\s*(?:"# + $0 + #")(?![A-Za-z0-9/])"#)
    }
    private static let sequenceExp = try! NSRegularExpression(
        pattern: #"(?i)\b(?:from|to|then|before|after|between|until|versus|vs|first|last|earlier|later|next|respectively)\b|之前|之后|然后|随后|分别|依次|变为|变成|至|到|先.+再|[%‰<>≤≥≈$€£¥+−–—-]"#
    )

    private static func unit(_ text: String, ns: NSString, start: Int, end: Int) -> Int {
        if start >= 2, ns.substring(with: NSRange(location: start - 2, length: 2)) == "每秒", end < ns.length {
            let tail = ns.substring(with: NSRange(location: end, length: 1))
            if tail == "帧" || tail == "幀" { return 0 }
        }
        let range = NSRange(location: end, length: ns.length - end)
        for (i, exp) in suffixes.enumerated() {
            if exp.firstMatch(in: text, options: [.anchored], range: range) != nil { return i }
        }
        return -1
    }

    private struct Facts {
        var pairs = [String]()
        var kinds = Set<Int>()
        var complete = true

        init(_ text: String) {
            let ns = text as NSString
            let full = NSRange(location: 0, length: ns.length)
            for match in CaptionQuantities.amountExp.matches(in: text, range: full) {
                let index = match.range.location
                let end = NSMaxRange(match.range)
                let kind = CaptionQuantities.unit(text, ns: ns, start: index, end: end)
                let before: unichar = index == 0 ? 32 : ns.character(at: index - 1)
                if kind < 0 || before == 46 || before == 47 || before == 44 || before == 58
                    || (before >= 97 && before <= 122) || (before >= 65 && before <= 90) {
                    complete = false
                }
                kinds.insert(kind)
                pairs.append("\(kind)/\(ns.substring(with: match.range))")
            }
        }

        var distinct: Bool { complete && pairs.count >= 2 && pairs.count == kinds.count }
    }

    private static func hasMatch(_ exp: NSRegularExpression, _ s: String) -> Bool {
        let ns = s as NSString
        return exp.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) != nil
    }

    static func compatible(_ source: String, _ candidate: String) -> Bool {
        let ordered = CaptionReview.sameNumbers(source, candidate)
        if !hasMatch(amountExp, source) { return ordered }
        let a = source.precomposedStringWithCompatibilityMapping
        let b = candidate.precomposedStringWithCompatibilityMapping
        let en = Facts(a)
        if !en.complete || en.pairs.isEmpty { return ordered }
        let out = Facts(b)
        if !out.complete || out.pairs.count != en.pairs.count { return ordered }
        if ordered { return en.pairs == out.pairs }
        if !en.distinct || !out.distinct || hasMatch(sequenceExp, a) || hasMatch(sequenceExp, b) {
            return false
        }
        return Set(en.pairs) == Set(out.pairs)
    }
}
