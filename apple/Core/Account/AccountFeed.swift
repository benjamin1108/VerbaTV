import Foundation

/// Read private collections through the same API used to check subscriptions and ratings.
/// Public web requests never carry the user's OAuth bearer token.
extension GoogleAuth {
    func collection(_ page: String, owner: String, query: String, cursor: String?) async throws -> Feed {
        let access = try await token(owner)
        var params = ["part": "snippet", "maxResults": "50"]
        if let cursor { params["pageToken"] = cursor }
        let resource: String
        let title: String
        switch page {
        case "subscriptions":
            resource = "subscriptions"
            title = "订阅频道"
            params["mine"] = "true"
            params["order"] = "alphabetical"
        case "library", "playlists":
            resource = "playlists"
            title = "播放列表"
            params["mine"] = "true"
        case "playlist":
            resource = "playlistItems"
            title = "播放列表"
            params["playlistId"] = query
        case "uploads":
            resource = "playlistItems"
            title = "我的视频"
            let lists = try await personalLists(access)
            guard !lists.str("uploads").isEmpty else { throw VerbaError("暂无上传的视频。") }
            params["playlistId"] = lists.str("uploads")
        default: throw VerbaError("无法读取该栏目。")
        }
        let response = try await api(resource, params, token: access)
        if page == "subscriptions" { LoginReceipt.subscriptionsLoaded.save() }
        var feed = Self.parseCollection(response, resource: resource, title: title, cursor: cursor)
        if page == "library", cursor == nil {
            let lists = try await personalLists(access)
            let items = [("uploads", "我的视频"), ("likes", "喜欢的视频")].compactMap { key, name -> Clip? in
                let id = lists.str(key)
                return id.isEmpty ? nil : Clip(id: "playlist:" + id, title: name, playlist: id)
            }
            if !items.isEmpty { feed.shelves.insert(Shelf(id: "personal", title: "媒体库", items: items), at: 0) }
        }
        return feed
    }

    private func personalLists(_ access: String) async throws -> JSON {
        let response = try await api("channels", ["part": "contentDetails", "mine": "true"], token: access)
        return response.rows("items").first?.path("contentDetails", "relatedPlaylists") ?? [:]
    }

    static func parseCollection(_ data: JSON, resource: String, title: String, cursor: String?) -> Feed {
        var seen = Set<String>()
        let items = data.rows("items").compactMap { item -> Clip? in
            let snippet = item.object("snippet")
            let reference = snippet.object("resourceId")
            var channelID = snippet.str("channelId")
            var author = snippet.str("channelTitle")
            var playlist = ""
            let id: String
            switch resource {
            case "subscriptions":
                channelID = reference.str("channelId")
                guard !channelID.isEmpty else { return nil }
                id = "channel:" + channelID
                author = ""
            case "playlists":
                playlist = item.str("id")
                guard !playlist.isEmpty else { return nil }
                id = "playlist:" + playlist
            case "playlistItems":
                // The owner of the list is often different from the uploader.
                id = reference.str("videoId")
                channelID = snippet.str("videoOwnerChannelId")
                author = snippet.str("videoOwnerChannelTitle")
                guard !id.isEmpty && !channelID.isEmpty else { return nil }
            default: return nil
            }
            let name = snippet.str("title")
            guard !name.isEmpty, seen.insert(id).inserted else { return nil }
            let thumb = ["high", "medium", "default"].lazy.compactMap { size -> URL? in
                let value = snippet.path("thumbnails", size).str("url")
                guard let url = URL(string: value), url.scheme == "https" else { return nil }
                return url
            }.first
            return Clip(id: id, title: name, channel: author, thumbnail: thumb,
                        channelID: channelID, playlist: playlist)
        }
        let next = data.str("nextPageToken")
        let shelves = items.isEmpty ? [] : [Shelf(id: resource, title: title, items: items)]
        return Feed(shelves: shelves, token: next.isEmpty || next == cursor ? nil : next)
    }

    func subscribed(_ channel: String, owner: String) async throws -> Bool {
        let access = try await token(owner)
        let params = ["part": "id", "mine": "true", "forChannelId": channel]
        return try await !api("subscriptions", params, token: access).rows("items").isEmpty
    }

    func rating(_ video: String, owner: String) async throws -> String? {
        let access = try await token(owner)
        return try await api("videos/getRating", ["id": video], token: access).rows("items").first?.str("rating")
    }
}
