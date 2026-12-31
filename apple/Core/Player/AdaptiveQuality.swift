import AVFoundation
import Foundation

extension Movie {
    /// A switch must preserve the exact language/format, not just its translated label.
    func lowerVariant(than current: StreamRequest, budget: Int) -> StreamRequest? {
        let video = current.video
        let options = formats.filter {
            !$0.isAudio && $0.height < video.height && $0.rate > 0 && $0.rate < video.rate
        }.sorted { $0.rate < $1.rate }
        guard let choice = options.last(where: { $0.rate + current.audio.rate <= budget }) ?? options.first
        else { return nil }
        return StreamRequest(video: choice, audio: current.audio, config: current.config)
    }
}

/// Prepare the replacement without removing the playing item. Seeks, manual
/// selection, end of play and interruptions all invalidate this candidate.
@MainActor
final class AdaptiveQuality {
    private var pending: Task<Void, Never>?
    private var candidate: LocalStream?
    private var standby: AVPlayer?
    private var nextCheck = 0.0
    private var generation = UUID()

    func cancel(reset: Bool = false) {
        generation = UUID()
        pending?.cancel()
        pending = nil
        standby?.currentItem?.cancelPendingSeeks()
        standby?.replaceCurrentItem(with: nil)
        standby = nil
        candidate?.stop()
        candidate = nil
        if reset { nextCheck = 0 }
    }

    func prepare(movie: Movie, source: LocalStream, budget: Int, speed: Double,
                 clock: @escaping () -> Double, commit: @escaping (LocalStream, AVPlayer) -> Bool) {
        guard pending == nil, ProcessInfo.processInfo.systemUptime >= nextCheck else { return }
        nextCheck = ProcessInfo.processInfo.systemUptime + 30
        let token = generation
        pending = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == token {
                    pending = nil
                    standby?.replaceCurrentItem(with: nil)
                    standby = nil
                    candidate?.stop()
                    candidate = nil
                }
            }
            let spec = source.store.spec
            let owner = UUID()
            guard let lower = movie.lowerVariant(than: spec, budget: budget),
                  generation == token, await source.store.beginHandoff(owner) else { return }
            defer { Task { await source.store.endHandoff(owner) } }
            guard generation == token, !Task.isCancelled else { return }
            do {
                guard movie.route == .sabr, let urlString = movie.remote?.absoluteString else { return }
                let alternate = try LocalStream(SegmentStore(spec: lower, url: urlString))
                candidate = alternate
                let url = try await alternate.start()
                try Task.checkCancellation()
                let item = AVPlayerItem(url: url)
                item.preferredForwardBufferDuration = 2
                let player = AVPlayer(playerItem: item)
                player.isMuted = true
                player.actionAtItemEnd = .pause
                standby = player
                // AVPlayer requests preceding fragments when attaching a new HLS
                // item. Include decoder preroll and follow the moving playhead.
                let start = max(0, clock() - 16)
                for _ in 0..<10 {
                    try Task.checkCancellation()
                    let current = clock()
                    guard current.isFinite, generation == token else { return }
                    let ready = await alternate.store.contiguous(from: start)
                    if start + ready >= current + 1.5 { break }
                    try await alternate.store.prepareChapter(at: start + ready + 0.002)
                }
                guard await alternate.store.contiguous(from: clock()) >= 1,
                      try await align(player, speed: speed, clock: clock),
                      await source.store.canAdapt,
                      generation == token, !Task.isCancelled, commit(alternate, player) else { return }
                standby = nil
                candidate = nil
                #if STREAM_LAB
                Lab.log("switch \(spec.video.height) \(lower.video.height) \(budget)")
                #endif
            } catch {
                #if STREAM_LAB
                Lab.log("downshiftFailed")
                #endif
            }
        }
    }


    // The original player keeps running until the new item can start at the
    // same position. Never commit a stale seek or a large forward jump.
    private func align(_ player: AVPlayer, speed: Double, clock: () -> Double) async throws -> Bool {
        guard let item = player.currentItem else { return false }
        for _ in 0..<100 {
            try Task.checkCancellation()
            if item.status != .unknown { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard item.status == .readyToPlay else { return false }
        for lead in [0.15, 0.30, 0.50] {
            try Task.checkCancellation()
            let target = clock() + lead * speed
            guard target.isFinite else { return false }
            let time = CMTime(seconds: target, preferredTimescale: 600)
            guard await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) else { return false }
            for _ in 0..<70 {
                try Task.checkCancellation()
                let position = player.currentTime().seconds
                let current = clock()
                if position < current { break }
                if HandoffTiming.aligned(from: current, to: position),
                   ReservePolicy.loaded(at: position, ranges: item.loadedTimeRanges.map(\.timeRangeValue)) >= 0.4 {
                    #if STREAM_LAB
                    Lab.log("aligned \(current) \(position)")
                    #endif
                    return true
                }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        return false
    }
}

enum HandoffTiming {
    static func aligned(from: Double, to: Double) -> Bool {
        from.isFinite && to.isFinite && from >= 0 && to >= from && to - from <= 0.05
    }
}
