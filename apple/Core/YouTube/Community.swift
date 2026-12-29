import Foundation

enum DeArrow {
    static func apply(_ input: Feed) async -> Feed {
        var output = input
        let ids = Set(input.items.filter { !$0.id.contains(":") }.map(\.id))
        guard !ids.isEmpty else { return output }
        let groups = Dictionary(grouping: ids, by: { String($0.digest.prefix(4)) })
        // Use hash prefixes so the third party need not receive a list of exact video IDs.
        let names = await withTaskGroup(of: [String: String].self, returning: [String: String].self) { group in
            var aggregate = [String: String]()
            for (i, entry) in groups.enumerated() {
                if i >= 4, let result = await group.next() { aggregate.merge(result) { $1 } }
                if Task.isCancelled { break }
                group.addTask {
                    var result = [String: String]()
                    let path = "https://sponsor.ajay.app/api/branding/" + entry.key
                    guard var req = try? Transport.request(path) else { return result }
                    req.timeoutInterval = 4
                    guard let root = try? await Transport.fetch(req).json else { return result }
                    for id in entry.value {
                        if let name = root.object(id).rows("titles").first(where: {
                            $0.num("votes") >= 0 && $0["original"] as? Bool != true
                        })?.str("title"),
                            !name.isEmpty
                        {
                            result[id] = name
                        }
                    }
                    return result
                }
            }
            for await result in group { aggregate.merge(result) { $1 } }
            return aggregate
        }
        for i in output.shelves.indices {
            for j in output.shelves[i].items.indices {
                let clip = output.shelves[i].items[j]
                if let name = names[clip.id] {
                    output.shelves[i].items[j].originalTitle = clip.title
                    output.shelves[i].items[j].title = name
                }
            }
        }
        return output
    }
}

struct SponsorSegment: Equatable {
    let start: Double
    let end: Double
    static func fetch(_ id: String) async -> [SponsorSegment] {
        let path = "https://sponsor.ajay.app/api/skipSegments/\(id.digest.prefix(4))?category=sponsor"
        guard let raw = try? await Transport.fetch(Transport.request(path)),
            let rows = try? JSONSerialization.jsonObject(with: raw) as? [JSON],
            let content = rows.first(where: { $0.str("videoID") == id })
        else { return [] }
        var result = [SponsorSegment]()
        let spans = content.rows("segments").compactMap { item -> [Double]? in
            guard item.str("category") == "sponsor", let pair = item["segment"] as? [Double], pair.count == 2,
                pair[0] >= 0, pair[1] > pair[0]
            else { return nil }
            return pair
        }.sorted { $0[0] < $1[0] }
        for pair in spans {
            var start = pair[0]
            var end = pair[1]
            if let last = result.last, last.end + 3 >= start {
                result.removeLast()
                start = last.start
                end = max(last.end, end)
            }
            result.append(SponsorSegment(start: start, end: end))
        }
        return result
    }
}
