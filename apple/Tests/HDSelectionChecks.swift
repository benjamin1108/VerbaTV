import Foundation

extension Checks {
    static func highDefinitionSelection() throws {
        let origin = "https://fixture.googlevideo.com/"
        let video: JSON = ["mimeType":"video/webm; codecs=\"vp9\"", "height":2160,
                           "fps":60, "url":origin + "v4?x=A%2BB&x=2", "contentLength":"6400000000",
                           "bitrate":18000000, "colorInfo":["transferCharacteristics":"COLOR_TRANSFER_CHARACTERISTICS_SMPTE2084"]]
        let hd = video.merging(["url":origin + "hd", "height":1080]) { _, new in new }
        let av1 = video.merging(["url":origin + "av1", "height":1440, "mimeType":"video/mp4; codecs=\"av01.0.12M.08\""]) { _, new in new }
        let audio: JSON = ["mimeType":"audio/webm; codecs=\"opus\"", "url":origin + "a", "contentLength":"5200000",
                           "bitrate":128000, "audioTrack":["displayName":"原声","audioIsDefault":true] as JSON]
        let translated = audio.merging(["url":origin + "b", "bitrate":192000,
                                       "audioTrack":["displayName":"中文","audioIsDefault":false] as JSON]) { _, new in new }
        func media(_ formats: [JSON], live: Bool = false) throws -> HighDefinition {
            try Movie(["playabilityStatus":["status":"OK"], "videoDetails":["isLive":live],
                       "streamingData":["adaptiveFormats":formats]]).highDefinition
        }
        let tracks = try media([hd, av1, video, audio, translated])
        let best = tracks.select(limit: 0, language: nil, nativeHeights: [1080])
        require(tracks.heights == [2160,1440,1080] && best?.video.height == 2160 &&
                best?.video.fps == 60 && best?.video.codec == "VP9" && best?.video.hdr == true &&
                best?.video.file.size == 6400000000 && best?.video.file.url.absoluteString == video.str("url"),
                "auto 4K60, HDR metadata, 64-bit file lengths and untouched media URLs")
        require(best?.audio.name == "原声" && tracks.select(limit: 1440, language: "中文", nativeHeights: [])?.audio.name == "中文",
                "default audio preference, explicit language beats bitrate")
        require(tracks.select(limit: 1440, language: nil, nativeHeights: [])?.video.codec == "AV1" &&
                tracks.select(limit: 1080, language: nil, nativeHeights: [])?.video.height == 1080 &&
                tracks.select(limit: 720, language: nil, nativeHeights: []) == nil,
                "respect manual caps")
        require(try media([video,audio],live:true).heights.isEmpty && media([video]).heights.isEmpty,
                "live and incomplete pairs do not use the file decoder")
        for invalid: JSON in [["signatureCipher":"test"],["drmFamilies":["unsupported"]],["isEncrypted":true],
                              ["url":origin+"v?range=0-1"],["url":"https://invalid.example/video"],
                              ["url":""],["contentLength":"-1"],["mimeType":"video/webm; codecs=\"vp9,opus\""]] {
            let bad = video.merging(invalid) { _, new in new }
            require(try media([bad,audio]).heights.isEmpty, "ignore unavailable video resources")
        }
        let onlyLower = try media([hd,audio])
        require(onlyLower.select(limit:0, language:nil, nativeHeights:[1440]) == nil,
                "never override a higher available native resolution")
        print("PASS HD file selection, 4K60, HDR source, manual quality, audio language, protected and absent URLs")
    }
}
