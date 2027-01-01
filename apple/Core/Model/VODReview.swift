#if DEBUG && targetEnvironment(simulator) && canImport(Libmpv)
import Foundation

extension Playback {
    func startSimulatorLocalVOD(resume: Double, session: UUID) async throws -> Bool {
        guard ProcessInfo.processInfo.arguments.contains("--verba-review-local-vod") else { return false }
        let directory = URL.cachesDirectory.appendingPathComponent("vod")
        let hasDual = FileManager.default.fileExists(atPath: directory.appendingPathComponent("vi-only.mp4").path)
            && FileManager.default.fileExists(atPath: directory.appendingPathComponent("au-only.mp4").path)
        guard hasDual || FileManager.default.fileExists(atPath: directory.appendingPathComponent("movie.mp4").path) else {
            throw VerbaError("缺少模拟器本地测试媒体（Caches/vod）。")
        }
        let server = try PlaylistServer { name in
            guard ["movie.mp4", "vi-only.mp4", "au-only.mp4"].contains(name) else { throw StreamFault.missing }
            return try Data(contentsOf: directory.appendingPathComponent(name))
        }
        let base = try await server.start().deletingLastPathComponent()
        let pair = DirectMediaPair(
            video: base.appendingPathComponent(hasDual ? "vi-only.mp4" : "movie.mp4"),
            audio: hasDual ? base.appendingPathComponent("au-only.mp4") : nil,
            userAgent: "SimulatorLocalVOD",
            height: 720, hdr: false, width: 1280, bitrate: 2_400_000, codec: "avc1", fps: 24, audioLanguage: "English"
        )
        let localMovie = try Movie([
            "playabilityStatus": ["status": "OK"],
            "videoDetails": [
                "videoId": clip.id,
                "lengthSeconds": "36",
                "shortDescription": "0:00 Intro\n0:12 Middle section\n0:24 Final section",
            ],
            "streamingData": ["hlsManifestUrl": "https://test.googlevideo.com/mux.m3u8"],
        ])
        movie = localMovie
        description = localMovie.details.str("shortDescription")
        chapters = Self.parseChapters(description, duration: 36)
        tracks = ["English"]
        source = "All right, so here we are in front of the elephants."
        translation = "好的，现在我们来到了大象展区前面"
        captionDebug = CaptionDebugInfo(
            "当前显示精校字幕 · 来自自动英文字幕",
            "本段已精校到视频 00:36 处",
            progress: "已翻译 18/18 条　已核对 18 条　修订 4 条"
        )
        try await startVOD(.file(pair, [720, 360], ["English"], "English"), media: localMovie,
                           resume: resume, session: session, service: service)
        SimulatorVODHost.retain(server, for: session)
        return true
    }
}

private enum SimulatorVODHost {
    private static let lock = NSLock()
    private static var servers = [UUID: PlaylistServer]()
    static func retain(_ server: PlaylistServer, for id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        for (_, old) in servers { old.stop() }
        servers = [id: server]
    }
}

extension VerbaModel {
    /// Exercise the actual libmpv display layer and decoded clocks against silent local media.
    func reviewVOD() async {
        let directory = URL.cachesDirectory.appendingPathComponent("vod")
        let output = URL.cachesDirectory.appendingPathComponent("vod-report.json")
        var rows = [JSON]()
        func save(_ done: Bool = false) {
            try? (["done":done,"rows":rows] as JSON).data().write(to: output, options: .atomic)
        }
        save()
        try? await Task.sleep(for: .seconds(1))
        for kind in ["file", "dual", "mux", "master", "sabr"] {
            var row: JSON = ["kind":kind]
            do {
                let clip = Clip(id: "test-" + kind, title: "本地点播验证")
                var prefs = Preferences()
                prefs.videoConcurrency = 3
                let playback = Playback(clip: clip, prefs: prefs, profile: Profile())
                playback.related = [clip]
                playback.isMuted = true
                playback.showDiagnostics = true
                let server = try PlaylistServer { name in
                    guard ["movie.mp4","vi-only.mp4","au-only.mp4"].contains(name) else { throw StreamFault.missing }
                    return try Data(contentsOf: directory.appendingPathComponent(name))
                }
                let base = try await server.start().deletingLastPathComponent()
                defer { playback.stop(); server.stop() }
                let fetch: IndexedMedia.Fetch = { request in
                    guard let url = request.url, url.host == "test.googlevideo.com" else { throw StreamFault.invalidHost }
                    let name = url.lastPathComponent
                    guard name.matchesPattern(#"^[A-Za-z0-9-]+\.(mp4|m3u8|m4s|ts)$"#) else { throw StreamFault.invalidHost }
                    try await Task.sleep(for: .milliseconds(50))
                    let data = try Data(contentsOf: directory.appendingPathComponent(name))
                    return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!)
                }
                let movie = try VODFixture.movie(kind)
                playback.movie = movie
                let input: Movie.Source
                if kind == "file" || kind == "dual" {
                    let dual = kind == "dual"
                    let pair = DirectMediaPair(video: base.appendingPathComponent(dual ? "vi-only.mp4" : "movie.mp4"),
                        audio: dual ? base.appendingPathComponent("au-only.mp4") : nil, userAgent: "Fixture",
                        height: 360, hdr: false, width: 640, bitrate: 2_000_000, codec: "avc1", fps: 24)
                    input = .file(pair,[360],[],nil)
                } else { input = try movie.source(height: 0, audio: nil) }
                player = playback
                active = clip
                try await playback.startVOD(input, media: movie, resume: 0, session: playback.generation,
                                             service: playback.service, playlistFetch: fetch,
                                             segmentFetch: { try await VODFixture.fragment($0, directory) })
                for target in [0,18,4] {
                    if target == 18 { playback.seekChapter(Chapter(title: "切换章节", time: 18)) }
                    if target == 4 { playback.seek(4) }
                    for _ in 0..<160 {
                        try await Task.sleep(for: .milliseconds(75))
                        guard playback.error == nil, let state = playback.mpv?.snapshot() else { break }
                        let sample = playback.reviewSample
                        row["engine"] = playback.stats.engine
                        row["height"] = Int(state.size.height)
                        row["audio"] = state.audioRate
                        row["muted"] = state.muted
                        row["peak"] = sample.peak
                        row["limit"] = sample.limit
                        row["position"] = state.position
                        row["languages"] = playback.audio
                        let delta = state.position - Double(target)
                        if state.firstFrame && state.size.height == 360 && state.audioRate == 48000 && state.muted
                            && !state.seeking && !state.paused && !state.buffering && delta > 1 && delta < 4 {
                            row["at\(target)"] = state.position
                            break
                        }
                    }
                    if row["at\(target)"] == nil { break }
                }
                if let error = playback.error { row["error"] = error }
            } catch { row["error"] = error.localizedDescription }
            rows.append(row)
            save()
            player = nil
            active = nil
        }
        save(true)
    }
}

private enum VODFixture {
    static func movie(_ kind: String) throws -> Movie {
        var data: JSON = ["hlsManifestUrl":"https://test.googlevideo.com/\(kind).m3u8"]
        if kind == "sabr" {
            let video: JSON = ["itag":1, "height":360, "width":640, "bitrate":2_000_000,
                               "mimeType":"video/mp4; codecs=\"avc1.42c01e\""]
            let audio: JSON = ["itag":2, "bitrate":96_000, "mimeType":"audio/mp4; codecs=\"mp4a.40.2\""]
            data = ["adaptiveFormats":[video,audio],"serverAbrStreamingUrl":"https://test.googlevideo.com/sabr"]
        }
        return try Movie(["playabilityStatus":["status":"OK"],"streamingData":data,
            "playerConfig":["mediaCommonConfig":["mediaUstreamerRequestConfig":["videoPlaybackUstreamerConfig":"AQID"]]]])
    }

    static func fragment(_ request: URLRequest, _ directory: URL) async throws -> Data {
        try await Task.sleep(for: .milliseconds(95))
        let packet = try Fields(request.httpBody ?? Data())
        let state = try Fields(packet.data[1] ?? Data())
        let clock = Double(state.number[28] ?? 0)/1000
        var data = Data([58,2,8,1])
        func frame(_ type: UInt8, _ body: Data) {
            data.append(type)
            data.append(240)
            withUnsafeBytes(of: UInt32(body.count).littleEndian) { data.append(contentsOf: $0) }
            data += body
        }
        for tag in [1,2] {
            let name = tag == 1 ? "video" : "audio"
            let file = directory.appendingPathComponent(name + ".m3u8")
            let durations = try String(contentsOf: file, encoding: .utf8).split(separator:"\n").compactMap { row -> Double? in
                guard row.hasPrefix("#EXTINF:") else { return nil }
                return Double(row.dropFirst(8).prefix { $0 != "," })
            }
            var header = try Data(contentsOf: directory.appendingPathComponent(tag == 1 ? "vi.mp4" : "ai.mp4"))
            header += Data(count: 4) + Data("sidx".utf8) + Data(count: 8) + Data([0,0,3,232])
            header += Data(count: 10) + Data([0,UInt8(durations.count)])
            for time in durations {
                header += Data(count: 4)
                withUnsafeBytes(of: UInt32((time * 1000).rounded()).bigEndian) { header.append(contentsOf:$0) }
                header += Data(count: 4)
            }
            let index = try SegmentIndex(header)
            guard let n = index.sequence(at: clock) else { continue }
            for id in packet.data[2] == nil ? [0,n] : [n] {
                let bytes = id == 0 ? header : try Data(contentsOf: directory.appendingPathComponent("\(name)\(id-1).m4s"))
                let meta = field(1,tag) + field(3,tag) + field(8,id == 0 ? 1 : 0)
                frame(20,meta + field(9,id) + field(14,bytes.count))
                frame(21,Data([UInt8(tag)]) + bytes)
                frame(22,Data([UInt8(tag)]))
            }
        }
        return data
    }
}
#endif
