import AVFoundation
import Foundation

/// Decode the exact bytes served over loopback. AVAssetReader produces pixel
/// buffers and PCM only. This does not open a player or use an audio device.
@main
enum DecodeReplay {
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let video = try await decode(directory.appendingPathComponent("0.mp4"), type: .video)
        let audio = try await decode(directory.appendingPathComponent("1.mp4"), type: .audio)
        precondition(abs(video - audio) < 0.05, "audio and video diverged")
    }

    static func decode(_ url: URL, type: AVMediaType) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: type)
        precondition(tracks.count == 1)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = type == .video
            ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            : [AVFormatIDKey: kAudioFormatLinearPCM]
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: settings)
        precondition(reader.canAdd(output))
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        var end = 0.0
        var count = 0
        var gap = 0.0
        while autoreleasepool(invoking: { () -> Bool in
            guard let sample = output.copyNextSampleBuffer() else { return false }
            let pts = sample.presentationTimeStamp.seconds
            // Decoded pixel buffers may have an invalid duration. Check
            // every timestamp against the fixture's independent 12 Hz / 48 kHz clock.
            let scale = type == .video ? 12.0 : 48_000.0
            let duration = Double(sample.numSamples) / scale
            precondition(pts.isFinite && duration.isFinite && duration > 0)
            precondition(abs(pts - Double(count) / scale) < 0.025, "unexpected sample position")
            if sample.duration.isNumeric {
                precondition(abs(sample.duration.seconds - duration) < 0.0001, "incorrect sample duration")
            }
            precondition(type == .video ? sample.imageBuffer != nil : sample.dataBuffer != nil)
            gap = max(gap, abs(pts - end))
            end = pts + duration
            count += sample.numSamples
            return true
        }) {}
        guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        print("AVFoundation \(type.rawValue) samples=\(count) end=\(end) maximum timestamp discontinuity=\(gap)")
        if type == .video { precondition(count == 21_600, "missing video frames") }
        precondition(gap < 0.025 && abs(end - 1800) < 0.05, "discontinuous decoded samples")
        return end
    }
}
