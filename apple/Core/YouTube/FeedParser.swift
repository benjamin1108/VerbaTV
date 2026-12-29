import Foundation

struct Feed {
    var shelves: [Shelf] = []
    var token: String?
    var items: [Clip] { shelves.flatMap(\.items) }
}

enum FeedParser {
    static func objects(_ value: Any, named key: String) -> [JSON] {
        if let array = value as? [Any] { return array.flatMap { objects($0, named: key) } }
        guard let node = value as? JSON else { return [] }
        if let hit = node[key] as? JSON { return [hit] }
        return node.values.flatMap { objects($0, named: key) }
    }

    static func parse(_ root: JSON, title: String) -> Feed {
        var output = Feed()
        var loose = [Clip]()
        var seen = Set<String>()
        func flush(_ name: String) {
            guard !loose.isEmpty else { return }
            output.shelves.append(Shelf(id: "\(output.shelves.count)-\(loose[0].id)", title: name, items: loose))
            loose = []
        }
        func visit(_ value: Any) {
            if let array = value as? [Any] {
                for child in array { visit(child) }
                return
            }
            guard let node = value as? JSON else { return }
            if let shelf = node["shelfRenderer"] as? JSON {
                flush(title)
                visit(shelf.object("content"))
                let label = shelf.object("title").plain
                flush(label.isEmpty ? title : label)
                return
            }
            for name in [
                "videoRenderer", "gridVideoRenderer", "compactVideoRenderer", "playlistVideoRenderer",
                "playlistPanelVideoRenderer", "reelItemRenderer", "channelRenderer", "playlistRenderer",
                "lockupViewModel", "shortsLockupViewModel", "tileRenderer",
            ] {
                if let record = node[name] as? JSON, let clip = clip(record, name), seen.insert(clip.id).inserted {
                    loose.append(clip)
                    return
                }
            }
            if let next = node["continuationItemRenderer"] as? JSON {
                output.token = objects(next, named: "continuationCommand").first?.str("token")
                return
            }
            if let next = node["nextContinuationData"] as? JSON {
                output.token = next.str("continuation")
                return
            }
            let ignored: Set<String> = [
                "menu", "header", "sidebar", "topbar", "navigationEndpoint", "trackingParams",
                "responseContext", "frameworkUpdates", "adSlotRenderer", "promotedVideoRenderer",
            ]
            for (key, child) in node where !ignored.contains(key) { visit(child) }
        }
        visit(root)
        flush(title)
        if output.token?.isEmpty == true { output.token = nil }
        return output
    }

    static func clip(_ item: JSON, _ type: String) -> Clip? {
        let meta = item.path("metadata", "lockupMetadataViewModel")
        let lines = meta.path("metadata", "contentMetadataViewModel").rows("metadataRows").map {
            $0.rows("metadataParts").map { $0.object("text").plain }.joined(separator: " · ")
        }
        let byline =
            item.object("shortBylineText").isEmpty ? item.object("longBylineText") : item.object("shortBylineText")
        let content = item.str("contentType")
        let isChannel = type == "channelRenderer" || content.hasSuffix("_CHANNEL")
        let isList = type == "playlistRenderer" || content.hasSuffix("_PLAYLIST")
        let id =
            [
                item.str("videoId"), item.str("contentId"), item.str("playlistId"), item.str("channelId"),
                item.path("onTap", "innertubeCommand", "reelWatchEndpoint").str("videoId"),
                item.path("onSelectCommand", "watchEndpoint").str("videoId"),
            ].first { !$0.isEmpty } ?? ""
        guard id.matchesPattern("^[a-zA-Z0-9_-]+$"), isChannel || isList || id.count == 11 else { return nil }
        let title =
            [
                item.object("title").plain, meta.object("title").plain, item.object("headline").plain,
                item.path("overlayMetadata", "primaryText").plain,
                item.path("metadata", "tileMetadataRenderer", "title").plain,
            ]
            .first { !$0.isEmpty } ?? ""
        guard !title.isEmpty else { return nil }
        var channel = byline.plain
        if channel.isEmpty { channel = lines.first ?? item.object("ownerText").plain }
        let cid =
            objects(byline, named: "browseEndpoint").first?.str("browseId")
            ?? objects(meta, named: "browseEndpoint").first?.str("browseId")
            ?? objects(item.object("ownerText"), named: "browseEndpoint").first?.str("browseId") ?? ""
        let badge = objects(item.object("contentImage"), named: "thumbnailBadgeViewModel").first
        let length =
            [
                item.object("lengthText").plain, badge?.str("text") ?? "",
                objects(item.object("thumbnailOverlays"), named: "thumbnailOverlayTimeStatusRenderer").first?.object(
                    "text"
                ).plain ?? "",
            ]
            .first { !$0.isEmpty } ?? ""
        let detail = [
            item.object("viewCountText").plain, item.object("publishedTimeText").plain,
            item.path("overlayMetadata", "secondaryText").plain,
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let live =
            length.contains("直播") || length == "LIVE" || badge?.str("badgeStyle").contains("LIVE") == true
            || objects(item.rows("badges"), named: "metadataBadgeRenderer").contains {
                $0.str("style").contains("LIVE")
            }
        let url =
            item.object("thumbnail").rows("thumbnails").last?.str("url")
            ?? item.path("contentImage", "thumbnailViewModel", "image").rows("sources").last?.str("url")
            ?? item.object("thumbnail").rows("sources").last?.str("url")
        let fallback = isChannel || isList ? "" : "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"
        let src = url ?? fallback
        let image = src.isEmpty ? nil : URL(string: src.hasPrefix("//") ? "https:" + src : src)
        return Clip(
            id: (isChannel ? "channel:" : isList ? "playlist:" : "") + id, title: title, channel: channel,
            thumbnail: image, detail: detail.isEmpty ? lines.dropFirst().joined(separator: " · ") : detail,
            channelID: isChannel ? id : cid, duration: length, isLive: live, playlist: isList ? id : "")
    }
}
