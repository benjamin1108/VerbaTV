import Foundation

/// Expose only the chosen variant and sound to MPV. Parallelism belongs to the origin reads,
/// not the loopback HTTP responses. A seek can therefore reuse already completed fragments.
final class VODHLSRelay: MPVRelay {
    struct Origin: Sendable {
        let agent: String
        var fetch: IndexedMedia.Fetch?

        func read(_ part: VODPlaylist.Resource, playlist: Bool = false) async throws -> Data {
            try Task.checkCancellation()
            var request = URLRequest(url: part.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
            request.httpShouldHandleCookies = false
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if let range = part.range {
                request.setValue("bytes=\(range.lowerBound)-\(range.upperBound-1)", forHTTPHeaderField: "Range")
            }
            let limit = part.range?.count ?? (playlist ? 4 : 32) * 1024 * 1024
            let validate: @Sendable (HTTPURLResponse) throws -> Void = { response in
                guard response.url == part.url else { throw StreamFault.invalidHost }
                guard (200..<300).contains(response.statusCode) else {
                    throw HTTPFailure(status: response.statusCode, retry: Int(response.value(forHTTPHeaderField:"Retry-After") ?? "") ?? 0)
                }
                if let range = part.range {
                    guard let total = RelayRange.validated(response, for: range), total >= range.upperBound else {
                        throw StreamFault.truncated
                    }
                } else if response.statusCode != 200 { throw StreamFault.truncated }
                guard response.expectedContentLength <= limit else { throw StreamFault.truncated }
            }
            let bytes: Data
            if let fetch {
                let (value, response) = try await fetch(request)
                try validate(response)
                bytes = value
            } else {
                bytes = try await RangeSession.shared.read(request, limit: limit, validate: validate)
            }
            try Task.checkCancellation()
            guard !bytes.isEmpty, bytes.count <= limit, part.range == nil || bytes.count == limit else {
                throw StreamFault.truncated
            }
            return bytes
        }

        func manifest(_ url: URL) async throws -> VODPlaylist {
            let part = VODPlaylist.Resource(url: url, range: nil, audio: false)
            return try await VODPlaylist(read(part, playlist: true), base: url)
        }
    }

    private let listener: PlaylistServer
    let buffer: VODSegmentBuffer
    let variant: VODPlaylist.Variant
    let heights: [Int]
    let languages: [String]
    let selected: VODPlaylist.Sound?
    var sample: RelaySample { buffer.meter.read() }

    init(url: URL, agent: String, height: Int, language: String?, concurrency: Int,
         fetch: IndexedMedia.Fetch? = nil) async throws {
        let origin = Origin(agent: agent, fetch: fetch)
        let manifest = try await origin.manifest(url)
        let (choice, sounds, sound) = manifest.select(height: height, language: language)
        variant = choice
        heights = manifest.heights
        languages = Array(Set(sounds.map(\.name))).sorted()
        selected = sound
        async let video: VODPlaylist = choice.url == url ? manifest : try await origin.manifest(choice.url)
        var audio: VODPlaylist.Media?
        if let soundURL = sound?.url, soundURL != choice.url {
            audio = try await origin.manifest(soundURL).media(audio: true)
        }
        let ready = try await video.media(audio: false)
        let window = RelayWindow(bitrate: choice.rate, requested: concurrency)
        let buffer = VODSegmentBuffer(origin, video: ready, audio: audio, rate: choice.rate, limit: window.limit)
        self.buffer = buffer
        listener = try PlaylistServer { try await buffer.get($0) }
    }

    func start() async throws -> DirectMediaPair {
        let url = try await listener.start()
        return DirectMediaPair(video: url, audio: nil, userAgent: "", height: variant.height, hdr: variant.hdr,
            width: variant.width, bitrate: variant.rate, codec: variant.codec, fps: variant.frameRate,
            audioLanguage: selected?.url == nil ? selected?.language : nil)
    }
    func stop() {
        listener.stop()
        Task { [buffer] in await buffer.stop() }
    }
}

actor VODSegmentBuffer {
    nonisolated let meter = RelayMeter()
    private let origin: VODHLSRelay.Origin
    private let playlists: [String:Data]
    private let resources: [String:VODPlaylist.Resource]
    private let video: [String]
    private let indices: [String:Int]
    private let limit: Int
    private var closed = false
    private var failure: HTTPFailure?
    private var cache = [String:Data]()
    private var order = [String]()
    private var size = 0
    private struct Flight {
        let token: UUID
        let task: Task<Data, Error>
        var demanded: Bool
    }
    private var loading = [String:Flight]()

    init(_ origin: VODHLSRelay.Origin, video: VODPlaylist.Media, audio: VODPlaylist.Media?, rate: Int, limit: Int) {
        self.origin = origin
        self.video = video.order
        indices = Dictionary(uniqueKeysWithValues: video.order.enumerated().map { ($1,$0) })
        self.limit = limit
        meter.update { $0.limit = limit }
        if let audio {
            let master = """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sound",NAME="Audio",DEFAULT=YES,AUTOSELECT=YES,URI="audio.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=\(max(1,rate)),AUDIO="sound"
            video.m3u8

            """
            playlists = ["master.m3u8": Data(master.utf8), "video.m3u8": video.playlist, "audio.m3u8": audio.playlist]
            resources = video.resources.merging(audio.resources) { old,_ in old }
        } else {
            playlists = ["master.m3u8":video.playlist]
            resources = video.resources
        }
    }

    func stop() {
        closed = true
        for job in loading.values { job.task.cancel() }
        loading.removeAll()
        cache.removeAll()
        order.removeAll()
        size = 0
    }

    func get(_ path: String) async throws -> Data {
        guard !closed else { throw CancellationError() }
        if let bytes = playlists[path] { return bytes }
        if let failure { throw failure }
        guard let resource = resources[path] else { throw StreamFault.missing }
        if let id = indices[path] {
            // A distant MPV read supersedes lookahead, never an actual consumer.
            for (key, flight) in loading where !flight.demanded && !(id..<id+limit).contains(indices[key] ?? -1) {
                flight.task.cancel()
                loading[key] = nil
            }
        }
        let hit = cache[path]
        if hit == nil { schedule(path, resource, demand: true) }
        if let id = indices[path], limit > 1 {
            for index in (id+1)..<min(video.count,id+limit) {
                let key = video[index]
                guard loading.keys.filter({ indices[$0] != nil }).count < limit else { break }
                if let next = resources[key], cache[key] == nil { schedule(key, next, demand: false) }
            }
        }
        if let hit {
            meter.update { $0.cachedBytes += Int64(hit.count) }
            return hit
        }
        guard let job = loading[path] else { throw StreamFault.missing }
        return try await job.task.value
    }

    private func schedule(_ path: String, _ resource: VODPlaylist.Resource, demand: Bool) {
        if loading[path] != nil {
            if demand { loading[path]?.demanded = true }
            return
        }
        let token = UUID()
        let task = Task { try await download(path, resource, token) }
        loading[path] = Flight(token: token, task: task, demanded: demand)
    }

    private func download(_ path: String, _ resource: VODPlaylist.Resource, _ token: UUID) async throws -> Data {
        guard !closed, failure == nil, loading[path]?.token == token else { throw CancellationError() }
        meter.begin(audio: resource.audio)
        defer {
            if loading[path]?.token == token { loading[path] = nil }
            meter.end(audio: resource.audio)
        }
        do {
            let data = try await origin.read(resource)
            guard !closed, failure == nil, loading[path]?.token == token else { throw CancellationError() }
            meter.update { if resource.audio { $0.audioBytes += Int64(data.count) } else { $0.videoBytes += Int64(data.count) } }
            cache[path] = data
            order.append(path)
            size += data.count
            while size > 48*1024*1024 || order.count > 64 {
                size -= cache.removeValue(forKey: order.removeFirst())?.count ?? 0
            }
            return data
        } catch let error as HTTPFailure where [401,403,429].contains(error.status) {
            failure = error
            meter.update { $0.failure = error.status; $0.failedTrack = resource.audio ? "音频" : "视频" }
            for (id, job) in loading where id != path { job.task.cancel() }
            throw error
        }
    }
}
