#if DEBUG && targetEnvironment(simulator)
    import Foundation
    import AVFoundation
    import UIKit

    /// Opt-in smoke check. Never invoked on hardware or in a distributable build.
    extension VerbaModel {
        func simulateIfRequested() {
            let args = ProcessInfo.processInfo.arguments
            #if canImport(Libmpv)
            if args.contains("--verba-vod-qa") {
                Task { await reviewVOD() }
                return
            }
            if args.contains("--verba-check-buffer") {
                Task { await reviewBuffer(args) }
                return
            }
            #endif
            guard args.contains("--verba-check-public-clip") else { return }
            Task {
                try? await Task.sleep(for: .seconds(2))
                let url = URL.documentsDirectory.appendingPathComponent("verba-smoke.json")
                var report: JSON = [:]
                func write() {
                    guard JSONSerialization.isValidJSONObject(report) else { return }
                    try? report.data().write(to: url, options: .atomic)
                }
                do {
                    report["fonts"] = ["PlusJakartaSans-Regular", "NotoSansSC-Thin"].map {
                        UIFont(name: $0, size: 24) != nil
                    }
                    let api = YouTube()
                    let search = try await api.feed("search", query: "Swift WWDC")
                    report["results"] = search.items.count
                    report["pagination"] = search.token != nil
                    if let token = search.token {
                        let more = try await api.feed("search", query: "Swift WWDC", token: token)
                        report["newResults"] = Set(more.items.map(\.id)).subtracting(search.items.map(\.id)).count
                    }
                    write()
                    let clip = Clip(id: "jNQXAC9IVRw", title: "Me at the zoo", channel: "jawed")
                    let movie = try await api.player(clip.id)
                    let list = movie.captions.compactMap(CaptionSource.init)
                    let selected = try await CaptionSource.select(list, manual: nil)
                    report["cues"] = selected?.1.count ?? 0
                    report["heights"] = movie.heights
                    write()
                    playPrivate(clip)
                    guard let player else { throw VerbaError("没有播放器") }
                    player.isMuted = true
                    for _ in 0..<160 {
                        try await Task.sleep(for: .milliseconds(100))
                        guard self.player === player else { return }
                        if let error = player.error { throw VerbaError(error) }
                        if player.firstFrame && player.position > 0.5 { break }
                    }
                    report["firstFrame"] = player.firstFrame
                    report["clock"] = player.position
                    if let name = selected?.0.name { player.selectTrack(name) }
                    if let tracks = try? await player.av.currentItem?.asset.loadTracks(withMediaType: .audio) {
                        report["audioTracks"] = tracks.count
                    }
                    try await Task.sleep(for: .seconds(2))
                    if let item = player.av.currentItem {
                        report["enabledAudio"] =
                            item.tracks.filter { $0.assetTrack?.mediaType == .audio && $0.isEnabled }.count
                        report["enabledVideo"] =
                            item.tracks.filter { $0.assetTrack?.mediaType == .video && $0.isEnabled }.count
                        if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
                            report["audioOptions"] = group.options.count
                            report["audioSelected"] = item.currentMediaSelection.selectedMediaOption(in: group) != nil
                        }
                    }
                    #if canImport(Libmpv)
                    if let state = player.mpv?.snapshot() {
                        report["engine"] = player.stats.engine
                        report["peak"] = player.reviewSample.peak
                        report["enabledAudio"] = state.audioRate > 0 ? 1 : 0
                        report["enabledVideo"] = state.size.height > 0 ? 1 : 0
                        report["audioSelected"] = state.audioRate > 0
                    }
                    #endif
                    report["visibleCaption"] = !player.source.isEmpty
                    player.toggle()
                    let previous = player.position
                    try await Task.sleep(for: .milliseconds(450))
                    report["paused"] = !player.playing && abs(player.position - previous) < 0.25
                    write()
                    player.seek(11)
                    player.resume()
                    try await Task.sleep(for: .seconds(2))
                    guard self.player === player else { return }
                    let afterSeek = player.position
                    guard afterSeek.isFinite else { throw VerbaError("跳转后没有可用的播放时钟。") }
                    report["afterSeek"] = afterSeek
                    report["resumed"] = player.playing
                    report["complete"] = true
                } catch { report["failure"] = error.localizedDescription }
                write()
            }
        }
    }
#endif
