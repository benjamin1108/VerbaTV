import Foundation

/// A two-column draft gives us the order of requested IDs but no source anchor.
/// Blank slots and omitted IDs are different failures. Only unresolved IDs remain missing.
final class DraftSequence {
    static let checklistSize = 12
    private static let lookBehind = 2
    private static let numberExp = try! NSRegularExpression(pattern: #"[0-9]+(?:[.,][0-9]+)*"#)
    private static let slotExp = try! NSRegularExpression(pattern: #"^\[\s*(0|[1-9][0-9]{0,7})\s*[,\]]"#)

    private struct Entry {
        let id: Int
        let text: String
    }

    private let cues: [Cue]
    private var unseen: IndexSet
    private(set) var missing: IndexSet
    private let sink: (Int, String) throws -> Void
    var preview: ((Int, String) throws -> Void)?
    private var pending = [Entry]()
    private var provisional = [Entry]()
    private var landmarks = IndexSet()
    private var fromFirst = false
    private var last = -1
    private let first: Int
    private var next: Int
    private var shifted = false
    private var started = false
    private(set) var needsChecklist = false

    init(cues: [Cue], missing: IndexSet, first: Int, sink: @escaping (Int, String) throws -> Void) {
        self.cues = cues
        self.missing = missing
        self.unseen = missing
        self.first = first
        self.next = first
        self.sink = sink
        var owners = [String: Int]()
        for i in missing {
            let n = Self.numbers(cues[i].text)
            if !n.isEmpty { owners[n] = owners[n] != nil ? -1 : i }
        }
        for id in owners.values where id >= 0 { landmarks.insert(id) }
    }

    private static func numbers(_ s: String) -> String {
        let ns = s as NSString
        var key = ""
        for m in numberExp.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            key += "/" + ns.substring(with: m.range)
        }
        return key
    }

    private func publish(_ e: Entry) throws {
        try sink(e.id, e.text)
        missing.remove(e.id)
    }

    private func confirm() throws {
        while !provisional.isEmpty {
            let e = provisional.removeFirst()
            try publish(e)
        }
    }

    private func emit(_ e: Entry) throws {
        if landmarks.contains(e.id) && Self.numbers(e.text) == Self.numbers(cues[e.id].text) {
            try confirm()
            try publish(e)
        } else {
            provisional.append(e)
            try preview?(e.id, e.text)
        }
    }

    private func flush() throws {
        while !pending.isEmpty {
            let e = pending.removeFirst()
            try emit(e)
        }
    }

    static func continuation(_ cues: [Cue], _ left: Int, _ right: Int) -> Bool {
        guard right == left + 1, left >= 0, right < cues.count else { return false }
        let a = cues[left], b = cues[right]
        let gap = b.start - a.finish
        return gap >= 0 && gap <= CaptionRhythm.bridgeMs && !b.boundary
            && !Speech.speaker(b.text) && !Speech.endsSentence(a.text)
    }

    private func gap(_ id: Int) throws {
        needsChecklist = true
        if let tail = pending.last, Self.continuation(cues, tail.id, id) {
            pending.removeAll()
        } else {
            try flush()
        }
    }

    func broken(_ row: String) throws {
        let ns = row as NSString
        if let hit = Self.slotExp.firstMatch(in: row, range: NSRange(location: 0, length: ns.length)),
           let id = Int(ns.substring(with: hit.range(at: 1))) {
            try accept(id: id, text: "", anchored: false)
        }
    }

    func accept(id: Int, text: String, anchored: Bool) throws {
        guard unseen.contains(id) else { return }
        if !started {
            fromFirst = id == next
            if !fromFirst { needsChecklist = true }
            next = id
            started = true
        }
        if id != next && !shifted {
            try gap(next)
            shifted = true
        }
        last = id
        unseen.remove(id)
        if id == next {
            next = unseen.integerGreaterThan(id) ?? unseen.first ?? -1
        }
        if !Speech.hasTranslation(text) {
            try gap(id)
            needsChecklist = true
        } else if shifted && !anchored {
            needsChecklist = true
        } else {
            if let tail = pending.last, !Self.continuation(cues, tail.id, id) {
                try flush()
            }
            let entry = Entry(id: id, text: text)
            let ahead = cues[id].start - cues[first].start
            if anchored || id == first || (ahead >= 0 && ahead < 3000) {
                try flush()
                try confirm()
                try publish(entry)
            } else {
                if pending.count == Self.lookBehind {
                    let head = pending.removeFirst()
                    try emit(head)
                }
                pending.append(entry)
            }
        }
    }

    func finish(complete: Bool) throws {
        let earlyEnd = complete && next >= 0 && !shifted
        if earlyEnd { try gap(next) }
        try flush()
        if earlyEnd && fromFirst && next > last && last >= 0 {
            if !provisional.isEmpty { needsChecklist = true }
            provisional.removeAll()
        } else {
            try confirm()
        }
    }
}

/// Only for a recovery checklist. Keep at most twelve translations provisional
/// until their anchors and boundaries can be checked together.
final class DraftRepair {
    private static let shortHanExp = try! NSRegularExpression(pattern: #"^\p{Han}{4}$"#)
    private static let punctExp = try! NSRegularExpression(pattern: #"[^\p{L}\p{N}]"#)

    private let cues: [Cue]
    private let requested: IndexSet
    private let start: Int
    private var rows: [String?]

    init(cues: [Cue], targets: IndexSet) throws {
        guard let first = targets.first, let last = targets.last,
              last - first + 1 <= DraftSequence.checklistSize else {
            throw VerbaError("Recovery window")
        }
        self.cues = cues
        self.requested = targets
        self.start = first
        self.rows = Array(repeating: nil, count: last - first + 1)
    }

    func add(id: Int, text: String) {
        if requested.contains(id), rows[id - start] == nil {
            rows[id - start] = text
        }
    }

    private static func normalize(_ s: String) -> String {
        let lower = s.lowercased()
        return punctExp.stringByReplacingMatches(
            in: lower, range: NSRange(location: 0, length: (lower as NSString).length), withTemplate: "")
    }

    static func sharesPhrase(_ left: String, _ right: String) -> Bool {
        let a = normalize(left), b = normalize(right)
        let nsA = a as NSString, nsB = b as NSString
        let n = min(nsA.length, nsB.length)
        if n < 3 { return false }
        if a.contains(b) || b.contains(a) { return true }
        for k in stride(from: min(48, n), through: 4, by: -1) {
            if nsA.substring(from: nsA.length - k) == nsB.substring(to: k) { return true }
        }
        if n == 4 {
            let phrase = nsA.length == 4 ? a : b
            let other = nsA.length == 4 ? b : a
            let nsPhrase = phrase as NSString
            if shortHanExp.firstMatch(in: phrase, range: NSRange(location: 0, length: nsPhrase.length)) != nil {
                return other.contains(nsPhrase.substring(to: 3)) || other.contains(nsPhrase.substring(from: 1))
            }
        }
        return false
    }

    func publish(sink: (Int, String) throws -> Void) throws -> IndexSet {
        var separate = IndexSet()
        for i in 0..<rows.count {
            let id = start + i
            guard requested.contains(id) else { continue }
            if rows[i] == nil {
                separate.insert(id)
                var k = i - 1
                while k >= 0 && k >= i - 2, rows[k] != nil {
                    if !DraftSequence.continuation(cues, start + k, start + k + 1) { break }
                    separate.insert(start + k)
                    k -= 1
                }
            } else if i > 0, let prev = rows[i - 1], let cur = rows[i],
                      DraftSequence.continuation(cues, id - 1, id),
                      Self.sharesPhrase(prev, cur),
                      !Self.sharesPhrase(cues[id - 1].text, cues[id].text) {
                separate.insert(id - 1)
                separate.insert(id)
            }
        }
        for i in 0..<rows.count {
            guard let text = rows[i] else { continue }
            if !separate.contains(start + i) {
                try sink(start + i, text)
            }
        }
        return separate
    }
}
