import SwiftUI

enum MobilePlayerInspectorKind: String, Identifiable {
    case settings
    case tracks
    case chapters

    var id: String { rawValue }
}

/// Native single-tap player settings, tracks, and chapter inspector for iPhone & iPad.
/// Decoupled from 10 Hz playback clock ticks so menus never collapse or require repeated taps.
struct MobilePlayerInspector: View {
    @EnvironmentObject private var model: VerbaModel
    @Environment(\.dismiss) private var dismiss
    let kind: MobilePlayerInspectorKind
    let clip: Clip
    @ObservedObject var playback: Playback
    @ObservedObject var picture: PictureWindow
    @Binding var fill: Bool
    let shareURL: URL?
    let onOpenPanel: (MobilePanel) -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch kind {
                case .settings:
                    settingsList
                case .tracks:
                    tracksList
                case .chapters:
                    chaptersList
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .mobileEdgeBack(enabled: true, prefersNavigationPop: true) {
            dismiss()
        }
        .scrollContentBackground(.hidden)
        .background(Color.ink)
        .preferredColorScheme(.dark)
        .tint(.seaGlass)
    }

    private var qualities: [Int] {
        [0] + playback.qualities.filter { $0 > 0 }
    }

    private var settingsList: some View {
        List {
            if !playback.playerInfo.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.badge.magnifyingglass")
                            .foregroundStyle(Color.seaGlass)
                        Text(playback.playerInfo)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                    }
                }
            }

            Section("播放控制") {
                NavigationLink {
                    qualityPicker
                } label: {
                    valueRow(
                        icon: "display",
                        title: playback.usesMPV ? "MPV 画质" : "画质",
                        value: SettingOptions.resolution(model.prefs.quality)
                    )
                }

                NavigationLink {
                    speedPicker
                } label: {
                    valueRow(
                        icon: "speedometer",
                        title: "播放速度",
                        value: SettingOptions.speed(model.prefs.speed)
                    )
                }

                NavigationLink {
                    backgroundModePicker
                } label: {
                    valueRow(
                        icon: "play.rectangle.on.rectangle",
                        title: "后台播放",
                        value: model.prefs.backgroundPlayback.shortLabel
                    )
                }

                if picture.possible || picture.active {
                    Button {
                        picture.toggle()
                        dismiss()
                    } label: {
                        HStack {
                            Label(picture.active ? "退出画中画" : "画中画", systemImage: picture.active ? "pip.exit" : "pip.enter")
                                .foregroundStyle(Color.snow)
                            Spacer()
                            Text(picture.active ? "运行中" : "开启小窗")
                                .font(.subheadline)
                                .foregroundStyle(Color.seaGlass)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("player.pip")
                }
            }

            Section("画面与调试") {
                Toggle(isOn: $fill) {
                    Label("填充画面", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Toggle(isOn: $model.prefs.loop) {
                    Label("单条循环", systemImage: "repeat.1")
                }
                Toggle(isOn: $playback.showCaptionDebug) {
                    Label("字幕调试", systemImage: "text.magnifyingglass")
                }
                Toggle(isOn: $playback.showDiagnostics) {
                    Label("播放信息", systemImage: "chart.bar.xaxis")
                }
            }

            Section("视频操作") {
                Button {
                    dismiss()
                    model.previous()
                } label: {
                    Label("上一个", systemImage: "backward.end.fill").frame(minHeight: 44)
                }
                Button {
                    dismiss()
                    model.next()
                } label: {
                    Label("下一个", systemImage: "forward.end.fill").frame(minHeight: 44)
                }
                Button {
                    openPanelAfterDismiss(.queue)
                } label: {
                    Label("播放队列", systemImage: "text.badge.plus").frame(minHeight: 44)
                }
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Label("分享当前时间", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                }
                Button {
                    openPanelAfterDismiss(.menu(clip))
                } label: {
                    Label("更多操作", systemImage: "ellipsis.circle").frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("播放设置")
    }

    private var qualityPicker: some View {
        List {
            ForEach(qualities, id: \.self) { height in
                let selected = height == model.prefs.quality
                let title = SettingOptions.resolution(height) + (playback.usesMPV && height > 0 ? " · MPV" : "")
                Button {
                    if height != model.prefs.quality {
                        model.prefs.quality = height
                        playback.setQuality(height)
                    }
                    dismiss()
                } label: {
                    choiceRow(title: title, selected: selected)
                }
            }
        }
        .navigationTitle("画质")
        .scrollContentBackground(.hidden)
        .background(Color.ink)
    }

    private var speedPicker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 84), spacing: 10), count: 3), spacing: 10) {
                    ForEach(SettingOptions.speeds, id: \.self) { value in
                        let selected = abs(value - model.prefs.speed) < 0.001
                        let title = SettingOptions.speed(value)
                        Button {
                            model.prefs.speed = value
                            playback.setSpeed(value)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Text(title)
                                    .font(.headline.monospacedDigit())
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.bold())
                                }
                            }
                            .foregroundStyle(selected ? Color.ink : Color.snow)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(
                                selected ? Color.seaGlass : Color.videoTile,
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(selected ? Color.seaGlass : Color.edge, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Text("长按视频画面可临时以 2.0× 倍速播放，松手后自动恢复此处所选的播放速度。")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
            }
            .padding(16)
        }
        .navigationTitle("播放速度")
        .background(Color.ink)
    }

    private var backgroundModePicker: some View {
        List {
            Section {
                ForEach(BackgroundPlaybackMode.allCases, id: \.self) { mode in
                    let selected = model.prefs.backgroundPlayback == mode
                    Button {
                        model.prefs.backgroundPlayback = mode
                        dismiss()
                    } label: {
                        choiceRow(title: mode.label, selected: selected)
                    }
                }
            } footer: {
                Text("「画中画与后台音频」在退出到桌面时自动进入系统小窗视频，锁屏后可继续听音频并支持锁屏媒体控制；「仅后台音频」退出桌面或锁屏时只继续播放声音；「关闭」在离开前台时自动暂停。")
            }
        }
        .navigationTitle("后台播放")
        .scrollContentBackground(.hidden)
        .background(Color.ink)
    }

    private var tracksList: some View {
        List {
            Section {
                Button {
                    openPanelAfterDismiss(.studio)
                } label: {
                    HStack {
                        Label("AI 双语字幕", systemImage: "sparkles")
                            .foregroundStyle(Color.seaGlass)
                        Spacer()
                        Text(model.profile.configured ? "已启用" : "去配置")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondaryText)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(Color.quiet)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }

                Button {
                    playback.selectTrack(nil)
                    dismiss()
                } label: {
                    choiceRow(
                        title: model.profile.configured ? "恢复 AI 双语字幕" : "关闭原生字幕",
                        selected: playback.selectedTrack == nil
                    )
                }

                Toggle(isOn: $playback.showCaptionDebug) {
                    Label("字幕调试浮层", systemImage: "text.magnifyingglass")
                }
            }

            if !playback.tracks.isEmpty {
                Section("原生字幕") {
                    ForEach(playback.tracks, id: \.self) { track in
                        Button {
                            playback.selectTrack(track)
                            dismiss()
                        } label: {
                            choiceRow(title: track, selected: playback.selectedTrack == track)
                        }
                    }
                }
            }

            if !playback.audio.isEmpty {
                Section("音轨") {
                    ForEach(playback.audio, id: \.self) { name in
                        Button {
                            playback.selectAudio(name)
                            dismiss()
                        } label: {
                            choiceRow(title: name, selected: playback.activeAudio == name)
                        }
                    }
                }
            }
        }
        .navigationTitle("字幕与音轨")
    }

    private var chaptersList: some View {
        List {
            if let declined = playback.declinedChapter {
                Section {
                    Button("使用 YouTube 播放器观看 " + declined.mediaTime) {
                        playback.openDeclinedChapter(declined)
                        dismiss()
                    }
                }
            }
            Section("章节") {
                let activeChapter = playback.chapters.last { $0.time <= playback.position + 0.25 }
                ForEach(playback.chapters) { chapter in
                    Button {
                        playback.seekChapter(chapter)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Text(chapter.time.mediaTime)
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Color.seaGlass)
                                .frame(minWidth: 50, alignment: .leading)
                            Text(chapter.title)
                                .foregroundStyle(Color.snow)
                                .lineLimit(2)
                            Spacer()
                            if activeChapter?.id == chapter.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.seaGlass)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
            }
        }
        .navigationTitle("章节")
    }

    private func valueRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Label(title, systemImage: icon)
                .foregroundStyle(Color.snow)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(Color.seaGlass)
                .lineLimit(1)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value)")
    }

    private func choiceRow(title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(selected ? Color.seaGlass : Color.snow)
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.seaGlass)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func openPanelAfterDismiss(_ target: MobilePanel) {
        onOpenPanel(target)
        dismiss()
    }
}
