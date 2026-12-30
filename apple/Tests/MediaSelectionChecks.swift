import Foundation

extension Checks {
    static func mediaSelection() throws {
        let base = "https://fixture.googlevideo.com/"
        let video: JSON = ["itag": 136, "height": 720, "bitrate": 1500000,
                           "mimeType": "video/mp4; codecs=\"avc1.4d401f\"", "url": base + "video",
                           "contentLength": "200", "initRange": ["start": 0, "end": 31],
                           "indexRange": ["start": 32, "end": 89]]
        var audio = video
        audio["itag"] = 140
        audio["height"] = 0
        audio["url"] = base + "sound"
        audio["mimeType"] = "audio/mp4; codecs=\"mp4a.40.2\""
        audio["audioTrack"] = ["displayName": "English", "audioIsDefault": true] as JSON
        var alternative = audio
        alternative["audioTrack"] = ["displayName": "中文", "audioIsDefault": false] as JSON
        alternative["url"] = base + "chinese"
        var half = audio
        half["url"] = nil
        let mux: JSON = ["height": 360, "url": base + "360", "mimeType": "video/mp4; codecs=\"avc1.4D401E, mp4a.40.2\""]
        func row(_ height: Int, _ url: String) -> JSON {
            mux.merging(["height": height, "url": url]) { _, new in new }
        }
        func movie(_ tracks: [JSON], _ direct: [JSON] = [], hls: String = "", live: Bool = false,
                   sabr: Bool = false, allowed: Bool = true) throws -> Movie {
            let data: JSON = ["adaptiveFormats": tracks, "formats": direct, "hlsManifestUrl": hls,
                              "serverAbrStreamingUrl": sabr ? base + "sabr?x=1" : ""]
            let config: JSON = ["videoPlaybackUstreamerConfig": "AQID"]
            return try Movie(["playabilityStatus": ["status": allowed ? "OK" : "ERROR"],
                              "videoDetails": ["isLive": live], "streamingData": data,
                              "playerConfig": ["mediaCommonConfig": ["mediaUstreamerRequestConfig": config]]])
        }
        let emptyLists: JSON = ["drmFamilies": [String](), "licenseInfos": [JSON]()]
        let plain = try movie([], [mux.merging(emptyLists) { _, new in new }])
        require(plain.route == .progressive, "empty protection lists permit clear progressive media")
        let clearPair = try movie([video.merging(emptyLists) { _, new in new }, audio])
        require(clearPair.route == .indexed, "empty protection lists permit clear indexed media")
        let protectedAudio = half.merging(["licenseInfos": [["type": "test"]]]) { _, new in new }
        let protectedPair = try movie([video, protectedAudio], sabr: true)
        require(protectedPair.route == .unavailable, "protected tracks cannot form an adaptive pair")
        let split = try movie([video, alternative, audio], [mux], sabr: true)
        require(split.route == .indexed && split.heights == [720], "choose complete split VOD")
        let original = try split.stream(height: 0, audio: nil)
        require(original.store.spec.audio.language == "English", "default audio track")
        let dubbed = try split.stream(height: 0, audio: "中文")
        require(dubbed.store.spec.audio.language == "中文", "same itag, requested language")
        let partial = try movie([video, half], [mux], sabr: true)
        require(partial.route == .sabr, "an unpaired range URL is not a playable program")
        let list = try movie([video, half], [row(1080, base + "1080"), row(720, "http://invalid"), mux,
                                                 row(480, base + "480"), row(240, "https://user@a.googlevideo.com/x")],
                             hls: "https://a.invalid/no")
        require(list.route == .progressive && list.heights == [1080,480,360], "all usable muxed formats")
        require(list.direct(height: 720)?.lastPathComponent == "480", "respect a manual cap")
        require(list.direct(height: 144)?.lastPathComponent == "360", "lowest when below every format")
        require(list.tracks.isEmpty, "do not offer unrelated audio for muxed input")
        let manifest = base + "index.m3u8?variant=A%2BB&v=1&v=2"
        for suffix in ["range=0-1023", "a=1&Range=8-", "ra%6Ege=2-4", "range", "range=&range=1-3"] {
            let fixed = base + "asset?" + suffix
            let bounded = video.merging(["url": fixed]) { _, new in new }
            let offer = try movie([bounded, audio], [row(720, fixed)], hls: manifest, sabr: true)
            require(offer.route == .hls && offer.direct(height: 0)?.absoluteString == manifest,
                    "a fixed byte slice cannot serve as a seekable file, keep the offered HLS URL intact")
            let onlySlice = try movie([], [row(720, fixed)])
            require(onlySlice.route == .unavailable, "never hand a fixed MP4 slice to AVPlayer")
        }
        let whole = base + "asset?x=range%3D0-1&myrange=ok&x=2"
        let untouched = try movie([], [row(720, whole)])
        require(untouched.direct(height: 0)?.absoluteString == whole, "preserve unrelated query values and order")
        let vod = try movie([video, half], [mux], hls: manifest, sabr: true)
        require(vod.route == .hls && vod.direct(height: 0)?.absoluteString == manifest,
                "a service-issued VOD manifest precedes SABR")
        require(plain.manifestAvailability == .absent && list.manifestAvailability == .rejected &&
                vod.manifestAvailability == .available, "missing, filtered and usable HLS are distinct")
        let pairWithHLS = try movie([video, audio], hls: manifest)
        require(pairWithHLS.manifestAvailability == .available && pairWithHLS.route == .indexed,
                "manifest availability is independent of the selected delivery route")
        print("PASS fixed byte slices, VOD HLS precedence, manifest availability and unmodified addresses")
        let live = try movie([video, audio], [mux], hls: base + "manifest", live: true)
        require(live.route == .hls && live.direct(height: 0)?.lastPathComponent == "manifest", "live HLS")
        let invalid = try movie([], [["mimeType": "video/mp4; codecs=\"avc1.4d401f\"", "url": base+"silent"],
                                     mux.merging(["signatureCipher":"unusable"]) { _, new in new }])
        require(invalid.route == .unavailable, "no video-only or protected MP4")
        do {
            _ = try movie([video, audio], [mux], sabr: true, allowed: false)
            fatalError("refused metadata must not reach any player route")
        } catch is VerbaError {}
        print("PASS playable VOD routing, audio parity, live manifests, explicit refusals")
    }
}
