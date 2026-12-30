import Foundation

// A cursor belongs to one shelf and one provider. In particular the OAuth
// collection token must never be sent to the anonymous browse/search endpoint.
enum FeedCursor: Hashable {
    case collection(String)
    case browse(String, tv: Bool)
    case search(String, filter: VideoFilter)
    case subscriptions(String)
    case uploads(channels: [String], nextPage: String?)
    case popular(String)
}

enum VideoFilter: Hashable { case all, video, shorts, live }

extension Clip {
    var hasVideoID: Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

extension Feed {
    func paged(_ makeCursor: (String) -> FeedCursor, emptyID: String = "next-page", title: String = "") -> Feed {
        var result = self
        for index in result.shelves.indices {
            if let value = shelfTokens[result.shelves[index].id] {
                result.shelves[index].next = makeCursor(value)
            }
        }
        if let token, !token.isEmpty {
            let cursor = makeCursor(token)
            result.continuation = cursor
            guard !result.shelves.contains(where: { $0.next == cursor }) else { return result }
            if result.shelves.isEmpty || result.shelves.last?.next != nil {
                result.shelves.append(Shelf(id: emptyID, title: title, items: []))
            }
            if let last = result.shelves.indices.last { result.shelves[last].next = result.continuation }
        }
        return result
    }

    func videos(omitting blocked: Set<String> = []) -> Feed {
        var output = self
        var unique = Set<String>()
        output.shelves = shelves.compactMap { shelf in
            var row = shelf
            row.items = shelf.items.filter {
                $0.hasVideoID && !blocked.contains($0.channelID) && unique.insert($0.id).inserted
            }
            return row.items.isEmpty && row.next == nil ? nil : row
        }
        return output
    }
}

struct ShelfPager {
    private var visited = [String: Set<FeedCursor>]()

    // An endpoint can return overlapping pages, or pages filled entirely with
    // unavailable videos. Do not discard a different token just because of that.
    mutating func append(_ result: Feed, after cursor: FeedCursor, to target: String,
                         in shelves: inout [Shelf], blocked: Set<String> = []) -> Int {
        guard let index = shelves.firstIndex(where: { $0.id == target && $0.next == cursor }) else { return 0 }
        visited[target, default: []].insert(cursor)
        var seen = Set(shelves.filter { $0.id != "recent-local" }.flatMap { $0.items.map(\.id) })
        let extra = result.items.filter { seen.insert($0.id).inserted }
        shelves[index].items += extra
        let next = result.continuation ?? result.shelves.compactMap(\.next).last
        shelves[index].next = next.flatMap { visited[target]?.contains($0) == true ? nil : $0 }
        return extra.filter { !blocked.contains($0.channelID) }.count
    }
}
