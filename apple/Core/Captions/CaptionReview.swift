import Foundation

enum CaptionReview {
    struct Check {
        let text: String?
        let reason: String
    }

    private static let terms = try! NSRegularExpression(
        pattern: #"\b(?:[A-Z][a-z]+(?: [A-Z][a-z]+)+|[A-Z][A-Z0-9-]+|[A-Za-z]+\d+[A-Za-z0-9-]*)\b"#)
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let dateExp = try! NSRegularExpression(
        pattern: #"(?i)\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#)
    private static let numbersExp = try! NSRegularExpression(
        pattern: #"(?i)(百分之\s*)?([-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)(?:\s*(%|percent\b|thousand\b|million\b|billion\b|[万萬亿億]))?"#)
    private static let asrThousandExp = try! NSRegularExpression(pattern: #"(?i)\bth000\b"#)
    private static let zhNonNumericExp = try! NSRegularExpression(
        pattern: #"一起|一样|一直|一些|一点|一定|一般|一旦|一切|一致|一会儿|唯一|统一|万一|乱七八糟|三番五次|百般|千方百计|十分(?!钟|鐘|之一)"#)
    private static let mixedNumbersExp = try! NSRegularExpression(
        pattern: #"(?i)(百分之\s*)?(?:([-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)(?:\s*(%|percent\b|thousand\b|million\b|billion\b|[万萬亿億]))?|([零〇一二两兩三四五六七八九十百千万萬亿億]+))"#)
    private static let calendarEnExp = try! NSRegularExpression(
        pattern: #"(?i)\b(?:(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?)?(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\b\.?(?:\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\b)?(?:,?\s+(\d{4})\b)?"#)
    private static let calendarPrefixExp = try! NSRegularExpression(
        pattern: #"(?i)\b(?:in|by|on|of|during|since|before|after|until|through|from|last|this|next|early|mid|late)\s*$"#)
    private static let calendarZhExp = try! NSRegularExpression(
        pattern: #"(?<!\d)(?:(\d{4})\s*年\s*)?(1[0-2]|0?[1-9]|十一|十二|[一二三四五六七八九十])\s*月(?:\s*(\d{1,2})\s*[日号號])?"#)
    private static let enWordNumExp = try! NSRegularExpression(
        pattern: #"(?i)\b(zero|a|an|one|once|first|two|twice|second|couple|both|three|thrice|third|four|fourth|five|fifth|six|sixth|seven|seventh|eight|eighth|nine|ninth|ten|tenth|eleven|eleventh|twelve|twelfth|dozen|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[-\s]+(?:one|two|three|four|five|six|seven|eight|nine))?|hundred|thousand|million|billion)\b"#)
    private static let negativeEnExp = try! NSRegularExpression(
        pattern: #"(?i)\b(?:not|no|never|without|cannot|neither|nor)\b|n['’]t\b"#)
    private static let negativeZhExp = try! NSRegularExpression(
        pattern: #"[不没沒无無未非别別否勿禁莫]|难以|拒绝|避免"#)
    private static let speechExp = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]"#)
    private static let hanExp = try! NSRegularExpression(pattern: #"\p{Han}"#)
    private static let englishProseExp = try! NSRegularExpression(pattern: #"\b[a-z]{2,}\s+[a-z]{2,}\b"#)
    private static let enUnitsExp = try! NSRegularExpression(
        pattern: #"(?i)\b(?:(?:a|per|each|every) (?:month|year|day|second|hour)|daily|monthly|yearly|annually|hourly|dollars?|euros?|milliseconds?|kilometers?|kilograms?)\b"#)
    private static let unitList = [
        "GB", "MB", "TB", "Gbps", "Mbps", "GHz", "MHz", "kWh",
        "毫秒", "公里", "公斤", "美元", "欧元", "每月", "每年", "每天", "每秒", "每小时",
    ]

    private static func hasMatch(_ exp: NSRegularExpression, _ s: String) -> Bool {
        let ns = s as NSString
        return exp.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) != nil
    }

    static func names(_ s: String) -> [String] {
        let ns = s as NSString
        return terms.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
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

    static func isChineseTarget(_ target: String) -> Bool {
        target.contains("中文") || target.contains("汉语") || target.contains("漢語")
            || target.hasPrefix("zh") || target.lowercased().contains("chinese")
    }

    static func carriesNumber(_ source: String) -> Bool { !facts(source).isEmpty }

    static func missingNegation(_ source: String, _ draft: String) -> Bool {
        hasMatch(negativeEnExp, source) && hasMatch(hanExp, draft) && !hasMatch(negativeZhExp, draft)
    }

    static func numberHints(_ source: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: facts(source), options: [.withoutEscapingSlashes])) ?? Data("[]".utf8)
        return data.string
    }

    private static func moveDecimalRight(_ raw: String, _ power: Int) -> String {
        guard power > 0 else { return raw }
        var sign = ""
        var digits = raw
        if digits.hasPrefix("+") || digits.hasPrefix("-") {
            sign = String(digits.removeFirst())
        }
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        let intPart = String(parts[0])
        var fracPart = parts.count > 1 ? String(parts[1]) : ""
        if fracPart.count < power {
            fracPart += String(repeating: "0", count: power - fracPart.count)
        }
        let idx = fracPart.index(fracPart.startIndex, offsetBy: power)
        var newInt = String((intPart + String(fracPart[..<idx])).drop { $0 == "0" })
        if newInt.isEmpty { newInt = "0" }
        var newFrac = String(fracPart[idx...])
        while newFrac.last == "0" { newFrac.removeLast() }
        if newInt == "0" && newFrac.isEmpty { return sign == "+" ? "+0" : "0" }
        return sign + newInt + (newFrac.isEmpty ? "" : "." + newFrac)
    }

    private static func scaleNumber(_ number: String, _ rawSuffix: String?, _ pctPrefix: Bool) -> String {
        let suffix = (rawSuffix ?? "").lowercased()
        let power: Int
        switch suffix {
        case "thousand": power = 3
        case "万", "萬": power = 4
        case "million": power = 6
        case "亿", "億": power = 8
        case "billion": power = 9
        default: power = 0
        }
        var value = power > 0 ? moveDecimalRight(number, power) : number
        if pctPrefix || suffix == "%" || suffix == "percent" { value += "%" }
        return value
    }

    private static func replaceDates(_ normalized: String) -> String {
        var s = normalized
        let ns = s as NSString
        for match in dateExp.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let cur = s as NSString
            let month = String(cur.substring(with: match.range(at: 1)).prefix(3)).lowercased()
            if let m = months.firstIndex(of: month), let d = Int(cur.substring(with: match.range(at: 2))) {
                s = cur.replacingCharacters(in: match.range, with: "\(m + 1)月\(d)日")
            }
        }
        return s
    }

    static func facts(_ text: String) -> [String] {
        let nsInput = text as NSString
        let hasDigit = text.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
            || asrThousandExp.firstMatch(in: text, range: NSRange(location: 0, length: nsInput.length)) != nil
        guard hasDigit else { return [] }
        let nfkc = text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "−", with: "-")
        let asrFixed = asrThousandExp.stringByReplacingMatches(
            in: nfkc, range: NSRange(location: 0, length: (nfkc as NSString).length), withTemplate: "1000")
        let s = replaceDates(asrFixed)
        let ns = s as NSString
        return numbersExp.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { match in
            let pct = match.range(at: 1).location != NSNotFound
            let rawNum = ns.substring(with: match.range(at: 2)).replacingOccurrences(of: ",", with: "")
            let suffix = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : nil
            return scaleNumber(rawNum, suffix, pct)
        }
    }

    private static func monthValue(_ s: String) -> Int {
        if s == "十一" { return 11 }
        if s == "十二" { return 12 }
        let chars = Array("一二三四五六七八九十")
        if s.count == 1, let c = s.first, let idx = chars.firstIndex(of: c) { return idx + 1 }
        return Int(s) ?? -1
    }

    private static func parseChineseInteger(_ s: String) -> Int64? {
        let digits = Array("零一二三四五六七八九")
        var total: Int64 = 0, section: Int64 = 0, current: Int64 = 0
        var seen = false
        for (i, c) in s.enumerated() {
            var d = digits.firstIndex(of: c) ?? -1
            if c == "〇" { d = 0 } else if c == "两" || c == "兩" { d = 2 }
            if d >= 0 {
                current = Int64(d)
                seen = true
                continue
            }
            var unit: Int64 = 0
            if c == "十" { unit = 10 }
            else if c == "百" { unit = 100 }
            else if c == "千" { unit = 1000 }
            else if c == "万" || c == "萬" {
                section = (section + (current == 0 && !seen ? 1 : current)) * 10000
                total += section
                section = 0
                current = 0
                seen = true
                continue
            } else if c == "亿" || c == "億" {
                section = (section + (current == 0 && !seen ? 1 : current)) * 100_000_000
                total += section
                section = 0
                current = 0
                seen = true
                continue
            }
            if unit > 0 {
                var mult = (current == 0 && (i == 0 || c == "十")) ? 1 : current
                if mult == 0 { mult = 1 }
                section += mult * unit
                current = 0
                seen = true
            }
        }
        return seen ? total + section + current : nil
    }

    private static func parseEnglishNumberWord(_ token: String) -> String? {
        let w = token.lowercased().trimmed
        if w.contains("-") || w.contains(" ") {
            let parts = w.split(whereSeparator: { $0 == "-" || $0.isWhitespace }).map(String.init)
            if parts.count == 2, let tens = parseEnglishNumberWord(parts[0]),
               let ones = parseEnglishNumberWord(parts[1]), let a = Int(tens), let b = Int(ones) {
                return String(a + b)
            }
        }
        switch w {
        case "zero": return "0"
        case "a", "an", "one", "once", "first": return "1"
        case "two", "twice", "second", "couple", "both": return "2"
        case "three", "thrice", "third": return "3"
        case "four", "fourth": return "4"
        case "five", "fifth": return "5"
        case "six", "sixth": return "6"
        case "seven", "seventh": return "7"
        case "eight", "eighth": return "8"
        case "nine", "ninth": return "9"
        case "ten", "tenth": return "10"
        case "eleven", "eleventh": return "11"
        case "twelve", "twelfth", "dozen": return "12"
        case "thirteen": return "13"
        case "fourteen": return "14"
        case "fifteen": return "15"
        case "sixteen": return "16"
        case "seventeen": return "17"
        case "eighteen": return "18"
        case "nineteen": return "19"
        case "twenty": return "20"
        case "thirty": return "30"
        case "forty": return "40"
        case "fifty": return "50"
        case "sixty": return "60"
        case "seventy": return "70"
        case "eighty": return "80"
        case "ninety": return "90"
        case "hundred": return "100"
        case "thousand": return "1000"
        case "million": return "1000000"
        case "billion": return "1000000000"
        default: return nil
        }
    }

    private static func englishWordNumbers(_ source: String) -> [String] {
        let ns = source as NSString
        return enWordNumExp.matches(in: source, range: NSRange(location: 0, length: ns.length)).compactMap {
            parseEnglishNumberWord(ns.substring(with: $0.range(at: 1)))
        }
    }

    private static func matchesWithChineseNumerals(_ enDigits: [String], _ enWords: [String], _ zhMixed: [String]) -> Bool {
        if enDigits == zhMixed { return true }
        if zhMixed.count < enDigits.count { return false }
        var allowedExtras = enWords
        var e = 0
        for z in zhMixed {
            if e < enDigits.count && z == enDigits[e] {
                e += 1
            } else if let pos = allowedExtras.firstIndex(of: z) {
                allowedExtras.remove(at: pos)
            } else {
                return false
            }
        }
        return e == enDigits.count
    }

    private static func numbersWithChinese(_ text: String, allowBareOne: Bool) -> [String] {
        let normalized = replaceDates(text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "−", with: "-"))
        let cleaned = zhNonNumericExp.stringByReplacingMatches(
            in: normalized, range: NSRange(location: 0, length: (normalized as NSString).length), withTemplate: " ")
        let ns = cleaned as NSString
        var values = [String]()
        for match in mixedNumbersExp.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)) {
            let pct = match.range(at: 1).location != NSNotFound
            if match.range(at: 2).location != NSNotFound {
                let rawNum = ns.substring(with: match.range(at: 2)).replacingOccurrences(of: ",", with: "")
                let suffix = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : nil
                values.append(scaleNumber(rawNum, suffix, pct))
            } else if match.range(at: 4).location != NSNotFound {
                let raw = ns.substring(with: match.range(at: 4))
                if !allowBareOne && raw == "一" && !pct { continue }
                if let parsed = parseChineseInteger(raw) {
                    values.append(String(parsed) + (pct ? "%" : ""))
                }
            }
        }
        return values
    }

    static func sameNumbers(_ source: String, _ draft: String?) -> Bool {
        guard let draft else { return facts(source).isEmpty }
        var remEn = source
        var remZh = draft
        if hasMatch(hanExp, draft) {
            let zhNorm = draft.precomposedStringWithCompatibilityMapping
            let nsEn = source as NSString
            let nsZh = zhNorm as NSString
            let enMatches = calendarEnExp.matches(in: source, range: NSRange(location: 0, length: nsEn.length))
            let zhMatches = calendarZhExp.matches(in: zhNorm, range: NSRange(location: 0, length: nsZh.length))
            var zhIdx = 0
            var enOut = "", zhOut = ""
            var enCursor = 0, zhCursor = 0
            var found = false
            for en in enMatches {
                let g1 = en.range(at: 1).location != NSNotFound ? nsEn.substring(with: en.range(at: 1)) : nil
                let g2 = nsEn.substring(with: en.range(at: 2))
                let g3 = en.range(at: 3).location != NSNotFound ? nsEn.substring(with: en.range(at: 3)) : nil
                let year = en.range(at: 4).location != NSNotFound ? nsEn.substring(with: en.range(at: 4)) : nil
                let day = g1 ?? g3
                if day == nil && year == nil {
                    let prefixStart = max(0, en.range.location - 22)
                    let prefix = nsEn.substring(with: NSRange(location: prefixStart, length: en.range.location - prefixStart))
                    if !hasMatch(calendarPrefixExp, prefix) { continue }
                }
                if g1 != nil && g3 != nil { return false }
                guard zhIdx < zhMatches.count else { return false }
                let zh = zhMatches[zhIdx]
                zhIdx += 1
                let month = (months.firstIndex(of: String(g2.prefix(3)).lowercased()) ?? -2) + 1
                let zhYear = zh.range(at: 1).location != NSNotFound ? nsZh.substring(with: zh.range(at: 1)) : nil
                let zhMonth = nsZh.substring(with: zh.range(at: 2))
                let zhDay = zh.range(at: 3).location != NSNotFound ? nsZh.substring(with: zh.range(at: 3)) : nil
                if month != monthValue(zhMonth) || (day.flatMap(Int.init) ?? -1) != (zhDay.flatMap(Int.init) ?? -1)
                    || (year.flatMap(Int.init) ?? -1) != (zhYear.flatMap(Int.init) ?? -1) {
                    return false
                }
                enOut += nsEn.substring(with: NSRange(location: enCursor, length: en.range.location - enCursor)) + " "
                enCursor = NSMaxRange(en.range)
                zhOut += nsZh.substring(with: NSRange(location: zhCursor, length: zh.range.location - zhCursor)) + " "
                zhCursor = NSMaxRange(zh.range)
                found = true
            }
            if found {
                if zhIdx < zhMatches.count { return false }
                remEn = enOut + nsEn.substring(from: enCursor)
                remZh = zhOut + nsZh.substring(from: zhCursor)
            }
        }
        let enNums = facts(remEn), zhNums = facts(remZh)
        if enNums == zhNums { return true }
        if !enNums.isEmpty && zhNums.count < enNums.count && hasMatch(hanExp, remZh) {
            let enWords = englishWordNumbers(remEn)
            return matchesWithChineseNumerals(enNums, enWords, numbersWithChinese(remZh, allowBareOne: false))
                || ((enNums.contains("1") || enWords.contains("1"))
                    && matchesWithChineseNumerals(enNums, enWords, numbersWithChinese(remZh, allowBareOne: true)))
        }
        return false
    }

    private static func units(_ s: String) -> String {
        var s = s
        for (a, b) in [
            ("每个月", "每月"), ("每個月", "每月"), ("吉字节", "GB"), ("千米", "公里"), ("千克", "公斤"),
            ("$", "美元"), ("美金", "美元"), ("每日", "每天"), ("€", "欧元"),
        ] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s
    }

    private static func sourceUnits(_ text: String) -> String {
        let ns = text as NSString
        var out = units(text)
        for m in enUnitsExp.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let value = ns.substring(with: m.range).lowercased()
            if value.hasPrefix("dollar") { out += "美元" }
            else if value.hasPrefix("euro") { out += "欧元" }
            else if value.hasPrefix("millisecond") { out += "毫秒" }
            else if value.hasPrefix("kilometer") { out += "公里" }
            else if value.hasPrefix("kilogram") { out += "公斤" }
            else if value.contains("month") { out += "每月" }
            else if value.contains("year") || value == "annually" { out += "每年" }
            else if value.contains("day") || value == "daily" { out += "每天" }
            else if value.contains("hour") { out += "每小时" }
            else if value.hasSuffix("second") { out += "每秒" }
        }
        return out
    }

    static func check(_ cue: Cue, draft: String?, response: String?, targetLanguage: String = "简体中文") -> Check {
        guard let draft, let response, !response.contains("\n"), !response.contains("\r") else {
            return Check(text: nil, reason: "format")
        }
        var candidate = response == "=" ? draft : response
        if let cutIdx = candidate.firstIndex(of: "|") {
            guard let cut = cue.cut, cutIdx == candidate.lastIndex(of: "|") else {
                return Check(text: nil, reason: "split")
            }
            let a = String(candidate[..<cutIdx]).trimmed
            let b = String(candidate[candidate.index(after: cutIdx)...]).trimmed
            guard hasMatch(speechExp, a), hasMatch(speechExp, b), a != b else {
                return Check(text: nil, reason: "split_text")
            }
            guard CaptionQuantities.compatible(cut.left, a), CaptionQuantities.compatible(cut.right, b) else {
                return Check(text: nil, reason: "split_numbers")
            }
            candidate = a + "|" + b
        }
        let plain = candidate.replacingOccurrences(of: "|", with: "")
        guard hasMatch(speechExp, plain), plain.utf16.count <= max(48, draft.utf16.count * 2) else {
            return Check(text: nil, reason: "length")
        }
        guard CaptionQuantities.compatible(cue.text, plain) else {
            return Check(text: nil, reason: "numbers")
        }
        if hasMatch(negativeEnExp, cue.text), hasMatch(negativeZhExp, draft), !hasMatch(negativeZhExp, plain) {
            return Check(text: nil, reason: "negation")
        }
        let srcUnits = sourceUnits(cue.text), translated = units(plain), original = units(draft)
        if !sameNumbers(cue.text, draft) {
            let lower = cue.text.lowercased()
            if (lower.contains(" a month") || lower.contains(" per month")),
               !(translated.contains("月") || translated.lowercased().contains("month")) {
                return Check(text: nil, reason: "unit")
            }
            if lower.contains(" seconds"), !(translated.contains("秒") || translated.lowercased().contains("sec")) {
                return Check(text: nil, reason: "unit")
            }
        }
        for unit in unitList where srcUnits.contains(unit) && (original.contains(unit) || cue.text.contains(unit))
            && !translated.contains(unit) {
            return Check(text: nil, reason: "unit")
        }
        if isChineseTarget(targetLanguage), hasMatch(hanExp, draft), !hasMatch(hanExp, candidate),
           hasMatch(englishProseExp, candidate) {
            return Check(text: nil, reason: "language")
        }
        return Check(text: candidate, reason: "ok")
    }

    static func valid(_ source: String, _ draft: String, _ candidate: String, chinese: Bool) -> Bool {
        check(Cue(0, 2000, source), draft: draft, response: candidate,
              targetLanguage: chinese ? "简体中文" : "English").text != nil
    }
}
