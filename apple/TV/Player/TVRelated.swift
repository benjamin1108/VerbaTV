import Foundation

/// The recommendations button stays in the same place even when a request fails.
/// A menu built for a previous response must not stay actionable during a refresh.
enum TVRelated: Equatable {
    case loading
    case failed
    case empty
    case videos([Clip])

    init(items: [Clip], current: String, blocked: Set<String>, loading: Bool, failed: Bool) {
        if loading { self = .loading; return }
        if failed { self = .failed; return }
        var seen: Set<String> = [current]
        let videos = items.filter {
            $0.hasVideoID && !blocked.contains($0.channelID) && seen.insert($0.id).inserted
        }
        self = videos.isEmpty ? .empty : .videos(videos)
    }
}

enum TVTrackMenu {
    static func audioIndex(_ tracks: [String], selected: String?, active: String?) -> Int? {
        (selected ?? active).flatMap { tracks.firstIndex(of: $0) }
    }

    static func qualityCaption(_ preferred: Int) -> String {
        preferred > 0 ? "首选 \(preferred)p" : "画质 默认"
    }
}
