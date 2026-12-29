import Foundation

extension GoogleAuth {
    /// Fetch a bounded, clearly labelled recent shelf from the most relevant subscriptions.
    /// Continue to expose all channels and their own pagination independently.
    func recentVideos(channels: [Clip], owner: String) async throws -> [Clip] {
        let ids = channels.prefix(6).map(\.channelID).filter { !$0.isEmpty }
        guard !ids.isEmpty else { return [] }
        let access = try await token(owner)
        let response = try await api("channels", ["part": "contentDetails", "id": ids.joined(separator: ",")],
                                     token: access)
        let lists = response.rows("items").map { $0.path("contentDetails", "relatedPlaylists").str("uploads") }
            .filter { !$0.isEmpty }
        let uploads = await withTaskGroup(of: [(String, Clip)].self) { group in
            var result = [(String, Clip)]()
            for (i, list) in lists.enumerated() {
                if Task.isCancelled { group.cancelAll(); break }
                if i >= 3, let completed = await group.next() { result += completed }
                group.addTask {
                    let params = ["part": "snippet,contentDetails", "playlistId": list, "maxResults": "5"]
                    guard let output = try? await self.api("playlistItems", params, token: access) else { return [] }
                    return Self.datedUploads(output)
                }
            }
            for await page in group { result += page }
            return result
        }
        try Task.checkCancellation()
        var seen = Set<String>()
        return uploads.sorted { a, b in
            a.0 == b.0 ? a.1.id < b.1.id : a.0 > b.0
        }.compactMap { seen.insert($0.1.id).inserted ? $0.1 : nil }
    }

    static func datedUploads(_ response: JSON) -> [(String, Clip)] {
        response.rows("items").compactMap { row in
            let date = row.object("contentDetails").str("videoPublishedAt")
            guard !date.isEmpty,
                  let clip = parseCollection(["items": [row]], resource: "playlistItems", title: "", cursor: nil)
                    .items.first else { return nil }
            return (date, clip)
        }
    }
}
