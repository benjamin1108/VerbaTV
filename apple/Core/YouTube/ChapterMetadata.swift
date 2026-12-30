import Foundation
import CoreFoundation

/// Read the same three watch-next sources as Android's WatchNextHelper.getChapters.
/// Keep a single timeline. Empty or unusable sources allow the next source to win.
enum ChapterMetadata {
    static func chapters(in root: JSON, duration: Double) -> [Chapter] {
        guard duration.isFinite, duration >= 0 else { return [] }
        let video = root.path("currentVideoEndpoint", "watchEndpoint").str("videoId")
        let bar = root.path(
            "playerOverlays", "playerOverlayRenderer", "decoratedPlayerBarRenderer",
            "decoratedPlayerBarRenderer", "playerBar", "multiMarkersPlayerBarRenderer")
        for map in rows(bar["markersMap"]) {
            let list = parse(map.object("value")["chapters"], video: video, duration: duration)
            if !list.isEmpty { return list }
        }
        for panel in rows(root["engagementPanels"]) {
            let section = panel.object("engagementPanelSectionListRenderer")
            guard !["comment-item-section", "video-description-ep-identifier"].contains(section.str("panelIdentifier"))
            else { continue }
            let markers = section.path("content", "macroMarkersListRenderer")
            let list = parse(markers["contents"], video: video, duration: duration)
            if !list.isEmpty { return list }
        }
        let updates = root.path("frameworkUpdates", "entityBatchUpdate")
        for change in rows(updates["mutations"]) {
            let markers = change.path("payload", "macroMarkersListEntity", "markersList")
            guard markers.str("markerType") == "MARKER_TYPE_CHAPTERS" else { continue }
            let list = parse(markers["markers"], video: video, duration: duration)
            if !list.isEmpty { return list }
        }
        return []
    }

    // The generated Android types allow null rows inside each array.
    private static func rows(_ source: Any?) -> [JSON] {
        (source as? [Any] ?? []).compactMap { $0 as? JSON }
    }

    private static func parse(_ source: Any?, video: String, duration: Double) -> [Chapter] {
        var seen = Set<Double>()
        return rows(source).compactMap { wrapper -> Chapter? in
            let item: JSON
            let time: Double
            if let chapter = wrapper["chapterRenderer"] as? JSON {
                guard let start = integer(chapter["timeRangeStartMillis"]) else { return nil }
                item = chapter
                time = start / 1_000
            } else if let marker = wrapper["macroMarkersListItemRenderer"] as? JSON {
                let endpoint = marker.path("onTap", "watchEndpoint")
                let linked = endpoint.str("videoId")
                guard video.isEmpty || linked.isEmpty || linked == video,
                      let start = integer(endpoint["startTimeSeconds"]) else { return nil }
                item = marker
                time = start
            } else {
                guard let start = integer(wrapper["startMillis"]) else { return nil }
                item = wrapper
                time = start / 1_000
            }
            let title = item.object("title").plain.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, time < 100_000_000, duration == 0 || time < duration,
                  seen.insert(time).inserted else { return nil }
            return Chapter(title: title, time: time)
        }.sorted { $0.time < $1.time }
    }

    // Never turn a missing, signed, fractional or boolean value into chapter zero.
    private static func integer(_ value: Any?) -> Double? {
        let raw: String
        if let string = value as? String {
            raw = string
        } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            raw = number.stringValue
        } else {
            return nil
        }
        guard raw.utf8.allSatisfy({ (48...57).contains($0) }), let result = UInt64(raw) else { return nil }
        return Double(result)
    }
}
