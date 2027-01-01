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
        return StreamRequest(video: choice, audio: current.audio, config: current.config, client: current.client)
    }
}

/// Stage a muted MPV session for an automatic downshift. Keep the current player
/// and media clock until the replacement has decoded both tracks at the same position.
@MainActor
final class AdaptiveQuality {
    private var pending: Task<Void, Never>?
    private var candidate: LocalStream?
    private var nextCheck = 0.0
    private var generation = UUID()
    #if canImport(Libmpv) && (os(tvOS) || os(iOS))
    private var standby: MPVSession?
    #endif

    func cancel(reset: Bool = false) {
        generation = UUID()
        pending?.cancel()
        pending = nil
        #if canImport(Libmpv) && (os(tvOS) || os(iOS))
        standby?.shutdown()
        standby = nil
        #endif
        candidate?.stop()
        candidate = nil
        if reset { nextCheck = 0 }
    }

    #if canImport(Libmpv) && (os(tvOS) || os(iOS))
    func prepare(movie: Movie, service: YouTube, source: LocalStream, budget: Int, speed: Double, concurrency: Int,
                 clock: @escaping () -> Double,
                 commit: @escaping (LocalStream, MPVSession, DirectMediaPair) -> Bool) {
        guard pending == nil, ProcessInfo.processInfo.systemUptime >= nextCheck,
              movie.authorized(for: service), movie.route == .sabr, source.store.spec.client == movie.playbackClient,
              let choice = movie.lowerVariant(than: source.store.spec, budget: budget) else { return }
        nextCheck = ProcessInfo.processInfo.systemUptime + 30
        let token = generation
        pending = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == token {
                    pending = nil
                    standby?.shutdown()
                    standby = nil
                    candidate?.stop()
                    candidate = nil
                }
            }
            let owner = UUID()
            guard generation == token, let grant = await source.store.beginHandoff(owner) else { return }
            defer { Task { await source.store.endHandoff(owner) } }
            guard generation == token, !Task.isCancelled, let lower = grant.binding(choice) else { return }
            do {
                let renewal = movie.renewal(for: lower, service: service)
                let alternate = try LocalStream(SegmentStore(spec: lower, url: grant.endpoint.absoluteString,
                    diagnostics: source.store.diagnostics, renewal: renewal, videoFormats: grant.videoFormats))
                candidate = alternate
                await alternate.store.setPlaybackRate(speed)
                await alternate.store.configureConcurrency(concurrency)
                let url = try await alternate.start(resume: clock())
                try Task.checkCancellation()
                let pair = Playback.streamPair(lower, url: url)
                let aspect = pair.width > 0 && pair.height > 0 ? CGFloat(pair.width)/CGFloat(pair.height) : 16.0/9.0
                let ready = try MPVSession(pair: pair, aspect: aspect)
                standby = ready
                ready.load(pair: pair, startAt: clock() + 0.4*speed, speed: speed, muted: true, play: false)
                var realigned = false
                for _ in 0..<450 {
                    try await Task.sleep(for: .milliseconds(15))
                    guard generation == token else { return }
                    let state = ready.snapshot()
                    if await alternate.store.deliveryDenied {
                        await source.store.declineHandoff(owner)
                        return
                    }
                    guard !state.failed, !state.eof else { return }
                    guard state.firstFrame, !state.seeking, state.size.width > 0, state.audioRate > 0 else { continue }
                    let position = clock()
                    if state.position < position && !realigned {
                        realigned = true
                        ready.seek(to: position + 0.6*speed)
                    } else if HandoffTiming.aligned(from: position, to: state.position),
                              await source.store.acceptsHandoff(owner, session: grant), generation == token,
                              commit(alternate, ready, pair) {
                        standby = nil
                        candidate = nil
                        return
                    }
                }
            } catch {
                if error as? StreamFault == .refused || [401, 403, 429].contains((error as? HTTPFailure)?.status ?? 0) {
                    await source.store.declineHandoff(owner)
                }
            }
        }
    }
    #endif
}

enum HandoffTiming {
    static func aligned(from: Double, to: Double) -> Bool {
        from.isFinite && to.isFinite && from >= 0 && to >= from && to - from <= 0.05
    }
}
