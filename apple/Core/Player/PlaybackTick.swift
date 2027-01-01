import AVFoundation
import Foundation

extension Playback {
    func tick() async {
        guard error == nil else { return }
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let engine = mpv {
            let snap = engine.snapshot()
            if let sample = relay?.sample, let reason = sample.rejection,
               snap.failed || snap.eof || pendingJump != nil || !firstFrame || (intended && -stall.timeIntervalSinceNow > 2) {
                failure(VerbaError(reason + (sample.refused == nil ? "，请重试。" : "，已停止请求。")))
                return
            }
            if snap.failed {
                let code = relay?.sample.lastTransportError ?? 0
                failure(VerbaError(code == 0 ? "视频流加载失败，请重试。" : "媒体连接中断（\(code)），请重试。"))
                return
            }
            if snap.size.width > 0 && snap.size.height > 0 && videoSize != snap.size {
                videoSize = snap.size
            }
            if snap.duration > 0 && duration != snap.duration {
                duration = snap.duration
            }
            if snap.firstFrame && !firstFrame {
                firstFrame = true
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let jump = pendingJump, !jump.waiting(position: snap.position, seeking: snap.seeking, now: now) {
                pendingJump = nil
                stall = Date()
            }
            let locating = pendingJump != nil || snap.seeking
            if !locating, snap.position.isFinite, snap.position >= 0, snap.position < 100_000_000 {
                if abs(snap.position - position) > 0.01 {
                    position = snap.position
                    stall = Date()
                }
            }
            let seconds = locating ? 0 : snap.buffered
            if buffered != seconds { buffered = seconds }
            let advancing = firstFrame && intended && !snap.paused && !snap.buffering && !snap.eof && !locating
            let waiting = !firstFrame || locating || (intended && snap.buffering)
            if playing != advancing { playing = advancing }
            if loading != waiting { loading = waiting }
            let fraction = !waiting || seconds <= 0
                ? nil : min(1, seconds / ((firstFrame ? 5 : 1.25) * max(0.1, effectiveSpeed)))
            if progress != fraction { progress = fraction }
            if !intended || snap.paused { stall = Date() }
            if now - lastStatsTime >= 1, let sample = relay?.sample {
                var updated = stats
                let recentDrops = snap.outputDrops > (stats.outputDrops ?? 0) || snap.decodeDrops > (stats.decodeDrops ?? 0)
                if snap.size.height > 0 && updated.quality.hasPrefix("自动") {
                    updated.quality = updated.quality.replacingOccurrences(of: "自动", with: "\(Int(snap.size.height))p")
                }
                updated.videoRate = snap.bitrate
                updated.outputDrops = snap.outputDrops
                updated.decodeDrops = snap.decodeDrops
                updated.decoder = snap.decoder
                updated.record(sample, prior: previousSample, seconds: now - lastStatsTime,
                               intended: intended, waiting: snap.buffering, firstFrame: firstFrame,
                               seeking: locating, frozen: firstFrame && -stall.timeIntervalSinceNow > 1.5,
                               recentDrops: recentDrops)
                previousSample = sample
                lastStatsTime = now
                if stats != updated { stats = updated }
                #if VERBA_PLAYER_QA && os(tvOS)
                TVMediaFailure.saveSessionTelemetry([
                    "accountConfirmed": movie?.accountConfirmed == true,
                    "videoItag": tvTracks?.videoItag ?? 0,
                    "audioItag": tvTracks?.audioItag ?? 0,
                    "targetHeight": tvTracks?.height ?? 0,
                    "hdr": tvTracks?.hdr == true,
                    "width": Int(snap.size.width),
                    "height": Int(snap.size.height),
                    "decoder": snap.decoder,
                    "position": snap.position.isFinite ? snap.position : -1,
                    "duration": snap.duration.isFinite ? snap.duration : -1,
                    "buffered": seconds.isFinite ? seconds : 0,
                    "decodeDrops": snap.decodeDrops,
                    "outputDrops": snap.outputDrops,
                    "videoRequests": sample.videoRequests,
                    "audioRequests": sample.audioRequests,
                    "videoBytes": sample.videoBytes,
                    "audioBytes": sample.audioBytes,
                    "cachedBytes": sample.cachedBytes,
                    "video403": sample.video403,
                    "audio403": sample.audio403,
                    "retries": sample.retries,
                    "fallbacks": sample.fallbacks,
                    "peak": sample.peak,
                    "limit": sample.limit,
                ])
                #endif
            }
            if let stream, now - lastReserveUpdate >= 0.24 {
                lastReserveUpdate = now
                let epoch = seekEpoch
                let snapshot = await stream.store.update(epoch: epoch, position: position, loaded: seconds,
                    speed: effectiveSpeed, active: intended && !locating && navigation.pending == nil,
                    automatic: preferences.quality == 0)
                guard !Task.isCancelled, mpv === engine, epoch == seekEpoch else { return }
                if let snapshot { considerLowerQuality(snapshot, for: stream) }
                guard mpv === engine else { return }
                if intended, waiting || -stall.timeIntervalSinceNow > 2 {
                    let fault = await stream.store.deliveryFailure(at: position)
                    let deferred = await stream.store.waitingForServer
                    guard !Task.isCancelled, mpv === engine, epoch == seekEpoch else { return }
                    if let fault { failure(fault); return }
                    if deferred { stall = Date() }
                }
            }
            if !locating && snap.eof && firstFrame {
                guard intended else { return }
                if preferences.loop {
                    seek(0)
                    resume()
                } else {
                    playing = false
                    intended = false
                    onEnd?()
                }
                return
            }
            if intended, !snap.paused, -stall.timeIntervalSinceNow > 22 {
                failure(URLError(.timedOut))
                return
            }
            if locating { return }
            if firstFrame { onProgress?() }
            if navigation.pending == nil, preferences.sponsorSkip, playing,
                let mark = segments.first(where: { position >= $0.start && position < $0.end }), mark.end != skipEnd
            {
                skipEnd = mark.end
                seek(mark.end)
                show("已跳过赞助内容")
            }
            renderCaptions()
            #if os(iOS)
            MobileMediaSession.shared.publishNowPlaying(for: self)
            #endif
            return
        }
        #endif
        guard let item = av.currentItem else { return }
        let pSize = item.presentationSize
        if pSize.width > 0 && pSize.height > 0 && videoSize != pSize {
            videoSize = pSize
        }
        if item.status == .failed {
            let fault = await stream?.store.deliveryFailure(at: position)
            guard !Task.isCancelled, av.currentItem === item else { return }
            failure(fault ?? item.error ?? StreamFault.missing)
            return
        }
        // AVPlayer may expose the destination clock before it has decoded a frame.
        guard !committingSeek else { return }
        let time = av.currentTime().seconds
        let length = item.duration.seconds
        if length.isFinite, length > 0, duration != length { duration = length }
        if initialSeek && item.status == .readyToPlay {
            let target = duration > 0 ? min(duration, startPosition) : startPosition
            diagnostics.record(.seek, position: target)
            committingSeek = true
            let ok = await av.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled, av.currentItem === item, initialSeek, committingSeek else { return }
            committingSeek = false
            let actual = av.currentTime().seconds
            guard ok, actual.isFinite, abs(actual - target) < 1 else {
                let fault = await stream?.store.deliveryFailure(at: target)
                guard !Task.isCancelled, av.currentItem === item, initialSeek else { return }
                failure(fault ?? VerbaError("未能恢复到上次观看的位置。"))
                return
            }
            initialSeek = false
            position = actual
            stall = Date()
            diagnostics.record(.seekApplied, position: actual)
            renderCaptions()
            if intended { resume() }
            return
        }
        if time.isFinite && time >= 0 && time < 100_000_000 {
            if time != position {
                position = time
                stall = Date()
            }
            let ranges = item.loadedTimeRanges.map(\.timeRangeValue)
            let contiguous = ReservePolicy.loaded(at: time, ranges: ranges)
            if buffered != contiguous { buffered = contiguous }
        }
        let state = av.timeControlStatus
        if state != lastTransportState {
            let stage: PlaybackDiagnostics.Stage = state == .playing ? .playing : (intended ? .waiting : .paused)
            diagnostics.record(stage, position: time, buffered: buffered)
            lastTransportState = state
        }
        playing = state == .playing
        loading = !firstFrame || (intended && av.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        progress =
            movie?.live == true || buffered <= 0
            ? nil : min(1, buffered / ((firstFrame ? 5 : 1.25) * max(0.1, effectiveSpeed)))
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastStatsTime >= 1 {
            var updated = PlaybackStats()
            if pSize.height > 0 { updated.quality = "\(Int(pSize.height))p" }
            let access: AVPlayerItemAccessLog?
            #if compiler(>=6.4)
            if #available(iOS 27, tvOS 27, macOS 27, *) {
                access = await item.accessLog
                guard !Task.isCancelled, av.currentItem === item, !committingSeek else { return }
            } else {
                access = item.accessLog()
            }
            #else
            access = item.accessLog()
            #endif
            if let entry = access?.events.last {
                if entry.indicatedBitrate > 0 { updated.quality += " · 标称 " + PlaybackStats.rate(entry.indicatedBitrate) }
                updated.outputDrops = Int64(entry.numberOfDroppedVideoFrames)
            }
            updated.status = !intended ? "已暂停" : loading ? "正在缓冲" : "播放中"
            updated.engine = "AVPlayer"
            if stats != updated { stats = updated }
            lastStatsTime = now
        }
        if !intended || playing { stall = Date() }
        if intended, !playing, buffered < 0.15, -stall.timeIntervalSinceNow > 2,
            let stream, let fault = await stream.store.deliveryFailure(at: position), !Task.isCancelled,
            av.currentItem === item, !committingSeek, intended, av.timeControlStatus != .playing {
            diagnostics.record(.stall, position: position, buffered: buffered, error: fault)
            failure(fault)
            return
        }
        guard !Task.isCancelled, !committingSeek, av.currentItem === item else { return }
        if intended, !playing, -stall.timeIntervalSinceNow > 1, let stream,
           await stream.store.waitingForServer {
            guard !Task.isCancelled, av.currentItem === item else { return }
            // Honor an explicit service pause without turning it into a new
            // playback request when the generic stall timer would have fired.
            stall = Date()
            return
        }
        if intended, -stall.timeIntervalSinceNow > 18 {
            let fault = await stream?.store.deliveryFailure(at: position)
            guard !Task.isCancelled, av.currentItem === item, intended, !committingSeek,
                  av.timeControlStatus != .playing, -stall.timeIntervalSinceNow > 18 else { return }
            diagnostics.record(.stall, position: position, buffered: buffered, error: fault)
            failure(fault ?? URLError(.timedOut))
            return
        }
        if firstFrame { onProgress?() }
        if navigation.pending == nil, preferences.sponsorSkip, playing,
            let mark = segments.first(where: { position >= $0.start && position < $0.end }), mark.end != skipEnd
        {
            skipEnd = mark.end
            seek(mark.end)
            show("已跳过赞助内容")
        }
        renderCaptions()
        #if os(iOS)
        MobileMediaSession.shared.publishNowPlaying(for: self)
        #endif
    }

}
