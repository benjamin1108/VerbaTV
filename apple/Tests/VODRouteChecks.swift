import Foundation

private actor TestSegments {
    var urls = [String]()
    var reject = false
    var peak = 0
    var active = 0
    func deny() { reject = true }
    func get(_ request: URLRequest) async throws -> (Data,HTTPURLResponse) {
        let url = request.url!
        urls.append(url.lastPathComponent)
        active += 1
        peak = max(peak,active)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(40))
        let code = reject ? 403 : 200
        return (Data(url.lastPathComponent.utf8), HTTPURLResponse(url: url,statusCode:code,httpVersion:nil,headerFields:nil)!)
    }
    func count() -> Int { urls.count }
}

extension Checks {
    static func vodRoutes() async throws {
        let base = "https://fixture.googlevideo.com/"
        let hls = base + "master.m3u8"
        let video: JSON = ["itag": 136, "height": 720, "bitrate": 4_500_000,
            "mimeType":"video/mp4; codecs=\"avc1.4d401f\"","url":base+"image"]
        let audio: JSON = ["itag":140, "mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","url":base+"sound",
            "audioTrack":["displayName":"English","audioIsDefault":true] as JSON]
        let mux: JSON = ["height":360,"bitrate":1_000_000,"mimeType":"video/mp4; codecs=\"avc1.4D401E, mp4a.40.2\"","url":base+"mux"]
        func build(_ tracks: [JSON], live: Bool = false, manifest: String = "", formats: [JSON] = []) throws -> Movie {
            let data: JSON = ["adaptiveFormats":tracks,"hlsManifestUrl":manifest,"formats":formats,
                             "serverAbrStreamingUrl":base+"sabr"]
            return try Movie(["videoDetails":["isLive":live],"playabilityStatus":["status":"OK"],"streamingData":data,
                "playerConfig":["mediaCommonConfig":["mediaUstreamerRequestConfig":["videoPlaybackUstreamerConfig":"AQID"]]]])
        }
        guard case .live(let url) = try build([video,audio],live:true,manifest:hls).source(height:0,audio:nil),
              url.absoluteString == hls else { fatalError("live route changed") }
        guard case let .file(dual, choices, languages, selected) = try build([video,audio],manifest:hls).source(height:0,audio:nil),
              dual.audio != nil, choices == [720], languages == ["English"], selected == "English" else { fatalError("direct MPV") }
        guard case .file(let combined, _, _, _) = try build([],formats:[mux]).source(height:0,audio:nil),
              combined.audio == nil && combined.video.lastPathComponent == "mux" else { fatalError("MP4 route") }
        guard case .playlist = try build([video],manifest:hls).source(height:0,audio:nil) else { fatalError("missing audio") }
        var indirect = audio
        indirect["url"] = nil
        guard case .segmented = try build([video,indirect]).source(height:0,audio:nil) else { fatalError("SABR route") }
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="English",DEFAULT=YES,URI="en.m3u8"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="中文",LANGUAGE="zh",URI="zh.m3u8?lang=zh%2BCN"
        #EXT-X-STREAM-INF:RESOLUTION=1920x1080,BANDWIDTH=5000000,CODECS="avc1.123,mp4a.40.2",AUDIO="a"
        high.m3u8
        #EXT-X-STREAM-INF:RESOLUTION=1280x720,BANDWIDTH=3000000,AUDIO="a"
        low.m3u8
        """
        let list = try VODPlaylist(Data(master.utf8),base:URL(string:hls)!)
        let (choice, sounds, sound) = list.select(height:720,language:"中文")
        require(list.heights == [1080,720] && choice.url.lastPathComponent == "low.m3u8", "HLS manual cap")
        require(sounds.map(\.name) == ["English","中文"] && sound?.url?.absoluteString == base+"zh.m3u8?lang=zh%2BCN",
                "HLS language preserves signed suffix")
        let playlist = "#EXTM3U\n#EXT-X-TARGETDURATION:2\n" + (0..<9).map { "#EXTINF:2,\n\($0).ts\n" }.joined() + "#EXT-X-ENDLIST\n"
        func media(_ text:String) throws -> VODPlaylist.Media {
            try VODPlaylist(Data(text.utf8),base:URL(string:hls)!).media(audio:false)
        }
        for bad in ["http://127.0.0.1/x","file:///tmp/a","https://bad.invalid/a","https://u@fixture.googlevideo.com/x"] {
            require((try? media(playlist.replacingOccurrences(of:"0.ts",with:bad))) == nil, "external HLS URI")
        }
        require((try? media(playlist.replacingOccurrences(of:"#EXT-X-ENDLIST",with:""))) == nil,"live excluded")
        require((try? media(playlist.replacingOccurrences(of:"0.ts",with:"#EXT-X-KEY:METHOD=SAMPLE-AES\n0.ts"))) == nil,
                "reject encrypted tracks")
        let slice = try media("#EXTM3U\n#EXT-X-MAP:URI=\"v.mp4\",BYTERANGE=\"20@0\"\n#EXTINF:2,\n#EXT-X-BYTERANGE:80@20\nv.mp4\n#EXTINF:2,\n#EXT-X-BYTERANGE:100\nv.mp4\n#EXT-X-ENDLIST")
        require(slice.resources["v-1.m4s"]?.range == 100..<200 && !slice.playlist.string.contains("BYTERANGE"),"exact ranged resources")
        let clips = try media(playlist)
        for connections in [1,3,8] {
            let server = TestSegments()
            let buffer = VODSegmentBuffer(.init(agent:"test",fetch:{ try await server.get($0) }),
                                          video:clips,audio:nil,rate:3_000_000,limit:connections)
            require(try await buffer.get("v-0.ts").string == "0.ts","ordered video")
            try await Task.sleep(for: .milliseconds(90))
            require(await server.peak == connections, "HLS concurrency cap")
            let count = await server.count()
            _ = try await buffer.get("v-0.ts")
            require(await server.count() == count, "no duplicate cached origin requests")
            await server.deny()
            do { _ = try await buffer.get("v-8.ts"); fatalError("denied fragment") } catch let e as HTTPFailure { require(e.status == 403,"status") }
            let final = await server.count()
            _ = try? await buffer.get("v-8.ts")
            require(await server.count() == final, "no second request on refusal")
            await buffer.stop()
        }
        print("PASS MPV routes, unchanged live, HLS quality/audio, signed URL, ranges, 1/3/8 lanes, cache and refusal")
    }
}
