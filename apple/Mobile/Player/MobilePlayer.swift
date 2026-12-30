import SwiftUI
import AVFoundation

struct MobilePlayer: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    let clip: Clip
    @ObservedObject var playback: Playback
    @StateObject private var picture = PictureWindow()
    @State private var controls = true
    @State private var fill = false
    @State private var lastInteraction = Date()
    @State private var panel: MobilePanel?
    @State private var scrubbing = false
    @State private var draftPosition: Double?
    @State private var oldIdle = false
    @State private var issue: String?

    private var url: URL? {
        let time = Int(max(0, min(100_000_000, playback.position)))
        return URL(string: "https://www.youtube.com/watch?v=\(clip.id)&t=\(time)s")
    }
    private var step: Double { Double(model.prefs.seekStep) }
    private var position: Double { scrubbing ? (draftPosition ?? playback.position) : playback.position }

    var body: some View {
        GeometryReader { area in
            let w = area.size.width
            let h = area.size.height
            let portrait = h > w
            ZStack {
                Color.black.ignoresSafeArea()
                if let error = playback.error {
                    failure(error)
                } else if playback.official {
                    official(width: w, height: h)
                } else {
                    native(width: w, height: h, portrait: portrait)
                }
            }.frame(width: w, height: h)
        }
        .foregroundStyle(Color.snow)
        .statusBarHidden(!controls && !playback.official)
        .modifier(MobilePresentation(panel: $panel))
        .onAppear {
            oldIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = oldIdle }
        .onChange(of: playback.playing) { _, _ in resetClock() }
        .onChange(of: panel?.id) { _, _ in resetClock() }
        .onChange(of: model.error) { _, value in if panel == nil { issue = value } }
        .alert("Verba TV", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
        .task(id: lastInteraction) {
            guard controls, !scrubbing, playback.playing, panel == nil else { return }
            try? await Task.sleep(for: .seconds(browse.options.autoHide))
            guard !Task.isCancelled, playback.playing, !scrubbing, panel == nil else { return }
            controls = false
        }
    }

    private func resetClock() { lastInteraction = Date() }

    private func native(width w: CGFloat, height h: CGFloat, portrait: Bool) -> some View {
        let source = playback.hdPlayer == nil ? playback.av.currentItem?.presentationSize ?? .zero : playback.decodedSize
        let aspect = source.width > 0 && source.height > 0 ? source.width / source.height : 16.0 / 9.0
        let videoWidth = fill ? w : min(w, h * aspect)
        let videoHeight = fill ? h : min(h, w / aspect)
        let lift = max(0, 112 - (h - videoHeight) / 2)
        return ZStack {
            PlayerLayers(clip: clip, playback: playback, picture: picture, fill: fill,
                         controlsHeight: controls ? lift : 0)
                .frame(width: videoWidth, height: videoHeight)
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) { point in
                    if point.x < w * 0.4 { playback.skip(-step) }
                    else if point.x > w * 0.6 { playback.skip(step) }
                    else { playback.toggle() }
                    controls = true
                    resetClock()
                }
                .onTapGesture { controls.toggle(); resetClock() }
            if controls {
                VStack(spacing: 0) {
                    header.padding(.horizontal, 8).padding(.top, 6)
                        .background(LinearGradient(colors: [.black.opacity(0.82), .clear],
                                                   startPoint: .top, endPoint: .bottom))
                    Spacer()
                    transport
                    Spacer()
                    bottomBar(width: w)
                }
            } else if portrait {
                VStack { header; Spacer() }
            }
        }
        .frame(width: w, height: h)
    }

    private var header: some View {
        HStack(spacing: 6) {
            RoundAction("xmark", "关闭播放器", action: model.closePlayer)
            Text(clip.title.simplified(model.prefs.language)).font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            recommendations
            RoundAction("sparkles", "AI 双语字幕", highlighted: true) { panel = .studio }
            RoundAction("ellipsis", "更多操作") { panel = .menu(clip) }
        }
    }

    private var recommendations: some View {
        Button { panel = .related } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.stack.fill")
                Text("相关推荐").font(.subheadline.weight(.medium))
            }
            .foregroundStyle(Color.snow).padding(.horizontal, 10).frame(height: 38)
            .background(Color(rgb: 0x1B3041, alpha: 0.9), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).fixedSize().accessibilityLabel("相关推荐")
    }

    private var transport: some View {
        HStack(spacing: 20) {
            RoundAction("gobackward", "后退 \(Int(step)) 秒") { playback.skip(-step); resetClock() }
            Button { playback.toggle(); resetClock() } label: {
                Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 25, weight: .semibold)).frame(width: 64, height: 64)
                    .foregroundStyle(Color.ink).background(Color.seaGlass, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(playback.playing ? "暂停" : "播放")
            RoundAction("goforward", "前进 \(Int(step)) 秒") { playback.skip(step); resetClock() }
        }
    }

    private func bottomBar(width w: CGFloat) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                Text(position.mediaTime)
                if playback.duration.isFinite && playback.duration > 0 {
                    Slider(value: Binding(get: { min(max(0, position), playback.duration) }, set: { draftPosition = $0 }),
                           in: 0...max(1, playback.duration), onEditingChanged: { moving in
                        if !moving {
                            if let draftPosition { playback.seek(draftPosition) }
                            draftPosition = nil
                        }
                        scrubbing = moving
                        resetClock()
                    }).accessibilityLabel("播放位置")
                } else { Spacer() }
                Text(clip.isLive ? "直播" : playback.duration.mediaTime)
            }.font(.footnote.monospacedDigit()).padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    RoundAction("backward.end.fill", "上一个", action: model.previous)
                    RoundAction("forward.end.fill", "下一个", action: model.next)
                    Menu(SettingOptions.speed(model.prefs.speed)) {
                        ForEach(SettingOptions.speeds, id: \.self) { value in
                            Button(SettingOptions.speed(value)) {
                                model.prefs.speed = value
                                playback.setSpeed(value)
                                resetClock()
                            }
                        }
                    }.frame(minWidth: 50, minHeight: 44)
                    Menu {
                        Section(playback.playerInfo) {
                            ForEach([0] + playback.qualities.filter { $0 > 0 }, id: \.self) { height in
                                Button {
                                    model.prefs.quality = height
                                    playback.setQuality(height)
                                    resetClock()
                                } label: {
                                    let label = SettingOptions.resolution(height) + (playback.hdOffers.contains(height) ? " · MPV" : "")
                                    if model.prefs.quality == height { Label(label, systemImage: "checkmark") }
                                    else { Text(label) }
                                }
                            }
                        }
                        if playback.hdOffers.isEmpty && !clip.isLive {
                            Text("此片未提供可用的 VP9 或 AV1 高清双轨")
                            Button("使用 YouTube 播放器", action: playback.chooseOfficialPlayer)
                                .disabled(!playback.firstFrame)
                        }
                    } label: {
                        Text(playback.hdPlayer != nil ? playback.playerInfo : SettingOptions.resolution(model.prefs.quality))
                    }.frame(minWidth: 50, minHeight: 44).accessibilityLabel("画质")
                    tracks
                    RoundAction("repeat.1", "单条循环", highlighted: model.prefs.loop) { model.prefs.loop.toggle(); resetClock() }
                    RoundAction("arrow.up.left.and.arrow.down.right", "填充画面", highlighted: fill) { fill.toggle(); resetClock() }
                    RoundAction("speaker.slash", "静音", highlighted: playback.muted) { playback.toggleMute(); resetClock() }
                    if playback.hdPlayer == nil && picture.possible { RoundAction("pip.enter", "画中画", action: picture.toggle) }
                    if !playback.chapters.isEmpty {
                        MobileChapterMenu(player: playback, chapters: playback.chapters,
                                          declined: playback.declinedChapter, interaction: $lastInteraction)
                            .equatable()
                    }
                    RoundAction("text.badge.plus", "播放队列") { panel = .queue }
                    RoundAction("bubble.left.and.bubble.right", "评论") { panel = .comments(clip) }
                    RoundAction("info.circle", "视频信息") { panel = .details(clip) }
                    if let url { ShareLink(item: url) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) } }
                }
                .frame(minWidth: max(0, w - 40)).padding(.horizontal, 8)
            }
        }
        .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 12)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.84)], startPoint: .top, endPoint: .bottom))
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
        let compact = height < 480
        let captions = model.profile.configured || playback.selectedTrack != nil
        let captionSpace: CGFloat = captions ? min(136, max(68, height * 0.16)) : 0
        let available = max(120, height - 64 - captionSpace - (compact ? 0 : 56))
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                RoundAction("xmark", "关闭播放器", action: model.closePlayer)
                if width > 440 { Text("YouTube").font(.headline) }
                Spacer(minLength: 0)
                recommendations
                RoundAction("text.badge.plus", "播放队列") { panel = .queue }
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
                RoundAction("ellipsis", "更多操作") { panel = .menu(clip) }
            }.padding(.horizontal, 10).frame(height: 56)
            Spacer(minLength: 0)
            OfficialPlayer(playback: playback)
                .frame(width: min(width, available * 16 / 9), height: min(available, width * 9 / 16))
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
                Button("使用 YouTube 播放器", action: playback.openOfficialPlayer).buttonStyle(.bordered)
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
