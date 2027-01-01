import AVFoundation
import SwiftUI

struct MobilePlayer: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var orientation: PlaybackOrientation
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let clip: Clip
    @ObservedObject var playback: Playback
    @StateObject private var picture = PictureWindow()
    @State private var controls = true
    @State private var lastInteraction = Date()
    @State private var panel: MobilePanel?
    @State private var deferredPanel: MobilePanel?
    @State private var inspector: MobilePlayerInspectorKind?
    @State private var draftPosition: Double?
    @State private var stageHUD: MobileStageHUD?
    @State private var hudDismissTask: Task<Void, Never>?
    @State private var oldIdle = false
    @State private var issue: String?

    private var url: URL? {
        let time = Int(max(0, min(100_000_000, playback.position)))
        return URL(string: "https://www.youtube.com/watch?v=\(clip.id)&t=\(time)s")
    }
    private var step: Double { Double(model.prefs.seekStep) }
    private var position: Double { draftPosition ?? playback.position }
    private var fullscreen: Bool { orientation.isFullscreen }
    private var isFilled: Bool { fullscreen && model.prefs.fullscreenFill }
    private var showingControls: Bool { controls || voiceOver || draftPosition != nil || inspector != nil }
    private var hasTransientHUD: Bool { draftPosition != nil || stageHUD != nil || playback.isHoldingTemporarySpeed }

    private var activeChapter: Chapter? {
        guard !playback.chapters.isEmpty else { return nil }
        return playback.chapters.last { $0.time <= position + 0.25 } ?? playback.chapters.first
    }

    private var cleanResolutionBadge: String {
        let raw = playback.qualitySummary
        guard !raw.isEmpty else { return "" }
        return raw.components(separatedBy: " · ").first ?? raw
    }

    private var subtitleBadgeText: String? {
        if playback.captionsMuted { return nil }
        if playback.selectedTrack != nil { return "CC" }
        if model.profile.configured { return "双语" }
        return nil
    }

    var body: some View {
        GeometryReader { area in
            let w = area.size.width
            let h = area.size.height
            let safe = fullscreen ? orientation.windowSafeInsets : area.safeAreaInsets
            ZStack {
                (fullscreen ? Color.black : Color.mobileCanvas).ignoresSafeArea()
                if let error = playback.error {
                    failure(error)
                } else if playback.official {
                    official(width: w, height: h)
                } else {
                    native(width: w, height: h, safe: safe)
                }
            }
            .frame(width: w, height: h)
        }
        .ignoresSafeArea(fullscreen ? .all : [])
        .foregroundStyle(Color.snow)
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen && !showingControls ? .hidden : .automatic)
        .mobileEdgeBack(
            enabled: panel == nil && inspector == nil && draftPosition == nil && !playback.isHoldingTemporarySpeed,
            prefersNavigationPop: false
        ) {
            handleBackNavigation()
        }
        .modifier(MobilePresentation(panel: $panel))
        .sheet(item: $inspector, onDismiss: {
            if let next = deferredPanel {
                deferredPanel = nil
                panel = next
            }
        }) { kind in
            MobilePlayerInspector(
                kind: kind,
                clip: clip,
                playback: playback,
                picture: picture,
                fill: $model.prefs.fullscreenFill,
                shareURL: url
            ) { targetPanel in
                deferredPanel = targetPanel
            }
            .environmentObject(model)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.mobileCanvas)
        }
        .onAppear {
            oldIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            hudDismissTask?.cancel()
            _ = playback.endTemporarySpeed()
            picture.teardownController()
            UIApplication.shared.isIdleTimerDisabled = oldIdle
        }
        // Persistent container across clip switches: reset only transient overlays, never tear down view tree or orientation!
        .onChange(of: ObjectIdentifier(playback)) { _, _ in
            draftPosition = nil
            clearHUD()
            resetClock()
        }
        .onChange(of: playback.playing) { _, _ in resetClock() }
        .onChange(of: panel?.id) { _, _ in resetClock() }
        .onChange(of: inspector?.id) { _, _ in resetClock() }
        .onChange(of: fullscreen) { _, _ in
            draftPosition = nil
            _ = playback.endTemporarySpeed()
            clearHUD()
            controls = true
            resetClock()
        }
        .onChange(of: draftPosition == nil) { _, _ in resetClock() }
        .onChange(of: model.error) { _, value in if panel == nil && inspector == nil { issue = value } }
        .alert("Verba TV", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
        .task(id: lastInteraction) {
            guard controls, draftPosition == nil, playback.playing,
                  panel == nil, inspector == nil, !playback.isHoldingTemporarySpeed else { return }
            try? await Task.sleep(for: .seconds(browse.options.autoHide))
            guard !Task.isCancelled, playback.playing, draftPosition == nil,
                  panel == nil, inspector == nil, !playback.isHoldingTemporarySpeed else { return }
            controls = false
        }
    }

    private func resetClock() { lastInteraction = Date() }

    private func handleBackNavigation() {
        _ = playback.endTemporarySpeed()
        switch MobileBackNavigation.playerAction(isFullscreen: fullscreen) {
        case .exitFullscreen:
            orientation.exitFullscreen()
            controls = true
            resetClock()
        case .closePlayer:
            model.closePlayer()
        default:
            break
        }
    }

    private func updateStageHUD(_ next: MobileStageHUD?, autoDismiss: Bool) {
        hudDismissTask?.cancel()
        stageHUD = next
        guard let next, autoDismiss else { return }
        hudDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1650))
            guard !Task.isCancelled, stageHUD == next else { return }
            stageHUD = nil
        }
    }

    private func clearHUD() {
        hudDismissTask?.cancel()
        stageHUD = nil
    }

    // Persistent cinema layout:
    // In fullscreen, the entire stage (video, transport, gesture HUDs, top/bottom bars, and touch zones)
    // spans the true physical window (`fullW × fullH`) so asymmetric Dynamic Island safe areas NEVER shift
    // transport controls or HUDs off the physical screen & video center!
    private func native(width w: CGFloat, height h: CGFloat, safe: EdgeInsets) -> some View {
        let sidebar = !fullscreen && w >= 920 && w > h && h >= 460 ? min(396, w * 0.36) : 0
        let width = w - sidebar
        let source = playback.videoSize.width > 0 ? playback.videoSize : (playback.av.currentItem?.presentationSize ?? .zero)
        let aspect = source.width > 0 && source.height > 0 ? source.width / source.height : 16.0 / 9.0
        let stageWidth = fullscreen ? w : width
        let stageHeight = fullscreen ? h : min(width * 9.0 / 16.0, max(180, h * 0.56))
        let margin: CGFloat = width >= 600 ? 24 : 16

        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                stage(
                    width: stageWidth,
                    height: stageHeight,
                    aspect: aspect,
                    safe: fullscreen ? safe : EdgeInsets()
                )
                if !fullscreen {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if playback.showCaptionDebug {
                                CaptionDebugOverlay(info: playback.captionDebug, unit: 1, inlineCard: true)
                            }
                            if playback.showDiagnostics {
                                StreamStatsOverlay(playback: playback, size: CGSize(width: width, height: h), inline: true)
                            }
                            WatchDetails(
                                clip: clip,
                                playback: playback,
                                shareURL: url,
                                wide: width >= 600,
                                panel: $panel
                            )
                            if sidebar == 0 {
                                Divider().overlay(Color.mobileStroke)
                                suggestions
                            }
                        }
                        .padding(.horizontal, margin)
                        .padding(.top, 12)
                        .padding(.bottom, 28)
                    }
                }
            }
            .frame(width: width, height: h, alignment: .top)

            if sidebar > 0 {
                Divider().overlay(Color.mobileStroke)
                ScrollView {
                    suggestions
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                }
                .frame(width: sidebar)
                .background(Color.mobileCanvas)
            }
        }
    }

    private var suggestions: some View {
        WatchSuggestions(
            related: playback.firstFrame ? playback.related : [],
            loading: !playback.firstFrame || playback.loadingRelated,
            issue: playback.relatedIssue,
            retry: playback.loadRelated,
            panel: $panel
        )
    }

    private func stage(width canvasWidth: CGFloat, height canvasHeight: CGFloat, aspect: CGFloat, safe: EdgeInsets) -> some View {
        let activeFill = isFilled
        let videoWidth = activeFill ? canvasWidth : min(canvasWidth, canvasHeight * aspect)
        let videoHeight = activeFill ? canvasHeight : min(canvasHeight, canvasWidth / aspect)
        let letterbox = (canvasHeight - videoHeight) / 2
        let symSideInset = fullscreen ? max(safe.leading, safe.trailing, 18) : 0
        let topInset = fullscreen ? max(safe.top, 8) : 0
        let bottomInset = fullscreen ? max(safe.bottom, 10) : 0
        let captionControlsAvoidance: CGFloat = fullscreen
            ? (showingControls ? max(0, 54 + bottomInset - letterbox) : max(0, bottomInset - letterbox))
            : (showingControls ? 44 : 6)
        let gestureSafe = fullscreen
            ? MobileEdgeInsets(top: safe.top, leading: safe.leading, bottom: safe.bottom, trailing: safe.trailing)
            : MobileEdgeInsets()
        let symmetricZoneSafe = fullscreen
            ? MobileEdgeInsets(top: topInset, leading: symSideInset, bottom: bottomInset, trailing: symSideInset)
            : MobileEdgeInsets()
        let topCaptions = model.profile.style.placement == 4
            || (model.profile.style.avoidControls && captionControlsAvoidance > videoHeight / 4)
        let zones = MobileStageZones.compute(
            stageSize: CGSize(width: canvasWidth, height: canvasHeight),
            safe: symmetricZoneSafe,
            fullscreen: fullscreen,
            showingControls: showingControls,
            showCaptionDebug: playback.firstFrame && playback.showCaptionDebug,
            showStats: playback.showDiagnostics,
            hasActiveHUD: hasTransientHUD,
            topCaptions: topCaptions
        )

        return ZStack(alignment: .topLeading) {
            // 1. Video & subtitle rendering layer (100% edge-to-edge physical OLED canvas when `activeFill == true`)
            PlayerLayers(
                clip: clip,
                playback: playback,
                picture: picture,
                fill: activeFill,
                controlsHeight: captionControlsAvoidance,
                overlayStats: false,
                showInlineCaptionDebug: false
            )
            .frame(width: videoWidth, height: videoHeight)
            .frame(width: canvasWidth, height: canvasHeight)
            .background(.black)
            .allowsHitTesting(false)

            // 2. Stage touch recognizer (taps, double-tap seek, 2x long-press, brightness/volume, 2-finger pinch zoom fill!)
            PlayerStageGestureOverlay(
                fullscreen: fullscreen,
                isFilled: activeFill,
                controlsVisible: showingControls,
                scrubbing: draftPosition != nil,
                safeInsets: gestureSafe,
                seekStep: Int(step),
                canHoldSpeed: playback.intended && playback.firstFrame && playback.error == nil && !playback.official,
                onSingleTap: {
                    controls.toggle()
                    resetClock()
                },
                onDoubleTapLeft: {
                    playback.skip(-step)
                    resetClock()
                },
                onDoubleTapCenter: {
                    playback.toggle()
                    controls = true
                    resetClock()
                },
                onDoubleTapRight: {
                    playback.skip(step)
                    resetClock()
                },
                onEnterFullscreen: {
                    if !fullscreen { orientation.enterFullscreen() }
                },
                onSetFill: { newFill in
                    model.prefs.fullscreenFill = newFill
                    resetClock()
                },
                onHoldSpeedChanged: { holding in
                    if holding {
                        _ = playback.beginTemporarySpeed(TemporarySpeedState.defaultHoldRate, scrubbing: draftPosition != nil)
                    } else {
                        _ = playback.endTemporarySpeed()
                        resetClock()
                    }
                },
                onHUDChanged: { hud, autoDismiss in
                    updateStageHUD(hud, autoDismiss: autoDismiss)
                },
                onUnmuteForVolume: {
                    if playback.isMuted { playback.isMuted = false }
                }
            )
            .frame(width: canvasWidth, height: canvasHeight)

            // 3. Liquid-glass center transport controls (exact `(canvasWidth/2, canvasHeight/2)` physical center)
            if showingControls && !hasTransientHUD {
                transport(wide: canvasWidth >= 560)
                    .frame(width: canvasWidth, height: canvasHeight)
            }

            // 4. Non-overlapping telemetry & dead-centered gesture HUD layer
            stageTelemetryAndHUD(zones: zones, width: canvasWidth, height: canvasHeight)
        }
        .frame(width: canvasWidth, height: canvasHeight)
        .overlay(alignment: .top) {
            let visible = showingControls && draftPosition == nil && !playback.isHoldingTemporarySpeed
            header(width: canvasWidth, sideInset: symSideInset, topInset: topInset)
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
        }
        .overlay(alignment: .bottom) {
            let visible = showingControls && !playback.isHoldingTemporarySpeed
            ZStack(alignment: .bottom) {
                timeline(width: canvasWidth, sideInset: symSideInset, bottomInset: bottomInset)
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(fullscreen ? 0.82 : 0.74)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)

                // Hairline progress indicator along bottom edge when inline controls auto-hide
                if !fullscreen && !visible && playback.duration.isFinite && playback.duration > 0 && !clip.isLive {
                    GeometryReader { bar in
                        let frac = min(1, max(0, position / max(1, playback.duration)))
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.16))
                            Rectangle().fill(Color.mobileAccent)
                                .frame(width: bar.size.width * frac)
                        }
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder
    private func stageTelemetryAndHUD(zones: MobileStageZones, width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if fullscreen, let debugRect = zones.captionDebug, playback.firstFrame, playback.showCaptionDebug {
                CaptionDebugOverlay(info: playback.captionDebug, unit: 0.90, maxBadgeWidth: debugRect.width)
                    .position(x: debugRect.midX, y: debugRect.midY)
            }
            if fullscreen, let statsRect = zones.streamStats, playback.showDiagnostics {
                CompactFullscreenStatsBadge(playback: playback, maxWidth: statsRect.width)
                    .position(x: statsRect.midX, y: statsRect.midY)
            }
            if let draftPosition, let hudRect = zones.gestureHUD {
                HStack(spacing: 8) {
                    Text(draftPosition.mediaTime)
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(Color.snow)
                    if let ch = playback.chapters.last(where: { $0.time <= draftPosition + 0.25 }) {
                        Text(ch.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.mobileAccent)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color(rgb: 0x080E16, alpha: 0.88), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
                .allowsHitTesting(false)
                .position(x: hudRect.midX, y: hudRect.midY)
            } else if playback.isHoldingTemporarySpeed, let hudRect = zones.gestureHUD {
                MobileGestureHUDView(hud: .speedHold(playback.effectiveSpeed))
                    .position(x: hudRect.midX, y: hudRect.midY)
            } else if let stageHUD, let hudRect = zones.gestureHUD {
                MobileGestureHUDView(hud: stageHUD)
                    .position(x: hudRect.midX, y: hudRect.midY)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// Decluttered cinema top bar: symmetric horizontal safe padding in fullscreen so left/right edges align cleanly with centered 16:9 video.
    private func header(width: CGFloat, sideInset: CGFloat, topInset: CGFloat) -> some View {
        let contentWidth = max(240, width - sideInset * 2)
        return HStack(spacing: 6) {
            MobileGlassIconButton(
                icon: "chevron.down",
                label: "关闭播放器",
                size: 34,
                hitSize: 44,
                iconSize: 15,
                prominent: true
            ) {
                resetClock()
                model.closePlayer()
            }

            if fullscreen && contentWidth >= 420 {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(clip.title.simplified(model.prefs.language))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Color.snow)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if !clip.channel.isEmpty {
                            Text(clip.channel.simplified(model.prefs.language))
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(1)
                        }
                        if !cleanResolutionBadge.isEmpty {
                            Text(cleanResolutionBadge)
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.mobileAccent)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(Color.mobileAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .padding(.leading, 2)
            }

            Spacer(minLength: 6)

            if (picture.possible || picture.active) && contentWidth >= 320 {
                MobileGlassIconButton(
                    icon: picture.active ? "pip.exit" : "pip.enter",
                    label: picture.active ? "退出画中画" : "画中画",
                    size: 34,
                    hitSize: 44,
                    iconSize: 14.5,
                    highlighted: picture.active
                ) {
                    resetClock()
                    picture.toggle()
                }
                .accessibilityValue(picture.active ? "运行中" : "可用")
            }

            Button {
                resetClock()
                inspector = .tracks
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 14.5, weight: .medium))
                    if let badge = subtitleBadgeText, contentWidth >= 340 {
                        Text(badge)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .foregroundStyle(subtitleBadgeText != nil ? Color.mobileAccent : Color.snow)
                .padding(.horizontal, subtitleBadgeText != nil && contentWidth >= 340 ? 10 : 0)
                .frame(minWidth: 34, minHeight: 34)
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule().fill(subtitleBadgeText != nil ? Color.mobileAccent.opacity(0.16) : Color.black.opacity(0.28))
                        )
                }
                .overlay(
                    Capsule()
                        .strokeBorder(
                            subtitleBadgeText != nil ? Color.mobileAccent.opacity(0.42) : Color.white.opacity(0.13),
                            lineWidth: 0.8
                        )
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(MobileTactileButtonStyle())
            .accessibilityLabel("字幕与音轨")

            MobileGlassIconButton(
                icon: "gearshape",
                label: "播放设置",
                size: 34,
                hitSize: 44,
                iconSize: 15
            ) {
                resetClock()
                inspector = .settings
            }
        }
        .padding(.horizontal, fullscreen ? sideInset : 6)
        .padding(.top, fullscreen ? topInset : 2)
        .padding(.bottom, 4)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.68), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func transport(wide: Bool) -> some View {
        HStack(spacing: wide ? 28 : 22) {
            if wide {
                MobileGlassIconButton(
                    icon: "backward.end.fill",
                    label: "上一个",
                    size: 40,
                    hitSize: 46,
                    iconSize: 16
                ) {
                    resetClock()
                    model.previous()
                }
            }

            MobileGlassIconButton(
                icon: "gobackward.\(Int(step))",
                label: "后退 \(Int(step)) 秒",
                size: wide ? 44 : 38,
                hitSize: 46,
                iconSize: wide ? 19 : 17
            ) {
                resetClock()
                playback.skip(-step)
            }

            Button {
                playback.toggle()
                resetClock()
            } label: {
                Image(systemName: playback.intended ? "pause.fill" : "play.fill")
                    .font(.system(size: wide ? 24 : 20, weight: .semibold))
                    .foregroundStyle(Color.snow)
                    .offset(x: playback.intended ? 0 : 1.5)
                    .frame(width: wide ? 62 : 50, height: wide ? 62 : 50)
                    .background {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .overlay(Circle().fill(Color.black.opacity(0.32)))
                    }
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.42), radius: 10, y: 3)
            }
            .buttonStyle(MobileTactileButtonStyle(scale: 0.94))
            .accessibilityLabel(playback.intended ? "暂停" : "播放")

            MobileGlassIconButton(
                icon: "goforward.\(Int(step))",
                label: "前进 \(Int(step)) 秒",
                size: wide ? 44 : 38,
                hitSize: 46,
                iconSize: wide ? 19 : 17
            ) {
                resetClock()
                playback.skip(step)
            }

            if wide {
                MobileGlassIconButton(
                    icon: "forward.end.fill",
                    label: "下一个",
                    size: 40,
                    hitSize: 46,
                    iconSize: 16
                ) {
                    resetClock()
                    model.next()
                }
            }
        }
    }

    private var fullscreenButton: some View {
        Button {
            resetClock()
            if fullscreen { orientation.exitFullscreen() } else { orientation.enterFullscreen() }
        } label: {
            Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.snow)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle())
        .accessibilityLabel(fullscreen ? "退出全屏" : "全屏")
        .accessibilityHint(fullscreen ? "也可从左边缘向右滑动退出全屏" : "在视频上向上滑动也可进入横屏全屏")
    }

    /// Integrated on-stage bottom scrubber & quick cinema controls (symmetric left/right padding in fullscreen).
    private func timeline(width: CGFloat, sideInset: CGFloat, bottomInset: CGFloat) -> some View {
        let contentWidth = max(240, width - sideInset * 2)
        return HStack(spacing: fullscreen ? 8 : 5) {
            Text(position.mediaTime)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.snow)
                .fixedSize()

            if playback.duration.isFinite && playback.duration > 0 && !clip.isLive {
                PlaybackTimeline(
                    position: playback.position,
                    duration: playback.duration,
                    buffered: playback.buffered,
                    chapters: playback.chapters,
                    draft: $draftPosition
                ) { target in
                    playback.seek(target)
                    resetClock()
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            } else {
                Spacer(minLength: 0)
            }

            Text(clip.isLive ? "直播" : playback.duration.mediaTime)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.68))
                .fixedSize()

            if !playback.chapters.isEmpty {
                Button {
                    resetClock()
                    inspector = .chapters
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 12.5, weight: .semibold))
                        if fullscreen, contentWidth >= 560, let chapter = activeChapter {
                            Text(chapter.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .frame(maxWidth: 110)
                        }
                    }
                    .foregroundStyle(Color.snow.opacity(0.92))
                    .padding(.horizontal, fullscreen && contentWidth >= 560 ? 9 : 0)
                    .frame(minWidth: 36, minHeight: 28)
                    .background(
                        fullscreen && contentWidth >= 560 ? Color.white.opacity(0.12) : Color.clear,
                        in: Capsule()
                    )
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle())
                .accessibilityLabel("章节")
            }

            if fullscreen && contentWidth >= 460 {
                Button {
                    resetClock()
                    model.prefs.fullscreenFill.toggle()
                    updateStageHUD(.aspectFill(model.prefs.fullscreenFill), autoDismiss: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFilled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text(isFilled ? "原始" : "铺满")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(isFilled ? Color.mobileAccent : Color.snow)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(
                        isFilled ? Color.mobileAccent.opacity(0.16) : Color.white.opacity(0.12),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isFilled ? Color.mobileAccent.opacity(0.40) : .clear, lineWidth: 0.8)
                    )
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle())
                .accessibilityIdentifier("player.aspectFill")
                .accessibilityLabel(isFilled ? "恢复原始画面比例" : "画面铺满全屏")

                Button {
                    resetClock()
                    inspector = .settings
                } label: {
                    Text(SettingOptions.speed(model.prefs.speed))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(abs(model.prefs.speed - 1.0) > 0.01 ? Color.mobileAccent : Color.snow)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle())
                .accessibilityLabel("播放速度 \(SettingOptions.speed(model.prefs.speed))")

                Button {
                    resetClock()
                    panel = .related
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 12, weight: .medium))
                        if contentWidth >= 600 {
                            Text("选集")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(Color.snow)
                    .padding(.horizontal, contentWidth >= 600 ? 9 : 0)
                    .frame(minWidth: 32, minHeight: 28)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle())
                .accessibilityLabel("相关推荐")
            }

            fullscreenButton
        }
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.leading, fullscreen ? sideInset + 4 : 12)
        .padding(.trailing, fullscreen ? sideInset : 4)
        .padding(.bottom, fullscreen ? bottomInset : 0)
        .frame(height: fullscreen ? 50 + bottomInset : 48)
    }

    private func official(width: CGFloat, height: CGFloat) -> some View {
        let compact = fullscreen || height < 480
        let captions = (model.profile.configured || playback.selectedTrack != nil) && !playback.captionsMuted
        let captionSpace: CGFloat = captions ? min(136, max(68, height * 0.16)) : 0
        let available = max(120, height - 60 - captionSpace - (compact ? 0 : 56))
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                MobileGlassIconButton(icon: "chevron.down", label: "关闭播放器", size: 34, hitSize: 44) {
                    model.closePlayer()
                }
                if width > 420 {
                    Text("YouTube 兼容播放器")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                MobileGlassIconButton(icon: "rectangle.stack", label: "相关推荐", size: 34, hitSize: 44) { panel = .related }
                MobileGlassIconButton(icon: "captions.bubble", label: "字幕与音轨", size: 34, hitSize: 44) { inspector = .tracks }
                MobileGlassIconButton(icon: "ellipsis", label: "更多操作", size: 34, hitSize: 44) { panel = .menu(clip) }
                fullscreenButton
            }
            .padding(.horizontal, 8)
            .frame(height: 56)
            Spacer(minLength: 0)
            OfficialPlayer(playback: playback)
                .frame(width: min(width, available * 16 / 9), height: min(available, width * 9 / 16))
            if playback.showCaptionDebug {
                CaptionDebugOverlay(info: playback.captionDebug, unit: 1, inlineCard: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
            }
            if let message = playback.notice {
                Text(message).font(.footnote).foregroundStyle(Color.mobileMuted).lineLimit(2).padding(.horizontal)
            }
            if captions {
                CaptionSurface(profile: subtitleProfile, source: playback.source, target: playback.translation)
                    .frame(width: min(width, captionSpace * 7.5), height: captionSpace)
            }
            if !compact {
                Text(clip.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .frame(height: 52)
            }
            Spacer(minLength: 0)
        }
    }

    private var subtitleProfile: Profile {
        var profile = model.profile
        profile.style.placement = 3
        return profile
    }

    private func failure(_ message: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Color.warning)
                Text("当前视频暂时无法播放")
                    .font(.title3.bold())
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.mobileMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("重新加载", action: playback.retry)
                        .buttonStyle(.borderedProminent)
                        .tint(Color.mobileAccent)
                        .foregroundStyle(Color.mobileCanvas)
                        .frame(minHeight: 44)
                    if clip.isLive || playback.movie?.live == true {
                        Button("YouTube 播放器", action: playback.openOfficialPlayer)
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                    }
                    Button("返回", action: model.closePlayer)
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
                if let url {
                    Link("在 YouTube 中打开此视频 ›", destination: url)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.mobileAccent)
                        .frame(minHeight: 40)
                }
            }
            .padding(24)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Compact non-overlapping fullscreen diagnostics badge placed in the dedicated top-trailing telemetry column.
private struct CompactFullscreenStatsBadge: View {
    @ObservedObject var playback: Playback
    let maxWidth: CGFloat

    var body: some View {
        let stats = playback.stats
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(stats.status).foregroundStyle(Color.mobileAccent).bold()
                if !stats.quality.isEmpty { Text(stats.quality) }
            }
            Text([
                stats.engine.isEmpty ? nil : "内核 \(stats.engine)",
                stats.decodeSummary.isEmpty ? nil : "解码 \(stats.decodeSummary)",
                String(format: "缓冲 %.1fs", playback.buffered)
            ].compactMap { $0 }.joined(separator: " · "))
            if stats.usingRelay {
                Text("下载 \(PlaybackStats.rate(stats.videoDownload)) · 音频 \(PlaybackStats.rate(stats.audioDownload))")
                    .foregroundStyle(Color.mobileMuted)
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: maxWidth, alignment: .leading)
        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.stats")
    }
}
