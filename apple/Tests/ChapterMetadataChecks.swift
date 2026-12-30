import Foundation

extension Checks {
    static func chapterMetadata() {
        // Mirror the three WatchNextResult shapes, leaving unrelated timestamps in place.
        func overlay(_ entries: [Any]) -> JSON {
            let bar: JSON = ["multiMarkersPlayerBarRenderer": ["markersMap": [
                ["key": "HEATSEEKER", "value": ["heatMarkers": entries]],
                ["value": ["chapters": entries]]
            ]]]
            let renderer: JSON = ["decoratedPlayerBarRenderer": ["decoratedPlayerBarRenderer": ["playerBar": bar]]]
            return ["playerOverlayRenderer": renderer]
        }
        func entry(_ start: Any, _ label: String) -> JSON {
            ["chapterRenderer": ["timeRangeStartMillis": start, "title": ["simpleText": label]] as JSON]
        }
        func panelEntry(_ seconds: Any, _ video: String) -> JSON {
            let endpoint: JSON = ["startTimeSeconds": seconds, "videoId": video]
            let item: JSON = [
                "title": ["runs": [["text": "第"], ["text": "二节"]]], "onTap": ["watchEndpoint": endpoint]
            ]
            return ["macroMarkersListItemRenderer": item]
        }
        func panel(_ entries: [Any], identifier: String = "") -> JSON {
            let body: JSON = ["content": ["macroMarkersListRenderer": ["contents": entries]], "panelIdentifier": identifier]
            return ["engagementPanelSectionListRenderer": body]
        }
        func update(_ kind: String, _ start: Any) -> JSON {
            let marker: JSON = ["startMillis": start, "title": ["content": "实体章节"]]
            let list: JSON = ["markerType": kind, "markers": [marker]]
            return ["payload": ["macroMarkersListEntity": ["markersList": list]]]
        }
        var root: JSON = [
            "currentVideoEndpoint": ["watchEndpoint": ["videoId": "12345678901"]],
            "playerOverlays": overlay([
                NSNull(), entry("4125", "  正文  "), entry(0, "开头"), entry(4_125, "重复"), entry(10_000, "片尾")
            ]),
            "engagementPanels": [
                panel([panelEntry(2, "12345678901")], identifier: "comment-item-section"),
                panel([panelEntry(8, "abcdefghijk"), NSNull(), panelEntry(5, "12345678901")])
            ],
            "frameworkUpdates": ["entityBatchUpdate": ["mutations": [
                update("MARKER_TYPE_HEATMAP", "1000"), update("MARKER_TYPE_CHAPTERS", "6750")
            ]]],
            "comments": [entry(1, "评论"), panelEntry(3, "12345678901")],
            "shortDescription": "0:01 简介兜底",
        ]
        // JSONSerialization bridges both booleans and integers through NSNumber.
        func chapters(_ length: Double = 10) -> [Chapter] {
            let parsed = (try? root.data().json) ?? [:]
            return ChapterMetadata.chapters(in: parsed, duration: length)
        }
        require(chapters() == [Chapter(title: "开头", time: 0), Chapter(title: "正文", time: 4.125)],
                "overlay wins, deduplicates, sorts, preserves milliseconds and excludes end")
        require(chapters(0).last == Chapter(title: "片尾", time: 10), "zero denotes unknown duration")
        require(chapters(-1).isEmpty && chapters(.nan).isEmpty && chapters(.infinity).isEmpty, "invalid length")

        let malformed: [Any] = [true, false, NSNull(), 2.5, -1, "", " 5", "+3", "-0", "1e3", "1.1",
                                "0:03", "００５", "90000000000000000000000"]
        root["playerOverlays"] = overlay(malformed.map { entry($0, "无效") } + [entry(100, " \n ")])
        require(chapters() == [Chapter(title: "第二节", time: 5)],
                "skip malformed timestamps, comment panels and links to other videos")
        root["engagementPanels"] = [panel(malformed.map { panelEntry($0, "12345678901") })]
        require(chapters() == [Chapter(title: "实体章节", time: 6.75)], "chapter mutations only")
        require(chapters(6.75).isEmpty, "bound applies to every source")
        root["frameworkUpdates"] = nil
        require(chapters().isEmpty, "never walk comments or parse description in structured parser")
        print("PASS watch-next chapters, source precedence, timestamps and isolation")
    }
}
