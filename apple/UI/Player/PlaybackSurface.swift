import SwiftUI
import AVFoundation
import AVKit

/// One layer per playback lifetime. Do not replace it when a menu, subtitle or toolbar changes.
final class AVSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var firstFrame: NSKeyValueObservation?
    #if canImport(Libmpv) && (os(iOS) || os(tvOS))
    weak var activeMPVLayer: MPVMetalLayer?
    private var previousFill: Bool?

    func configure(_ engine: MPVSession?, fill: Bool) {
        attachMPVLayer(engine?.metalLayer)
        guard engine != nil, previousFill != fill else { return }
        previousFill = fill
        setNeedsLayout()
    }
    #endif

    override func layoutSubviews() {
        super.layoutSubviews()
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        if let metal = activeMPVLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let natural = metal.bounds.size
            let x = bounds.width / max(1, natural.width)
            let y = bounds.height / max(1, natural.height)
            let ratio = previousFill == true ? max(x, y) : min(x, y)
            metal.position = CGPoint(x: bounds.midX, y: bounds.midY)
            if ratio > 0 { metal.setAffineTransform(CGAffineTransform(scaleX: ratio, y: ratio)) }
            CATransaction.commit()
        }
        #endif
    }

    #if canImport(Libmpv) && (os(iOS) || os(tvOS))
    func attachMPVLayer(_ metal: MPVMetalLayer?) {
        if activeMPVLayer === metal { return }
        previousFill = nil
        activeMPVLayer?.removeFromSuperlayer()
        activeMPVLayer = metal
        if let metal {
            metal.framebufferOnly = true
            metal.backgroundColor = UIColor.black.cgColor
            clipsToBounds = true
            layer.addSublayer(metal)
            setNeedsLayout()
        }
    }
    #endif
}

@MainActor
final class PictureWindow: ObservableObject {
    private var controller: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    @Published var possible = false

    func bind(_ layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        self.controller = controller
        observation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] value, _ in
            DispatchQueue.main.async { self?.possible = value.isPictureInPicturePossible }
        }
    }
    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
        else if controller.isPictureInPicturePossible { controller.startPictureInPicture() }
    }
}

struct PlaybackSurface: UIViewRepresentable {
    @ObservedObject var playback: Playback
    let picture: PictureWindow
    var fill = false

    func makeUIView(context: Context) -> AVSurfaceView {
        let surface = AVSurfaceView()
        surface.backgroundColor = .black
        surface.playerLayer.player = playback.av
        picture.bind(surface.playerLayer)
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        surface.configure(playback.mpv, fill: fill)
        #endif
        surface.firstFrame = surface.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak playback] layer, _ in
            DispatchQueue.main.async {
                guard let playback, layer.player === playback.av, layer.isReadyForDisplay else { return }
                playback.firstFrame = true
            }
        }
        return surface
    }

    func updateUIView(_ view: AVSurfaceView, context: Context) {
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        view.configure(playback.mpv, fill: fill)
        #endif
    }

    static func dismantleUIView(_ view: AVSurfaceView, coordinator: ()) {
        view.firstFrame?.invalidate()
        #if canImport(Libmpv) && (os(iOS) || os(tvOS))
        view.attachMPVLayer(nil)
        #endif
        view.playerLayer.player = nil
    }
}

struct PlayerLayers: View {
    @EnvironmentObject private var model: VerbaModel
    let clip: Clip
    @ObservedObject var playback: Playback
    let picture: PictureWindow
    let fill: Bool
    var controlsHeight: CGFloat = 0
    var hideCaptions = false
    var overlayStats = true

    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 960
            let v = g.size.height / 540
            ZStack(alignment: .topLeading) {
                PlaybackSurface(playback: playback, picture: picture, fill: fill)
                if !playback.firstFrame {
                    OpeningScene(title: clip.title.simplified(model.prefs.language), channel: clip.channel.simplified(model.prefs.language))
                        .transition(.opacity)
                }
                if (playback.loading || !playback.firstFrame) && playback.error == nil {
                    BufferIndicator(player: playback, live: clip.isLive, unit: u)
                        .offset(x: (playback.firstFrame ? 33 : 62)*u, y: (playback.firstFrame ? 26 : 325)*v)
                }
                if playback.firstFrame && !hideCaptions {
                    CaptionSurface(profile: model.profile, source: playback.source, target: playback.translation, controlsHeight: controlsHeight, preview: true)
                }
                if playback.showDiagnostics && overlayStats {
                    StreamStatsOverlay(playback: playback, size: g.size)
                }
                if let notice = playback.notice, !notice.isEmpty {
                    Text(notice).font(.system(size: max(13, 14*u), weight: .medium)).foregroundStyle(Color(rgb: 0xE4FCF7))
                        .padding(.horizontal, max(12, 16*u)).padding(.vertical, max(6, 8*u))
                        .background(Color.ink.opacity(0.86), in: Capsule())
                        .frame(maxWidth: .infinity).padding(.top, 22*v).allowsHitTesting(false)
                }
            }.animation(.easeInOut(duration: 0.22), value: playback.firstFrame)
        }
    }
}
