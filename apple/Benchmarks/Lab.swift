import AVFoundation
import Foundation

enum Lab {
    #if os(tvOS) && targetEnvironment(simulator)
    static let mode = CommandLine.arguments.contains("--shared") ? "shared"
        : CommandLine.arguments.contains("--roaming") ? "roaming" : "wave"
    static let origin = URL.cachesDirectory.appendingPathComponent("source")
    #else
    static let mode = CommandLine.arguments[1]
    static let origin = URL(fileURLWithPath: CommandLine.arguments[2])
    #endif
    static let base = ProcessInfo.processInfo.systemUptime
    static var now: Double { ProcessInfo.processInfo.systemUptime - base }
    static let events = LabEvents()
    static let fixture = Fixture()
    static func log(_ fields: String) { events.write(String(format: "%.3f ", now) + fields) }

    static func batch(_ response: StreamResponse, time: Int, indexes: [Int:SegmentIndex], bytes: Int) {
        let times = response.parts.compactMap { part -> String? in
            guard let idx = indexes[part.track], part.index > 0, part.index <= idx.starts.count else { return nil }
            return "\(part.track):\(part.index):\(idx.starts[part.index-1]):\(idx.durations[part.index-1]):\(part.data.count)"
        }.joined(separator: ",")
        log("batch \(time) \(bytes) \(times)")
    }
    static func movie(_ api: YouTube, id: String) async throws -> Movie {
        if mode == "real" || mode == "mit" { return try await api.player(id) }
        var formats: [JSON] = [
            ["itag": 1, "bitrate": 440000, "height": 270, "mimeType": "video/mp4; codecs=\"avc1.42c015\""],
            ["itag": 2, "bitrate": 96000, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""],
        ]
        if mode == "abr" || mode == "shared" {
            formats.append(["itag": 3, "bitrate": 115000, "height": 144, "mimeType": "video/mp4; codecs=\"avc1.42c00c\""])
        }
        let config: JSON = ["mediaUstreamerRequestConfig": ["videoPlaybackUstreamerConfig": "AQ=="] as JSON]
        return try Movie([
            "playabilityStatus": ["status": "OK"], "videoDetails": ["lengthSeconds": "2160"],
            "playerConfig": ["mediaCommonConfig": config] as JSON,
            "streamingData": ["adaptiveFormats": formats, "serverAbrStreamingUrl": "https://fixture.googlevideo.com/?local=1"] as JSON,
        ])
    }
    static func fetch(_ request: URLRequest) async throws -> Data {
        let state = try Fields(Fields(request.httpBody!).data[1]!)
        let ms = state.number[28]!
        let start = now
        log("begin \(ms) \(state.number[23] ?? 0)")
        do {
            let result: Data
            let first: Double
            if mode == "real" || mode == "mit" {
                result = try await MediaDownload.fetch(request)
                first = -1 // the stream delegate writes a separate URLSession timing event
            } else {
                let (bytes, delay) = try await fixture.send(milliseconds: ms, low: state.number[21] == 144)
                first = delay
                result = bytes
            }
            log("end \(ms) \(now - start) \(first) \(result.count) 200")
            return result
        } catch {
            log("requestError \(ms) \((error as? HTTPFailure)?.status ?? (error as NSError).code)")
            throw error
        }
    }
}
final class LabEvents: @unchecked Sendable {
    let lock = NSLock()
    #if os(tvOS) && targetEnvironment(simulator)
    private let file: FileHandle = {
        let target = URL.cachesDirectory.appendingPathComponent("verba-lab.log")
        FileManager.default.createFile(atPath: target.path, contents: nil)
        return try! FileHandle(forWritingTo: target)
    }()
    #endif
    func write(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        #if os(tvOS) && targetEnvironment(simulator)
        file.write(Data((value + "\n").utf8))
        #else
        print(value)
        #endif
    }
}
actor Fixture {
    var seen = Set<Int>()
    private var available = 0.0
    func send(milliseconds ms: Int, low: Bool) async throws -> (Data, Double) {
        let n = max(1, ms / 4000 + 1)
        let bucket = (ms - 28000) / 120000
        let slow = ms >= 28000 && ["wave","retry","roaming"].contains(Lab.mode) && seen.insert(bucket).inserted
        if slow, Lab.mode == "retry" { throw HTTPFailure(status: 503) }
        // Independent long-tail latency and changing transfer capacity.
        let region = (ms / 20_000) % 4
        let variable = Lab.mode == "roaming"
        let latency = slow ? 20.11 : variable ? [0.11, 0.45, 1.35, 0.32][region] : 0.11
        try await Task.sleep(for: .seconds(latency))
        let bytes = try packet(n: n, initial: ms == 0, low: low)
        let limited = ["abr", "shared"].contains(Lab.mode) && Lab.now > 3
        let path: [Double] = [5_000_000, 1_400_000, 680_000, 2_200_000]
        let bandwidth: Double = variable ? path[region] : limited ? 310_000 : 5_000_000
        let queue = Lab.mode == "shared" ? max(0, available - Lab.now) : 0
        let duration = Double(bytes.count * 8) / bandwidth
        available = Lab.now + queue + duration
        try await Task.sleep(for: .seconds(queue + duration))
        return (bytes, latency + queue)
    }

    func packet(n: Int, initial: Bool, low: Bool) throws -> Data {
        var data = Data()
        func frame(_ type: UInt8, _ bytes: Data) {
            data.append(type)
            data.append(240)
            var count = UInt32(bytes.count).littleEndian
            withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
            data += bytes
        }
        for track in 0...1 {
            let tag = low && track == 0 ? 3 : track + 1
            let list = initial ? [0,1,2] : [n]
            for index in list {
                let file = index == 0 ? "init-\(track)" : String(format: "chunk-stream%d-%05d.m4s",track,index)
                let dir = low && track == 0 ? Lab.origin.deletingLastPathComponent().appendingPathComponent("low") : Lab.origin
                let part = try Data(contentsOf: dir.appendingPathComponent(file))
                frame(20, field(1,tag) + field(3,tag) + field(8,index == 0 ? 1 : 0) + field(9,index))
                frame(21, Data([UInt8(tag)]) + part)
                frame(22, Data([UInt8(tag)]))
            }
        }
        return data
    }
}

#if os(macOS)
@main struct BufferRun {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        Lab.log("start \(Lab.mode)")
        let length = Double(CommandLine.arguments[3])!
        let clip = Clip(id: Lab.mode == "mit" ? "HtSuA80QTyo" : "u2rYp8AMuSg", title: "Lecture")
        let player = Playback(clip: clip, prefs: Preferences(), profile: Profile(owner: "guest"))
        player.av.isMuted = true
        player.start(at: 0)
        try await Lab.observe(player, length: length)
    }
}
#elseif os(tvOS) && targetEnvironment(simulator)
// Only the isolated test copy substitutes this entry for the existing icon QA.
extension VerbaModel {
    func reviewPlayerIfRequested() {
        guard CommandLine.arguments.contains("--verba-buffer-qa"), profile.owner == "guest" else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard player == nil else { return }
            Lab.log("start \(Lab.mode)")
            let saved = profile
            profile.mode = .off
            playPrivate(Clip(id: "test-pattern", title: "Silent timing pattern"))
            profile = saved
            guard let player else { Lab.log("fatal"); return }
            player.av.isMuted = true
            do { try await Lab.observe(player, length: 1801) }
            catch { Lab.log("fatal") }
        }
    }
}
#endif

extension Lab {
    @MainActor static func observe(_ player: Playback, length: Double) async throws {
        var first: Double?
        var seeks = [(90.0,22.0),(480,44),(960,74),(1420,80)]
        var lastID: ObjectIdentifier?
        var output: AVPlayerItemVideoOutput?
        var lastDecoded = -1.0
        defer { player.stop() }
        while Lab.now < length + 80 {
            try await Task.sleep(for: .milliseconds(250))
            if player.error != nil { Lab.log("fatal"); break }
            guard let item = player.av.currentItem else { continue }
            let t = player.av.currentTime().seconds
            guard t.isFinite else { continue }
            if lastID != ObjectIdentifier(item) {
                Lab.log("item")
                lastID = ObjectIdentifier(item)
                let frames = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                item.add(frames)
                output = frames
                lastDecoded = -1
            }
            let clock = player.av.currentTime()
            if let output, output.hasNewPixelBuffer(forItemTime: clock),
               let frame = output.copyPixelBuffer(forItemTime: clock, itemTimeForDisplay: nil) {
                lastDecoded = t
                Lab.log("decoded \(lastDecoded) \(CVPixelBufferGetHeight(frame))")
            }
            if first == nil, t > 0.05 {
                #if os(macOS)
                player.firstFrame = true
                #else
                guard player.firstFrame else { continue }
                #endif
                first = Lab.now
                Lab.log("advancing")
            }
            var end = t
            for range in item.loadedTimeRanges.map(\.timeRangeValue).sorted(by: { $0.start.seconds < $1.start.seconds }) {
                if range.start.seconds <= end + 0.02 { end = max(end,range.end.seconds) }
            }
            let status = player.av.timeControlStatus.rawValue
            Lab.log("sample \(t) \(end - t) \(status) \(item.status.rawValue) \(player.av.reasonForWaitingToPlay?.rawValue ?? "-")")
            guard let first else { continue }
            if Lab.now - first > length { Lab.log("complete"); break }
            if let (when,delta) = seeks.first, Lab.now - first >= when {
                seeks.removeFirst()
                Lab.log("seek \(t) \(t-delta)")
                player.seek(t-delta)
            }
        }
    }
}
