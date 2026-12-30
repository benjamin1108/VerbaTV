import Foundation
import AVFoundation

extension Checks {
    static func bufferPolicy() throws {
        func range(_ start: Double, _ length: Double) -> CMTimeRange {
            CMTimeRange(start: CMTime(seconds: start,preferredTimescale: 1000),
                        duration: CMTime(seconds: length, preferredTimescale: 1000))
        }
        let ranges = [range(30,30), range(8,1), range(2,6)]
        require(ReservePolicy.loaded(at: 3, ranges: ranges) == 6, "ignore non-contiguous future data")
        require(ReservePolicy.loaded(at: 10, ranges: ranges) == 0, "do not bridge a gap")
        var policy = ReservePolicy()
        let original = ReserveTarget(high: 42, resume: 27)
        require(policy.fill(seconds: 12, target: original), "fill before short outage")
        require(policy.fill(seconds: 32, target: original), "retain hysteresis up to target")
        require(!policy.fill(seconds: 50, target: original), "bounded high water")
        require(!policy.fill(seconds: 32, target: original), "no high-water oscillation")
        require(policy.fill(seconds: 32, target: ReserveTarget(high: 84, resume: 54)), "account for speed")
        var cache = MediaCache(limit: 32)
        cache.insert("1", data: Data(count: 25), end: 4)
        cache.insert("2", data: Data(count: 23), end: 8)
        require(cache.size <= 32 && cache["2"] != nil, "strict even with two fragments")
        cache.insert("3", data: Data(count: 40), end: 12)
        require(cache.size <= 32 && cache["3"] == nil, "never retain oversized media")
        var network = StreamBandwidth()
        for _ in 0..<3 { network.record(bytes: 80_000, elapsed: 1) }
        require(network.budget(speed: 1, demand: 1_500_000, reserve: 4) != nil, "sustained pressure")
        require(network.budget(speed: 1, demand: 1_500_000, reserve: 25) == nil, "healthy reserve")
        require(network.budget(speed: 1, demand: 400_000, reserve: 4) == nil, "adequate throughput")
        print("PASS contiguous coverage, hysteresis, byte budget and sustained throughput pressure")
    }
}

extension Checks {
    static func adaptationSafety() throws {
        require(HandoffTiming.aligned(from: 10, to: 10.04), "aligned player can take over")
        require(!HandoffTiming.aligned(from: 10, to: 9.999), "no backward step")
        require(!HandoffTiming.aligned(from: 10, to: 10.051), "no forward leap")
        require(!HandoffTiming.aligned(from: .nan, to: 10), "no invalid clock")
        var pressure = StreamBandwidth()
        pressure.record(bytes: 40_000, elapsed: 5)
        require(pressure.budget(speed: 1, demand: 550_000, reserve: 4) == nil, "isolated slow response")
        pressure.record(bytes: 1_000_000, elapsed: 1)
        require(pressure.budget(speed: 1, demand: 550_000, reserve: 4) == nil, "immediate recovery")
        pressure.record(bytes: 40_000, elapsed: 1)
        pressure.record(bytes: 39_000, elapsed: 1)
        require(pressure.budget(speed: 1, demand: 550_000, reserve: 18) == 249_600, "severe drop")
        require(pressure.budget(speed: 1, demand: 550_000, reserve: 24) == nil, "reserve still healthy")
        var cache = MediaCache(limit: 8)
        cache.insert("past", data: Data(count: 3), end: 2)
        cache.insert("present", data: Data(count: 5), end: 4)
        require(!cache.insert("next", data: Data(count: 3), end: 7, consumed: 1, speculative: true),
                "prefetch cannot evict unplayed data")
        require(cache.insert("next", data: Data(count: 3), end: 7, consumed: 2, speculative: true),
                "reuse bytes only after the playhead")
        require(cache["present"] != nil && cache.size == 8, "keep current part")
        let formats: [JSON] = [
            ["itag": 1, "height": 1080, "bitrate": 4_000_000, "mimeType": "video/mp4; codecs=\"avc1.high\""],
            ["itag": 3, "height": 720, "bitrate": 850_000, "mimeType": "video/mp4; codecs=\"avc1.mid\""],
            ["itag": 4, "height": 360, "bitrate": 220_000, "mimeType": "video/mp4; codecs=\"avc1.low\""],
            ["itag": 2, "bitrate": 128_000, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
             "audioTrack": ["displayName": "Original", "id": "en.5"] as JSON]
        ]
        let movie = try Movie(["playabilityStatus": ["status": "OK"],
                               "streamingData": ["adaptiveFormats": formats] as JSON])
        let high = StreamRequest(video: movie.formats[0], audio: movie.formats[3], config: Data([5]))
        let next = movie.lowerVariant(than: high, budget: 970_000)!
        require(next.video.height == 360 && next.audio == high.audio && next.config == high.config,
                "video budget includes the selected audio, keeps the exact track")
        require(movie.lowerVariant(than: next, budget: 100_000) == nil, "no quality loop")
        let state = try Fields(Fields(high.encode(position: 0, cookie: nil, bandwidth: 777_123, speed: 1.5)).data[1]!)
        require(state.number[23] == 777_123, "request uses measured goodput")
        print("PASS adaptive bandwidth, selected audio, bounded cache eviction and no quality loop")
    }
}
