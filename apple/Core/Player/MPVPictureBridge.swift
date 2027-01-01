#if os(iOS) && canImport(Libmpv)
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Libmpv

/// Reversible software-to-IOSurface render bridge exclusively used while iOS system PiP is active.
/// Foreground inline/fullscreen playback stays on `vo=gpu-next` (`MPVMetalLayer` 4K HDR EDR).
/// Zero Metal/Vulkan calls occur while this bridge is active, making background PiP 100% GPU-safe on iOS.
final class MPVPiPRenderBridge: @unchecked Sendable {
    typealias FrameSink = @Sendable (CMSampleBuffer) -> Void

    private final class CallbackBox: @unchecked Sendable {
        weak var bridge: MPVPiPRenderBridge?
        init(_ bridge: MPVPiPRenderBridge) { self.bridge = bridge }
    }

    private let renderQueue = DispatchQueue(label: "dev.luma.verba.mpv.pip-render", qos: .userInteractive)
    private let stateLock = NSLock()
    private var renderContext: OpaquePointer?
    private var callbackBox: UnsafeMutableRawPointer?
    private var active = false
    private var targetWidth: Int = 854
    private var targetHeight: Int = 480
    private var pixelBufferPool: CVPixelBufferPool?
    private var poolWidth: Int = 0
    private var poolHeight: Int = 0
    private var frameSink: FrameSink?

    var isActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return active
    }

    func updateTargetDimensions(videoSize: CGSize, preferredWidth: Int = 854) {
        let aspect: CGFloat = (videoSize.width > 0 && videoSize.height > 0)
            ? (videoSize.width / videoSize.height)
            : (16.0 / 9.0)
        let clampedW = max(320, min(1280, preferredWidth))
        let evenW = (clampedW / 2) * 2
        let rawH = Int((CGFloat(evenW) / max(0.25, min(4.0, aspect))).rounded())
        let evenH = max(180, (rawH / 2) * 2)
        stateLock.lock()
        targetWidth = evenW
        targetHeight = evenH
        stateLock.unlock()
    }

    func attach(to handle: OpaquePointer, videoSize: CGSize, sink: @escaping FrameSink, ready: @escaping @Sendable (Bool) -> Void) {
        updateTargetDimensions(videoSize: videoSize)
        renderQueue.async { [weak self] in
            guard let self else {
                ready(false)
                return
            }
            self.freeContextOnRenderQueue()
            var ctxOut: OpaquePointer?
            let rc: Int32 = "sw".withCString { swPtr in
                var params = [
                    mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: swPtr)),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                ]
                return mpv_render_context_create(&ctxOut, handle, &params)
            }
            guard rc >= 0, let rctx = ctxOut else {
                ready(false)
                return
            }
            let box = CallbackBox(self)
            let rawBox = Unmanaged.passRetained(box).toOpaque()
            self.stateLock.lock()
            self.renderContext = rctx
            self.callbackBox = rawBox
            self.frameSink = sink
            self.active = true
            self.stateLock.unlock()

            mpv_render_context_set_update_callback(rctx, { userdata in
                guard let userdata else { return }
                let box = Unmanaged<CallbackBox>.fromOpaque(userdata).takeUnretainedValue()
                box.bridge?.scheduleRender()
            }, rawBox)
            ready(true)
        }
    }

    func detach(completion: (@Sendable () -> Void)? = nil) {
        stateLock.lock()
        active = false
        frameSink = nil
        stateLock.unlock()
        // Keep `self` alive until renderContext and CallbackBox are freed on renderQueue,
        // ensuring mpv_render_context_free always precedes mpv_terminate_destroy.
        renderQueue.async {
            self.freeContextOnRenderQueue()
            completion?()
        }
    }

    func teardown(completion: @escaping @Sendable () -> Void) {
        detach(completion: completion)
    }

    private func freeContextOnRenderQueue() {
        stateLock.lock()
        let rctx = renderContext
        let rawBox = callbackBox
        renderContext = nil
        callbackBox = nil
        active = false
        frameSink = nil
        pixelBufferPool = nil
        poolWidth = 0
        poolHeight = 0
        stateLock.unlock()

        if let rctx {
            mpv_render_context_set_update_callback(rctx, nil, nil)
            mpv_render_context_free(rctx)
        }
        if let rawBox {
            Unmanaged<CallbackBox>.fromOpaque(rawBox).release()
        }
    }

    private func scheduleRender() {
        renderQueue.async { [weak self] in
            self?.renderFrameOnQueue()
        }
    }

    private func renderFrameOnQueue() {
        stateLock.lock()
        guard active, let rctx = renderContext, let sink = frameSink else {
            stateLock.unlock()
            return
        }
        let width = targetWidth
        let height = targetHeight
        stateLock.unlock()

        let flags = mpv_render_context_update(rctx)
        guard (flags & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue)) != 0 else { return }
        guard let pixelBuffer = acquirePixelBuffer(width: width, height: height) else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        let renderRC: Int32 = {
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
            guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return -1 }
            var size: [Int32] = [Int32(width), Int32(height)]
            var stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
            var blockForTime: Int32 = 0
            return "bgr0".withCString { fmtPtr in
                size.withUnsafeMutableBufferPointer { sizeBuf in
                    withUnsafeMutablePointer(to: &stride) { stridePtr in
                        withUnsafeMutablePointer(to: &blockForTime) { blockPtr in
                            var params = [
                                mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: UnsafeMutableRawPointer(sizeBuf.baseAddress)),
                                mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: fmtPtr)),
                                mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: UnsafeMutableRawPointer(stridePtr)),
                                mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: baseAddress),
                                mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: UnsafeMutableRawPointer(blockPtr)),
                                mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                            ]
                            return mpv_render_context_render(rctx, &params)
                        }
                    }
                }
            }
        }()

        guard renderRC >= 0, let sample = Self.makeImmediateSampleBuffer(from: pixelBuffer) else { return }
        sink(sample)
    }

    private func acquirePixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pixelBufferPool == nil || poolWidth != width || poolHeight != height {
            let poolAttrs: [CFString: Any] = [kCVPixelBufferPoolMinimumBufferCountKey: 3]
            let bufferAttrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferBytesPerRowAlignmentKey: 64,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
            ]
            var pool: CVPixelBufferPool?
            if CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, bufferAttrs as CFDictionary, &pool) == kCVReturnSuccess {
                pixelBufferPool = pool
                poolWidth = width
                poolHeight = height
            }
        }
        guard let pool = pixelBufferPool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    static func makeSeedSampleBuffer(videoSize: CGSize) -> CMSampleBuffer? {
        let aspect: CGFloat = (videoSize.width > 0 && videoSize.height > 0)
            ? (videoSize.width / videoSize.height)
            : (16.0 / 9.0)
        let w = 640
        let h = max(180, (Int((CGFloat(w) / max(0.25, min(4.0, aspect))).rounded()) / 2) * 2)
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: w,
            kCVPixelBufferHeightKey: h,
            kCVPixelBufferBytesPerRowAlignmentKey: 64,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pixelBuffer) == kCVReturnSuccess,
              let pb = pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let total = CVPixelBufferGetBytesPerRow(pb) * h
            memset(base, 0, total)
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return makeImmediateSampleBuffer(from: pb)
    }

    static func makeImmediateSampleBuffer(from pixelBuffer: CVPixelBuffer) -> CMSampleBuffer? {
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDesc
        ) == noErr, let desc = formatDesc else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sample = sampleBuffer else {
            return nil
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sample
    }
}

extension MPVSession {
    func startPiPRendering(sink: @escaping MPVPiPRenderBridge.FrameSink) {
        let size = snapshot().size
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            // Tear down MoltenVK vo_gpu_next BEFORE entering background or binding vo_libmpv.
            _ = mpv_set_property_string(ctx, "vid", "no")
            self.pipBridge.attach(to: ctx, videoSize: size, sink: sink) { [weak self] ok in
                guard ok, let self else { return }
                self.queue.async { [weak self] in
                    guard let self, let activeCtx = self.currentHandle(), self.pipBridge.isActive else { return }
                    _ = mpv_set_property_string(activeCtx, "vo", "libmpv")
                    _ = mpv_set_property_string(activeCtx, "vid", "auto")
                }
            }
        }
    }

    func updatePiPRenderSize(width: Int) {
        pipBridge.updateTargetDimensions(videoSize: snapshot().size, preferredWidth: width)
    }

    func stopPiPRendering(restoreMetal: Bool, resumePlayback: Bool) {
        queue.async { [weak self] in
            guard let self, let ctx = self.currentHandle() else { return }
            _ = mpv_set_property_string(ctx, "vid", "no")
            self.pipBridge.detach { [weak self] in
                guard let self else { return }
                self.queue.async { [weak self] in
                    guard let self, let activeCtx = self.currentHandle() else { return }
                    _ = mpv_set_property_string(activeCtx, "vo", "gpu-next")
                    if restoreMetal {
                        _ = mpv_set_property_string(activeCtx, "vid", "auto")
                        var pauseFlag: Int32 = resumePlayback ? 0 : 1
                        _ = mpv_set_property(activeCtx, "pause", MPV_FORMAT_FLAG, &pauseFlag)
                    } else {
                        _ = mpv_set_property_string(activeCtx, "vid", "no")
                    }
                }
            }
        }
    }
}
#endif
