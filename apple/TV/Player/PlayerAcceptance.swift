#if VERBA_PLAYER_QA
import Foundation
import UIKit
import AVFoundation

/// Compiled only for a developer's opt-in hardware review, never the shipped target.
extension VerbaModel {
    func reviewPlayerIfRequested() {
        if ProcessInfo.processInfo.arguments.contains("--verba-account-check") {
            reviewAccountVOD()
            return
        }
        guard ProcessInfo.processInfo.arguments.contains("--verba-player-qa") else { return }
        let output = URL.cachesDirectory.appendingPathComponent("verba-player-check.json")
        let symbols = ProcessInfo.processInfo.arguments.filter { $0.hasPrefix("sf=") }
            .map { String($0.dropFirst(3)) }
        var report: JSON = [
            "symbolCount": symbols.count, "unavailable": symbols.filter { !Self.hasInk($0) },
            "identified": profile.owner != "guest",
        ]
        func save() { try? report.data().write(to: output, options: .atomic) }
        save()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.player == nil else { return }
            // Avoid a translation bill, history entry or modifying the saved profile.
            let original = self.profile
            self.profile.mode = .off
            self.playPrivate(Clip(id: "jNQXAC9IVRw", title: "Me at the zoo", channel: "jawed"))
            self.profile = original
            guard let playback = self.player else { return }
            playback.isMuted = true
            var selected = false
            for _ in 0..<300 {
                try? await Task.sleep(for: .milliseconds(100))
                guard self.player === playback else { return }
                if playback.error != nil { report["failure"] = "media"; save(); return }
                if !selected, let track = playback.tracks.first(where: {
                    $0.localizedCaseInsensitiveContains("english") || $0.contains("英语") || $0.contains("英文")
                }) ?? playback.tracks.first {
                    selected = true
                    playback.selectTrack(track)
                }
                guard playback.firstFrame, playback.position >= 2.5, playback.playing else { continue }
                if playback.source.isEmpty && playback.position < 6 { continue }
                playback.toggle()
                try? await Task.sleep(for: .milliseconds(950))
                report["firstFrame"] = playback.firstFrame
                report["paused"] = !playback.playing
                report["caption"] = !playback.source.isEmpty
                report["time"] = playback.position.isFinite ? playback.position : -1
                report["foreground"] = UIApplication.shared.applicationState == .active
                save()
                return
            }
            report["failure"] = "timeout"
            save()
        }
    }

    private static func hasInk(_ name: String) -> Bool {
        let config = UIImage.SymbolConfiguration(pointSize: 36, weight: .medium)
        guard let symbol = UIImage(systemName: name, withConfiguration: config),
              symbol.size.width > 0, symbol.size.height > 0 else { return false }
        let style = UIGraphicsImageRendererFormat()
        style.scale = 1
        style.opaque = false
        let mark = UIGraphicsImageRenderer(size: symbol.size, format: style).image { _ in
            symbol.withTintColor(.white, renderingMode: .alwaysOriginal).draw(at: .zero)
        }
        guard let image = mark.cgImage, let provider = image.dataProvider, let bytes = provider.data else { return false }
        return (bytes as Data).filter { $0 > 100 }.count > 20
    }
}
#endif

#if VERBA_PLAYER_QA && canImport(Libmpv)
extension VerbaModel {
    /// Hardware-only render benchmark. An operator supplies a silent local
    /// 3840x2160 VP9 Profile 2 PQ pattern with an AAC clock, never a media URL.
    func reviewRenderer() {
        let arguments = ProcessInfo.processInfo.arguments
        let control = arguments.contains("--verba-render-control")
        let seekTest = arguments.contains("--verba-render-seek")
        let duration = seekTest ? 260.0 : arguments.contains("--verba-render-short") ? 90.0 : 1801.0
        let file = URL.cachesDirectory.appendingPathComponent("verba-render-hdr30.mp4")
        let report = URL.cachesDirectory.appendingPathComponent("verba-render-check.json")
        var samples = [JSON]()
        func save(_ result: String) {
            let root: JSON = ["control": control, "result": result, "samples": samples]
            try? root.data().write(to: report, options: .atomic)
        }
        if arguments.contains("--verba-render-clean") {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: report)
            TVMediaFailure.clearReview()
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appendingPathComponent("verba-account-result.json"))
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appendingPathComponent("verba-tv-session-stats.json"))
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appendingPathComponent("verba-playback-enable"))
            return
        }
        guard FileManager.default.fileExists(atPath: file.path) else { save("no fixture"); return }
        save("starting")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.player == nil else { save("occupied"); return }
            let clip = Clip(id: "local-render-benchmark", title: "4K HDR 本地渲染验证")
            let p = Playback(clip: clip, prefs: Preferences(), profile: Profile())
            p.related = [clip]
            if seekTest {
                p.chapters = [0, 10, 35, 60, 88, 115, 160, 195, 224, 265, 285].map {
                    Chapter(title: "测试章节 \($0)", time: Double($0))
                }
            }
            p.isMuted = true
            p.showDiagnostics = true
            self.player = p
            self.active = clip
            let pair = DirectMediaPair(video: file, audio: nil, userAgent: "", height: 2160,
                                       hdr: true, width: 3840, codec: "vp9.2", fps: 30)
            p.stats = PlaybackStats(pair)
            do { try p.attachMPV(pair) }
            catch { save("init error"); return }
            let start = ProcessInfo.processInfo.systemUptime
            var began: Double?
            var previous = -1.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                let now = ProcessInfo.processInfo.systemUptime
                guard self.player === p, let engine = p.mpv, p.error == nil else { save("stopped"); return }
                let state = engine.snapshot()
                guard !state.failed && !state.eof else { save("media error"); return }
                if state.firstFrame && state.position > 0 && began == nil { began = now }
                if began == nil && now - start > 20 { save("startup timeout"); return }
                let elapsed = now - (began ?? now)
                guard elapsed >= previous + 1 || elapsed >= duration else { continue }
                previous = elapsed
                var row: JSON = ["elapsed": elapsed, "position": state.position, "duration": state.duration,
                                 "output": state.outputDrops, "decode": state.decodeDrops,
                                 "width": Int(state.size.width), "height": Int(state.size.height),
                                 "decoder": state.decoder, "sampleRate": state.audioRate, "muted": state.muted,
                                 "thermal": ProcessInfo.processInfo.thermalState.rawValue,
                                 "active": UIApplication.shared.applicationState == .active,
                                 "waiting": state.buffering, "paused": state.paused]
                if let value = engine.reviewAVSync { row["avsync"] = value }
                samples.append(row)
                var stats = p.stats
                stats.outputDrops = state.outputDrops
                stats.decodeDrops = state.decodeDrops
                stats.decoder = state.decoder
                stats.videoRate = state.bitrate
                stats.status = "本地渲染验证"
                p.stats = stats
                if elapsed >= duration {
                    save("complete")
                    p.toggle()
                    return
                }
                if samples.count < 6 || samples.count.isMultiple(of: 10) { save("running") }
            }
        }
    }
}
#endif

#if VERBA_PLAYER_QA && canImport(Libmpv)
extension VerbaModel {
    /// One ordinary private open, with no saved position or alternate identity.
    /// A temporary input is consumed once. Report only numeric track metadata.
    func reviewAccountVOD() {
        let input = URL.cachesDirectory.appendingPathComponent("verba-account-sample")
        let output = URL.cachesDirectory.appendingPathComponent("verba-account-result.json")
        try? FileManager.default.removeItem(at: output)
        TVMediaFailure.clearReview()
        guard let id = try? String(contentsOf: input, encoding: .utf8).trimmed else { return }
        do { try FileManager.default.removeItem(at: input) } catch { return }
        guard id.matchesPattern("^[A-Za-z0-9_-]{11}$"), profile.owner != "guest" else { return }
        let original = profile
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.player == nil, self.profile.owner == original.owner else { return }
            if ProcessInfo.processInfo.arguments.contains("--verba-account-metadata") {
                // Official read-only account and catalog endpoints only.
                var row: JSON = ["catalogOnly":true]
                do {
                    let auth = GoogleAuth.shared
                    let token = try await auth.token(original.owner)
                    let channels = try await auth.api("channels", ["part":"id", "mine":"true",
                                                                  "fields":"items(id)"], token: token)
                    let same = channels.rows("items").contains {
                        !$0.str("id").isEmpty && ("channel:" + $0.str("id")).digest == original.owner
                    }
                    row["accountMatches"] = same
                    guard self.profile.owner == original.owner, same else {
                        try? row.data().write(to: output, options: .atomic)
                        return
                    }
                    let fields = "items(id,status(privacyStatus,uploadStatus,embeddable),contentDetails(regionRestriction,contentRating(ytRating)))"
                    let videos = try await auth.api("videos", ["part":"status,contentDetails","id":id,
                                                             "fields":fields], token: token)
                    guard self.profile.owner == original.owner else { return }
                    let item = videos.rows("items").first { $0.str("id") == id }
                    row["listed"] = item != nil
                    if let item {
                        let status = item.object("status")
                        let details = item.object("contentDetails")
                        row["public"] = status.str("privacyStatus") == "public"
                        row["processed"] = status.str("uploadStatus") == "processed"
                        row["embeddable"] = status["embeddable"] as? Bool
                        row["ageFlag"] = details.object("contentRating").str("ytRating") == "ytAgeRestricted"
                        row["regionRulePresent"] = details["regionRestriction"] != nil
                    }
                } catch {
                    row["catalogError"] = (error as? HTTPFailure)?.status ?? -1
                }
                try? row.data().write(to: output, options: .atomic)
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--verba-inspect-metadata") {
                var row: JSON = ["inspectionOnly": true, "sentMedia": false]
                do {
                    let service = self.api
                    let movie = try await service.player(id)
                    try movie.requireAccount(self.api, videoID: id)
                    row["ack"] = movie.accountConfirmed
                    row["duration"] = movie.details.num("lengthSeconds")
                    row["heights"] = movie.heights
                    row["preferredQuality"] = service.prefs.quality
                    // Inspect only the normal SABR request constructor. Do not
                    // start a listener or MPV. The injected sink never uses the network.
                    switch try movie.source(height: service.prefs.quality, audio: nil) {
                    case let .file(pair, heights, _, _):
                        row["route"] = "file"
                        row["heights"] = heights
                        row["height"] = pair.height
                        row["videoCodec"] = DirectVideoCodec(pair.codec)?.rawValue ?? "other"
                        row["fps"] = pair.fps
                        row["hdr"] = pair.hdr
                        row["video"] = movie.directFormats.first { $0.directURL == pair.video }?.itag ?? 0
                        row["audio"] = pair.audio.flatMap { u in movie.directFormats.first { $0.directURL == u }?.itag } ?? 0
                    case .segmented where movie.route == .sabr:
                        let local = try movie.stream(height: service.prefs.quality, audio: nil, service: service,
                                                     fetch: { _ in throw CancellationError() })
                        defer { local.stop() }
                        let spec = local.store.spec
                        row["route"] = "sabr"
                        row["video"] = spec.video.itag
                        row["audio"] = spec.audio.itag
                        row["height"] = spec.video.height
                        row["videoCodec"] = spec.video.videoCodec?.rawValue ?? "other"
                        row["fps"] = spec.video.fps
                        row["hdr"] = spec.video.hdr
                        row["audioAAC"] = spec.audio.codec.hasPrefix("mp4a")
                        do { try await local.store.prepare() }
                        catch is CancellationError { row["sinkStopped"] = true }
                    default:
                        break
                    }
                } catch { row["inspectionFailed"] = true }
                try? row.data().write(to: output, options: .atomic)
                return
            }
            self.profile.mode = .off
            self.playPrivate(Clip(id: id, title: "账号点播验证"))
            self.profile = original
            guard let p = self.player else { return }
            p.isMuted = true
            p.onEnd = nil
            p.showDiagnostics = true
            for _ in 0..<450 {
                try? await Task.sleep(for: .milliseconds(100))
                guard self.player === p else { return }
                if p.error == nil && p.position < 5 { continue }
                break
            }
            let relaySample = p.relay?.sample ?? RelaySample()
            let row: JSON = [
                "signedResponse": p.movie?.accountConfirmed == true, "firstFrame": p.firstFrame,
                "failure": p.error != nil, "position": p.position, "height": p.tvTracks?.height ?? 0,
                "hdr": p.tvTracks?.hdr == true, "codec": p.tvTracks?.codec ?? "",
                "video": p.tvTracks?.videoItag ?? 0, "audio": p.tvTracks?.audioItag ?? 0,
                "actualWidth": Int(p.videoSize.width), "actualHeight": Int(p.videoSize.height),
                "hardware": p.mpv?.snapshot().decoder == "videotoolbox",
                "buffered": p.buffered,
                "video403": relaySample.video403, "audio403": relaySample.audio403,
                "videoRequests": relaySample.videoRequests, "audioRequests": relaySample.audioRequests,
                "chaptersLoaded": p.chapters.count, "relatedLoaded": p.related.count,
            ]
            try? row.data().write(to: output, options: .atomic)
        }
    }
}
#endif
