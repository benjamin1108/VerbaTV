import SwiftUI
import AVFoundation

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
    @State private var draftPosition: Double?
    @State private var oldIdle = false
    @State private var issue: String?

    private var url: URL? {
        let time = Int(max(0, min(100_000_000, playback.position)))
        return URL(string: "https://www.youtube.com/watch?v=\(clip.id)&t=\(time)s")
    }
    private var step: Double { Double(model.prefs.seekStep) }
    private var position: Double { draftPosition ?? playback.position }
    private var fullscreen: Bool { orientation.isFullscreen }
    private var showingControls: Bool { controls || voiceOver || draftPosition != nil }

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
            }.frame(width: w, height: h)
        }
        .foregroundStyle(Color.snow)
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen && !showingControls ? .hidden : .automatic)
        .modifier(MobilePresentation(panel: $panel))
        .onAppear {
            oldIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = oldIdle }
        .onChange(of: playback.playing) { _, _ in resetClock() }
        .onChange(of: panel?.id) { _, _ in resetClock() }
        .onChange(of: fullscreen) { _, _ in
            draftPosition = nil
            controls = true
            resetClock()
        }
        .onChange(of: draftPosition == nil) { _, _ in resetClock() }
        .onChange(of: model.error) { _, value in if panel == nil { issue = value } }
        .alert("Verba TV", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
        .task(id: lastInteraction) {
            guard controls, draftPosition == nil, playback.playing, panel == nil else { return }
            try? await Task.sleep(for: .seconds(browse.options.autoHide))
            guard !Task.isCancelled, playback.playing, draftPosition == nil, panel == nil else { return }
            controls = false
        }
    }

    private func resetClock() { lastInteraction = Date() }

    // The same video surface stays mounted while the scene rotates or the iPad window resizes.
    private func native(width w: CGFloat, height h: CGFloat, safe: EdgeInsets) -> some View {
        let sidebar = !fullscreen && w >= 920 && w > h && h >= 460 ? min(390, w * 0.36) : 0
        let width = w - sidebar
        let source = playback.videoSize.width > 0 ? playback.videoSize : (playback.av.currentItem?.presentationSize ?? .zero)
        let aspect = source.width > 0 && source.height > 0 ? source.width / source.height : 16.0 / 9.0
        let stageHeight = fullscreen ? h : min(width / min(2, aspect), max(0, h * 0.63))
        let margin: CGFloat = width >= 600 ? 24 : 16
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                stage(width: width, height: stageHeight, aspect: aspect, safe: fullscreen ? safe : EdgeInsets())
                if !fullscreen {
                    timeline(width: width)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if playback.showDiagnostics {
                                StreamStatsOverlay(playback: playback, size: CGSize(width: width, height: h), inline: true)
                            }
                            WatchDetails(clip: clip, quality: playback.showDiagnostics ? "" : playback.qualitySummary,
                                         wide: width >= 600, panel: $panel)
                            if sidebar == 0 {
                                Divider().overlay(Color.edge)
                                suggestions
                            }
                        }.padding(.horizontal, margin).padding(.bottom, 20)
                    }
                }
            }.frame(width: width, height: h, alignment: .top)
            if sidebar > 0 {
                ScrollView {
                    suggestions.padding(.horizontal, 16).padding(.bottom, 20)
                }.frame(width: sidebar)
            }
        }
    }

    private var suggestions: some View {
        // Do not compete with startup for bandwidth by loading off-player images.
        WatchSuggestions(related: playback.firstFrame ? playback.related : [],
                         loading: !playback.firstFrame || playback.loadingRelated,
                         issue: playback.relatedIssue, retry: playback.loadRelated, panel: $panel)
    }

    private func stage(width w: CGFloat, height h: CGFloat, aspect: CGFloat, safe: EdgeInsets) -> some View {
        let canvasWidth = w + safe.leading + safe.trailing
        let canvasHeight = h + safe.top + safe.bottom
        let videoWidth = fill ? canvasWidth : min(canvasWidth, canvasHeight * aspect)
        let videoHeight = fill ? canvasHeight : min(canvasHeight, canvasWidth / aspect)
        let letterbox = (canvasHeight - videoHeight) / 2
        let bottom = fullscreen && showingControls ? max(0, 54 + safe.bottom - letterbox) : 0
        return ZStack {
            // Extend the image to all four physical edges, keeping touch targets away from the cutout.
            PlayerLayers(clip: clip, playback: playback, picture: picture, fill: fill, controlsHeight: bottom,
                         overlayStats: fullscreen && !showingControls,
                         debugTopInset: safe.top + (showingControls ? 50 : 6) - letterbox,
                         debugSideInset: max(safe.leading, safe.trailing) + 8 - (canvasWidth - videoWidth) / 2)
                .frame(width: videoWidth, height: videoHeight)
                .frame(width: canvasWidth, height: canvasHeight)
                .background(.black)
                .offset(x: (safe.trailing - safe.leading) / 2, y: (safe.bottom - safe.top) / 2)
                .allowsHitTesting(false)
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) { point in
                    if point.x < w * 0.4 { playback.skip(-step) }
                    else if point.x > w * 0.6 { playback.skip(step) }
                    else { playback.toggle() }
                    controls = true
                    resetClock()
                }
                .onTapGesture { controls.toggle(); resetClock() }
            if let draftPosition {
                Text(draftPosition.mediaTime).font(.title2.monospacedDigit().bold())
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .background(.black.opacity(0.74), in: Capsule()).allowsHitTesting(false)
            } else if showingControls {
                transport(wide: w >= 560)
            }
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .simultaneousGesture(fullscreenSwipe)
        // The timeline and menus are outside the swipe target, so a scrub cannot rotate the scene.
        .overlay(alignment: .top) {
            // Leave menu anchors mounted when the auto-hide timer fires.
            let visible = showingControls && draftPosition == nil
            header(width: w)
                .opacity(visible ? 1 : 0).allowsHitTesting(visible).accessibilityHidden(!visible)
        }
        .overlay(alignment: .bottom) {
            if fullscreen {
                timeline(width: w)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top,
                                               endPoint: .bottom).ignoresSafeArea())
                    .opacity(showingControls ? 1 : 0).allowsHitTesting(showingControls)
                    .accessibilityHidden(!showingControls)
            }
        }
    }

    private var fullscreenSwipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { drag in
            let vertical = drag.translation.height
            guard draftPosition == nil, abs(vertical) >= 48,
                  abs(vertical) > 1.5 * abs(drag.translation.width) else { return }
            if vertical < 0 && !fullscreen { orientation.enterFullscreen() }
            if vertical > 0 && fullscreen { orientation.exitFullscreen() }
        }
    }

    private func header(width: CGFloat) -> some View {
        HStack(spacing: 2) {
            control("xmark", "关闭播放器", action: model.closePlayer)
            if fullscreen && width >= 480 {
                Text(clip.title.simplified(model.prefs.language)).font(.headline).lineLimit(1)
            }
            Spacer(minLength: 0)
            if fullscreen {
                control("rectangle.stack.fill", "相关推荐") { panel = .related }
                if width >= 640 { control("sparkles", "AI 双语字幕") { panel = .studio } }
            }
            control(playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    playback.isMuted ? "取消静音" : "静音") { playback.isMuted.toggle() }
            tracks
            captionDebugButton
            settings
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(Color.snow)
        .shadow(color: .black.opacity(0.9), radius: 3, y: 1)
        .background(LinearGradient(colors: [.black.opacity(0.72), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var captionDebugButton: some View {
        control("text.magnifyingglass", "字幕调试") { playback.showCaptionDebug.toggle() }
            .foregroundStyle(playback.showCaptionDebug ? Color.seaGlass : Color.snow)
            .accessibilityValue(playback.showCaptionDebug ? "开" : "关")
            .accessibilityIdentifier("player.captionDebug")
    }

    private func control(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button { resetClock(); action() } label: {
            Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private func transport(wide: Bool) -> some View {
        HStack(spacing: wide ? 32 : 24) {
            if wide { control("backward.end.fill", "上一个", action: model.previous) }
            control("gobackward", "后退 \(Int(step)) 秒") { playback.skip(-step) }
            Button { playback.toggle(); resetClock() } label: {
                Image(systemName: playback.intended ? "pause.fill" : "play.fill")
                    .font(.system(size: wide ? 27 : 23, weight: .semibold))
                    .frame(width: wide ? 68 : 56, height: wide ? 68 : 56)
                    .foregroundStyle(Color.ink).background(Color.seaGlass, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(playback.intended ? "暂停" : "播放")
            control("goforward", "前进 \(Int(step)) 秒") { playback.skip(step) }
            if wide { control("forward.end.fill", "下一个", action: model.next) }
        }
        .font(.system(size: wide ? 27 : 24, weight: .medium))
        .shadow(color: .black.opacity(0.85), radius: 5, y: 1)
    }

    private var fullscreenButton: some View {
        control(fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                fullscreen ? "退出全屏" : "全屏") {
            if fullscreen { orientation.exitFullscreen() } else { orientation.enterFullscreen() }
        }
        .font(.system(size: 18, weight: .semibold))
        .accessibilityHint(fullscreen ? "在视频上向下滑动也可退出全屏" : "在视频上向上滑动也可进入横屏全屏")
    }

    private func timeline(width: CGFloat) -> some View {
        HStack(spacing: 2) {
            Text(position.mediaTime).fixedSize()
            if playback.duration.isFinite && playback.duration > 0 && !clip.isLive {
                PlaybackTimeline(position: playback.position, duration: playback.duration, buffered: playback.buffered,
                                 chapters: playback.chapters, draft: $draftPosition) { target in
                    playback.seek(target)
                    resetClock()
                }.frame(maxWidth: .infinity).frame(height: 44)
            } else { Spacer(minLength: 0) }
            Text(clip.isLive ? "直播" : playback.duration.mediaTime).fixedSize().foregroundStyle(Color.secondaryText)
            if !playback.chapters.isEmpty {
                MobileChapterMenu(player: playback, chapters: playback.chapters, declined: playback.declinedChapter, interaction: $lastInteraction)
                    .equatable().font(.system(size: 18, weight: .medium))
            }
            fullscreenButton
        }
        .lineLimit(1).font(.footnote.monospacedDigit()).dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.leading, width >= 600 ? 24 : 16).padding(.trailing, width >= 600 ? 14 : 6)
        .frame(height: 52)
    }

    private var settings: some View {
        Menu {
            Menu {
                if playback.usesMPV { Text(playback.playerInfo) }
                ForEach([0] + playback.qualities.filter { $0 > 0 }, id: \.self) { height in
                    Button {
                        guard height != model.prefs.quality else { return }
                        model.prefs.quality = height
                        playback.setQuality(height)
                        resetClock()
                    } label: { trackLabel(SettingOptions.resolution(height) + (playback.usesMPV && height > 0 ? " · MPV" : ""), selected: height == model.prefs.quality) }
                }
            } label: { Label((playback.usesMPV ? "MPV 画质  " : "画质  ") + SettingOptions.resolution(model.prefs.quality), systemImage: "display") }
            Menu {
                ForEach(SettingOptions.speeds, id: \.self) { value in
                    Button {
                        model.prefs.speed = value
                        playback.setSpeed(value)
                        resetClock()
                    } label: { trackLabel(SettingOptions.speed(value), selected: value == model.prefs.speed) }
                }
            } label: { Label("播放速度  " + SettingOptions.speed(model.prefs.speed), systemImage: "speedometer") }
            Toggle("填充画面", isOn: $fill)
            Toggle("单条循环", isOn: $model.prefs.loop)
            Toggle("播放信息", isOn: $playback.showDiagnostics)
            if picture.possible { Button("画中画", systemImage: "pip.enter", action: picture.toggle) }
            Menu("视频操作", systemImage: "ellipsis.circle") {
                Button("上一个", systemImage: "backward.end.fill", action: model.previous)
                Button("下一个", systemImage: "forward.end.fill", action: model.next)
                Button("播放队列", systemImage: "text.badge.plus") { panel = .queue }
                if let url {
                    ShareLink(item: url) { Label("分享当前时间", systemImage: "square.and.arrow.up") }
                }
                if fullscreen {
                    Button("更多操作", systemImage: "ellipsis.circle") { panel = .menu(clip) }
                }
            }
        } label: {
            Image(systemName: "gearshape.fill").frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("播放设置")
    }

    private var tracks: some View {
        Menu {
            Button("AI 双语字幕") { panel = .studio }
            Button { playback.selectTrack(nil) } label: {
                trackLabel(model.profile.configured ? "恢复 AI 双语字幕" : "关闭原生字幕", selected: playback.selectedTrack == nil)
            }
            Section("原生字幕") {
                ForEach(playback.tracks, id: \.self) { track in
                    Button { playback.selectTrack(track) } label: { trackLabel(track, selected: playback.selectedTrack == track) }
                }
            }
            if !playback.audio.isEmpty {
                Section("音轨") {
                    ForEach(playback.audio, id: \.self) { name in
                        Button { playback.selectAudio(name) } label: { trackLabel(name, selected: playback.activeAudio == name) }
                    }
                }
            }
        } label: { Image(systemName: "captions.bubble").frame(width: 44, height: 44) }
        .accessibilityLabel("字幕与音轨")
    }

    @ViewBuilder private func trackLabel(_ name: String, selected: Bool) -> some View {
        if selected { Label(name, systemImage: "checkmark") } else { Text(name) }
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
                Menu {
                    if !playback.chapters.isEmpty {
                        Menu("章节", systemImage: "list.number") {
                            ForEach(playback.chapters) { chapter in
                                Button(chapter.time.mediaTime + "    " + chapter.title) {
                                    playback.officialSeek(chapter)
                                }
                            }
                        }.disabled(!playback.firstFrame)
                    }
                    Button("AI 双语字幕", systemImage: "sparkles") { panel = .studio }
                    if width < 340 { Toggle("字幕调试", isOn: $playback.showCaptionDebug) }
                    Button { playback.selectTrack(nil) } label: {
                        trackLabel(model.profile.configured ? "恢复 AI 双语字幕" : "关闭原生字幕",
                                   selected: playback.selectedTrack == nil)
                    }
                    ForEach(playback.tracks, id: \.self) { track in
                        Button { playback.selectTrack(track) } label: { trackLabel(track, selected: playback.selectedTrack == track) }
                    }
                    if let url { Link("在浏览器打开", destination: url) }
                } label: {
                    Image(systemName: "captions.bubble").frame(width: 44, height: 44)
                }.accessibilityLabel("字幕与播放选项")
                if width >= 340 { captionDebugButton }
                control("ellipsis", "更多操作") { panel = .menu(clip) }
                fullscreenButton
            }.padding(.horizontal, 6).frame(height: 56)
            Spacer(minLength: 0)
            OfficialPlayer(playback: playback)
                .frame(width: min(width, available * 16 / 9), height: min(available, width * 9 / 16))
                .simultaneousGesture(fullscreenSwipe)
                .overlay(alignment: .topLeading) {
                    if playback.showCaptionDebug {
                        CaptionDebugOverlay(info: playback.captionDebug, unit: 0.87).padding(8)
                    }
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
                Button("重试", action: playback.retry).buttonStyle(.bordered)
                if clip.isLive || playback.movie?.live == true {
                    Button("使用 YouTube 播放器", action: playback.openOfficialPlayer).buttonStyle(.bordered)
                }
                if let url { Link("在 YouTube 中打开", destination: url).buttonStyle(.bordered) }
                Button("返回", action: model.closePlayer).buttonStyle(.bordered)
            }.padding(28).frame(maxWidth: .infinity)
        }
    }
}

/// Keep an open iPad popover stable while the AVPlayer clock and captions update.
private struct MobileChapterMenu: View, Equatable {
    let player: Playback
    let chapters: [Chapter]
    let declined: Double?
    @Binding var interaction: Date

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.player === rhs.player && lhs.chapters == rhs.chapters && lhs.declined == rhs.declined
    }

    var body: some View {
        Menu {
            if let declined {
                Button("使用 YouTube 播放器观看 " + declined.mediaTime) {
                    player.openDeclinedChapter(declined)
                    interaction = Date()
                }
                Divider()
            }
            ForEach(chapters) { chapter in
                Button(chapter.time.mediaTime + "    " + chapter.title) {
                    player.seekChapter(chapter)
                    interaction = Date()
                }
            }
        } label: {
            Image(systemName: "list.number").frame(width: 44, height: 44)
        }
        .accessibilityLabel("章节")
    }
}
