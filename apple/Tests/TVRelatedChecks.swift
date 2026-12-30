import Foundation

extension Checks {
    static func tvRelated() {
        let current = Clip(id: "current0001", title: "Current")
        let hidden = Clip(id: "blocked0001", title: "Blocked", channelID: "blocked")
        let other = Clip(id: "channel:UC123", title: "Channel")
        let one = Clip(id: "visible0001", title: "First", channelID: "creator")
        let duplicate = Clip(id: one.id, title: "Duplicate")
        let two = Clip(id: "visible0002", title: "Second")
        let items = [current, hidden, other, one, duplicate, two]
        func related(_ rows: [Clip], loading: Bool = false, failed: Bool = false) -> TVRelated {
            TVRelated(items: rows, current: current.id, blocked: ["blocked"], loading: loading, failed: failed)
        }
        require(related(items) == .videos([one, two]), "TV related must omit blocked, current, non-video and duplicate IDs")
        require(related([]) == .empty && related([current, hidden]) == .empty, "TV empty list must allow retry")
        require(related([], loading: true) == .loading, "TV loading keeps a reachable recommendation panel")
        require(related([], failed: true) == .failed, "TV failed fetch must allow retry")
        require(related(items, loading: true) == .loading && related(items, failed: true) == .failed,
                "TV stale choices cannot be selected during refresh or failure")
        let tracks = ["First", "Default"]
        require(TVTrackMenu.audioIndex(tracks, selected: nil, active: "Default") == 1, "TV default audio checkmark")
        require(TVTrackMenu.audioIndex(tracks, selected: "First", active: "Default") == 0, "TV explicit audio selection")
        require(TVTrackMenu.audioIndex(tracks, selected: nil, active: "Other") == nil, "TV unknown audio is unmarked")
        require(TVTrackMenu.qualityCaption(2160) == "首选 2160p", "TV quality preference is not a decoded resolution")
        require(TVTrackMenu.qualityCaption(0) == "画质 默认", "TV default quality is not a promise of adaptive playback")
        print("PASS TV related filtering, retry states, audio selection and quality preference")
    }
}
