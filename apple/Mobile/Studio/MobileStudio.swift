import SwiftUI

/// Native iOS/iPadOS AI Bilingual Subtitle Studio:
/// - Unobstructed sticky 16:9 live preview card
/// - Zero modal popups for colors, font sizes, placement, or background opacity (positive 0%..100% continuous slider!)
struct MobileStudio: View {
    @ObservedObject private var model: VerbaModel
    @StateObject private var editor: StudioSession

    init(model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        _editor = StateObject(wrappedValue: StudioSession(model: model, close: close))
    }

    /// Positive intuitive opacity percentage (0% = transparent text only, 100% = solid dark backdrop).
    /// Maps cleanly to `Profile.style.transparency` (`100 - opacity`) for 100% cross-device compatibility.
    private var backdropOpacityBinding: Binding<Double> {
        Binding(
            get: { Double(max(0, min(100, 100 - editor.draft.style.transparency))) },
            set: { newValue in
                let clamped = max(0, min(100, Int((newValue / 5.0).rounded() * 5)))
                editor.draft.style.transparency = 100 - clamped
            }
        )
    }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                let split = area.size.width >= 760 && area.size.height >= 360
                Group {
                    if split {
                        HStack(alignment: .top, spacing: 22) {
                            VStack(alignment: .leading, spacing: 14) {
                                preview
                                statusSummaryCard
                            }
                            .frame(width: min(460, area.size.width * 0.44))

                            ScrollView(showsIndicators: false) {
                                controlsColumn
                                    .padding(.bottom, 28)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                        .frame(maxWidth: 1220, maxHeight: .infinity, alignment: .top)
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 12) {
                            preview
                                .frame(maxWidth: 500)
                                .padding(.horizontal, 16)
                                .padding(.top, 6)

                            Picker("分组", selection: $editor.stylePage) {
                                Text("翻译服务").tag(false)
                                Text("字幕样式").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, 16)

                            ScrollView(showsIndicators: false) {
                                (editor.stylePage ? AnyView(styleControls) : AnyView(serviceControls))
                                    .padding(.horizontal, 16)
                                    .padding(.top, 4)
                                    .padding(.bottom, 32)
                            }
                        }
                    }
                }
            }
            .background(Color.mobileCanvas.ignoresSafeArea())
            .navigationTitle("AI 双语字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: editor.back)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: editor.save)
                        .fontWeight(.semibold)
                }
            }
        }
        .mobileEdgeBack(enabled: editor.prompt == nil && !editor.preview, prefersNavigationPop: true) {
            editor.back()
        }
        .interactiveDismissDisabled(editor.draft != model.profile)
        .onChange(of: model.profile.owner) { _, _ in editor.abandon() }
        .onDisappear { if !editor.preview { editor.cancel() } }
        .sheet(isPresented: Binding(get: { editor.prompt != nil }, set: { if !$0 { editor.cancel() } })) {
            MobileStudioPrompt(editor: editor)
                .presentationDetents(editor.prompt == .choose(.model) ? [.large] : [.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.mobileCanvas)
        }
        .fullScreenCover(isPresented: $editor.preview) {
            ZStack {
                Color.black.ignoresSafeArea()
                Button { editor.preview = false } label: {
                    StudioPreview(draft: editor.draft, editingStyle: editor.stylePage, full: true, hint: "轻触退出全屏预览")
                        .aspectRatio(16 / 9, contentMode: .fit)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出全屏预览")

                VStack {
                    HStack {
                        RoundAction("xmark", "关闭") { editor.preview = false }
                        Spacer()
                    }
                    Spacer()
                }
                .padding()
            }
            .mobileEdgeBack(enabled: true, prefersNavigationPop: false) { editor.preview = false }
        }
    }

    private var preview: some View {
        Button { editor.preview = true } label: {
            StudioPreview(draft: editor.draft, editingStyle: editor.stylePage)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                )
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text("全屏预览")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.snow)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.56), in: Capsule())
                    .padding(10)
                }
        }
        .buttonStyle(MobileTactileButtonStyle(scale: 0.99))
        .accessibilityLabel("全屏预览")
    }

    private var statusSummaryCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.account)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.snow)
                    .lineLimit(1)
                Text("配置按当前本机账号独立加密保存")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.mobileMuted)
            }
            Spacer()
            Text(editor.draft.provider.label + " · " + editor.draft.studioStatus)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(editor.draft.configured ? Color.mobileAccent : Color.mobileMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    editor.draft.configured ? Color.mobileAccent.opacity(0.14) : Color.mobileSurface,
                    in: Capsule()
                )
        }
        .padding(12)
        .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
        )
    }

    private var controlsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("分组", selection: $editor.stylePage) {
                Text("翻译服务").tag(false)
                Text("字幕样式").tag(true)
            }
            .pickerStyle(.segmented)

            if editor.stylePage {
                styleControls
            } else {
                serviceControls
            }
        }
    }

    // MARK: - Tab 1: 翻译服务 (Inline Provider, Mode, Language & Review; Sheet only for Key & Model Directory)

    private var serviceControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusSummaryCard

            // 1. Provider inline 3-segment selector
            VStack(alignment: .leading, spacing: 10) {
                Text("翻译服务商")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.snow)

                HStack(spacing: 6) {
                    ForEach(Provider.allCases, id: \.self) { provider in
                        let selected = editor.draft.provider == provider
                        Button {
                            editor.draft.provider = provider
                        } label: {
                            Text(provider.label)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.mobileAccent : Color.mobileMuted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    selected ? Color.mobileElevated : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(selected ? Color.mobileAccent.opacity(0.35) : .clear, lineWidth: 0.8)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(MobileTactileButtonStyle())
                    }
                }
                .padding(4)
                .background(Color.mobileCanvas, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                Divider().overlay(Color.mobileStroke)

                // API Key row
                Button { editor.edit(.key) } label: {
                    HStack {
                        Label("API 密钥", systemImage: "key.fill")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                        Spacer()
                        Text(editor.draft.key.isEmpty ? "填写密钥" : "已加密配置")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(editor.draft.key.isEmpty ? Color.warning : Color.mobileAccent)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mobileMuted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().overlay(Color.mobileStroke)

                // Model selector row
                Button { editor.edit(.model) } label: {
                    HStack {
                        Label("翻译模型", systemImage: "cpu")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                        Spacer(minLength: 10)
                        Text(editor.draft.model.isEmpty ? "选择模型" : editor.draft.model)
                            .font(.system(size: 13, weight: .medium).monospaced())
                            .foregroundStyle(editor.draft.model.isEmpty ? Color.mobileMuted : Color.mobileAccent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mobileMuted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )

            // 2. Display mode, target language & global context review
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("默认显示方式")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.snow)

                    HStack(spacing: 6) {
                        ForEach(
                            [(CaptionMode.bilingual, "双语对照"), (.translation, "仅看译文"), (.off, "关闭翻译")],
                            id: \.0
                        ) { mode, title in
                            let selected = editor.draft.mode == mode
                            Button {
                                editor.draft.mode = mode
                            } label: {
                                Text(title)
                                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Color.mobileAccent : Color.mobileMuted)
                                    .frame(maxWidth: .infinity, minHeight: 35)
                                    .background(
                                        selected ? Color.mobileElevated : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(MobileTactileButtonStyle())
                        }
                    }
                    .padding(4)
                    .background(Color.mobileCanvas, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                Divider().overlay(Color.mobileStroke)

                HStack {
                    Text("目标译文语言")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Color.snow)
                    Spacer()
                    Picker("译文语言", selection: $editor.draft.language) {
                        ForEach(CaptionPalette.languages, id: \.self) { lang in
                            Text(lang).tag(lang)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(Color.mobileAccent)
                }
                .frame(minHeight: 40)

                Divider().overlay(Color.mobileStroke)

                Toggle(isOn: $editor.draft.reviewEnabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("全局上下文精校")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color.snow)
                        Text("初翻立即可看；开启后模型会结合全片语境分批精校专业词汇与断句（额外消耗模型用量）。")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.mobileMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )

            Text("开启 AI 翻译会将视频英文字幕发送至所选服务商，费用由对应云厂商按实际调用计算。")
                .font(.footnote)
                .foregroundStyle(Color.mobileMuted)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Tab 2: 字幕样式 (100% Direct Inline Controls — Zero Modal Popups Blocking Preview!)

    private var styleControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Target Translation Color & Size
            VStack(alignment: .leading, spacing: 12) {
                colorSwatchRow(
                    title: "译文颜色",
                    selectedIndex: $editor.draft.style.targetColor
                )
                Divider().overlay(Color.mobileStroke)
                stepPillRow(
                    title: "译文字号",
                    items: CaptionPalette.sizes,
                    selectedIndex: $editor.draft.style.targetSize
                )
            }
            .padding(14)
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )

            // 2. Source Original Color & Size (collapsed cleanly if Translation-Only mode is active)
            if editor.draft.mode != .translation {
                VStack(alignment: .leading, spacing: 12) {
                    colorSwatchRow(
                        title: "原文颜色",
                        selectedIndex: $editor.draft.style.sourceColor
                    )
                    Divider().overlay(Color.mobileStroke)
                    stepPillRow(
                        title: "原文字号",
                        items: CaptionPalette.sizes,
                        selectedIndex: $editor.draft.style.sourceSize
                    )
                }
                .padding(14)
                .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                )
            } else {
                Text("当前处于「仅看译文」模式；切换为「双语对照」后可单独调节英文原文的颜色与字号。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.mobileMuted)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }

            // 3. Placement, Intuitive Backdrop Opacity Slider & Control Avoidance
            VStack(alignment: .leading, spacing: 14) {
                stepPillRow(
                    title: "字幕位置",
                    items: ["底部", "偏上", "下三分", "居中", "顶部"],
                    selectedIndex: $editor.draft.style.placement
                )

                Divider().overlay(Color.mobileStroke)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("底色不透明度")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.snow)
                        Spacer()
                        Text("\(Int(backdropOpacityBinding.wrappedValue))%")
                            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.mobileAccent)
                    }

                    Slider(value: backdropOpacityBinding, in: 0...100, step: 5)
                        .tint(Color.mobileAccent)

                    HStack {
                        Text("0% 纯文字无底")
                        Spacer()
                        Text("100% 深色实底")
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.mobileMuted)
                }

                Divider().overlay(Color.mobileStroke)

                Toggle("自动避让播放控制栏", isOn: $editor.draft.style.avoidControls)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(Color.snow)
            }
            .padding(14)
            .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
            )

            Button {
                editor.prompt = .reset
            } label: {
                Text("恢复默认字幕外观")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.mobileMuted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.mobileStroke, lineWidth: 0.8)
                    )
            }
            .buttonStyle(MobileTactileButtonStyle())
        }
    }

    private func colorSwatchRow(title: String, selectedIndex: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.snow)
                Spacer()
                let idx = CaptionPalette.labels.indices.contains(selectedIndex.wrappedValue) ? selectedIndex.wrappedValue : 0
                Text(CaptionPalette.labels[idx])
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.mobileAccent)
            }

            HStack(spacing: 10) {
                ForEach(CaptionPalette.colors.indices, id: \.self) { index in
                    let isSelected = selectedIndex.wrappedValue == index
                    Button {
                        selectedIndex.wrappedValue = index
                    } label: {
                        Circle()
                            .fill(CaptionPalette.colors[index])
                            .frame(width: 26, height: 26)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 1)
                            )
                            .padding(3)
                            .overlay(
                                Circle()
                                    .strokeBorder(isSelected ? Color.snow : Color.clear, lineWidth: 2)
                            )
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                    .accessibilityLabel("\(title) \(CaptionPalette.labels[index])")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func stepPillRow(title: String, items: [String], selectedIndex: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.snow)
                Spacer()
                if items.indices.contains(selectedIndex.wrappedValue) {
                    Text(items[selectedIndex.wrappedValue])
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.mobileAccent)
                }
            }

            HStack(spacing: 5) {
                ForEach(items.indices, id: \.self) { idx in
                    let selected = selectedIndex.wrappedValue == idx
                    Button {
                        selectedIndex.wrappedValue = idx
                    } label: {
                        Text(items[idx])
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.mobileAccent : Color.mobileMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(
                                selected ? Color.mobileElevated : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MobileTactileButtonStyle())
                }
            }
            .padding(3)
            .background(Color.mobileCanvas, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct MobileStudioPrompt: View {
    @ObservedObject var editor: StudioSession

    var body: some View {
        NavigationStack {
            Group {
                if let prompt = editor.prompt {
                    switch prompt {
                    case .choose(let field):
                        if field == .model { MobileModelBrowser(editor: editor) }
                        else { choices(field) }
                    case .key:
                        Form {
                            Section {
                                SecureField("输入 API 密钥", text: $editor.key)
                                    .privacySensitive()
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                HStack {
                                    Text("从剪贴板快速填入")
                                    Spacer()
                                    PasteButton(payloadType: String.self) { values in
                                        if let value = values.first { editor.key = value }
                                    }
                                }
                                Button("验证密钥并读取模型", action: editor.submitKey)
                                    .disabled(editor.key.trimmed.isEmpty)
                            } header: {
                                Text(editor.draft.provider.label)
                            } footer: {
                                Text("验证通过并选定模型后，点击右上角「保存」才会更新本机已加密保存的密钥。")
                            }
                            if !editor.draft.key.isEmpty {
                                Button("清除已保存的密钥", role: .destructive) { editor.prompt = .clear }
                            }
                        }
                        .navigationTitle("API 密钥")
                    case .invalidKey:
                        question("API 密钥格式无效", "请确认密钥不含空格或换行，仅包含英文字符、数字或符号。") {
                            Button("重新输入") { editor.prompt = .key }
                        }
                    case .working:
                        ProgressView("正在连接 \(editor.draft.provider.label) 获取模型列表…")
                    case .failed(let text):
                        question("未能获取模型列表", text) {
                            Button("重试", action: editor.refresh)
                            Button("更换密钥") { editor.prompt = .key }
                        }
                    case .saveFailed(let text):
                        question("保存设置失败", text) { Button("重试", action: editor.save) }
                    case .clear:
                        question("清除 \(editor.draft.provider.label) 凭证？", "保存后将移除当前账号下该服务商的密钥与模型，其他服务商不受影响。") {
                            Button("清除凭证", role: .destructive, action: editor.clearKey)
                        }
                    case .reset:
                        question("恢复默认字幕外观？", "将重置颜色、字号、位置与底色不透明度；已保存的翻译密钥与模型保持不变。") {
                            Button("恢复默认", action: editor.resetStyle)
                        }
                    case .discard:
                        question("尚未保存修改", "是否在离开前应用本次字幕设置修改？") {
                            Button("保存并返回", action: editor.save)
                            Button("放弃修改", role: .destructive, action: editor.abandon)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: editor.cancel)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.mobileCanvas)
        }
        .mobileEdgeBack(enabled: true, prefersNavigationPop: true) { editor.cancel() }
    }

    @ViewBuilder
    private func choices(_ field: StudioField) -> some View {
        List {
            ForEach(editor.choices.indices, id: \.self) { index in
                Button { editor.select(index, field: field) } label: {
                    HStack {
                        if field.isColor {
                            Circle().fill(CaptionPalette.colors[index]).frame(width: 20, height: 20)
                        }
                        Text(editor.choices[index]).foregroundStyle(Color.snow)
                        Spacer()
                        if index == editor.selected {
                            Image(systemName: "checkmark").foregroundStyle(Color.mobileAccent)
                        }
                    }
                    .frame(minHeight: 42)
                }
            }
        }
        .navigationTitle(field.rawValue)
    }

    private func question<Actions: View>(_ title: String, _ message: String, @ViewBuilder actions: () -> Actions) -> some View {
        Form {
            Section { Text(message) } header: { Text(title).font(.headline) }
            Section { actions() }
        }
    }
}
