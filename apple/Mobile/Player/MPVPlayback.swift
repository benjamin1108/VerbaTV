import SwiftUI
import UIKit
import Libmpv

/// The layer is attached before the video output starts. libmpv owns rendering,
/// while SwiftUI owns the controls and subtitle views above it.
final class MPVDisplayLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            guard newValue.width > 1, newValue.height > 1 else { return }
            super.drawableSize = newValue
        }
    }

    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { [weak self] in self?.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
}

final class MPVCanvas: UIView {
    override class var layerClass: AnyClass { MPVDisplayLayer.self }
    var ready: ((MPVDisplayLayer) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let screen = window?.windowScene?.screen, bounds.width > 1, bounds.height > 1,
              let output = layer as? MPVDisplayLayer else { return }
        let scale = screen.nativeScale
        output.contentsScale = scale
        output.drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let callback = ready
        ready = nil
        callback?(output)
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }
}

struct MPVSurface: UIViewRepresentable {
    let player: MPVPlayback
    let fill: Bool
    func makeUIView(context: Context) -> MPVCanvas { player.canvas }
    func updateUIView(_ view: MPVCanvas, context: Context) { player.fill(fill) }
}

@MainActor final class MPVPlayback {
    let canvas = MPVCanvas()
    let selection: HighDefinition.Pair
    private let engine: MPVEngine
    init(pair: HighDefinition.Pair, start: Double, speed: Double, paused: Bool, muted: Bool,
         fetch: IndexedMedia.Fetch? = nil, output: @escaping MPVEngine.Sink) {
        selection = pair
        engine = MPVEngine(input: MPVInput(pair, fetch: fetch), start: start, speed: speed,
                           paused: paused, muted: muted, output: output)
        canvas.backgroundColor = .black
        canvas.isUserInteractionEnabled = false
        canvas.ready = { [weak engine] layer in engine?.start(layer: layer) }
    }
    func seek(_ target: Double) { engine.seek(target) }
    func pause(_ paused: Bool) { engine.setting("pause", paused ? "yes" : "no") }
    func mute(_ muted: Bool) { engine.setting("mute", muted ? "yes" : "no") }
    func speed(_ value: Double) { engine.setting("speed", String(value)) }
    private var filling: Bool?
    func fill(_ value: Bool) {
        guard filling != value else { return }
        filling = value
        engine.setting("panscan", value ? "1" : "0")
    }
    func stop() { canvas.ready = nil; engine.stop() }
    deinit { engine.stop() }
}

final class MPVEngine: @unchecked Sendable {
    enum Event {
        case frame(time: Double, duration: Double, buffer: Double, playing: Bool, width: Int, height: Int,
                   fps: Int, transfer: String, audio: Bool)
        case failed(Error)
        case ended
    }
    typealias Sink = @MainActor @Sendable (Event) -> Void
    private let output: Sink
    private let input: MPVInput
    private let queue = DispatchQueue(label: "dev.luma.verba.mpv.decode", qos: .userInitiated)
    // Everything below is confined to queue. The input callbacks have their own locks.
    private var options: [String: String]
    private var handle: OpaquePointer?
    private var surface: MPVDisplayLayer?
    private var stopped = false
    private var ready = false
    private var waitingSince: TimeInterval?
    private var pendingTarget: Double?
    private var lastPosition = -1.0
    private var lastAdvance = 0.0

    init(input: MPVInput, start: Double, speed: Double, paused: Bool, muted: Bool, output: @escaping Sink) {
        self.input = input
        self.output = output
        options = ["pause": paused ? "yes" : "no", "mute": muted ? "yes" : "no", "speed": String(speed)]
        if start.isFinite && start > 0 { options["start"] = String(start); pendingTarget = start }
    }

    func start(layer: MPVDisplayLayer) {
        queue.async { [self] in
            guard !stopped, handle == nil else { return }
            surface = layer
            guard let h = mpv_create() else { fail("无法初始化高清播放器"); return }
            handle = h
            var address = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
            guard mpv_set_option(h, "wid", MPV_FORMAT_INT64, &address) >= 0 else {
                fail("无法连接视频画面"); return
            }
            // This package may omit the scripting subsystem entirely.
            _ = mpv_set_option_string(h, "load-scripts", "no")
            _ = mpv_set_option_string(h, "ytdl", "no")
            let setup = ["config":"no", "terminal":"no",
                         "vo":"gpu-next", "gpu-api":"vulkan", "gpu-context":"moltenvk",
                         "hwdec":"videotoolbox,auto-safe", "target-colorspace-hint":"yes",
                         "sub-auto":"no", "audio-file-auto":"no", "sid":"no",
                         "cache":"yes", "demuxer-max-bytes":"48MiB", "demuxer-max-back-bytes":"8MiB",
                         "cache-secs":"12"]
            for (name, value) in setup.merging(options, uniquingKeysWith: { _, custom in custom }) {
                guard mpv_set_option_string(h, name, value) >= 0 else {
                    fail("高清播放器配置失败（\(name)）"); return
                }
            }
            guard setAudioList(h) else { fail("无法载入独立音轨列表"); return }
            guard mpv_initialize(h) >= 0, input.register(h), command(["loadfile", input.picture, "replace"]) else {
                fail("高清音视频轨道加载失败"); return
            }
            lastAdvance = ProcessInfo.processInfo.systemUptime
            waitingSince = lastAdvance
            poll()
        }
    }

    func setting(_ name: String, _ value: String) {
        queue.async { [self] in
            guard !stopped else { return }
            options[name] = value
            if let h = handle { mpv_set_property_string(h, name, value) }
        }
    }

    func seek(_ seconds: Double) {
        queue.async { [self] in
            guard !stopped, seconds.isFinite, seconds >= 0 else { return }
            guard command(["seek", String(seconds), "absolute+exact"]) else { fail("高清定位失败"); return }
            pendingTarget = seconds
            ready = false
            waitingSince = ProcessInfo.processInfo.systemUptime
        }
    }

    // A list node preserves each URL as a single string. CLI aliases for
    // appending a track are not accepted by all libmpv builds.
    private func setAudioList(_ h: OpaquePointer) -> Bool {
        guard let name = strdup(input.sound) else { return false }
        defer { free(name) }
        var entry = mpv_node()
        entry.format = MPV_FORMAT_STRING
        entry.u.string = name
        return withUnsafeMutablePointer(to: &entry) { value in
            var list = mpv_node_list(num: 1, values: value, keys: nil)
            return withUnsafeMutablePointer(to: &list) { pointer in
                var array = mpv_node()
                array.format = MPV_FORMAT_NODE_ARRAY
                array.u.list = pointer
                return mpv_set_option(h, "audio-files", MPV_FORMAT_NODE, &array) >= 0
            }
        }
    }

    private func command(_ args: [String]) -> Bool {
        guard let h = handle else { return false }
        let allocated = args.map { strdup($0) }
        defer { allocated.forEach { free($0) } }
        var words: [UnsafePointer<CChar>?] = allocated.map { $0.map { UnsafePointer($0) } }
        words.append(nil)
        return mpv_command(h, &words) >= 0
    }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { [output] in output(event) }
    }

    private func poll() {
        guard !stopped, let h = handle else { return }
        if let error = input.error { finish(.failed(error)); return }
        while let event = mpv_wait_event(h, 0), event.pointee.event_id != MPV_EVENT_NONE {
            switch event.pointee.event_id {
            case MPV_EVENT_PLAYBACK_RESTART:
                ready = true
                lastAdvance = ProcessInfo.processInfo.systemUptime
            case MPV_EVENT_END_FILE:
                let status = event.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee.reason
                if let error = input.error { finish(.failed(error)) }
                else if status == MPV_END_FILE_REASON_EOF && lastPosition >= 0 { finish(.ended) }
                else { fail("高清音视频加载中断") }
                return
            case MPV_EVENT_SHUTDOWN: fail("高清播放器已退出"); return
            default: break
            }
        }
        func number(_ key: String) -> Double {
            var v = 0.0
            return mpv_get_property(h, key, MPV_FORMAT_DOUBLE, &v) >= 0 && v.isFinite ? v : 0
        }
        func flag(_ key: String) -> Bool {
            var v: Int32 = 0
            return mpv_get_property(h, key, MPV_FORMAT_FLAG, &v) >= 0 && v != 0
        }
        let now = ProcessInfo.processInfo.systemUptime
        let position = number("time-pos")
        func dimension(_ key: String, maximum: Double) -> Int {
            let value = number(key)
            return (1...maximum).contains(value) ? Int(value.rounded()) : 0
        }
        let width = dimension("width", maximum: 16_384)
        let height = dimension("height", maximum: 16_384)
        let audio = number("audio-params/samplerate") > 0
        let paused = flag("pause")
        let pending = pendingTarget.map { abs($0 - position) > 1.25 } ?? false
        if ready, !pending, !flag("seeking"), width > 0, height > 0, audio {
            pendingTarget = nil
            waitingSince = nil
            let playing = !paused && !flag("paused-for-cache") && !flag("core-idle")
            if paused || abs(lastPosition - position) > 0.01 { lastAdvance = now }
            lastPosition = position
            var transfer = ""
            if let value = mpv_get_property_string(h, "video-params/gamma") {
                transfer = String(cString: value)
                mpv_free(value)
            }
            emit(.frame(time: position, duration: number("duration"), buffer: number("demuxer-cache-duration"),
                        playing: playing, width: width, height: height, fps: dimension("container-fps", maximum: 240),
                        transfer: transfer, audio: audio))
        }
        if now - (waitingSince ?? lastAdvance) > 25 {
            fail("高清音视频未就绪，请检查片源和网络"); return
        }
        queue.asyncAfter(deadline: .now() + 0.10) { [weak self] in self?.poll() }
    }

    private func fail(_ text: String) { finish(.failed(VerbaError(text))) }
    private func finish(_ event: Event) { emit(event); shutdown() }
    func stop() {
        input.close()
        queue.async { [self] in shutdown() }
    }
    private func shutdown() {
        guard !stopped else { return }
        stopped = true
        input.close()
        if let h = handle { handle = nil; mpv_terminate_destroy(h) }
        let retained = surface
        surface = nil
        DispatchQueue.main.async { _ = retained }
    }
}
