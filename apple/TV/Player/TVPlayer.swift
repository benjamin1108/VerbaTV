import SwiftUI
import AVFoundation

struct TVPlayer: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var nav: TVNavigation
    let clip: Clip
    @ObservedObject var playback: Playback
    @StateObject private var picture = PictureWindow()
    @State private var fill = false
    @State private var controls = false
    @State private var menu: ChoiceMenu?
    @State private var lastInteraction = Date()
    @State private var controlsHeight: CGFloat = 480
    @State private var showLink = false
    @FocusState private var focus: String?
    @Namespace private var playerScope

    private var interactive: Bool { nav.panel == nil && menu == nil && playback.error == nil }
    private var rate: String { SettingOptions.speed(model.prefs.speed) }
    private var skip: Double { Double(model.prefs.seekStep) }
    private var choices: [Int] { [0] + playback.qualities.filter { $0 > 0 } }
    private var speed: Double { model.prefs.speed }

    var body: some View {
        ZStack(alignment: .bottom) {
            PlayerLayers(clip: clip, playback: playback, picture: picture, fill: fill,
                         controlsHeight: controls ? controlsHeight : 0, hideCaptions: menu != nil)
            if let issue = playback.error {
                errorActions(issue)
            } else if let menu {
                TVChoicePanel(menu: menu) { self.menu = nil; reveal() }
            } else if controls {
                bar
            } else {
                Button { reveal() } label: {
                    Rectangle().fill(Color.clear)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                    .verbaButton(.clear).focused($focus, equals: "screen")
                    .prefersDefaultFocus(true, in: playerScope)
                    .onAppear { restoreScreen() }
                    .accessibilityLabel("显示播放控制")
                    .onMoveCommand { direction in
                        if direction == .left || direction == .right {
                            playback.skip(direction == .left ? -skip : skip)
                            reveal("seek")
                        } else { reveal() }
                    }
            }
        }
        .focusScope(playerScope)
        .background {
            TVPlayerExit(enabled: interactive && !controls && !showLink) {
                if model.player === playback, nav.panel == nil, !controls, menu == nil { model.closePlayer() }
            }
        }
        .ignoresSafeArea()
        .onPlayPauseCommand { if interactive { toggle() } }
        .onExitCommand {
            guard nav.panel == nil, model.player === playback else { return }
            if showLink { showLink = false }
            else if menu != nil { menu = nil; reveal() }
            else if controls && playback.error == nil { hide() }
            else { model.closePlayer() }
        }
        .onChange(of: focus) { _, _ in resetClock() }
        .onChange(of: playback.playing) { _, playing in
            resetClock()
            #if VERBA_PLAYER_QA
            if !playing && playback.firstFrame && ProcessInfo.processInfo.arguments.contains("--verba-player-qa") {
                reveal()
            }
            #endif
        }
        .onChange(of: nav.panel) { _, panel in
            if panel == nil { resetClock(); restoreScreen() }
        }
        .onChange(of: playback.firstFrame) { _, ready in if ready && focus == nil { restoreScreen() } }
        .task(id: lastInteraction) {
            guard controls, interactive, playback.playing else { return }
            try? await Task.sleep(for: .seconds(browse.options.autoHide))
            if !Task.isCancelled, interactive, playback.playing { hide() }
        }
    }

    private func restoreScreen() {
        DispatchQueue.main.async {
            guard model.player === playback, interactive, !controls, !showLink else { return }
            focus = "screen"
        }
    }

    private func resetClock() { lastInteraction = Date() }
    private func reveal(_ id: String = "play") {
        controls = true
        resetClock()
        DispatchQueue.main.async { focus = id }
    }
    private func hide() { controls = false; DispatchQueue.main.async { focus = "screen" } }
    private func toggle() { playback.toggle(); reveal() }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(clip.title.simplified(model.prefs.language))
                .font(.system(size: 43, weight: .semibold)).lineLimit(2)
            if !clip.channel.isEmpty {
                Text(clip.channel.simplified(model.prefs.language)).font(.system(size: 28)).lineLimit(1)
                    .foregroundStyle(Color.secondaryText)
            }
            primary
            seekBar
            secondary
        }
        .padding(.horizontal, 106).padding(.bottom, 62).padding(.top, 8)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.75), .black.opacity(0.95)],
                           startPoint: .top, endPoint: .bottom).padding(.top, -160)
        }
        .background {
            GeometryReader { g in
                Color.clear.onChange(of: g.size.height, initial: true) { _, value in controlsHeight = value }
            }
        }
    }

    private func item(_ id: String, _ icon: String, _ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        TVSelectButton(focused: focus == id, action: { resetClock(); action() },
                       hold: id == "cc" ? { nav.push(.studio) } : nil) {
            Image(systemName: icon).font(.system(size: 36, weight: .medium)).frame(width: 84, height: 76)
        }.verbaButton(.orb, selected: selected).focused($focus, equals: id)
            .accessibilityLabel(label)
            .overlay(alignment: .top) {
                if focus == id {
                    Text(label).font(.system(size: 22, weight: .medium)).foregroundStyle(Color.snow)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.ink.opacity(0.96), in: Capsule())
                        .fixedSize().offset(y: -40).allowsHitTesting(false)
                }
            }
    }

    private var primary: some View {
        HStack(spacing: 18) {
            item("previous", "backward.end.fill", "上一个", action: model.previous)
            item("back", "gobackward", "后退 \(Int(skip)) 秒") { playback.skip(-skip) }
            item("play", playback.playing ? "pause.fill" : "play.fill", playback.playing ? "暂停" : "播放", action: toggle)
            item("forward", "goforward", "前进 \(Int(skip)) 秒") { playback.skip(skip) }
            item("next", "forward.end.fill", "下一个", action: model.next)
            item("repeat", "repeat.1", "单条循环", selected: model.prefs.loop) { model.prefs.loop.toggle() }
            item("quality", "display", "画质") {
                menu = ChoiceMenu(title: "画质", items: choices.map(SettingOptions.resolution),
                                  selected: choices.firstIndex(of: model.prefs.quality)) { index in
                    model.prefs.quality = choices[index]
                    playback.setQuality(choices[index])
                }
            }
            item("speed", "speedometer", "速度 " + rate, selected: speed != 1, action: chooseSpeed)
            item("volume", "speaker.wave.2", "音轨") { chooseAudio() }.disabled(playback.audio.isEmpty)
            item("cc", "captions.bubble", "原生字幕") { chooseTrack() }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(SettingOptions.resolution(model.prefs.quality) + "    " + rate).foregroundStyle(Color(rgb: 0x8FF4E4))
                TimelineView(.periodic(from: .now, by: 30)) { context in Text(context.date, style: .time) }
                    .foregroundStyle(Color(rgb: 0xCAD9E6))
            }.font(.system(size: 28, weight: .medium))
        }.padding(.top, 25).focusSection()
    }

    private var fraction: Double {
        guard playback.duration.isFinite && playback.duration > 0 && playback.position.isFinite else { return 0 }
        return min(1, max(0, playback.position / playback.duration))
    }

    private var seekBar: some View {
        Button { toggle() } label: {
            GeometryReader { area in
                let w = area.size.width
                let played = w * fraction
                let buffered = playback.duration > 0 ? min(1, fraction + max(0, playback.buffered) / playback.duration) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(Color(rgb: 0xD6E5F3, alpha: 0.45)).frame(width: w * buffered)
                    Capsule().fill(Color.seaGlass).frame(width: played)
                    if playback.duration > 0 {
                        ForEach(playback.chapters) { chapter in
                            Rectangle().fill(.black).frame(width: 4).offset(x: w * chapter.time / playback.duration)
                        }
                    }
                    Circle().fill(focus == "seek" ? .white : Color.seaGlass)
                        .frame(width: focus == "seek" ? 26 : 14).offset(x: max(0, played - 10))
                }.frame(height: focus == "seek" ? 14 : 9).frame(height: area.size.height)
            }.frame(height: 42)
        }.verbaButton(.clear).focused($focus, equals: "seek")
        .accessibilityLabel("进度 " + playback.position.mediaTime)
        .onMoveCommand { direction in
            resetClock()
            switch direction {
            case .left: playback.skip(-skip)
            case .right: playback.skip(skip)
            case .up: focus = "play"
            case .down: focus = "studio"
            default: break
            }
        }
    }

    private var secondary: some View {
        HStack(spacing: 18) {
            item("studio", "sparkles", "AI 双语字幕", selected: true) { nav.push(.studio) }
            item("info", "info.circle", "视频信息") { nav.push(.details(clip)) }
            item("comments", "bubble.left.and.bubble.right", "评论") { nav.push(.comments(clip)) }
            if !playback.chapters.isEmpty {
                item("chapters", "list.number", "章节") {
                    let chapters = playback.chapters
                    menu = ChoiceMenu(title: "章节", items: chapters.map { $0.time.mediaTime + "   " + $0.title },
                                      selected: chapters.lastIndex { $0.time <= playback.position }) { i in
                        playback.seek(chapters[i].time)
                    }
                }
            }
            if !model.queue.isEmpty {
                item("queue", "text.badge.plus", "播放队列") { chooseVideo(model.queue, "播放队列") }
            }
            if !playback.related.isEmpty {
                item("related", "rectangle.stack", "相关推荐") { chooseVideo(playback.related, "相关推荐") }
            }
            item("fill", "arrow.up.left.and.arrow.down.right", "填充画面", selected: fill) { fill.toggle() }
            item("mute", "speaker.slash", "静音", selected: playback.av.isMuted) { playback.av.isMuted.toggle() }
            if picture.possible { item("pip", "pip.enter", "画中画", action: picture.toggle) }
            item("share", "qrcode", "分享") { nav.push(.share(clip)) }
            item("menu", "ellipsis", "更多操作") { nav.push(.menu(clip)) }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if playback.duration > 0, !clip.isLive {
                    let end = Date().addingTimeInterval(max(0, playback.duration - playback.position) / max(0.1,speed))
                    Text("结束于 \(end, style: .time)").foregroundStyle(Color(rgb: 0xCAD9E6))
                }
                HStack(spacing: 10) {
                    Text(playback.position.mediaTime).foregroundStyle(Color(rgb: 0x8FF4E4))
                    Text("/").foregroundStyle(Color(rgb: 0x99B2C2))
                    Text(clip.isLive ? "直播" : playback.duration.mediaTime)
                }
            }.font(.system(size: 28, weight: .medium).monospacedDigit())
        }.focusSection()
    }

    private func chooseSpeed() {
        let speeds = SettingOptions.speeds
        menu = ChoiceMenu(title: "播放速度", items: speeds.map(SettingOptions.speed), selected: speeds.firstIndex(of: speed)) {
            model.prefs.speed = speeds[$0]
            playback.setSpeed(speeds[$0])
        }
    }
    private func chooseTrack() {
        let list = playback.tracks
        let off = model.profile.configured ? "恢复 AI 双语字幕" : "关闭原生字幕"
        menu = ChoiceMenu(title: "原生字幕", items: [off] + list, selected: nil) {
            playback.selectTrack($0 == 0 ? nil : list[$0 - 1])
        }
    }
    private func chooseAudio() {
        let list = playback.audio
        menu = ChoiceMenu(title: "音轨", items: list, selected: nil) { playback.selectAudio(list[$0]) }
    }
    private func chooseVideo(_ clips: [Clip], _ label: String) {
        menu = ChoiceMenu(title: label, items: clips.map(\.title), selected: nil) { model.play(clips[$0]) }
    }

    @ViewBuilder
    private func errorActions(_ issue: String) -> some View {
        let seconds = Int(max(0, playback.position.isFinite ? playback.position : 0))
        let target = "www.youtube.com/watch?v=\(clip.id)&t=\(seconds)s"
        if showLink, let url = URL(string: "https://" + target) {
            TVSheet(title: "使用手机扫码继续观看", subtitle: clip.title, close: { showLink = false }) {
                QRCode(url: url).frame(width: 490, height: 490).frame(maxWidth: .infinity)
            }
        } else {
            TVSheet(title: "暂时无法播放", subtitle: issue, width: 1080, close: model.closePlayer) {
                TVRow("重试", icon: "arrow.clockwise", action: playback.retry)
                TVRow("在 YouTube 中打开", icon: "arrow.up.forward.app") {
                    guard let url = URL(string: "youtube://" + target) else { showLink = true; return }
                    UIApplication.shared.open(url) { accepted in if !accepted { showLink = true } }
                }
                TVRow("分享二维码", icon: "qrcode") { showLink = true }
                TVRow("返回", icon: "chevron.left", action: model.closePlayer)
            }
        }
    }
}
