import Foundation
import QuartzCore

struct DirectMediaPair: Equatable {
    let video: URL
    let audio: URL?
    let userAgent: String
    let height: Int
    let hdr: Bool
    var width = 0
    var bitrate = 0
    var codec = ""
    var fps = 0
    var audioLanguage: String?
    var useTVFastFilters: Bool { height >= 2160 && (fps >= 50 || hdr) }
}

#if canImport(Libmpv) && (os(iOS) || os(tvOS))
import Libmpv
import UIKit

/// Workaround for MoltenVK transiently setting drawableSize to 1x1 and EDR thread safety.
final class MPVMetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    #if !os(tvOS)
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue }
            }
        }
    }
    #endif
}

final class MPVSession: @unchecked Sendable {
    let metalLayer = MPVMetalLayer()
    let queue = DispatchQueue(label: "dev.luma.verba.mpv", qos: .userInitiated)
    let lock = NSLock()
    var handle: OpaquePointer?
    var destroyed = false
    #if os(iOS)
    let pipBridge = MPVPiPRenderBridge()
    #endif

    private(set) var timePos: Double = 0
    private(set) var duration: Double = 0
    private(set) var cacheDuration: Double = 0
    private(set) var paused: Bool = true
    private(set) var pausedForCache: Bool = false
    private(set) var firstFrameReady: Bool = false
    private(set) var videoSize: CGSize = .zero
    private(set) var reachedEOF: Bool = false
    private(set) var loadFailed: Bool = false
    private var decoder = ""
    private var outputDrops: Int64 = 0
    private var decodeDrops: Int64 = 0
    private var measuredBitrate = 0.0
    private var seeking = false
    private var latestSeek: UInt64 = 0

    private var audioRate: Int64 = 0
    private var outputMuted = false
    #if VERBA_PLAYER_QA && os(tvOS)
    private var reviewSync: Double?
    var reviewAVSync: Double? {
        lock.lock()
        defer { lock.unlock() }
        return reviewSync
    }
    #endif
    var onWake: (@Sendable () -> Void)?

    @MainActor init(pair: DirectMediaPair, aspect: CGFloat) throws {
        #if os(tvOS) && !targetEnvironment(simulator)
        // Also register for HLS or file routes whose format selection did
        // not go through directPair(). Registration is once per process.
        _ = Movie.registerVP9
        #endif
        let hdr = pair.hdr
        let userAgent = pair.userAgent
        // MoltenVK can keep the first viewport for the lifetime of the decoder.
        // Allocate at the largest fitted size up front, then let Core Animation
        // place that stable drawable in a compact or fullscreen player.
        let screen = UIScreen.main
        let native = screen.nativeBounds.size
        let long = max(native.width, native.height)
        let short = min(native.width, native.height)
        let width = min(aspect >= 1 ? long : short, (aspect >= 1 ? short : long) * aspect)
        let pixels = CGSize(width: width.rounded(), height: (width / aspect).rounded())
        let scale = max(1, screen.nativeScale)
        metalLayer.contentsScale = scale
        metalLayer.bounds = CGRect(x: 0, y: 0, width: pixels.width / scale, height: pixels.height / scale)
        metalLayer.drawableSize = pixels
        guard let ctx = mpv_create() else {
            throw VerbaError("无法初始化 MPV 4K 解码器。")
        }
        handle = ctx
        #if DEBUG
        _ = mpv_request_log_messages(ctx, "warn")
        #else
        _ = mpv_request_log_messages(ctx, "no")
        #endif

        var layerRef = Int64(Int(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        _ = mpv_set_option(ctx, "wid", MPV_FORMAT_INT64, &layerRef)
        _ = mpv_set_option_string(ctx, "vo", "gpu-next")
        _ = mpv_set_option_string(ctx, "gpu-api", "vulkan")
        _ = mpv_set_option_string(ctx, "gpu-context", "moltenvk")
        #if os(tvOS)
        // Import VideoToolbox surfaces directly into gpu-next when possible.
        // Keep copy-back for devices that cannot import the pixel format.
        _ = mpv_set_option_string(ctx, "hwdec", "videotoolbox,videotoolbox-copy")
        // 10-bit HDR at 24/30 fps also has substantial sustained GPU cost.
        // Reuse the high-frame-rate filters without changing the stream,
        // peak detection, tone mapping or the output drawable resolution.
        #if VERBA_PLAYER_QA
        let baseline = ProcessInfo.processInfo.arguments.contains("--verba-render-control")
        let fast = baseline ? pair.height >= 2160 && pair.fps >= 50 : pair.useTVFastFilters
        #else
        let fast = pair.useTVFastFilters
        #endif
        if fast {
            for filter in ["scale", "cscale", "dscale"] {
                _ = mpv_set_option_string(ctx, filter, "bilinear")
            }
            _ = mpv_set_option_string(ctx, "deband", "no")
            _ = mpv_set_option_string(ctx, "sigmoid-upscaling", "no")
        }
        #else
        _ = mpv_set_option_string(ctx, "hwdec", "videotoolbox-copy")
        #endif
        _ = mpv_set_option_string(ctx, "hwdec-codecs", "h264,hevc,vp9,av1")
        _ = mpv_set_option_string(ctx, "video-rotate", "no")
        _ = mpv_set_option_string(ctx, "keep-open", "yes")
        _ = mpv_set_option_string(ctx, "sid", "no")
        _ = mpv_set_option_string(ctx, "cache", "yes")
        _ = mpv_set_option_string(ctx, "cache-secs", "45")
        _ = mpv_set_option_string(ctx, "demuxer-max-bytes", "96MiB")
        _ = mpv_set_option_string(ctx, "demuxer-max-back-bytes", "32MiB")
        _ = mpv_set_option_string(ctx, "network-timeout", "20")
        if let caPath = Bundle.main.path(forResource: "ca-roots", ofType: "crt") {
            _ = mpv_set_option_string(ctx, "tls-verify", "yes")
            _ = mpv_set_option_string(ctx, "tls-ca-file", caPath)
        }
        if !userAgent.isEmpty {
            _ = mpv_set_option_string(ctx, "user-agent", userAgent)
        }
        _ = mpv_set_option_string(ctx, "target-colorspace-hint", hdr ? "yes" : "no")

        let status = mpv_initialize(ctx)
        guard status >= 0 else {
            mpv_terminate_destroy(ctx)
            handle = nil
            throw VerbaError("初始化 MPV 渲染管线失败（\(status)）。")
        }

        #if !os(tvOS)
        if hdr {
            DispatchQueue.main.async { [metalLayer] in
                metalLayer.wantsExtendedDynamicRangeContent = true
            }
        }
        #endif

        #if VERBA_PLAYER_QA && os(tvOS)
        mpv_observe_property(ctx, 0, "avsync", MPV_FORMAT_DOUBLE)
        #endif
        mpv_observe_property(ctx, 0, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "demuxer-cache-duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "video-bitrate", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "hwdec-current", MPV_FORMAT_STRING)
        mpv_observe_property(ctx, 0, "frame-drop-count", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 0, "decoder-frame-drop-count", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 0, "seeking", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "eof-reached", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "audio-params/samplerate", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 0, "mute", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "dwidth", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 0, "dheight", MPV_FORMAT_INT64)

        let rawSelf = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        mpv_set_wakeup_callback(ctx, { userdata in
            guard let userdata else { return }
            let session = Unmanaged<MPVSession>.fromOpaque(userdata).takeUnretainedValue()
            session.drainEvents()
        }, rawSelf)
    }

    deinit {
        shutdown()
    }

    func load(pair: DirectMediaPair, startAt: Double, speed: Double, muted: Bool, play: Bool) {
        setFlag("pause", !play)
        setFlag("mute", muted)
        setDouble("speed", speed)
        setString("start", startAt > 0.25 ? String(format: "%.3f", startAt) : "none")
        if let language = pair.audioLanguage, !language.isEmpty { setStringList("alang", [language]) }
        if let audio = pair.audio {
            setStringList("audio-files", [audio.absoluteString])
        } else {
            setStringList("audio-files", [])
        }
        command(["loadfile", pair.video.absoluteString, "replace"])
    }

    func setPaused(_ value: Bool) {
        setFlag("pause", value)
    }

    func setMuted(_ value: Bool) {
        setFlag("mute", value)
    }

    func setSpeed(_ value: Double) {
        setDouble("speed", value)
    }

    func enterBackground() {
        setFlag("pause", true)
        setString("vid", "no")
    }

    func enterForeground(resumePlayback: Bool) {
        setString("vid", "auto")
        if resumePlayback { setFlag("pause", false) }
    }

    #if os(iOS)
    func suspendVideoKeepAudio() {
        setString("vid", "no")
    }

    func restoreMetalVideo(resumePlayback: Bool, inForeground: Bool) {
        stopPiPRendering(restoreMetal: inForeground, resumePlayback: resumePlayback)
    }
    #endif

    func seek(to seconds: Double) {
        lock.lock()
        reachedEOF = false
        latestSeek &+= 1
        let id = latestSeek
        lock.unlock()
        command(["seek", String(format: "%.3f", max(0, seconds)), "absolute+exact"], seekID: id)
    }

    func snapshot() -> (
        position: Double, duration: Double, buffered: Double,
        paused: Bool, buffering: Bool, firstFrame: Bool,
        size: CGSize, eof: Bool, failed: Bool, seeking: Bool,
        decoder: String, outputDrops: Int64, decodeDrops: Int64, bitrate: Double, audioRate: Int64, muted: Bool
    ) {
        lock.lock()
        defer { lock.unlock() }
        return (
            timePos, duration, cacheDuration,
            paused, pausedForCache, firstFrameReady,
            videoSize, reachedEOF, loadFailed, seeking,
            decoder, outputDrops, decodeDrops, measuredBitrate, audioRate, outputMuted
        )
    }

    func shutdown() {
        lock.lock()
        guard !destroyed, let ctx = handle else {
            lock.unlock()
            return
        }
        destroyed = true
        handle = nil
        onWake = nil
        lock.unlock()
        mpv_set_wakeup_callback(ctx, nil, nil)
        #if os(iOS)
        // render.h requires freeing mpv_render_context before mpv_terminate_destroy.
        pipBridge.teardown { [queue, metalLayer] in
            queue.async {
                withExtendedLifetime(metalLayer) { mpv_terminate_destroy(ctx) }
            }
        }
        #else
        // mpv holds an unretained window pointer until the GPU shuts down.
        queue.async { [metalLayer] in
            withExtendedLifetime(metalLayer) { mpv_terminate_destroy(ctx) }
        }
        #endif
    }

    private func command(_ args: [String], seekID: UInt64? = nil) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            if let seekID {
                self.lock.lock()
                let current = self.latestSeek
                self.lock.unlock()
                guard seekID == current else { return }
            }
            var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
            defer {
                for ptr in cargs where ptr != nil {
                    free(UnsafeMutablePointer(mutating: ptr!))
                }
            }
            let rc = mpv_command(ctx, &cargs)
            if rc < 0 {
                print("[MPV] command \(args.first ?? "") failed: \(rc) (\(String(cString: mpv_error_string(rc))))")
            }
        }
    }

    private func setFlag(_ name: String, _ value: Bool) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            var flag: Int32 = value ? 1 : 0
            _ = mpv_set_property(ctx, name, MPV_FORMAT_FLAG, &flag)
        }
    }

    private func setDouble(_ name: String, _ value: Double) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            var num = value
            _ = mpv_set_property(ctx, name, MPV_FORMAT_DOUBLE, &num)
        }
    }

    private func setString(_ name: String, _ value: String) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            _ = mpv_set_property_string(ctx, name, value)
        }
    }

    private func setStringList(_ name: String, _ values: [String]) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            var items = [mpv_node]()
            var cStrings = [UnsafeMutablePointer<CChar>?]()
            defer {
                for ptr in cStrings where ptr != nil { free(ptr) }
            }
            for str in values {
                let dup = strdup(str)
                cStrings.append(dup)
                var node = mpv_node()
                node.format = MPV_FORMAT_STRING
                node.u.string = dup
                items.append(node)
            }
            items.withUnsafeMutableBufferPointer { buf in
                var list = mpv_node_list(num: Int32(buf.count), values: buf.baseAddress, keys: nil)
                withUnsafeMutablePointer(to: &list) { listPtr in
                    var root = mpv_node()
                    root.format = MPV_FORMAT_NODE_ARRAY
                    root.u.list = listPtr
                    _ = mpv_set_property(ctx, name, MPV_FORMAT_NODE, &root)
                }
            }
        }
    }

    func currentHandle() -> OpaquePointer? {
        lock.lock()
        defer { lock.unlock() }
        return destroyed ? nil : handle
    }

    private func drainEvents() {
        queue.async { [weak self] in
            guard let self else { return }
            var changed = false
            while let ctx = self.currentHandle(), let eventPtr = mpv_wait_event(ctx, 0) {
                let event = eventPtr.pointee
                if event.event_id == MPV_EVENT_NONE { break }
                switch event.event_id {
                case MPV_EVENT_VIDEO_RECONFIG, MPV_EVENT_PLAYBACK_RESTART:
                    self.lock.lock()
                    if event.event_id == MPV_EVENT_PLAYBACK_RESTART {
                        self.firstFrameReady = true
                    }
                    self.lock.unlock()
                    changed = true
                case MPV_EVENT_END_FILE:
                    if let dataPtr = event.data {
                        let endFile = dataPtr.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                        if endFile.reason == MPV_END_FILE_REASON_ERROR {
                            self.lock.lock()
                            self.loadFailed = true
                            self.lock.unlock()
                            changed = true
                        } else if endFile.reason == MPV_END_FILE_REASON_EOF {
                            self.lock.lock()
                            self.reachedEOF = true
                            self.lock.unlock()
                            changed = true
                        }
                    }
                case MPV_EVENT_PROPERTY_CHANGE:
                    guard let dataPtr = event.data else { continue }
                    let prop = dataPtr.assumingMemoryBound(to: mpv_event_property.self).pointee
                    guard let namePtr = prop.name else { continue }
                    let name = String(cString: namePtr)
                    self.applyProperty(name: name, format: prop.format, data: prop.data)
                    changed = true
                default:
                    break
                }
            }
            if changed {
                self.onWake?()
            }
        }
    }

    private func applyProperty(name: String, format: mpv_format, data: UnsafeMutableRawPointer?) {
        guard let data else { return }
        lock.lock()
        defer { lock.unlock() }
        switch (name, format) {
        #if VERBA_PLAYER_QA && os(tvOS)
        case ("avsync", MPV_FORMAT_DOUBLE):
            let sync = data.assumingMemoryBound(to: Double.self).pointee
            reviewSync = sync.isFinite ? sync : nil
        #endif
        case ("time-pos", MPV_FORMAT_DOUBLE):
            let val = data.assumingMemoryBound(to: Double.self).pointee
            if val.isFinite && val >= 0 {
                timePos = val
            }
        case ("duration", MPV_FORMAT_DOUBLE):
            let val = data.assumingMemoryBound(to: Double.self).pointee
            if val.isFinite && val > 0 { duration = val }
        case ("demuxer-cache-duration", MPV_FORMAT_DOUBLE):
            let val = data.assumingMemoryBound(to: Double.self).pointee
            if val.isFinite && val >= 0 { cacheDuration = val }
        case ("video-bitrate", MPV_FORMAT_DOUBLE):
            let value = data.assumingMemoryBound(to: Double.self).pointee
            measuredBitrate = value.isFinite && value > 0 ? value : 0
        case ("hwdec-current", MPV_FORMAT_STRING):
            if let ptr = data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee {
                decoder = String(cString: ptr)
            }
        case ("frame-drop-count", MPV_FORMAT_INT64):
            outputDrops = data.assumingMemoryBound(to: Int64.self).pointee
        case ("decoder-frame-drop-count", MPV_FORMAT_INT64):
            decodeDrops = data.assumingMemoryBound(to: Int64.self).pointee
        case ("seeking", MPV_FORMAT_FLAG):
            seeking = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("pause", MPV_FORMAT_FLAG):
            paused = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("paused-for-cache", MPV_FORMAT_FLAG):
            pausedForCache = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("eof-reached", MPV_FORMAT_FLAG):
            reachedEOF = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("audio-params/samplerate", MPV_FORMAT_INT64):
            audioRate = data.assumingMemoryBound(to: Int64.self).pointee
        case ("mute", MPV_FORMAT_FLAG):
            outputMuted = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("dwidth", MPV_FORMAT_INT64):
            let w = data.assumingMemoryBound(to: Int64.self).pointee
            if w > 0 { videoSize.width = CGFloat(w) }
        case ("dheight", MPV_FORMAT_INT64):
            let h = data.assumingMemoryBound(to: Int64.self).pointee
            if h > 0 { videoSize.height = CGFloat(h) }
        default:
            break
        }
    }
}
#endif
