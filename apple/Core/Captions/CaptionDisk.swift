import Foundation

struct Journal {
    let url: URL
    let keys: [String]
    let cues: [Cue]
    init(_ video: String, _ track: String, _ profile: Profile, _ cues: [Cue], review: Bool) {
        let values = [
            profile.owner, video, track + (review ? "/proof-v2" : ""), profile.provider.base, profile.model,
            profile.language,
        ]
        let id = values.map { "\($0.utf8.count):\($0)" }.joined().digest
        url = Store.cache("ai-captions").appendingPathComponent(id + ".cues")
        self.cues = cues
        keys = cues.map { $0.text.digest }
    }
}

actor CaptionDisk {
    static let shared = CaptionDisk()
    private let fileLimit = 8 * 1024 * 1024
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

    func pruneIssues(keep: Int = 32) {
        for (i, url) in files(Store.cache("caption-diagnostics")).enumerated() {
            if i >= keep || modified(url).timeIntervalSinceNow < -48 * 3600 {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
    func issue(
        _ p: Profile, batch: TranslationBatch, request: Data, reply: Data, status: Int, reason: String, elapsed: Int
    ) {
        pruneIssues(keep: 31)
        let now = Date()
        let id = UUID().uuidString
        let url = Store.cache("caption-diagnostics").appendingPathComponent(
            "issue-\(Int(now.timeIntervalSince1970))-\(id).json")
        func masked(_ value: String) -> String { value.replacingOccurrences(of: p.key, with: "[redacted]") }
        var log: JSON = [
            "id": id, "time": now.timeIntervalSince1970, "stage": batch.review ? "review" : "preview",
            "provider": p.provider.rawValue, "model": masked(p.model), "elapsedMs": elapsed, "reason": reason,
            "status": status, "source": batch.source.map(masked), "request": masked(request.string),
            "responseTruncated": reply.count >= 128 * 1024,
        ]
        if reply.isEmpty { log["response"] = NSNull() } else { log["response"] = masked(reply.string) }
        try? log.data().write(to: url, options: .atomic)
    }

    private struct Record: Codable {
        let keys: [String]
        let start: Int
        let text: String
    }
    func open(_ video: String, _ kind: String, _ p: Profile, _ cues: [Cue], review: Bool) -> (Journal, [Phrase?]) {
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
        let indices = Dictionary(grouping: journal.keys.indices, by: { journal.keys[$0] })
        let decoder = JSONDecoder()
        for line in data.split(separator: 10) {
            guard let row = try? decoder.decode(Record.self, from: Data(line)), let key = row.keys.first,
                row.start >= 0, !row.text.trimmed.isEmpty, row.text.utf16.count <= 12000,
                let options = indices[key]
            else { continue }
            var lo = 0
            var hi = options.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if cues[options[mid]].start < row.start { lo = mid + 1 } else { hi = mid }
            }
            let nearest = options[max(0, lo - 1)..<min(lo + 1, options.count)].min {
                abs(cues[$0].start - row.start) < abs(cues[$1].start - row.start)
            }
            guard let i = nearest, abs(cues[i].start - row.start) <= 1200 else { continue }
            let n = row.keys.count
            guard n == 1 || Speech.joinable(cues, i, i + n - 1),
                Array(journal.keys[i..<(i + n)]) == row.keys,
                (i..<(i + n)).allSatisfy({ (result[$0]?.width ?? 1) == 1 })
            else { continue }
            for offset in 0..<n { result[i + offset] = Phrase(text: row.text, width: offset == 0 ? n : 0) }
        }
        return (journal, result)
    }
    func append(_ journal: Journal, first: Int, phrases: [Phrase?]) {
        var bytes = Data()
        for (offset, entry) in phrases.enumerated() {
            guard let entry, entry.width > 0 else { continue }
            let index = first + offset
            let row = Record(
                keys: Array(journal.keys[index..<(index + entry.width)]), start: journal.cues[index].start,
                text: entry.text)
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
