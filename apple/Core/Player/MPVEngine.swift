import Foundation
import QuartzCore

struct DirectMediaPair: Equatable {
    let video: URL
    let audio: URL?
    let userAgent: String
    let height: Int
    let hdr: Bool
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
    private let queue = DispatchQueue(label: "dev.luma.verba.mpv", qos: .userInitiated)
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var destroyed = false

    private(set) var timePos: Double = 0
    private(set) var duration: Double = 0
    private(set) var cacheDuration: Double = 0
    private(set) var paused: Bool = true
    private(set) var pausedForCache: Bool = false
    private(set) var firstFrameReady: Bool = false
    private(set) var videoSize: CGSize = .zero
    private(set) var reachedEOF: Bool = false
    private(set) var loadFailed: Bool = false

    var onWake: (@Sendable () -> Void)?

    init(hdr: Bool, userAgent: String) throws {
        guard let ctx = mpv_create() else {
            throw VerbaError("无法初始化 MPV 4K 解码器。")
        }
        handle = ctx
        #if DEBUG
        _ = mpv_request_log_messages(ctx, "warn")
        #else
        _ = mpv_request_log_messages(ctx, "no")
        #endif

        var layerRef = metalLayer
        _ = mpv_set_option(ctx, "wid", MPV_FORMAT_INT64, &layerRef)
        _ = mpv_set_option_string(ctx, "vo", "gpu-next")
        _ = mpv_set_option_string(ctx, "gpu-api", "vulkan")
        _ = mpv_set_option_string(ctx, "gpu-context", "moltenvk")
        _ = mpv_set_option_string(ctx, "hwdec", "videotoolbox-copy")
        _ = mpv_set_option_string(ctx, "video-rotate", "no")
        _ = mpv_set_option_string(ctx, "keep-open", "yes")
        _ = mpv_set_option_string(ctx, "sid", "no")
        _ = mpv_set_option_string(ctx, "cache", "yes")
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

        mpv_observe_property(ctx, 0, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "demuxer-cache-duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 0, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 0, "eof-reached", MPV_FORMAT_FLAG)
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

    func setAspectFill(_ fill: Bool) {
        setDouble("panscan", fill ? 1.0 : 0.0)
    }

    func enterBackground() {
        setFlag("pause", true)
        setString("vid", "no")
    }

    func enterForeground(resumePlayback: Bool) {
        setString("vid", "auto")
        if resumePlayback { setFlag("pause", false) }
    }

    func seek(to seconds: Double) {
        lock.lock()
        reachedEOF = false
        lock.unlock()
        command(["seek", String(format: "%.3f", max(0, seconds)), "absolute+exact"])
    }

    func snapshot() -> (
        position: Double, duration: Double, buffered: Double,
        paused: Bool, buffering: Bool, firstFrame: Bool,
        size: CGSize, eof: Bool, failed: Bool
    ) {
        lock.lock()
        defer { lock.unlock() }
        return (
            timePos, duration, cacheDuration,
            paused, pausedForCache, firstFrameReady,
            videoSize, reachedEOF, loadFailed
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
        queue.async {
            mpv_terminate_destroy(ctx)
        }
    }

    private func command(_ args: [String]) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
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

    private func currentHandle() -> OpaquePointer? {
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
        case ("time-pos", MPV_FORMAT_DOUBLE):
            let val = data.assumingMemoryBound(to: Double.self).pointee
            if val.isFinite && val >= 0 {
                timePos = val
                if val > 0 { firstFrameReady = true }
            }
        case ("duration", MPV_FORMAT_DOUBLE):
            let val = data.assumingMemoryBound(to: Double.self).pointee
            if val.isFinite && val > 0 { duration = val }
        case ("demuxer-cache-duration", MPV_FORMAT_DOUBLE):
            let val = data.assumingMemoryBound(to: Double.self).pointee
            if val.isFinite && val >= 0 { cacheDuration = val }
        case ("pause", MPV_FORMAT_FLAG):
            paused = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("paused-for-cache", MPV_FORMAT_FLAG):
            pausedForCache = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case ("eof-reached", MPV_FORMAT_FLAG):
            reachedEOF = data.assumingMemoryBound(to: Int32.self).pointee != 0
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
