import Foundation

extension Checks {
    /// Offline factor comparison. Feed *identical* synthetic responses into
    /// the selector. Do not request a guest stream or send a media request.
    static func compareVODResolutions() throws {
        let id = "fixture"
        let base = "https://fixture.googlevideo.com/"
        let video: JSON = ["height":2160,"width":3840,"fps":30,"itag":313,
                           "mimeType":"video/webm; codecs=\"vp9.2\"","bitrate":24000000]
        let other: JSON = ["height":1080,"width":1920,"fps":30,"itag":137,
                           "mimeType":"video/mp4; codecs=\"avc1.640028\"","bitrate":4300000]
        let audio: JSON = ["itag":140,"mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","bitrate":128000]
        func selection(direct: Bool, owner: String) throws -> String {
            var image = video, sound = audio
            if direct {
                image["url"] = base + "video"
                sound["url"] = base + "audio"
            }
            let streams: JSON = ["adaptiveFormats":[image,other,sound], "serverAbrStreamingUrl":base + "stream"]
            let config = ["videoPlaybackUstreamerConfig":"AQ=="]
            let response: JSON = [
                "playabilityStatus":["status":"OK"], "videoDetails":["videoId":id], "streamingData":streams,
                "responseContext":["mainAppWebResponseContext":["loggedOut":false]],
                "playerConfig":["mediaCommonConfig":["mediaUstreamerRequestConfig":config]]
            ]
            let movie = try Movie(response, userAgent: YouTube.tvAgent, playbackOwner:owner)
            if owner != "guest" { try movie.requireAccount(YouTube(owner:owner), videoID:id) }
            switch try movie.source(height:0, audio:nil) {
            case .file(let item, _, _, _):
                require(item.audio != nil && item.hdr, "4K file route retains HDR and audio")
                return "file-\(item.height)"
            case .segmented:
                require(movie.route == .sabr, "expected a segmented offer")
                return "segments-\(movie.heights.first ?? 0)"
            default: throw StreamFault.missing
            }
        }
        for owner in ["guest", "selected"] {
            let full = try selection(direct:true, owner:owner)
            let segmented = try selection(direct:false, owner:owner)
            require(full == "file-2160" && segmented == "segments-1080",
                    "direct media availability determines route independently of the account flag")
        }
        print("PASS identical response selection across account flags and direct vs segmented availability")
    }
}
