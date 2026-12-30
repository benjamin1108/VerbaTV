import Foundation

extension Checks {
    static func playbackRequests() throws {
        let video = MediaTrack(["itag": 136, "height": 720, "bitrate": 900000, "mimeType": "video/mp4; codecs=\"avc1.test\""])!
        let audio = MediaTrack(["itag": 140, "bitrate": 120000, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""])!
        let spec = StreamRequest(video: video, audio: audio, config: Data([42]))
        let first = try Fields(spec.encode(position: 0, cookie: nil))
        require(first.data[2] == nil && first.data[3] == nil, "initial request has no buffered media")
        let chunk = field(1, 4) + field(2, 1) + field(3, Data([42])) + field(4, 1) + field(5, 1)
        let next = field(4, 350) + field(7, Data([7]))
        let response = try StreamResponse(Data([57, UInt8(chunk.count)]) + chunk + Data([35, UInt8(next.count)]) + next)
        require(response.mutations.count == 1 && response.backoffMS == 350, "honor session metadata and server pacing")
        var session = PlaybackSessionState()
        session.apply(response.mutations)
        let index = SegmentIndex(header: Data(), durations: [4, 5, 6, 4], starts: [0, 4, 9, 15])
        let range = index.cachedRange(for: video, around: 9.05) { $0 == 2 || $0 == 4 }
        let encoded = try Fields(range)
        require(encoded.number[4] == 2 && encoded.number[5] == 2, "do not join a hole or report a later fragment")
        require(encoded.number[2] == 4000 && encoded.number[3] == 5000, "actual buffered start and duration")
        require(index.cachedRange(for: video, around: 15.5) { $0 == 1 }.isEmpty, "seek ignores distant history")
        let ahead = try Fields(index.cachedRange(for: audio, around: 9.05) { (1...4).contains($0) })
        require(ahead.number[4] == 1 && ahead.number[5] == 4 && ahead.number[3] == 19_000,
                "the other track may be cached past the requested video fragment")
        let gap = try Fields(index.cachedRange(for: audio, around: 0) { $0 == 1 || $0 == 2 || $0 == 4 })
        require(gap.number[5] == 2 && gap.number[3] == 9_000, "forward reporting stops at the first gap")
        require(index.cachedRange(for: audio, around: 0) { $0 > 1 }.isEmpty,
                "a missing first fragment cannot be reported from later cache entries")
        let nextRequest = try Fields(spec.encode(position: 9050, cookie: response.cookie,
                                                  context: session.encoded, buffered: [range], rate: 1.5, bandwidth: 2100000))
        let client = try Fields(nextRequest.data[1]!)
        let stream = try Fields(nextRequest.data[19]!)
        require(client.number[23] == 2100000 && client.number[28] == 9050, "use observed bandwidth and target")
        require(nextRequest.data[1]!.range(of: Data([0,0,192,63])) != nil, "actual playback rate")
        require(nextRequest.data[2] != nil && nextRequest.data[3] == range, "report selected and buffered formats")
        require(stream.data[5] != nil && stream.data[3] == response.cookie, "session and playback cookie are distinct")
        let denied = Data([58, 2, 8, 3])
        do {
            _ = try StreamResponse(Data([57, 1, 255]) + denied)
            fatalError("optional metadata must not shadow an explicit refusal")
        } catch StreamFault.refused {}
        print("PASS actual playback speed, track boundaries, server pacing, session isolation")
    }
}
