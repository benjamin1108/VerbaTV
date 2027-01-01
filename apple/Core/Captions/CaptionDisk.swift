import Foundation

struct Journal {
    let url: URL
    let keys: [String]
    let cues: [Cue]
    let review: Bool
    init(_ video: String, _ track: String, _ profile: Profile, _ cues: [Cue], review: Bool) {
        let values = [
            profile.owner, video, track + (review ? "/global-v3" : "/draft-v3"), profile.provider.base, profile.model,
            profile.language,
        ]
        let id = values.map { "\($0.utf8.count):\($0)" }.joined().digest
        url = Store.cache("ai-captions").appendingPathComponent(id + ".cues")
        self.cues = cues
        self.review = review
        keys = cues.enumerated().map { i, c in
            "\(i):\(c.start):\(c.finish):\(c.end):\(c.boundary):\(c.estimated):\(c.cut?.at ?? -1):\(c.text)".digest
        }
    }
}

/// 0.3.14 draft cache journal (`context-draft-v5` / `context-draft-v4`).
/// Independent of `reviewEnabled`, so toggling global review never invalidates translated drafts.
struct DraftJournal {
    let url: URL
    let keys: [String]
    let cues: [Cue]

    init(_ video: String, _ track: String, _ profile: Profile, _ cues: [Cue], directory: URL? = nil) {
        let format = cues.count > DraftSequence.checklistSize ? "context-draft-v5" : "context-draft-v4"
        let headerValues = [
            format, profile.owner, video, track, profile.provider.base, profile.model, profile.language,
            CaptionPrompts.instructions(profile.language, anchored: true),
            CaptionPrompts.instructions(profile.language, anchored: false),
            CaptionPrompts.recovery(profile.language),
            CaptionPrompts.fragment(profile.language),
        ]
        let id = Self.hashValues(headerValues)
        let folder = directory ?? Store.cache("ai-captions")
        self.url = folder.appendingPathComponent(id + ".cues")
        self.cues = cues
        self.keys = cues.indices.map { i in
            var parts = [String(i)]
            for j in max(0, i - 1)...min(cues.count - 1, i + 1) {
                parts.append(cues[j].boundary ? "boundary" : "continuation")
                parts.append(cues[j].text)
            }
            return Self.hashValues(parts)
        }
    }

    static func hashValues(_ values: [String]) -> String {
        values.map { "\($0.utf8.count):\($0)" }.joined(separator: "|").digest
    }
}

/// 0.3.14 whole-track sparse review store (`caption-delta-v5`).
struct PatchStore {
    let url: URL
    let plan: CaptionPatch

    init(_ video: String, _ track: String, _ profile: Profile, plan: CaptionPatch, directory: URL? = nil) {
        self.plan = plan
        let key = CaptionJSON.array([
            "caption-delta-v5", CaptionChoices.policy, CaptionLinks.confirm,
            profile.owner, video, track, profile.provider.base, profile.model, profile.language, plan.identity,
        ])
        let folder = directory ?? Store.cache("ai-captions")
        self.url = folder.appendingPathComponent(CaptionPatch.digest(key) + ".cues")
    }
}

actor CaptionDisk {
    static let shared = CaptionDisk()
    private let fileLimit = 8 * 1024 * 1024
    private let directoryLimit = 32 * 1024 * 1024

    private func files(_ directory: URL) -> [URL] {
        let urls =
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.sorted { modified($0) > modified($1) }
    }
    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
    private func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    private func pruneDirectory(_ folder: URL, keeping current: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let all = files(folder).filter { $0.pathExtension == "cues" }
        var total = all.reduce(0) { $0 + size($1) }
        let cap = directoryLimit - fileLimit
        guard total > cap else { return }
        for url in all.reversed() where url != current {
            let len = size(url)
            if (try? FileManager.default.removeItem(at: url)) != nil {
                total -= len
            }
            if total <= cap { break }
        }
    }

    func pruneIssues(keep: Int = 32) {
        for (i, url) in files(Store.cache("caption-diagnostics")).enumerated() {
            if i >= keep || modified(url).timeIntervalSinceNow < -48 * 3600 {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func issueRecord(_ p: Profile, stage: String, status: Int, reason: String, elapsed: Int) {
        pruneIssues(keep: 31)
        let now = Date()
        let id = UUID().uuidString
        let url = Store.cache("caption-diagnostics").appendingPathComponent(
            "issue-\(Int(now.timeIntervalSince1970))-\(id).json")
        func masked(_ value: String) -> String {
            p.key.isEmpty ? value : value.replacingOccurrences(of: p.key, with: "[redacted]")
        }
        let log: JSON = [
            "id": id, "time": now.timeIntervalSince1970, "stage": stage,
            "provider": p.provider.rawValue, "model": masked(p.model), "elapsedMs": elapsed,
            "reason": masked(reason), "status": status,
        ]
        try? log.data().write(to: url, options: .atomic)
    }

    func issue(
        _ p: Profile, batch: TranslationBatch, request: Data, reply: Data, status: Int, reason: String, elapsed: Int
    ) {
        pruneIssues(keep: 31)
        let now = Date()
        let id = UUID().uuidString
        let url = Store.cache("caption-diagnostics").appendingPathComponent(
            "issue-\(Int(now.timeIntervalSince1970))-\(id).json")
        func masked(_ value: String) -> String {
            p.key.isEmpty ? value : value.replacingOccurrences(of: p.key, with: "[redacted]")
        }
        var log: JSON = [
            "id": id, "time": now.timeIntervalSince1970, "stage": batch.review ? "review" : "preview",
            "provider": p.provider.rawValue, "model": masked(p.model), "elapsedMs": elapsed, "reason": reason,
            "status": status, "source": batch.source.map(masked), "request": masked(request.string),
            "responseTruncated": reply.count >= 128 * 1024,
        ]
        if reply.isEmpty { log["response"] = NSNull() } else { log["response"] = masked(reply.string) }
        try? log.data().write(to: url, options: .atomic)
    }

    // MARK: - 0.3.14 DraftJournal & PatchStore

    func openDrafts(_ video: String, _ kind: String, _ p: Profile, _ cues: [Cue],
                    directory: URL? = nil) -> (DraftJournal, [String?]) {
        let journal = DraftJournal(video, kind, p, cues, directory: directory)
        let folder = journal.url.deletingLastPathComponent()
        pruneDirectory(folder, keeping: journal.url)
        var saved = [String?](repeating: nil, count: cues.count)
        guard size(journal.url) <= fileLimit, let data = try? Data(contentsOf: journal.url) else {
            return (journal, saved)
        }
        var lookup = [String: [Int]]()
        for (i, key) in journal.keys.enumerated() {
            lookup[key, default: []].append(i)
        }
        for line in data.split(separator: 10) where !line.isEmpty {
            guard let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [Any],
                  row.count == 3, let key = row[0] as? String,
                  let start = (row[1] as? Int) ?? (row[1] as? NSNumber)?.intValue, start >= 0,
                  let text = row[2] as? String,
                  text.utf16.count <= CaptionService.maxCueChars * 3,
                  Speech.hasTranslation(text),
                  let positions = lookup[key] else { continue }
            var lo = 0, hi = positions.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if cues[positions[mid]].start < start { lo = mid + 1 } else { hi = mid }
            }
            var best = 1201
            var found = -1
            let fromPos = max(0, lo - 1), toPos = min(lo, positions.count - 1)
            if fromPos <= toPos {
                for pos in fromPos...toPos {
                    let i = positions[pos]
                    let delta = abs(cues[i].start - start)
                    if delta < best { best = delta; found = i }
                }
            }
            if found >= 0 { saved[found] = text }
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: journal.url.path)
        return (journal, saved)
    }

    func appendDraft(_ journal: DraftJournal, index: Int, translated: String) {
        appendDrafts(journal, entries: [(index, translated)])
    }

    func appendDrafts(_ journal: DraftJournal, entries: [(Int, String)]) {
        var combined = ""
        for (index, translated) in entries {
            guard index >= 0, index < journal.cues.count, Speech.hasTranslation(translated) else { continue }
            combined += CaptionJSON.array([journal.keys[index], journal.cues[index].start, translated]) + "\n"
        }
        guard !combined.isEmpty else { return }
        let bytes = Data(combined.utf8)
        guard size(journal.url) + bytes.count <= fileLimit else { return }
        if !FileManager.default.fileExists(atPath: journal.url.path) {
            try? bytes.write(to: journal.url, options: .atomic)
        } else if let file = try? FileHandle(forWritingTo: journal.url) {
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: bytes)
        }
    }

    func loadPatch(_ store: PatchStore) -> CaptionPatch.Result? {
        let len = size(store.url)
        guard len >= 66, len <= CaptionPatch.maxOutput * 4 + 65,
              let data = try? Data(contentsOf: store.url) else { return nil }
        let wire = data.string
        guard wire.utf8.count >= 66 else { return nil }
        let nlIndex = wire.index(wire.startIndex, offsetBy: 64, limitedBy: wire.endIndex)
        guard let nlIndex, nlIndex < wire.endIndex, wire[nlIndex] == "\n" else { return nil }
        let checksum = String(wire[..<nlIndex])
        let doc = String(wire[wire.index(after: nlIndex)...])
        guard checksum == CaptionPatch.digest(doc),
              let result = try? store.plan.validate(doc) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: store.url.path)
        return result
    }

    @discardableResult
    func savePatch(_ store: PatchStore, result: CaptionPatch.Result) -> Bool {
        let folder = store.url.deletingLastPathComponent()
        pruneDirectory(folder, keeping: store.url)
        let payload = CaptionPatch.digest(result.document) + "\n" + result.document
        let temp = folder.appendingPathComponent("caption-review-\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try Data(payload.utf8).write(to: temp, options: .atomic)
            if FileManager.default.fileExists(atPath: store.url.path) {
                _ = try FileManager.default.replaceItemAt(store.url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: store.url)
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Legacy grouped journal API (retained for unit checks)

    private struct Record: Codable {
        let keys: [String]
        let start: Int
        let text: String
        let drafts: [String]
        let local: Bool
    }
    func open(_ video: String, _ kind: String, _ p: Profile, _ cues: [Cue], review: Bool, drafts: [Phrase?] = []) -> (Journal, [Phrase?]) {
        let journal = Journal(video, kind, p, cues, review: review)
        let folder = journal.url.deletingLastPathComponent()
        var total = 0
        for url in files(folder) where url != journal.url {
            total += size(url)
            if total > 24 * 1024 * 1024 { try? FileManager.default.removeItem(at: url) }
        }
        var result = [Phrase?](repeating: nil, count: cues.count)
        guard size(journal.url) <= fileLimit, let data = try? Data(contentsOf: journal.url) else {
            return (journal, result)
        }
        let indices = Dictionary(uniqueKeysWithValues: journal.keys.enumerated().map { ($1, $0) })
        let decoder = JSONDecoder()
        for line in data.split(separator: 10) {
            guard let row = try? decoder.decode(Record.self, from: Data(line)), let key = row.keys.first,
                  row.start >= 0, !row.text.trimmed.isEmpty, row.text.utf16.count <= 12000,
                  let i = indices[key]
            else { continue }
            let n = row.keys.count
            guard n <= cues.count - i, cues[i].start == row.start,
                  n == 1 || (review && CaptionRhythm.canMerge(cues, i, i + n - 1)) else { continue }
            let range = i..<(i + n)
            guard Array(journal.keys[range]) == row.keys,
                  !review || (drafts.count >= i + n && row.drafts.count == n
                      && row.drafts == drafts[range].compactMap({ $0?.text.digest })) else { continue }
            for id in range where result[id] != nil {
                var old = id
                while old > 0 && result[old]?.width == 0 { old -= 1 }
                for j in old..<(old + (result[old]?.width ?? 1)) { result[j] = nil }
            }
            for offset in 0..<n {
                result[i + offset] = Phrase(text: row.text, width: offset == 0 ? n : 0, local: row.local)
            }
        }
        return (journal, result)
    }

    func append(_ journal: Journal, first: Int, phrases: [Phrase?], drafts: [Phrase?] = []) {
        var bytes = Data()
        for (offset, entry) in phrases.enumerated() {
            guard let entry, entry.width > 0 else { continue }
            let index = first + offset
            guard index >= 0, entry.width <= journal.keys.count - index else { continue }
            let range = index..<(index + entry.width)
            if journal.review && (range.upperBound > drafts.count || drafts[range].contains(nil)) { continue }
            let row = Record(
                keys: Array(journal.keys[index..<(index + entry.width)]), start: journal.cues[index].start,
                text: entry.text, drafts: journal.review ? drafts[range].compactMap { $0?.text.digest } : [],
                local: entry.local)
            guard let data = try? JSONEncoder().encode(row) else { continue }
            bytes.append(data)
            bytes.append(10)
        }
        guard !bytes.isEmpty else { return }
        if size(journal.url) + bytes.count > fileLimit || !FileManager.default.fileExists(atPath: journal.url.path) {
            try? bytes.write(to: journal.url, options: .atomic)
        } else if let file = try? FileHandle(forWritingTo: journal.url) {
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: bytes)
        }
    }
}
