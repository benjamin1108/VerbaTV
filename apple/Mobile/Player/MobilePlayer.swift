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
    @State private var fill = false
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
    private var showingControls: Bool { controls || voiceOver || draftPosition != nil || inspector != nil }
    private var hasTransientHUD: Bool { draftPosition != nil || stageHUD != nil || playback.isHoldingTemporarySpeed }

    var body: some View {
        GeometryReader { area in
            let w = area.size.width
            let h = area.size.height
            ZStack {
                (fullscreen ? Color.black : Color.ink).ignoresSafeArea()
                if let error = playback.error {
                    failure(error)
                } else if playback.official {
                    official(width: w, height: h)
                } else {
                    native(width: w, height: h, safe: area.safeAreaInsets)
                }
            }
            .frame(width: w, height: h)
        }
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
                fill: $fill,
                shareURL: url
            ) { targetPanel in
                deferredPanel = targetPanel
            }
            .environmentObject(model)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.ink)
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

    // The same video surface stays mounted while the scene rotates or the iPad window resizes.
    private func native(width w: CGFloat, height h: CGFloat, safe: EdgeInsets) -> some View {
        let sidebar = !fullscreen && w >= 920 && w > h && h >= 460 ? min(390, w * 0.36) : 0
        let width = w - sidebar
        let source = playback.videoSize.width > 0 ? playback.videoSize : (playback.av.currentItem?.presentationSize ?? .zero)
        let aspect = source.width > 0 && source.height > 0 ? source.width / source.height : 16.0 / 9.0
        let stageHeight = fullscreen ? h : min(width / min(2, aspect), max(0, h * 0.58))
        let margin: CGFloat = width >= 600 ? 24 : 16
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                stage(width: width, height: stageHeight, aspect: aspect, safe: fullscreen ? safe : EdgeInsets())
                if !fullscreen {
                    timeline(width: width)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            // Dedicated inline telemetry shelf guarantees zero overlap with compact 16:9 stage controls.
                            if playback.showCaptionDebug {
                                CaptionDebugOverlay(info: playback.captionDebug, unit: 1, inlineCard: true)
                            }
                            if playback.showDiagnostics {
                                StreamStatsOverlay(playback: playback, size: CGSize(width: width, height: h), inline: true)
                            }
                            WatchDetails(clip: clip, quality: playback.showDiagnostics ? "" : playback.qualitySummary,
                                         wide: width >= 600, panel: $panel)
                            if sidebar == 0 {
                                Divider().overlay(Color.edge)
                                suggestions
                            }
                        }
                        .padding(.horizontal, margin)
                        .padding(.top, (playback.showCaptionDebug || playback.showDiagnostics) ? 6 : 2)
                        .padding(.bottom, 20)
                    }
                }
            }
            .frame(width: width, height: h, alignment: .top)
            if sidebar > 0 {
                ScrollView {
                    suggestions.padding(.horizontal, 16).padding(.bottom, 20)
                }
                .frame(width: sidebar)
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

    private func stage(width w: CGFloat, height h: CGFloat, aspect: CGFloat, safe: EdgeInsets) -> some View {
        let canvasWidth = w + safe.leading + safe.trailing
        let canvasHeight = h + safe.top + safe.bottom
        let videoWidth = fill ? canvasWidth : min(canvasWidth, canvasHeight * aspect)
        let videoHeight = fill ? canvasHeight : min(canvasHeight, canvasWidth / aspect)
        let letterbox = (canvasHeight - videoHeight) / 2
        let captionControlsAvoidance: CGFloat = fullscreen
            ? (showingControls ? max(0, 56 + safe.bottom - letterbox) : max(0, safe.bottom - letterbox))
            : (showingControls ? 14 : 0)
        // `area.size` (`w × h`) is already inside `area.safeAreaInsets`; pass zero additional insets
        // to stage zones & gestures so Dynamic Island margins are never double-counted.
        let stageLocalSafe = MobileEdgeInsets()
        let topCaptions = model.profile.style.placement == 4
            || (model.profile.style.avoidControls && captionControlsAvoidance > videoHeight / 4)
        let zones = MobileStageZones.compute(
            stageSize: CGSize(width: w, height: h),
            safe: stageLocalSafe,
            fullscreen: fullscreen,
            showingControls: showingControls,
            showCaptionDebug: playback.firstFrame && playback.showCaptionDebug,
            showStats: playback.showDiagnostics,
            hasActiveHUD: hasTransientHUD,
            topCaptions: topCaptions
        )

        return ZStack(alignment: .topLeading) {
            // 1. Video & subtitle rendering layer (extends edge-to-edge across physical screen in fullscreen)
            PlayerLayers(
                clip: clip,
                playback: playback,
                picture: picture,
                fill: fill,
                controlsHeight: captionControlsAvoidance,
                overlayStats: false,
                showInlineCaptionDebug: false
            )
            .frame(width: videoWidth, height: videoHeight)
            .frame(width: canvasWidth, height: canvasHeight)
            .background(.black)
            .offset(x: (safe.trailing - safe.leading) / 2, y: (safe.bottom - safe.top) / 2)
            .allowsHitTesting(false)

            // 2. Stage background touch recognizer (taps, double-tap seek, 2x long-press, fullscreen brightness/volume)
            PlayerStageGestureOverlay(
                fullscreen: fullscreen,
                controlsVisible: showingControls,
                scrubbing: draftPosition != nil,
                safeInsets: stageLocalSafe,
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
            .frame(width: w, height: h)

            // 3. Center transport controls (only individual buttons intercept hits; hidden during active scrub/gesture HUD)
            if showingControls && !hasTransientHUD {
                transport(wide: w >= 560)
                    .frame(width: w, height: h)
            }

            // 4. Non-overlapping telemetry & transient HUD shelf (non-interactive)
            stageTelemetryAndHUD(zones: zones, width: w, height: h)
        }
        .frame(width: w, height: h)
        .overlay(alignment: .top) {
            let visible = showingControls && draftPosition == nil && !playback.isHoldingTemporarySpeed
            header(width: w)
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
        }
        .overlay(alignment: .bottom) {
            if fullscreen {
                let visible = showingControls && !playback.isHoldingTemporarySpeed
                timeline(width: w)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea()
                    )
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)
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
                Text(draftPosition.mediaTime)
                    .font(.headline.monospacedDigit().bold())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Color(rgb: 0x061019, alpha: 0.86), in: Capsule())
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

    private func header(width: CGFloat) -> some View {
        HStack(spacing: width >= 430 ? 4 : 0) {
            control("xmark", "关闭播放器", action: model.closePlayer)
            if fullscreen && width >= 520 {
                Text(clip.title.simplified(model.prefs.language))
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 4)
            if fullscreen {
                control("rectangle.stack.fill", "相关推荐") { panel = .related }
                if width >= 680 {
                    control("sparkles", "AI 双语字幕") { panel = .studio }
                }
            }
            if (picture.possible || picture.active) && width >= 370 {
                control(picture.active ? "pip.exit" : "pip.enter", picture.active ? "退出画中画" : "画中画") {
                    picture.toggle()
                }
                .foregroundStyle(picture.active ? Color.seaGlass : Color.snow)
                .accessibilityValue(picture.active ? "运行中" : "可用")
            }
            control(
                playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                playback.isMuted ? "取消静音" : "静音"
            ) {
                playback.isMuted.toggle()
            }
            control("captions.bubble", "字幕与音轨") {
                inspector = .tracks
            }
            captionDebugButton
            control("gearshape.fill", "播放设置") {
                inspector = .settings
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(Color.snow)
        .shadow(color: .black.opacity(0.9), radius: 3, y: 1)
        .background(LinearGradient(colors: [.black.opacity(0.76), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var captionDebugButton: some View {
        control("text.magnifyingglass", "字幕调试") {
            playback.showCaptionDebug.toggle()
        }
        .foregroundStyle(playback.showCaptionDebug ? Color.seaGlass : Color.snow)
        .accessibilityValue(playback.showCaptionDebug ? "开" : "关")
        .accessibilityIdentifier("player.captionDebug")
    }

    private func control(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            resetClock()
            action()
        } label: {
            Image(systemName: icon)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func transport(wide: Bool) -> some View {
        HStack(spacing: wide ? 32 : 24) {
            if wide { control("backward.end.fill", "上一个", action: model.previous) }
            control("gobackward", "后退 \(Int(step)) 秒") { playback.skip(-step) }
            Button {
                playback.toggle()
                resetClock()
            } label: {
                Image(systemName: playback.intended ? "pause.fill" : "play.fill")
                    .font(.system(size: wide ? 27 : 23, weight: .semibold))
                    .frame(width: wide ? 68 : 56, height: wide ? 68 : 56)
                    .foregroundStyle(Color.ink)
                    .background(Color.seaGlass, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.intended ? "暂停" : "播放")
            control("goforward", "前进 \(Int(step)) 秒") { playback.skip(step) }
            if wide { control("forward.end.fill", "下一个", action: model.next) }
        }
        .font(.system(size: wide ? 27 : 24, weight: .medium))
        .shadow(color: .black.opacity(0.85), radius: 5, y: 1)
    }

    private var fullscreenButton: some View {
        control(
            fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
            fullscreen ? "退出全屏" : "全屏"
        ) {
            if fullscreen { orientation.exitFullscreen() } else { orientation.enterFullscreen() }
        }
        .font(.system(size: 18, weight: .semibold))
        .accessibilityHint(fullscreen ? "也可从左边缘向右滑动退出全屏" : "在视频上向上滑动也可进入横屏全屏")
    }

    private func timeline(width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(position.mediaTime).fixedSize()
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
                .fixedSize()
                .foregroundStyle(Color.secondaryText)
            if !playback.chapters.isEmpty {
                control("list.number", "章节") {
                    inspector = .chapters
                }
            }
            fullscreenButton
        }
        .lineLimit(1)
        .font(.footnote.monospacedDigit())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.leading, width >= 600 ? 24 : 16)
        .padding(.trailing, width >= 600 ? 14 : 6)
        .frame(height: 52)
    }

    private func official(width: CGFloat, height: CGFloat) -> some View {
        let compact = fullscreen || height < 480
        let captions = model.profile.configured || playback.selectedTrack != nil
        let captionSpace: CGFloat = captions ? min(136, max(68, height * 0.16)) : 0
        let available = max(120, height - 64 - captionSpace - (compact ? 0 : 56))
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                control("xmark", "关闭播放器", action: model.closePlayer)
                if width > 440 { Text("YouTube").font(.headline) }
                Spacer(minLength: 0)
                control("rectangle.stack.fill", "相关推荐") { panel = .related }
                control("text.badge.plus", "播放队列") { panel = .queue }
                control("captions.bubble", "字幕与音轨") { inspector = .tracks }
                if width >= 340 { captionDebugButton }
                control("ellipsis", "更多操作") { panel = .menu(clip) }
                fullscreenButton
            }
            .padding(.horizontal, 6)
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
                Text(message).font(.footnote).foregroundStyle(Color.secondaryText).lineLimit(2).padding(.horizontal)
            }
            if captions {
                CaptionSurface(profile: subtitleProfile, source: playback.source, target: playback.translation)
                    .frame(width: min(width, captionSpace * 7.5), height: captionSpace)
            }
            if !compact {
                Text(clip.title).font(.headline).lineLimit(2).padding(.horizontal).frame(height: 56)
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
            VStack(spacing: 20) {
                Text("暂时无法播放").font(.title2.bold())
                Text(message).foregroundStyle(Color.secondaryText).multilineTextAlignment(.center)
                Button("重试", action: playback.retry).buttonStyle(.bordered).frame(minHeight: 44)
                if clip.isLive || playback.movie?.live == true {
                    Button("使用 YouTube 播放器", action: playback.openOfficialPlayer).buttonStyle(.bordered).frame(minHeight: 44)
                }
                if let url { Link("在 YouTube 中打开", destination: url).buttonStyle(.bordered).frame(minHeight: 44) }
                Button("返回", action: model.closePlayer).buttonStyle(.bordered).frame(minHeight: 44)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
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
                Text(stats.status).foregroundStyle(Color.seaGlass).bold()
                if !stats.quality.isEmpty { Text(stats.quality) }
            }
            Text([
                stats.engine.isEmpty ? nil : "内核 \(stats.engine)",
                stats.decodeSummary.isEmpty ? nil : "解码 \(stats.decodeSummary)",
                String(format: "缓冲 %.1fs", playback.buffered)
            ].compactMap { $0 }.joined(separator: " · "))
            if stats.usingRelay {
                Text("下载 \(PlaybackStats.rate(stats.videoDownload)) · 音频 \(PlaybackStats.rate(stats.audioDownload))")
                    .foregroundStyle(Color.secondaryText)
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
