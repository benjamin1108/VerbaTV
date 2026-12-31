import SwiftUI
import UIKit
import AVFoundation

struct TVPlayer: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var nav: TVNavigation
    let clip: Clip
    @ObservedObject var playback: Playback
    @StateObject private var picture = PictureWindow()
    @State private var origin = "play"
    @State private var lastPrimary = "play"
    @State private var lastTool = "info"
    @State private var priorIdleTimer: Bool?
    @State private var fill = false
    @State private var controls = false
    @State private var menu: ChoiceMenu?
    @State private var lastInteraction = Date()
    @State private var controlsHeight: CGFloat = 480
    @State private var showLink = false
    @State private var showRelated = false
    @FocusState private var retryFocused: Bool
    @FocusState private var focus: String?
    @Namespace private var playerScope

    private var interactive: Bool { nav.panel == nil && menu == nil && !showRelated && playback.error == nil }
    private var rate: String { SettingOptions.speed(model.prefs.speed) }
    private var skip: Double { Double(model.prefs.seekStep) }
    private var choices: [Int] { [0] + playback.qualities.filter { $0 > 0 } }
    private var speed: Double { model.prefs.speed }

    var body: some View {
        ZStack(alignment: .bottom) {
            PlayerLayers(clip: clip, playback: playback, picture: picture, fill: fill,
                         controlsHeight: controls ? controlsHeight : 0, hideCaptions: menu != nil || showRelated)
            if let issue = playback.error {
                errorActions(issue)
            } else if showRelated {
                relatedPanel
            } else if let menu {
                TVChoicePanel(menu: menu) { self.menu = nil; reveal(origin) }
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
                if model.player === playback, interactive, !controls { model.closePlayer() }
            }
        }
        .ignoresSafeArea()
        // MPV renders to Metal without an AVPlayer layer to manage the
        // tvOS screensaver. Keep the display awake across seeks and refills,
        // but restore the app's previous state on pause, failure or exit.
        .onChange(of: playback.mpv != nil && playback.intended && playback.error == nil,
                  initial: true) { _, active in keepScreenAwake(active) }
        .onDisappear { keepScreenAwake(false) }
        .onPlayPauseCommand { if interactive { toggle() } }
        .onExitCommand {
            guard nav.panel == nil, model.player === playback else { return }
            if showLink { showLink = false }
            else if showRelated { closeRelated() }
            else if menu != nil { menu = nil; reveal(origin) }
            else if controls && playback.error == nil { hide() }
            else { model.closePlayer() }
        }
        .onChange(of: focus) { previous, key in
            resetClock()
            guard let key, key != "screen", key != "seek" else { return }
            switch key {
            case "previous", "back", "play", "forward", "next", "studio", "cc", "quality", "speed":
                if previous == "seek" && key != lastPrimary { focus = lastPrimary }
                else { lastPrimary = key }
            default:
                // tvOS can resolve a vertical move itself before the timeline
                // receives onMoveCommand. Preserve the user's row anchor then too.
                if previous == "seek" && key != toolAnchor { focus = toolAnchor }
                else { lastTool = key }
            }
        }
        .onChange(of: playback.playing) { _, playing in
            resetClock()
            #if VERBA_PLAYER_QA
            if !playing && !controls && playback.firstFrame && ProcessInfo.processInfo.arguments.contains("--verba-player-qa") {
                reveal()
            }
            #endif
        }
        .onChange(of: nav.panel) { _, panel in
            if panel == nil {
                resetClock()
                if controls && interactive { reveal(origin) } else { restoreScreen() }
            }
        }
        .onChange(of: playback.firstFrame) { _, ready in if ready && focus == nil { restoreScreen() } }
        .task(id: lastInteraction) {
            guard controls, interactive, playback.playing else { return }
            try? await Task.sleep(for: .seconds(browse.options.autoHide))
            if !Task.isCancelled, interactive, playback.playing { hide() }
        }
    }

    private func keepScreenAwake(_ active: Bool) {
        if active {
            guard priorIdleTimer == nil else { return }
            priorIdleTimer = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        } else if let previous = priorIdleTimer {
            UIApplication.shared.isIdleTimerDisabled = previous
            priorIdleTimer = nil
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
    private func toggle() {
        playback.toggle()
        // Pausing on the timeline must leave Left and Right bound to seeking.
        if controls { resetClock() } else { reveal() }
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 12) {
            metadata
            primary.padding(.top, 6)
            timeline
            tools
        }
        .padding(.horizontal, 106).padding(.bottom, 58).padding(.top, 8)
        .background {
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(playback.firstFrame ? 0.55 : 0.98), location: 0.31),
                .init(color: Color(rgb: 0x050A11, alpha: 0.88), location: 0.66),
                .init(color: Color(rgb: 0x050A11, alpha: 0.99), location: 1)
            ], startPoint: .top, endPoint: .bottom).padding(.top, -210)
        }
        .background {
            GeometryReader { g in
                Color.clear.onChange(of: g.size.height, initial: true) { _, value in controlsHeight = value }
            }
        }
    }

    private var metadata: some View {
        HStack(alignment: .bottom, spacing: 42) {
            VStack(alignment: .leading, spacing: 6) {
                Text(clip.title.simplified(model.prefs.language))
                    .font(.system(size: 42, weight: .semibold)).lineLimit(2)
                HStack(spacing: 18) {
                    if !clip.channel.isEmpty {
                        Text(clip.channel.simplified(model.prefs.language)).layoutPriority(1)
                    }
                    if let chapter = playback.chapters.last(where: { $0.time <= playback.position }),
                       !chapter.title.isEmpty, chapter.title != clip.title {
                        if !clip.channel.isEmpty {
                            Circle().fill(Color.seaGlass).frame(width: 7, height: 7)
                        }
                        Text(chapter.title.simplified(model.prefs.language))
                    }
                }
                .font(.system(size: 27, weight: .medium))
                .lineLimit(1).foregroundStyle(Color(rgb: 0xD3DEE8))
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                let quality = playback.qualitySummary
                if !quality.isEmpty {
                    Text(verbatim: quality).foregroundStyle(Color.snow)
                }
                if focus == "seek", !clip.isLive, playback.duration > 0 {
                    HStack(spacing: 14) {
                        Text("←  \(Int(skip)) 秒  →").foregroundStyle(Color.seaGlass)
                        Text("已缓冲 " + playback.buffered.mediaTime)
                    }
                } else {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        HStack(spacing: 15) {
                            if UIImage(systemName: "clock") != nil { Image(systemName: "clock") }
                            Text(context.date, style: .time)
                            if playback.duration > 0 && playback.duration.isFinite && playback.position.isFinite && !clip.isLive {
                                let remaining = max(0, playback.duration - playback.position) / max(0.1, speed)
                                if remaining >= 60 {
                                    Text("·")
                                    Text("\(Date.now.addingTimeInterval(remaining), style: .time) 结束")
                                }
                            }
                        }
                    }
                }
            }
            .fixedSize()
            .frame(minWidth: 380, alignment: .trailing)
            .font(.system(size: 26, weight: .medium).monospacedDigit())
            .foregroundStyle(Color(rgb: 0xD3DEE8))
        }
        .shadow(color: .black.opacity(0.85), radius: 6, y: 2)
    }

    private func item(_ id: String, _ icon: String, _ label: String,
                      _ caption: String = "", kind: TVTransportLabel.Kind = .tool,
                      selected: Bool = false, seconds: Int? = nil, action: @escaping () -> Void) -> some View {
        TVSelectButton(focused: focus == id, action: {
            resetClock()
            origin = id
            action()
        }, hold: id == "cc" ? { origin = "cc"; nav.push(.studio) } : nil) {
            TVTransportLabel(kind: kind, symbol: icon, label: label, caption: caption,
                             focused: focus == id, selected: selected, seconds: seconds)
        }
        .verbaButton(.clear)
        .focused($focus, equals: id)
        .accessibilityLabel(label)
        .accessibilityIdentifier("player." + id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var primary: some View {
        HStack(spacing: 18) {
            item("previous", "backward.end.fill", "上一个", kind: .transport, action: model.previous)
            item("back", "gobackward", "后退 \(Int(skip)) 秒", kind: .transport, seconds: Int(skip)) { playback.skip(-skip) }
            item("play", playback.intended ? "pause.fill" : "play.fill", playback.intended ? "暂停" : "播放",
                 kind: .play, action: toggle)
            item("forward", "goforward", "前进 \(Int(skip)) 秒", kind: .transport, seconds: Int(skip)) { playback.skip(skip) }
            item("next", "forward.end.fill", "下一个", kind: .transport, action: model.next)
            Spacer(minLength: 40)
            item("studio", "sparkles", "AI 双语字幕", "AI 双语字幕", kind: .setting,
                 selected: model.profile.configured && playback.selectedTrack == nil) {
                nav.push(.studio)
            }
            item("cc", "captions.bubble", "原生字幕", "原生字幕", kind: .setting,
                 selected: playback.selectedTrack != nil, action: chooseTrack)
            item("quality", "display", "画质", TVTrackMenu.qualityCaption(model.prefs.quality), kind: .setting) {
                let options = choices
                let selected = options.firstIndex(of: model.prefs.quality)
                let title = selected == nil ? "首选画质 · 此视频未列出 \(model.prefs.quality)p" : "首选画质"
                let labels = options.map { $0 == 0 ? "默认" : SettingOptions.resolution($0) + (playback.usesMPV ? " · MPV" : "") }
                menu = ChoiceMenu(title: title, items: labels, selected: selected) { index in
                    guard options[index] != playback.preferences.quality else { return }
                    model.prefs.quality = options[index]
                    playback.setQuality(options[index])
                }
            }
            item("speed", "speedometer", "速度 " + rate, "速度 " + rate, kind: .setting, selected: speed != 1, action: chooseSpeed)
        }.focusSection()
    }

    private var toolAnchor: String {
        switch lastTool {
        case "chapters" where playback.chapters.isEmpty,
             "queue" where model.queue.isEmpty,
             "volume" where playback.audio.isEmpty,
             "pip" where !picture.possible:
            return "info"
        default: return lastTool
        }
    }

    private var timeline: some View {
        Button { toggle() } label: {
            TVTimeline(playback: playback, live: clip.isLive, focused: focus == "seek")
        }.buttonStyle(TVTimelineStyle()).focused($focus, equals: "seek")
        .accessibilityLabel("进度 " + playback.position.mediaTime)
        .accessibilityValue(clip.isLive ? "直播" : "已缓冲 " + playback.buffered.mediaTime)
        .accessibilityHint("左右跳转 \(Int(skip)) 秒，按确认键播放或暂停")
        .accessibilityIdentifier("player.seek")
        .onMoveCommand { direction in
            resetClock()
            switch direction {
            case .left: playback.skip(-skip)
            case .right: playback.skip(skip)
            case .up: focus = lastPrimary
            case .down: focus = toolAnchor
            default: break
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 4) {
            item("info", "info.circle", "视频信息", "简介") { nav.push(.details(clip)) }
            item("comments", "bubble.left.and.bubble.right", "评论", "评论") { nav.push(.comments(clip)) }
            if !playback.chapters.isEmpty {
                item("chapters", "list.number", "章节", "章节") {
                    let chapters = playback.chapters
                    menu = ChoiceMenu(title: "章节", items: chapters.map { $0.time.mediaTime + "   " + $0.title },
                                      selected: chapters.lastIndex { $0.time <= playback.position }) { i in
                        playback.seekChapter(chapters[i])
                    }
                }
            }
            item("captionDebug", "text.magnifyingglass", "字幕调试", "字幕调试", selected: playback.showCaptionDebug) {
                playback.showCaptionDebug.toggle()
            }
            item("diagnostics", "chart.bar", "播放信息", "播放信息", selected: playback.showDiagnostics) {
                playback.showDiagnostics.toggle()
            }
            if !model.queue.isEmpty {
                item("queue", "text.badge.plus", "播放队列", "队列") { chooseVideo(model.queue, "播放队列") }
            }
            item("related", "rectangle.stack", "相关推荐", "推荐") { showRelated = true }
            Spacer(minLength: 18)
            item("repeat", "repeat.1", "单条循环", "循环", selected: model.prefs.loop) { model.prefs.loop.toggle() }
            if !playback.audio.isEmpty {
                item("volume", "speaker.wave.2", "音轨", "音轨", selected: playback.selectedAudio != nil, action: chooseAudio)
            }
            item("mute", "speaker.slash", "静音", "静音", selected: playback.isMuted) { playback.isMuted.toggle() }
            item("fill", "arrow.up.left.and.arrow.down.right", "填充画面", "填充", selected: fill) { fill.toggle() }
            if picture.possible { item("pip", "pip.enter", "画中画", "画中画", action: picture.toggle) }
            item("share", "qrcode", "分享", "分享") { nav.push(.share(clip)) }
            item("menu", "ellipsis", "更多操作", "更多") { nav.push(.menu(clip)) }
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
        let selection = playback.selectedTrack.flatMap { list.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        menu = ChoiceMenu(title: "原生字幕", items: [off] + list, selected: selection) {
            playback.selectTrack($0 == 0 ? nil : list[$0 - 1])
        }
    }
    private func chooseAudio() {
        let list = playback.audio
        let selection = TVTrackMenu.audioIndex(list, selected: playback.currentLanguage ?? playback.selectedAudio, active: playback.tvAudioLanguage ?? playback.activeAudio)
        menu = ChoiceMenu(title: "音轨", items: list, selected: selection) { index in
            if index != selection { playback.selectAudio(list[index]) }
        }
    }
    private func chooseVideo(_ clips: [Clip], _ label: String) {
        menu = ChoiceMenu(title: label, items: clips.map(\.title), selected: nil) { model.play(clips[$0]) }
    }

    private var related: TVRelated {
        TVRelated(items: playback.related, current: clip.id, blocked: Set(browse.options.blocked.keys),
                  loading: playback.loadingRelated, failed: playback.relatedIssue != nil)
    }

    private func closeRelated() {
        guard showRelated, model.player === playback else { return }
        showRelated = false
        reveal("related")
    }

    @ViewBuilder private var relatedPanel: some View {
        switch related {
        case .videos(let videos):
            let choices = ChoiceMenu(title: "相关推荐", items: videos.map { $0.title.simplified(model.prefs.language) },
                                     selected: nil) { index in
                guard model.player === playback, case .videos(let current) = related,
                      let next = current.first(where: { $0.id == videos[index].id }) else { return }
                model.play(next)
            }
            TVChoicePanel(menu: choices, close: closeRelated)
        case .loading:
            TVSheet(title: "相关推荐", close: closeRelated) {
                ProgressView("正在加载相关推荐…").frame(maxWidth: .infinity, minHeight: 120)
            }
        case .failed, .empty:
            TVSheet(title: "相关推荐", subtitle: playback.relatedIssue ?? "暂时没有更多推荐视频。", close: closeRelated) {
                TVRow("重新加载", icon: "arrow.clockwise") {
                    guard model.player === playback, !playback.loadingRelated else { return }
                    playback.loadRelated()
                }
                .accessibilityIdentifier("player.related.retry")
                .focused($retryFocused)
                .onAppear { retryFocused = true }
            }
        }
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
            let detail = [issue, playback.tvFailureDetail].filter { !$0.isEmpty }.joined(separator: "\n")
            TVSheet(title: "暂时无法播放", subtitle: detail, width: 1080, close: model.closePlayer) {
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
