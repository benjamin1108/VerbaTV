#if DEBUG && targetEnvironment(simulator) && canImport(Libmpv)
import Foundation

extension VerbaModel {
    /// Opt-in, public lecture, muted private playback. No persistent preference
    /// changes, URLs, headers, account identifiers or caption provider calls.
    func reviewBuffer(_ args: [String]) async {
        try? await Task.sleep(for: .seconds(1))
        guard player == nil else { return }
        let url = URL.cachesDirectory.appendingPathComponent("verba-buffer.json")
        let clock = ProcessInfo.processInfo
        var report: JSON = ["signedIn": profile.owner != "guest"]
        var trace = [JSON]()
        func save() {
            report["samples"] = trace
            try? report.data().write(to: url, options: .atomic)
        }
        let original = profile
        profile.mode = .off
        playPrivate(Clip(id: "nykOeWgQcHM", title: "长视频播放测试"))
        profile = original
        guard let playback = player else { return }
        playback.isMuted = true
        playback.preferences.videoConcurrency = args.contains("--verba-single") ? 1 : args.contains("--verba-double") ? 2 : 0
        playback.preferences.speed = 1
        playback.preferences.quality = 1080
        playback.showDiagnostics = true
        report["requested"] = playback.preferences.videoConcurrency
        save()
        let start = clock.systemUptime
        var last = start - 1
        for target in [0, 198, 690, 8] {
            let began = clock.systemUptime
            if target != 0 { playback.seek(Double(target)) }
            var advanced = false
            while true {
                try? await Task.sleep(for: .milliseconds(50))
                guard player === playback else { return }
                let now = clock.systemUptime
                if playback.error != nil || now - began > 40 {
                    report["failedAt"] = target
                    report["error"] = playback.error == nil ? "timeout" : "media"
                    report["reason"] = playback.lastRelaySample.rejection ?? ""
                    report["transport"] = playback.lastRelaySample.lastTransportError
                    save()
                    return
                }
                guard let state = playback.mpv?.snapshot() else { continue }
                if now - last >= 0.48 {
                    let network = playback.reviewSample
                    let entry: JSON = [
                        "t": now - start, "target": target, "clock": state.position,
                        "buffer": state.buffered, "loading": state.buffering, "seeking": state.seeking,
                        "rate": state.bitrate, "height": Int(state.size.height), "decoder": state.decoder,
                        "outputDrops": state.outputDrops, "decodeDrops": state.decodeDrops,
                        "videoBytes": network.videoBytes, "audioBytes": network.audioBytes,
                        "active": network.active, "peak": network.peak, "fallbacks": network.fallbacks,
                        "videoRequests": network.videoRequests, "audioRequests": network.audioRequests,
                        "audioActive": network.audioActive, "transport": network.lastTransportError,
                        "invalidRanges": network.invalidRanges, "retries": network.retries,
                        "cacheBytes": network.cachedBytes, "httpError": network.failure ?? 0,
                    ]
                    trace.append(entry)
                    report["quality"] = playback.qualitySummary
                    last = now
                    save()
                }
                // Never accept the view's optimistic seek position as a decoded frame.
                let delta = state.position - Double(target)
                guard state.firstFrame, state.size.height > 0, !state.paused, !state.buffering,
                      !state.seeking, delta >= 0.08, delta < 40 else { continue }
                if !advanced {
                    report["advance\(target)"] = now - began
                    advanced = true
                }
                if delta >= (target == 0 ? 9.0 : 4.0) { break }
            }
        }
        report["done"] = true
        save()
        if !args.contains("--verba-stay") { closePlayer() }
    }
}
#endif
