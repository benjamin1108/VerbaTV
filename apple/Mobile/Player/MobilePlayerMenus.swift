import SwiftUI

enum MobilePlayerInspectorKind: String, Identifiable {
    case settings
    case tracks
    case chapters

    var id: String { rawValue }
}

/// Native single-tap player settings, 3-state subtitle/audio switcher, and chapter list for iPhone & iPad.
/// High-frequency actions execute inline in 1 tap without deep TV-style subpage pushes.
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

    @State private var showAllSpeeds = false
    @State private var showAdvancedDiagnostics = false

    private static let primarySpeeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            Group {
                switch kind {
                case .settings:
                    settingsSheet
                case .tracks:
                    tracksSheet
                case .chapters:
                    chaptersList
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .mobileEdgeBack(enabled: true, prefersNavigationPop: true) {
            dismiss()
        }
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
        .preferredColorScheme(.dark)
        .tint(.mobileAccent)
        .onAppear {
            if playback.showDiagnostics || playback.showCaptionDebug {
                showAdvancedDiagnostics = true
            }
            if !Self.primarySpeeds.contains(where: { abs($0 - model.prefs.speed) < 0.001 }) {
                showAllSpeeds = true
            }
        }
    }

    private var qualities: [Int] {
        [0] + playback.qualities.filter { $0 > 0 }
    }

    private var currentQualityBadge: String {
        let pref = SettingOptions.resolution(model.prefs.quality)
        let active = playback.qualitySummary
        if model.prefs.quality == 0, !active.isEmpty {
            return "自动 (\(active))"
        }
        return pref
    }

    // MARK: - Menu 1: 播放设置 (Single-Screen High-Frequency Inline Controls)

    private var settingsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Quality / Resolution (Clean label without internal engine jargon)
                NavigationLink {
                    qualityPicker
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.mobileAccent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("画质清晰度")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.snow)
                            Text(playback.usesMPV ? "硬件加速解码" : "自适应流媒体")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.mobileMuted)
                        }
                        Spacer(minLength: 8)
                        Text(currentQualityBadge)
                            .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.mobileAccent)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mobileMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(MobileTactileButtonStyle(scale: 0.99))

                // 2. Inline 1-Tap Playback Speed Pills
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            showAllSpeeds.toggle()
                        }
                    } label: {
                        HStack {
                            Label("播放速度", systemImage: "gauge.with.dots.needle.67percent")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.snow)
                            Spacer()
                            Text(showAllSpeeds ? "收起细调" : "全部档位 (\(SettingOptions.speed(model.prefs.speed)))")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.mobileAccent)
                        }
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放速度 \(SettingOptions.speed(model.prefs.speed))")

                    let displayedSpeeds = showAllSpeeds ? SettingOptions.speeds : Self.primarySpeeds
                    let cols = showAllSpeeds ? 3 : 5
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 48), spacing: 8), count: cols),
                        spacing: 8
                    ) {
                        ForEach(displayedSpeeds, id: \.self) { value in
                            let selected = abs(value - model.prefs.speed) < 0.001
                            let label = SettingOptions.speed(value)
                            Button {
                                model.prefs.speed = value
                                playback.setSpeed(value)
                            } label: {
                                Text(label)
                                    .font(.system(size: 13.5, weight: selected ? .bold : .medium).monospacedDigit())
                                    .foregroundStyle(selected ? Color.mobileCanvas : Color.snow)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(
                                        selected ? Color.mobileAccent : Color.mobileElevated,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(MobileTactileButtonStyle())
                            .accessibilityLabel(label)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }

                    Text("观看时长按视频画面可临时以 2.0× 倍速播放，松手自动恢复。")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mobileMuted)
                }
                .padding(14)
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )

                // 3. Inline 1-Tap Background & Picture-in-Picture Control
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button {
                            // Keeps top header accessible as "后台播放" without requiring a 2nd-page push
                        } label: {
                            Label("后台播放", systemImage: "pip")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.snow)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("后台播放 \(model.prefs.backgroundPlayback.label)")

                        Spacer()

                        if picture.possible || picture.active {
                            Button {
                                picture.toggle()
                                dismiss()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: picture.active ? "pip.exit" : "pip.enter")
                                    Text(picture.active ? "退出画中画" : "立即小窗")
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.mobileAccent)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(Color.mobileAccent.opacity(0.14), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.mobileAccent.opacity(0.32), lineWidth: 0.8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(MobileTactileButtonStyle())
                            .accessibilityIdentifier("player.pip")
                            .accessibilityLabel(picture.active ? "退出画中画" : "画中画")
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(BackgroundPlaybackMode.allCases, id: \.self) { mode in
                            let selected = model.prefs.backgroundPlayback == mode
                            let shortTitle: String = {
                                switch mode {
                                case .pip: return "小窗画中画"
                                case .audio: return "仅听音频"
                                case .off: return "自动暂停"
                                }
                            }()
                            Button {
                                model.prefs.backgroundPlayback = mode
                            } label: {
                                Text(shortTitle)
                                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Color.mobileAccent : Color.mobileMuted)
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(
                                        selected ? Color.mobileElevated : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                selected ? Color.mobileAccent.opacity(0.36) : .clear,
                                                lineWidth: 0.8
                                            )
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(MobileTactileButtonStyle())
                            .accessibilityLabel(mode.label)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(4)
                    .background(Color.mobileCanvas, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    Text(backgroundModeDescription(model.prefs.backgroundPlayback))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mobileMuted)
                }
                .padding(14)
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )

                // 4. Framing & Playback Preferences
                VStack(spacing: 0) {
                    HStack {
                        Label("画面比例", systemImage: "aspectratio")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                        Spacer()
                        HStack(spacing: 4) {
                            aspectButton(title: "适应屏幕", isFill: false)
                            aspectButton(title: "满屏裁剪", isFill: true)
                        }
                        .padding(3)
                        .background(Color.mobileCanvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)

                    Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                    Toggle(isOn: $model.prefs.loop) {
                        Label("单集循环播放", systemImage: "repeat.1")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)

                    Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                    Toggle(isOn: $model.prefs.sponsorSkip) {
                        Label("自动跳过赞助片段", systemImage: "forward.end.alt")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                }
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )

                // 5. Folded Developer Diagnostics at Very Bottom
                VStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showAdvancedDiagnostics.toggle()
                        }
                    } label: {
                        HStack {
                            Label("高级诊断", systemImage: "waveform.path.ecg")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Color.mobileMuted)
                            Spacer()
                            Text(showAdvancedDiagnostics ? "收起" : "统计与字幕状态")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.mobileMuted)
                            Image(systemName: showAdvancedDiagnostics ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.mobileMuted)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showAdvancedDiagnostics {
                        Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                        Toggle(isOn: $playback.showDiagnostics) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("实时统计信息")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.snow)
                                Text("显示解码器、实时码率与缓冲余量")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.mobileMuted)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)

                        Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                        Toggle(isOn: $playback.showCaptionDebug) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("字幕翻译状态角标")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.snow)
                                Text("显示字幕轨加载与 AI 翻译队列状态")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.mobileMuted)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
                .background(Color.mobileSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )
            }
            .padding(16)
        }
        .navigationTitle("播放设置")
        .background(Color.mobileCanvas)
    }

    private func aspectButton(title: String, isFill: Bool) -> some View {
        let selected = fill == isFill
        return Button {
            fill = isFill
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.snow : Color.mobileMuted)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    selected ? Color.mobileElevated : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func backgroundModeDescription(_ mode: BackgroundPlaybackMode) -> String {
        switch mode {
        case .pip:
            return "退到桌面自动进入系统小窗视频，锁屏后继续播放声音并支持锁屏媒体控制。"
        case .audio:
            return "退到桌面或锁屏时关闭视频渲染，仅继续后台播放音频。"
        case .off:
            return "离开前台或锁屏时自动暂停播放。"
        }
    }

    private var qualityPicker: some View {
        List {
            ForEach(qualities, id: \.self) { height in
                let selected = height == model.prefs.quality
                Button {
                    if height != model.prefs.quality {
                        model.prefs.quality = height
                        playback.setQuality(height)
                    }
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(height == 0 ? "自动（推荐）" : "\(height)p")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(selected ? Color.mobileAccent : Color.snow)
                            Text(qualitySubtitle(height))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.mobileMuted)
                        }
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.mobileAccent)
                        }
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
            }
        }
        .navigationTitle("画质清晰度")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
    }

    private func qualitySubtitle(_ height: Int) -> String {
        switch height {
        case 0: return "优先匹配 4K HDR 最高可用清晰度"
        case 2160...: return "4K 超高清 · 高动态范围"
        case 1440..<2160: return "2K QHD 高清"
        case 1080..<1440: return "1080p 全高清"
        case 720..<1080: return "720p 标准高清"
        default: return "低码率流畅省流"
        }
    }

    // MARK: - Menu 2: 字幕与音轨 (1-Tap 3-State Mode Switcher without losing AI credentials)

    private var tracksSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Top 3-Way Segmented Mode Control: [ AI 双语 | 原文字幕 | 关闭字幕 ]
                HStack(spacing: 6) {
                    subtitleModeSegment(
                        mode: .aiBilingual,
                        title: "AI 双语",
                        accessibility: "AI 双语字幕"
                    )
                    subtitleModeSegment(
                        mode: .nativeTrack,
                        title: "原文字幕",
                        accessibility: "原文字幕"
                    )
                    subtitleModeSegment(
                        mode: .hidden,
                        title: "关闭字幕",
                        accessibility: "关闭字幕"
                    )
                }
                .padding(4)
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )

                // 2. Dynamic Mode Details Card
                switch playback.mobileSubtitleMode {
                case .aiBilingual:
                    aiSubtitleControlsCard
                case .nativeTrack:
                    nativeTracksCard
                case .hidden:
                    VStack(alignment: .leading, spacing: 6) {
                        Label("已暂时隐藏画面字幕", systemImage: "eye.slash")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(Color.snow)
                        Text("你的 AI 翻译密钥、模型与字幕样式均完整保留，点击上方「AI 双语」或「原文字幕」可随时恢复。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.mobileMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )
                }

                // 3. Audio Tracks Section
                if !playback.audio.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("音频语言")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.mobileMuted)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(playback.audio.enumerated()), id: \.element) { index, name in
                                Button {
                                    playback.selectAudio(name)
                                    dismiss()
                                } label: {
                                    choiceRow(title: name, selected: playback.activeAudio == name)
                                        .padding(.horizontal, 14)
                                }
                                .buttonStyle(.plain)
                                if index < playback.audio.count - 1 {
                                    Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                                }
                            }
                        }
                        .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                        )
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("字幕与音轨")
        .background(Color.mobileCanvas)
    }

    private func subtitleModeSegment(mode: MobileSubtitleDisplayMode, title: String, accessibility: String) -> some View {
        let selected = playback.mobileSubtitleMode == mode
        return Button {
            if mode == .aiBilingual, model.profile.mode == .off, !model.profile.key.isEmpty, !model.profile.model.isEmpty {
                var updated = model.profile
                updated.mode = .bilingual
                try? model.save(updated)
            }
            playback.selectMobileSubtitleMode(mode, fallbackTrack: playback.tracks.first)
        } label: {
            Text(title)
                .font(.system(size: 13.5, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? Color.mobileCanvas : Color.mobileMuted)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(
                    selected ? Color.mobileAccent : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(MobileTactileButtonStyle())
        .accessibilityLabel(accessibility)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var aiSubtitleControlsCard: some View {
        let hasCredentials = !model.profile.key.isEmpty && !model.profile.model.isEmpty
        if hasCredentials {
            VStack(spacing: 0) {
                HStack {
                    Text("显示排版")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Color.snow)
                    Spacer()
                    HStack(spacing: 4) {
                        bilingualLayoutChip("中英双语", mode: .bilingual)
                        bilingualLayoutChip("仅看译文", mode: .translation)
                    }
                    .padding(3)
                    .background(Color.mobileCanvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)

                Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                Toggle(
                    isOn: Binding(
                        get: { model.profile.reviewEnabled },
                        set: { enabled in
                            var updated = model.profile
                            updated.reviewEnabled = enabled
                            try? model.save(updated)
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局上下文精校")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                        Text("结合全片语境自动修正专业术语与断句")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.mobileMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)

                Button {
                    openPanelAfterDismiss(.studio)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("字幕外观与翻译模型")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(Color.mobileAccent)
                            Text("\(model.profile.provider.label) · \(model.profile.model) · \(model.profile.language)")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.mobileMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mobileMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("尚未配置 AI 双语翻译模型")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.snow)
                Text("支持阿里云百炼与 Google Gemini，开启后自动生成双语时间轴并可按全片语境精校。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.mobileMuted)
                Button {
                    openPanelAfterDismiss(.studio)
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                        Text("配置 AI 双语字幕服务")
                            .fontWeight(.semibold)
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Color.mobileCanvas)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(Color.mobileAccent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(MobileTactileButtonStyle())
            }
            .padding(14)
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )
        }
    }

    private func bilingualLayoutChip(_ title: String, mode: CaptionMode) -> some View {
        let selected = model.profile.mode == mode
        return Button {
            var updated = model.profile
            updated.mode = mode
            try? model.save(updated)
            playback.captionsMuted = false
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.mobileAccent : Color.mobileMuted)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    selected ? Color.mobileElevated : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var nativeTracksCard: some View {
        if playback.tracks.isEmpty {
            Text("当前视频未提供可选的原文字幕轨道。")
                .font(.system(size: 13))
                .foregroundStyle(Color.mobileMuted)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            VStack(spacing: 0) {
                ForEach(Array(playback.tracks.enumerated()), id: \.element) { index, track in
                    Button {
                        playback.captionsMuted = false
                        playback.selectTrack(track)
                        dismiss()
                    } label: {
                        choiceRow(title: track, selected: !playback.captionsMuted && playback.selectedTrack == track)
                            .padding(.horizontal, 14)
                    }
                    .buttonStyle(.plain)
                    if index < playback.tracks.count - 1 {
                        Divider().overlay(Color.mobileStroke).padding(.horizontal, 14)
                    }
                }
            }
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )
        }
    }

    // MARK: - Chapters List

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
            Section("视频章节") {
                let activeChapter = playback.chapters.last { $0.time <= playback.position + 0.25 }
                ForEach(playback.chapters) { chapter in
                    Button {
                        playback.seekChapter(chapter)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Text(chapter.time.mediaTime)
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Color.mobileAccent)
                                .frame(minWidth: 52, alignment: .leading)
                            Text(chapter.title)
                                .foregroundStyle(Color.snow)
                                .lineLimit(2)
                            Spacer()
                            if activeChapter?.id == chapter.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.mobileAccent)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
            }
        }
        .navigationTitle("章节目录")
    }

    private func choiceRow(title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.mobileAccent : Color.snow)
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.mobileAccent)
            }
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private func openPanelAfterDismiss(_ target: MobilePanel) {
        onOpenPanel(target)
        dismiss()
    }
}
