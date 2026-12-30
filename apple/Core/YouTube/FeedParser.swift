import Foundation

struct Feed {
    var shelves: [Shelf] = []
    var token: String?
    var notice: String?
    var continuation: FeedCursor?
    var shelfTokens = [String: String]()
    var items: [Clip] { shelves.flatMap(\.items) }
}

enum FeedParser {
    static func objects(_ value: Any, named key: String) -> [JSON] {
        if let array = value as? [Any] { return array.flatMap { objects($0, named: key) } }
        guard let node = value as? JSON else { return [] }
        if let hit = node[key] as? JSON { return [hit] }
        return node.values.flatMap { objects($0, named: key) }
    }

    static func parse(_ root: JSON, title: String, filter: VideoFilter = .all) -> Feed {
        var output = Feed()
        var loose = [Clip]()
        var seen = Set<String>()
        var nested = [String?]()
        func continuation(_ value: String?) {
            guard let value, !value.isEmpty else { return }
            if let last = nested.indices.last { nested[last] = value }
            else { output.token = value }
        }
        func flush(_ name: String, token: String? = nil) {
            guard !loose.isEmpty || token != nil else { return }
            let id = "\(output.shelves.count)-\(loose.first?.id ?? "more")"
            output.shelves.append(Shelf(id: id, title: name, items: loose))
            if let token { output.shelfTokens[id] = token }
            loose = []
        }
        func visit(_ value: Any) {
            if let array = value as? [Any] {
                for child in array { visit(child) }
                return
            }
            guard let node = value as? JSON else { return }
            if let shelf = node["shelfRenderer"] as? JSON ?? node["richShelfRenderer"] as? JSON {
                flush(title)
                nested.append(nil)
                if let content = shelf["content"] { visit(content) }
                else { visit(shelf.rows("contents")) }
                let label = shelf.object("title").plain
                if let more = shelf["continuations"] { visit(more) }
                flush(label.isEmpty ? title : label, token: nested.removeLast())
                return
            }
            for name in [
                "videoRenderer", "gridVideoRenderer", "compactVideoRenderer", "playlistVideoRenderer",
                "playlistPanelVideoRenderer", "reelItemRenderer", "channelRenderer", "playlistRenderer",
                "lockupViewModel", "shortsLockupViewModel", "tileRenderer",
            ] {
                guard let record = node[name] as? JSON, let clip = clip(record, name) else { continue }
                if filter == .shorts && !["shortsLockupViewModel", "reelItemRenderer"].contains(name) { return }
                if filter == .live && !clip.isLive { return }
                if filter != .all && !clip.hasVideoID { return }
                if seen.insert(clip.id).inserted { loose.append(clip) }
                return
            }
            if let next = node["continuationItemRenderer"] as? JSON {
                continuation(objects(next, named: "continuationCommand").first?.str("token"))
                return
            }
            if let next = node["nextContinuationData"] as? JSON {
                continuation(next.str("continuation"))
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

    // Many Shorts cards contain no channel. Use only the owner of the
    // requested video, never one of the suggested videos on the same page.
    static func withCreator(_ clip: Clip, from root: JSON) -> Clip? {
        guard clip.hasVideoID, clip.channelID.isEmpty,
              root.path("currentVideoEndpoint", "watchEndpoint").str("videoId") == clip.id,
              let owner = objects(root, named: "videoOwnerRenderer").first else { return nil }
        let id = owner.path("navigationEndpoint", "browseEndpoint").str("browseId")
        guard id.matchesPattern("^UC[a-zA-Z0-9_-]{22}$") else { return nil }
        var resolved = clip
        resolved.channelID = id
        resolved.channel = owner.object("title").plain
        return resolved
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
        let cid = [byline, meta, item.object("ownerText"), item.object("channelThumbnailSupportedRenderers")]
            .lazy.flatMap { objects($0, named: "browseEndpoint") }
            .map { $0.str("browseId") }.first { $0.hasPrefix("UC") } ?? ""
        let badge = objects(item.object("contentImage"), named: "thumbnailBadgeViewModel").first
        let overlay = objects(item.rows("thumbnailOverlays"), named: "thumbnailOverlayTimeStatusRenderer").first
        let length =
            [
                item.object("lengthText").plain, badge?.str("text") ?? "",
                overlay?.object("text").plain ?? "",
            ]
            .first { !$0.isEmpty } ?? ""
        let detail = [
            item.object("viewCountText").plain, item.object("publishedTimeText").plain,
            item.path("overlayMetadata", "secondaryText").plain,
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let live =
            overlay?.str("style") == "LIVE" || length.contains("直播") || length == "LIVE" || badge?.str("badgeStyle").contains("LIVE") == true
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
