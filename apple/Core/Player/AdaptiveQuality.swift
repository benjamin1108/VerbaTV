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
    private var nextCheck = 0.0
    private var generation = UUID()

    func cancel(reset: Bool = false) {
        generation = UUID()
        pending?.cancel()
        pending = nil
        candidate?.stop()
        candidate = nil
        if reset { nextCheck = 0 }
    }

    func prepare(movie: Movie, source: LocalStream, budget: Int, clock: @escaping () -> Double,
                 commit: @escaping (LocalStream, URL) -> Bool) {
        guard pending == nil, ProcessInfo.processInfo.systemUptime >= nextCheck else { return }
        nextCheck = ProcessInfo.processInfo.systemUptime + 30
        let token = generation
        pending = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == token {
                    pending = nil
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
                let alternate = try LocalStream(SegmentStore(spec: lower, url: movie.remote))
                candidate = alternate
                let url = try await alternate.start()
                try Task.checkCancellation()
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
                      await source.store.canAdapt,
                      generation == token, !Task.isCancelled, commit(alternate, url) else { return }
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
}
