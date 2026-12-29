import Foundation

// sidx defines the exact duration of every fragment. Sequence numbers begin at one.
struct SegmentIndex {
    let header: Data
    let durations: [Double]
    let starts: [Double]
    init(_ data: Data) throws {
        guard let box = data.range(of: Data("sidx".utf8)), box.lowerBound >= 4 else { throw StreamFault.missing }
        header = Data(data.prefix(box.lowerBound - 4))
        var reader = WireReader(data[box.upperBound...])
        let version = try reader.byte()
        _ = try reader.take(7)
        let scale = try reader.uint(4)
        guard scale > 0, version <= 1 else { throw StreamFault.truncated }
        _ = try reader.take(version == 0 ? 10 : 18)
        let count = try reader.uint(2)
        guard count > 0, count * 12 <= reader.available else { throw StreamFault.truncated }
        var times = [Double]()
        var offsets = [Double]()
        var total: Double = 0
        for _ in 0..<count {
            _ = try reader.uint(4)
            let ticks = try reader.uint(4)
            _ = try reader.uint(4)
            guard ticks > 0 else { throw StreamFault.truncated }
            offsets.append(total)
            times.append(Double(ticks) / Double(scale))
            total += times.last!
        }
        durations = times
        starts = offsets
    }
    func playlist(_ tag: Int) -> Data {
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-TARGETDURATION:\(Int(ceil(durations.max() ?? 10)))",
            "#EXT-X-MEDIA-SEQUENCE:1", "#EXT-X-MAP:URI=\"\(tag)-0.mp4\"",
        ]
        for (i, time) in durations.enumerated() {
            lines.append("#EXTINF:\(time),")
            lines.append("\(tag)-\(i+1).m4s")
        }
        lines.append("#EXT-X-ENDLIST\n")
        return Data(lines.joined(separator: "\n").utf8)
    }
}

actor SegmentStore {
    let spec: StreamRequest
    private var remote: String
    private var cookie: Data?
    private var requestNumber = 0
    private var indexes = [Int: SegmentIndex]()
    private var cache = [String: Data]()
    private var order = [String]()
    private var size = 0
    private var inflight: Task<Void, Error>?
    private var stopped = false
    private(set) var denied = false
    init(spec: StreamRequest, url: String) {
        self.spec = spec
        remote = url
    }

    func prepare() async throws {
        try await request(at: 0)
        guard indexes[spec.audio.itag] != nil, indexes[spec.video.itag] != nil else { throw StreamFault.missing }
    }

    func stop() {
        stopped = true
        inflight?.cancel()
        cache.removeAll()
    }

    private func request(at time: Int) async throws {
        for _ in 0..<3 {
            try Task.checkCancellation()
            guard !stopped, let endpoint = URL(string: remote + "&rn=\(requestNumber)"),
                endpoint.scheme == "https", endpoint.host?.hasSuffix(".googlevideo.com") == true,
                endpoint.user == nil, endpoint.port == nil || endpoint.port == 443
            else { throw StreamFault.invalidHost }
            requestNumber += 1
            var req = URLRequest(url: endpoint, timeoutInterval: 22)
            req.httpMethod = "POST"
            req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            req.setValue(YouTube.agent, forHTTPHeaderField: "User-Agent")
            req.httpBody = spec.encode(position: time, cookie: cookie)
            let response: StreamResponse
            do {
                response = try StreamResponse(await Transport.fetch(req, limit: 48 * 1024 * 1024))
            } catch StreamFault.refused {
                denied = true
                throw StreamFault.refused
            }
            guard !stopped else { throw CancellationError() }
            if let next = response.redirect {
                remote = next
                continue
            }
            cookie = response.cookie ?? cookie
            for part in response.parts where [spec.audio.itag, spec.video.itag].contains(part.track) {
                if part.index == 0 {
                    if indexes[part.track] == nil { indexes[part.track] = try SegmentIndex(part.data) }
                } else if part.index > 0 {
                    let id = "\(part.track)-\(part.index)"
                    if cache[id] == nil {
                        cache[id] = part.data
                        size += part.data.count
                        order.append(id)
                    }
                }
            }
            while size > 40 * 1024 * 1024 && order.count > 2 {
                size -= cache.removeValue(forKey: order.removeFirst())?.count ?? 0
            }
            return
        }
        throw StreamFault.expired
    }

    func read(_ path: String) async throws -> Data {
        let video = spec.video
        let audio = spec.audio
        if path == "master.m3u8" {
            let peak = max(1_000_000, video.rate + audio.rate)
            return Data(
                """
                #EXTM3U
                #EXT-X-VERSION:7
                #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="original",NAME="Audio",DEFAULT=YES,AUTOSELECT=YES,URI="\(audio.itag).m3u8"
                #EXT-X-STREAM-INF:BANDWIDTH=\(peak),CODECS="\(video.codec),\(audio.codec)",AUDIO="original"
                \(video.itag).m3u8\n
                """.utf8)
        }
        let components = path.split(whereSeparator: { $0 == "-" || $0 == "." })
        guard let first = components.first, let tag = Int(first), let idx = indexes[tag] else {
            throw StreamFault.missing
        }
        if path == "\(tag).m3u8" { return idx.playlist(tag) }
        guard components.count == 3, let n = Int(components[1]), n >= 0, n <= idx.durations.count else {
            throw StreamFault.missing
        }
        if n == 0 { return idx.header }
        let id = "\(tag)-\(n)"
        if let data = cache[id] { return data }
        guard !denied else { throw StreamFault.refused }
        // Coalesce parallel AVPlayer video and audio requests. A seek may miss that batch.
        if let task = inflight { _ = try? await task.value }
        for offset in [50, 500, 0] {
            if let data = cache[id] { return data }
            try Task.checkCancellation()
            let start = Int(idx.starts[n - 1] * 1000) + min(offset, Int(idx.durations[n - 1] * 500))
            let task = Task { try await self.request(at: start) }
            inflight = task
            do { try await task.value } catch {
                inflight = nil
                throw error
            }
            inflight = nil
        }
        guard let data = cache[id] else { throw StreamFault.truncated }
        return data
    }
}
