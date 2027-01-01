import Foundation
import Network

/// NWConnection events and the serial URLSession delegate queue share the same
/// dispatch queue. Task callbacks never touch player state or run on the UI thread.
final class RelayDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let meter = RelayMeter()
    private var routes = [Int: RelayDownload]()
    private var clients = [ObjectIdentifier: RelayDownload]()
    private var stopped = false
    private var waiting = [ObjectIdentifier]()
    // FFmpeg keeps the old socket until the seek response is accepted.
    // Only the newest video reader may ask the origin for additional data.
    private var videoReaders = [ObjectIdentifier]()
    private var prepared = [ObjectIdentifier: RelayDownload]()

    // Keep at most one validated first block per track until the local reader
    // is ready. Do not send a second request or wait for the block to finish.
    func prepare(session: URLSession, request: URLRequest, window: RelayWindow) {
        guard !stopped, window.segmented else { return }
        let client = RelayDownload(session, request, window, self)
        prepared[ObjectIdentifier(window)] = client
        clients[ObjectIdentifier(client)] = client
        client.begin()
    }

    func serve(_ conn: NWConnection, session: URLSession, request: URLRequest, window: RelayWindow) {
        guard !stopped else { conn.cancel(); return }
        if let status = meter.read().refused {
            let raw = Data("HTTP/1.1 \(status) Rejected\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
            conn.send(content: raw, isComplete: true, completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        let pending = request.httpMethod == "GET" ? prepared.removeValue(forKey: ObjectIdentifier(window)) : nil
        let range = RelayRange(request.value(forHTTPHeaderField: "Range"))
        let client: RelayDownload
        if let pending, range?.start == 0, range?.end == nil {
            client = pending
        } else {
            pending?.close()
            client = RelayDownload(session, request, window, self)
            clients[ObjectIdentifier(client)] = client
        }
        conn.stateUpdateHandler = { [weak client] state in
            switch state {
            case .failed, .cancelled: client?.readerClosed()
            default: break
            }
        }
        // Detect a seek even while the old origin is stalled, before its next send.
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak client] _, _, done, error in
            if done || error != nil { client?.readerClosed() }
        }
        if window.paceVideo, request.httpMethod == "GET", range != nil {
            videoReaders.append(ObjectIdentifier(client))
        }
        client.connect(conn, request: request)
    }

    func stop() {
        stopped = true
        for client in Array(clients.values) { client.close() }
    }

    /// During a seek the old decoder socket may still be reading. A new
    /// range must not silently exceed the shared limit, even with one lane.
    fileprivate func overlapsAudio(_ reader: RelayDownload, _ offset: Int) -> Bool {
        guard !reader.video, reader.window.audioSpacing > 0 else { return false }
        return routes.values.contains { $0 !== reader && $0.window === reader.window && $0.containsOffset(offset) }
    }

    fileprivate func waitForLane(_ reader: RelayDownload, _ offset: Int) -> Bool {
        guard reader.video ? reader.window.paceVideo : reader.window.audioSpacing > 0 else { return false }
        let key = ObjectIdentifier(reader)
        waiting.removeAll { $0 == key }
        guard reader.video ? meter.read().active >= reader.window.limit : overlapsAudio(reader, offset) else { return false }
        waiting.append(key)
        return true
    }

    fileprivate func canRefill(_ reader: RelayDownload) -> Bool {
        guard reader.window.paceVideo, let newest = videoReaders.last else { return true }
        return newest == ObjectIdentifier(reader)
    }

    fileprivate func remove(_ client: RelayDownload) {
        let id = ObjectIdentifier(client)
        let wasNewest = videoReaders.last == id
        videoReaders.removeAll { $0 == id }
        if wasNewest, !stopped, let prior = videoReaders.last {
            clients[prior]?.resumeWhenFree()
        }
        waiting.removeAll { $0 == ObjectIdentifier(client) }
        clients[ObjectIdentifier(client)] = nil
        let key = ObjectIdentifier(client.window)
        if prepared[key] === client { prepared[key] = nil }
    }

    // During a seek FFmpeg may keep the old socket open until the new
    // response arrives. Give up speculative work before borrowing a lane.
    fileprivate func prioritize(_ reader: RelayDownload) {
        guard reader.video, meter.read().active >= reader.window.limit else { return }
        for other in clients.values where other !== reader && other.window === reader.window {
            if other.yieldLookahead() || other.yieldStream() { break }
        }
    }

    fileprivate func register(_ job: URLSessionDataTask, _ owner: RelayDownload) {
        routes[job.taskIdentifier] = owner
        if owner.video {
            meter.update { $0.videoRequests += 1; $0.active += 1; $0.peak = max($0.peak, $0.active) }
        } else { meter.update { $0.audioRequests += 1; $0.audioActive += 1 } }
    }

    fileprivate func discard(_ id: Int) {
        guard let owner = routes.removeValue(forKey: id) else { return }
        meter.update { if owner.video { $0.active -= 1 } else { $0.audioActive -= 1 } }
        if !stopped {
            let ready = waiting.reversed().compactMap { clients[$0] }.filter { $0.window === owner.window }
            waiting.removeAll { clients[$0] == nil || clients[$0]?.window === owner.window }
            for reader in ready { reader.resumeWhenFree() }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let owner = routes[dataTask.taskIdentifier], let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        completionHandler(owner.header(dataTask, http) ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        routes[dataTask.taskIdentifier]?.receive(dataTask, data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let client = routes[task.taskIdentifier]
        discard(task.taskIdentifier)
        client?.complete(task, error)
    }
}

private final class RelayDownload: @unchecked Sendable {
    private final class Block {
        let task: URLSessionDataTask
        var span: Range<Int>?
        var bytes = Data()
        var complete = false
        var retried = false

        init(_ task: URLSessionDataTask, _ span: Range<Int>?) {
            self.task = task
            self.span = span
        }
    }

    private var conn: NWConnection?
    private let session: URLSession
    private var original: URLRequest
    let window: RelayWindow
    private let owner: RelayDelegate
    private let requested: RelayRange?
    private var blocks = [Block]()
    private var sentHeader = false
    private var closed = false
    private var cursor = 0
    private var end = Int.max
    private var next = 0
    private var inFlight = 0
    private var firstPayload: (time: Double, count: Int)?
    private var constrained: Bool?
    private var suspended = false
    private var parallel = false
    private var resumedRange: Range<Int>?
    private var tookPriority = false
    // MPV asks for an open-ended range for normal playback. In the
    // single automatic video lane two consecutive blocks fit the same
    // 8 MiB budget. Stream this bounded read through the small seek cache.
    private var coalescing: Bool {
        window.paceVideo && window.limit == 1 && requested?.end == nil && parallel
    }
    private var nextAudioRead = 0.0
    private var orphanedAudio = false
    private var waitingForAudio = false
    private var cadence = VideoCadence()
    private var waitingForVideo = false

    var video: Bool { !window.audio }
    // Keep the loopback write queue short. Sending a whole prefetched block
    // here makes a slow reader look ready for the next origin request.
    private var highWater: Int { video ? 512 * 1024 : 96 * 1024 }

    init(_ session: URLSession, _ request: URLRequest, _ window: RelayWindow, _ owner: RelayDelegate) {
        self.session = session
        self.original = request
        self.window = window
        self.owner = owner
        requested = RelayRange(request.value(forHTTPHeaderField: "Range"))
    }

    func containsOffset(_ offset: Int) -> Bool {
        blocks.contains { !$0.complete && $0.span?.contains(offset) == true }
    }

    // FFmpeg often replaces its reader several times during a jump. Complete
    // only the already-started, bounded audio block, never start its successor.
    func readerClosed() {
        guard !closed, !orphanedAudio else { return }
        if !video, window.audioSpacing > 0, parallel, blocks.count == 1,
           let block = blocks.first, !block.complete, block.span != nil, !block.retried {
            orphanedAudio = true
            let old = conn
            conn = nil
            old?.cancel()
            return
        }
        close()
    }

    // FFmpeg can wait for the new response before closing its old socket.
    // Park the old reader at the first missing byte without losing its prefix.
    func yieldStream() -> Bool {
        guard coalescing, let block = blocks.first, !block.complete, let span = block.span else { return false }
        next = span.lowerBound + block.bytes.count
        block.span = span.lowerBound..<next
        block.complete = true
        if window.total != nil { window.store(block.bytes, at: span.lowerBound) }
        suspended = false
        owner.discard(block.task.taskIdentifier)
        block.task.cancel()
        resumeWhenFree()
        return true
    }

    func yieldLookahead() -> Bool {
        guard blocks.count > 1, let tail = blocks.last, let span = tail.span,
              !tail.complete, !tail.retried else { return false }
        next = span.lowerBound
        blocks.removeLast()
        owner.discard(tail.task.taskIdentifier)
        tail.task.cancel()
        return true
    }

    func connect(_ connection: NWConnection, request: URLRequest) {
        conn = connection
        original = request
        guard parallel else { begin(); return }
        if let total = window.total {
            sendHeader(total: total)
            drain()
        }
    }

    func begin() {
        guard window.segmented, let requested, original.httpMethod == "GET" else {
            start(original)
            return
        }
        next = requested.start
        cursor = next
        end = min(requested.end ?? Int.max, window.total ?? Int.max)
        guard next < end else { start(original); return }
        if let cached = window.nextCached(from: next, until: end), let total = window.total {
            if cached.lowerBound == next { sendHeader(total: total) }
        } else if end - next <= window.blockSize && !window.paceVideo && !owner.overlapsAudio(self, next) {
            // No speculative requests for small probes, suffix ranges or short tails.
            start(original)
            return
        }
        parallel = true
        schedule()
    }

    private func start(_ req: URLRequest, span: Range<Int>? = nil) {
        guard owner.meter.read().refused == nil else { finish(); return }
        let task = session.dataTask(with: req)
        task.priority = blocks.isEmpty ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
        blocks.append(Block(task, span))
        owner.register(task, self)
        task.resume()
    }

    // One 1 MiB block covers about 65 s of 128 kbps audio. The local socket
    // can accept the entire block long before the player consumes it. Pace
    // only additional origin reads on that socket, never a new seek or cache
    // hit. Keep the gap well below the demuxer's 20 s network timeout.
    private func deferAudioRead() -> Bool {
        guard !video, window.audioSpacing > 0 else { return false }
        if waitingForAudio { return true }
        let continuation = cursor > (requested?.start ?? 0) && next == window.audioEdge ? window.audioAfter : 0
        let remaining = max(nextAudioRead, continuation) - ProcessInfo.processInfo.systemUptime
        guard remaining > 0, let queue = session.delegateQueue.underlyingQueue else { return false }
        waitingForAudio = true
        queue.asyncAfter(deadline: .now() + remaining) { [weak self] in
            guard let self, !self.closed else { return }
            self.waitingForAudio = false
            self.schedule()
        }
        return true
    }

    // One pacing window per reader. The first seek read remains immediate and
    // completed blocks never have to wait behind a timer for more network I/O.
    private func deferVideoRead(bytes: Int) -> Bool {
        guard window.paceVideo, let queue = session.delegateQueue.underlyingQueue else { return false }
        if waitingForVideo { return true }
        let wait = cadence.delay(now: ProcessInfo.processInfo.systemUptime, count: bytes,
                                 bitrate: window.bitrate, lanes: window.limit)
        guard wait > 0 else { return false }
        waitingForVideo = true
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, !self.closed else { return }
            self.waitingForVideo = false
            self.schedule()
        }
        return true
    }

    fileprivate func resumeWhenFree() {
        // Recompute the range after the old task has committed its cache block.
        session.delegateQueue.underlyingQueue?.async { [weak self] in
            guard let self else { return }
            if self.blocks.isEmpty { self.schedule() }
            else { self.drain() }
        }
    }

    private func schedule() {
        guard parallel, !closed, !orphanedAudio, inFlight < highWater else { return }
        // Stream the requested bytes immediately. Wait until the initial probe is
        // actually consumed before opening speculative lanes on an index-only read.
        let warm = cursor - (requested?.start ?? 0) >= (video ? 64 : 16) * 1024
        let count = sentHeader && warm ? window.limit : 1
        while blocks.count < count && next < end && inFlight < highWater {
            let current = owner.meter.read()
            if current.refused != nil { finish(); return }
            let chunk = window.chunkSize(at: next - (requested?.start ?? 0), constrained: constrained ?? true)
            let capacity = coalescing ? 2 * chunk : chunk
            var upper = next + min(end - next, capacity)
            if let cached = window.nextCached(from: next, until: upper) {
                if cached.lowerBound == next {
                    // Keep cached bytes behind earlier origin blocks and pace
                    // them through the same bounded local send queue.
                    guard blocks.isEmpty else { return }
                    if !sentHeader, let total = window.total, conn != nil {
                        end = min(end,total)
                        sendHeader(total: total)
                    }
                    guard sentHeader else { return }
                    let length = min(cached.count, highWater - inFlight)
                    guard let bytes = window.cached(next..<(next + length)) else { close(); return }
                    next += length
                    owner.meter.update { $0.cachedBytes += Int64(length) }
                    write(bytes)
                    if next == end { finish(); return }
                    continue
                }
                upper = cached.lowerBound
            }
            guard owner.canRefill(self) else { return }
            if !blocks.isEmpty && (video ? current.active : current.audioActive) >= window.limit { return }
            // The first response of a new wave may still be outstanding even
            // when the reader delivered many bytes in the preceding wave.
            // Open the next lane only behind a validated, advancing range.
            if window.paceVideo, let previous = blocks.last, !previous.complete,
               previous.bytes.count < 64 * 1024 { return }
            if blocks.isEmpty && !tookPriority {
                tookPriority = true
                owner.prioritize(self)
                // Yielding a streaming reader may have filled the gap.
                if coalescing { continue }
            }
            if owner.waitForLane(self, next) || deferAudioRead() || deferVideoRead(bytes: upper - next) { return }
            if !video && window.audioSpacing > 0 {
                let fraction = Double(upper - next) / Double(window.blockSize)
                nextAudioRead = ProcessInfo.processInfo.systemUptime + fraction * window.audioSpacing
                window.audioEdge = upper
                window.audioAfter = nextAudioRead
            }
            var req = original
            req.setValue("bytes=\(next)-\(upper - 1)", forHTTPHeaderField: "Range")
            start(req, span: next..<upper)
            next = upper
        }
    }

    func header(_ task: URLSessionDataTask, _ http: HTTPURLResponse) -> Bool {
        guard let block = blocks.first(where: { $0.task === task }) else { return false }
        if http.statusCode >= 400 {
            owner.meter.update {
                if http.statusCode == 403 {
                    if video { $0.video403 += 1 } else { $0.audio403 += 1 }
                }
                // An unsupported metadata probe or a read past EOF does
                // not invalidate subsequent media requests on this stream.
                if $0.refused == nil, http.statusCode != 416,
                   original.httpMethod != "HEAD" || [401, 403, 429].contains(http.statusCode) {
                    $0.failure = http.statusCode
                    $0.failedTrack = video ? "视频" : "音频"
                    #if os(tvOS) || os(macOS)
                    $0.failedRequest = RelayRefusal(
                        status: http.statusCode, video: video, head: original.httpMethod == "HEAD",
                        offset: block.span?.lowerBound ?? resumedRange?.lowerBound ?? requested?.start,
                        speculative: blocks.first !== block, attached: conn != nil,
                        active: video ? $0.active : $0.audioActive,
                        videoBytes: $0.videoBytes, audioBytes: $0.audioBytes,
                        videoRequests: $0.videoRequests, audioRequests: $0.audioRequests)
                    #endif
                }
            }
            if !sentHeader { forwardHeader(http) }
            finish()
            return false
        }
        if let span = block.span {
            guard let total = RelayRange.validated(http, for: span), window.accept(http, total: total) else {
                owner.meter.update { $0.invalidRanges += 1 }
                fallback()
                return false
            }
            block.span = span.lowerBound..<min(span.upperBound, total)
            if !sentHeader {
                end = min(end, total)
                next = min(next, end)
                if conn != nil { sendHeader(total: total) }
            }
        } else if let resumedRange {
            guard let total = RelayRange.validated(http, for: resumedRange),
                  window.accept(http, total: total) == true else { close(); return false }
        } else {
            forwardHeader(http)
            if original.httpMethod == "HEAD" { finish(); return false }
        }
        return true
    }

    func receive(_ task: URLSessionDataTask, _ data: Data) {
        guard !data.isEmpty, let block = blocks.first(where: { $0.task === task }) else { return }
        owner.meter.update {
            if video { $0.videoBytes += Int64(data.count) } else { $0.audioBytes += Int64(data.count) }
        }
        if let span = block.span {
            guard data.count <= span.count - block.bytes.count else { fallback(); return }
            let opening = block.bytes.count < 64 * 1024
            block.bytes.append(data)
            if coalescing {
                if conn != nil { drain() }
                regulate(block)
                return
            }
            // Refill at the validated origin boundary, before a large single
            // callback fills the local write queue. The very first probe still
            // needs the player to consume 64 KiB (the warm check in schedule).
            if window.paceVideo, opening, block.bytes.count >= 64 * 1024, blocks.last === block,
               cursor > (requested?.start ?? 0), conn != nil { schedule() }
            if constrained == nil, window.limit > 1, span.lowerBound == requested?.start {
                let now = ProcessInfo.processInfo.systemUptime
                if let first = firstPayload, block.bytes.count >= 64 * 1024 {
                    let bytes = block.bytes.count - first.count
                    let bps = Double(bytes) * 8 / max(0.001, now - first.time)
                    constrained = bps < Double(window.bitrate) * 1.4
                } else if firstPayload == nil {
                    firstPayload = (now, data.count)
                    if data.count >= 64 * 1024 { constrained = false }
                }
                if let constrained { window.observedTransfer(constrained: constrained, now: now) }
            }
            if conn != nil, blocks.first === block, inFlight < highWater {
                if cursor == span.lowerBound + block.bytes.count - data.count && data.count <= highWater - inFlight {
                    write(data)
                    schedule()
                } else {
                    drain()
                }
            }
        } else {
            if let resumedRange, data.count > resumedRange.upperBound - cursor { close(); return }
            write(data)
            if inFlight >= highWater && !suspended {
                suspended = true
                task.suspend()
            }
        }
    }

    func complete(_ task: URLSessionTask, _ error: Error?) {
        guard let block = blocks.first(where: { $0.task === task }) else { return }
        if let error { owner.meter.update { $0.lastTransportError = (error as NSError).code } }
        guard let span = block.span else {
            if error != nil { close() } else { finish() }
            return
        }
        if orphanedAudio {
            if error == nil, block.bytes.count == span.count, window.total != nil {
                window.store(block.bytes, at: span.lowerBound)
            }
            close()
            return
        }
        if error != nil || block.bytes.count != span.count {
            guard owner.meter.read().refused == nil else { finish(); return }
            guard owner.canRefill(self) else { close(); return }
            // A reset before the first payload is common on reused connections.
            // Retry the missing bytes once without discarding healthy parallel work.
            let offset = span.lowerBound + block.bytes.count
            guard offset < span.upperBound, !block.retried,
                  let index = blocks.firstIndex(where: { $0 === block }) else {
                // Transport errors are not evidence that the origin ignores
                // Range. End this reader without permanently disabling the
                // seek cache, pacing and parallelism for the whole track.
                close()
                return
            }
            owner.meter.update { $0.retries += 1 }
            var req = original
            req.setValue("bytes=\(offset)-\(span.upperBound - 1)", forHTTPHeaderField: "Range")
            let retry = session.dataTask(with: req)
            retry.priority = URLSessionTask.highPriority
            let replacement = Block(retry, offset..<span.upperBound)
            replacement.retried = true
            if index == 0 && cursor == offset {
                blocks[index] = replacement
            } else {
                // Keep an out-of-order prefix until the earlier blocks drain.
                block.complete = true
                block.span = span.lowerBound..<offset
                blocks.insert(replacement, at: index + 1)
            }
            owner.register(retry, self)
            retry.resume()
            return
        }
        block.complete = true
        // Make validated data available to another socket before the local
        // consumer has finished draining its network write queue.
        if window.paceVideo || window.audioSpacing > 0 { window.store(block.bytes, at: span.lowerBound) }
        drain()
    }

    // Retain at most one partial cache page plus the local writer's budget.
    // Only bytes of a validated response already accepted by the reader can
    // enter the seek cache. Never store an unverified tail after cancellation.
    private func regulate(_ block: Block) {
        guard coalescing, !closed, blocks.first === block, var span = block.span else { return }
        let page = RelayWindow.mib
        while cursor - span.lowerBound >= page {
            window.store(Data(block.bytes.prefix(page)), at: span.lowerBound)
            block.bytes = Data(block.bytes.dropFirst(page))
            span = span.lowerBound + page..<span.upperBound
            block.span = span
        }
        guard !block.complete else { return }
        let queued = span.lowerBound + block.bytes.count - cursor + inFlight
        if queued >= highWater && !suspended {
            suspended = true
            block.task.suspend()
        } else if queued < highWater / 2 && suspended {
            suspended = false
            block.task.resume()
        }
    }

    private func drain() {
        guard conn != nil, !closed else { return }
        while let block = blocks.first, let span = block.span {
            if inFlight >= highWater { return }
            guard span.lowerBound <= cursor, cursor <= span.upperBound else { close(); return }
            let offset = cursor - span.lowerBound
            if offset < block.bytes.count {
                let upper = min(block.bytes.count, offset + highWater - inFlight)
                write(block.bytes.subdata(in: offset..<upper))
                if coalescing { regulate(block) }
                if let rest = block.span, cursor < rest.lowerBound + block.bytes.count { return }
            }
            if !block.complete {
                block.task.priority = URLSessionTask.highPriority
                break
            }
            if let rest = block.span { window.store(block.bytes, at: rest.lowerBound) }
            blocks.removeFirst()
        }
        if cursor == end && blocks.isEmpty { finish() }
        else { schedule() }
    }

    /// At most one downgrade. Never concatenate an unverified full response to
    /// an already delivered prefix, or retry an explicit server refusal.
    private func fallback() {
        guard owner.canRefill(self) else { close(); return }
        cancelBlocks()
        parallel = false
        window.disable()
        owner.meter.update { $0.fallbacks += 1; if video { $0.limit = 1 } }
        guard conn != nil else { close(); return }
        var req = original
        if sentHeader {
            guard cursor < end else { finish(); return }
            resumedRange = cursor..<end
            req.setValue("bytes=\(cursor)-\(end - 1)", forHTTPHeaderField: "Range")
        }
        start(req)
    }

    private func forwardHeader(_ response: HTTPURLResponse) {
        let code = response.statusCode
        var lines = ["HTTP/1.1 \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))"]
        for name in ["Content-Type", "Content-Length", "Content-Range"] {
            if let value = response.value(forHTTPHeaderField: name) { lines.append("\(name): \(value)") }
        }
        send(lines)
    }

    private func sendHeader(total: Int) {
        let ranged = original.value(forHTTPHeaderField: "Range") != nil
        var lines = [ranged ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK", "Content-Length: \(end - cursor)"]
        if ranged { lines.append("Content-Range: bytes \(cursor)-\(end - 1)/\(total)") }
        if let mime = window.mime { lines.append("Content-Type: \(mime)") }
        send(lines)
    }

    private func send(_ lines: [String]) {
        guard let conn else { return }
        sentHeader = true
        let header = lines + ["Accept-Ranges: bytes", "Cache-Control: no-store", "Connection: close", "", ""]
        conn.send(content: Data(header.joined(separator: "\r\n").utf8), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.readerClosed() }
        })
    }

    private func write(_ bytes: Data) {
        guard let conn else { return }
        let count = bytes.count
        cursor += count
        inFlight += count
        conn.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error != nil { self.readerClosed(); return }
            self.inFlight -= count
            if self.inFlight < self.highWater / 2 {
                if self.suspended && !self.parallel {
                    self.suspended = false
                    self.blocks.first?.task.resume()
                } else if self.parallel {
                    self.drain()
                    if let block = self.blocks.first { self.regulate(block) }
                }
            }
        })
    }

    private func cancelBlocks() {
        for block in blocks {
            owner.discard(block.task.taskIdentifier)
            if !block.complete { block.task.cancel() }
        }
        blocks.removeAll()
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        cancelBlocks()
        owner.remove(self)
        guard let conn else { return }
        conn.send(content: nil, isComplete: true, completion: .contentProcessed { [conn] _ in conn.cancel() })
    }

    func close() {
        guard !closed else { return }
        closed = true
        cancelBlocks()
        owner.remove(self)
        conn?.cancel()
    }
}
