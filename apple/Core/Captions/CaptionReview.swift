import Foundation

enum CaptionReview {
    private static let terms = try! NSRegularExpression(pattern: #"\b(?:[A-Z][a-z]+(?: [A-Z][a-z]+)+|[A-Z][A-Z0-9-]+|[A-Za-z]+\d+[A-Za-z0-9-]*)\b"#)
    private static let date = try! NSRegularExpression(pattern: #"(?i)\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#)
    private static let numbers = try! NSRegularExpression(pattern: #"(?i)(百分之\s*)?([-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)(?:\s*(%|percent\b|thousand\b|million\b|billion\b|[万萬亿億]))?"#)
    static func names(_ s: String) -> [String] {
        terms.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) }
    }
    static func glossary(_ cues: [Cue]) -> [String] {
        var keys = [String](), counts = [String: Int]()
        for cue in cues {
            for name in names(cue.text) where name.utf16.count <= 48 {
                if counts[name] == nil {
                    if keys.count >= 512 { continue }
                    keys.append(name)
                }
                counts[name, default: 0] += 1
            }
        }
        return Array(keys.sorted { counts[$0]! > counts[$1]! }.prefix(40))
    }
    static func facts(_ text: String) -> [String] {
        guard text.contains(where: \.isNumber) else { return [] }
        var s = text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "−", with: "-")
        let months = "jan feb mar apr may jun jul aug sep oct nov dec".components(separatedBy: " ")
        for match in date.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            let month = (s as NSString).substring(with: match.range(at: 1)).prefix(3).lowercased()
            if let m = months.firstIndex(of: month), let d = Int((s as NSString).substring(with: match.range(at: 2))),
               let range = Range(match.range, in: s) { s.replaceSubrange(range, with: "\(m+1)月\(d)日") }
        }
        return numbers.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { match in
            func part(_ i: Int) -> String {
                guard let r = Range(match.range(at: i), in: s) else { return "" }
                return String(s[r])
            }
            let suffix = part(3).lowercased()
            var value = part(2).replacingOccurrences(of: ",", with: "")
            let powers: [String: Int16] = ["thousand": 3, "万": 4, "萬": 4, "million": 6, "亿": 8, "億": 8, "billion": 9]
            if let power = powers[suffix], value.utf16.count < 30 {
                let number = NSDecimalNumber(string: value, locale: Locale(identifier: "en_US_POSIX"))
                value = (value.hasPrefix("+") ? "+" : "") + number.multiplying(byPowerOf10: power).stringValue
            }
            return value + (part(1).isEmpty && suffix != "%" && suffix != "percent" ? "" : "%")
        }
    }
    private static func units(_ s: String) -> String {
        var s = s
        for (a, b) in [("每个月","每月"), ("每個月","每月"), ("吉字节","GB"), ("千米","公里"), ("千克","公斤"),
                       ("$","美元"), ("美金","美元"), ("每日","每天"), ("€","欧元")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s
    }
    static func valid(_ source: String, _ draft: String, _ candidate: String, chinese: Bool) -> Bool {
        let text = candidate.replacingOccurrences(of: "|", with: "")
        guard text.matchesPattern(#"[\p{L}\p{N}]"#), text.utf16.count <= max(48, draft.utf16.count*2),
              facts(text) == facts(source) else { return false }
        if chinese, draft.matchesPattern(#"\p{Han}"#), !text.matchesPattern(#"\p{Han}"#),
           text.matchesPattern(#"\b[a-z]{2,}\s+[a-z]{2,}\b"#) { return false }
        let negative = "[不没沒无無未非别別否勿禁莫]|难以|拒绝|避免"
        if source.matchesPattern(#"(?i)\b(?:not|no|never|without|cannot|neither|nor)\b|n['’]t\b"#),
           draft.matchesPattern(negative), !text.matchesPattern(negative) { return false }
        let original = units(draft), translated = units(text)
        var input = units(source)
        for (pattern, unit) in [("dollars?", "美元"), ("euros?", "欧元"), ("milliseconds?", "毫秒"),
            ("kilometers?", "公里"), ("kilograms?", "公斤"), ("monthly|(?:a|per|each|every) month","每月"),
            ("yearly|annually|(?:a|per|each|every) year","每年"), ("daily|(?:a|per|each|every) day","每天"),
            ("hourly|(?:a|per|each|every) hour","每小时"), ("(?:a|per|each|every) second","每秒")] {
            if source.matchesPattern("(?i)\\b(?:" + pattern + ")\\b") { input += unit }
        }
        for unit in ["GB","MB","TB","Gbps","Mbps","GHz","MHz","kWh","毫秒","公里","公斤","美元","欧元","每月","每年","每天","每秒","每小时"]
            where input.contains(unit) && (source.contains(unit) || original.contains(unit)) && !translated.contains(unit) {
            return false
        }
        if chinese && facts(draft) != facts(source) {
            if source.matchesPattern(#"(?i)\b(a|per) month\b"#), !translated.contains("月") { return false }
            if source.matchesPattern(#"(?i)\bseconds\b"#), !translated.contains("秒") { return false }
        }
        return true
    }
}
