import Foundation

/// Only reuse recommendations YouTube already returned during normal playback.
/// Index by the seed video so removing history also removes its suggestions.
struct ViewingSuggestions: Codable {
    private struct Entry: Codable {
        let seed: String
        let received: Date
        let clips: [Clip]
    }
    private var entries = [Entry]()

    mutating func remember(_ clips: [Clip], after seed: String, now: Date = Date()) {
        var seen = Set([seed])
        let videos = clips.filter { $0.hasVideoID && seen.insert($0.id).inserted }
        guard !videos.isEmpty else { return }
        forget(seed)
        entries.insert(Entry(seed: seed, received: now, clips: Array(videos.prefix(16))), at: 0)
        entries = Array(entries.prefix(4))
    }

    mutating func forget(_ video: String) {
        entries.removeAll { $0.seed == video }
    }

    func shelf(history: [Clip], excluding: Set<String>, blocked: Set<String>, now: Date = Date()) -> Shelf? {
        let watched = Set(history.map(\.id))
        var seen = excluding.union(watched)
        let groups = entries.filter { entry in
            watched.contains(entry.seed) && now.timeIntervalSince(entry.received) < 3 * 86_400 &&
            history.contains { $0.id == entry.seed && !blocked.contains($0.channelID) }
        }
        var clips = [Clip]()
        for index in 0..<16 {
            for entry in groups where entry.clips.indices.contains(index) {
                let clip = entry.clips[index]
                if !blocked.contains(clip.channelID), seen.insert(clip.id).inserted { clips.append(clip) }
            }
        }
        guard !clips.isEmpty else { return nil }
        return Shelf(id: "viewing-suggestions", title: "根据最近观看推荐", items: Array(clips.prefix(24)))
    }
}

enum PlaybackOrder {
    static func next(after current: String?, queue: [Clip], list: [Clip], related: [Clip],
                     blocked: Set<String>, autoplay: Bool = true) -> Clip? {
        func allowed(_ clip: Clip) -> Bool {
            clip.hasVideoID && clip.id != current && !blocked.contains(clip.channelID)
        }
        if let selected = queue.first(where: allowed) { return selected }
        guard autoplay else { return nil }
        var seen = Set<String>()
        let ordered = list.filter { $0.hasVideoID && seen.insert($0.id).inserted }
        if let index = ordered.firstIndex(where: { $0.id == current }),
           let selected = ordered.dropFirst(index + 1).first(where: allowed) { return selected }
        return related.first(where: allowed)
    }
}
