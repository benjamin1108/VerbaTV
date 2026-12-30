import Foundation

struct UploadPage {
    var videos = [Clip]()
    var incomplete = false
}

extension GoogleAuth {
    /// The caller walks the channel list six at a time. Keep the parallel
    /// playlist requests bounded, even for accounts with thousands of channels.
    func recentVideos(ids: [String], owner: String) async throws -> UploadPage {
        guard !ids.isEmpty else { return UploadPage() }
        let access = try await token(owner)
        let response = try await api("channels", ["part": "contentDetails", "id": ids.joined(separator: ","),
                                                  "maxResults": String(ids.count)], token: access)
        let lists = response.rows("items").map { $0.path("contentDetails", "relatedPlaylists").str("uploads") }
            .filter { !$0.isEmpty }
        let pages = await withTaskGroup(of: [(String, Clip)]?.self) { group in
            var result = [[(String, Clip)]]()
            for (index, list) in lists.enumerated() {
                if Task.isCancelled { group.cancelAll(); break }
                if index >= 3, let page = await group.next(), let page { result.append(page) }
                group.addTask {
                    let params = ["part": "snippet,contentDetails", "playlistId": list, "maxResults": "5"]
                    guard let output = try? await self.api("playlistItems", params, token: access) else { return nil }
                    return Self.datedUploads(output)
                }
            }
            for await page in group { if let page { result.append(page) } }
            return result
        }
        try Task.checkCancellation()
        var seen = Set<String>()
        var uploads: [(String, Clip)] = pages.flatMap { $0 }
        uploads.sort { a, b in
            if a.0 == b.0 { return a.1.id < b.1.id }
            return a.0 > b.0
        }
        let clips: [Clip] = uploads.compactMap { seen.insert($0.1.id).inserted ? $0.1 : nil }
        return UploadPage(videos: clips, incomplete: pages.count != lists.count)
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

    func popularVideos(owner: String, region: String, cursor: String?) async throws -> Feed {
        var params = ["part": "snippet,contentDetails", "chart": "mostPopular", "maxResults": "32", "regionCode": region]
        if let cursor { params["pageToken"] = cursor }
        let response = try await api("videos", params, token: token(owner))
        return Self.popularFeed(response, cursor: cursor)
    }

    static func popularFeed(_ response: JSON, cursor: String?) -> Feed {
        var seen = Set<String>()
        let videos = response.rows("items").compactMap { row -> Clip? in
            let snippet = row.object("snippet")
            let thumb = snippet.object("thumbnails")
            let url = ["high", "medium", "default"].lazy.compactMap { URL(string: thumb.object($0).str("url")) }
                .first { $0.scheme == "https" }
            let clip = Clip(id: row.str("id"), title: snippet.str("title"), channel: snippet.str("channelTitle"),
                            thumbnail: url, channelID: snippet.str("channelId"), isLive: snippet.str("liveBroadcastContent") == "live")
            guard clip.hasVideoID, !clip.title.isEmpty, seen.insert(clip.id).inserted else { return nil }
            return clip
        }
        let token = response.str("nextPageToken")
        let rows = videos.isEmpty ? [] : [Shelf(id: "chart", title: "地区热门", items: videos)]
        return Feed(shelves: rows, token: token == cursor || token.isEmpty ? nil : token).paged(FeedCursor.popular)
    }
}
