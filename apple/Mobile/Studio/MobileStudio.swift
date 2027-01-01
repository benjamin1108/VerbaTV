import SwiftUI

struct MobileStudio: View {
    @ObservedObject private var model: VerbaModel
    @StateObject private var editor: StudioSession
    @State private var selected: StudioField = .provider

    init(model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        _editor = StateObject(wrappedValue: StudioSession(model: model, close: close))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                let split = area.size.width >= 760 && area.size.height >= 340
                Group {
                    if split {
                        HStack(alignment: .top, spacing: 22) {
                            ScrollView { fields }.frame(width: area.size.width * 0.43)
                            ScrollView {
                                preview
                                explanation
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxWidth: 1280, maxHeight: 630)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: 16) {
                                preview.frame(maxWidth: 510)
                                fields
                                explanation
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            .padding(.top, 6)
            .background(VerbaBackground())
            .navigationTitle("AI 双语字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: editor.back) }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: editor.save) }
            }
        }
        .mobileEdgeBack(enabled: editor.prompt == nil && !editor.preview, prefersNavigationPop: true) {
            editor.back()
        }
        .interactiveDismissDisabled(editor.draft != model.profile)
        .onChange(of: editor.prompt) { before, value in
            if before == .choose(.model), value == nil, editor.selectedModel { selected = .model }
        }
        .onChange(of: model.profile.owner) { _, _ in editor.abandon() }
        .onDisappear { if !editor.preview { editor.cancel() } }
        .sheet(isPresented: Binding(get: { editor.prompt != nil }, set: { if !$0 { editor.cancel() } })) {
            MobileStudioPrompt(editor: editor)
                .presentationDetents(editor.prompt == .choose(.model) ? [.large] : [.medium, .large])
                .presentationBackground(Color.ink)
        }
        .fullScreenCover(isPresented: $editor.preview) {
            ZStack {
                Color.black.ignoresSafeArea()
                Button { editor.preview = false } label: {
                    StudioPreview(draft: editor.draft, editingStyle: editor.stylePage, full: true, hint: "轻触退出全屏预览")
                        .aspectRatio(16/9, contentMode: .fit)
                }.buttonStyle(.plain).accessibilityLabel("退出全屏预览")
                VStack {
                    HStack {
                        RoundAction("xmark", "关闭") { editor.preview = false }
                        Spacer()
                    }
                    Spacer()
                }.padding()
            }
            .mobileEdgeBack(enabled: true, prefersNavigationPop: false) { editor.preview = false }
        }
    }

    private var preview: some View {
        Button { editor.preview = true } label: {
            StudioPreview(draft: editor.draft, editingStyle: editor.stylePage)
                .aspectRatio(16/9, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13)).padding(9)
                        .background(Color.ink.opacity(0.65), in: Circle()).padding(8)
                }
        }.buttonStyle(.plain).accessibilityLabel("全屏预览")
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.account).lineLimit(1)
                Spacer()
                Text(editor.draft.provider.label + "  ·  " + editor.draft.studioStatus)
                    .foregroundStyle(editor.draft.configured ? Color.seaGlass : Color.secondaryText)
            }.font(.footnote)
            Picker("分组", selection: $editor.stylePage) {
                Text("翻译服务").tag(false)
                Text("字幕样式").tag(true)
            }.pickerStyle(.segmented)
            .onChange(of: editor.stylePage) { _, value in selected = value ? .targetColor : .provider }
            VStack(spacing: 0) {
                ForEach(editor.stylePage ? StudioField.style : StudioField.service) { field in
                    if field == .avoidControls || field == .review {
                        Toggle(field.rawValue, isOn: field == .review ? $editor.draft.reviewEnabled : $editor.draft.style.avoidControls)
                            .tint(Color.seaGlass).foregroundStyle(Color.snow)
                            .frame(minHeight: 50).padding(.horizontal, 12)
                            .onChange(of: field.index(editor.draft)) { _, _ in selected = field }
                    } else {
                        Button { selected = field; editor.edit(field) } label: {
                            HStack(spacing: 8) {
                                Text(field.rawValue).foregroundStyle(Color.snow).layoutPriority(1)
                                Spacer(minLength: 4)
                                if field.isColor {
                                    Circle().fill(CaptionPalette.colors[field.index(editor.draft)]).frame(width: 16, height: 16)
                                }
                                Text(field.value(editor.draft)).lineLimit(1).truncationMode(.middle)
                                    .foregroundStyle(field == selected ? Color.seaGlass : Color.secondaryText)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.quiet)
                            }
                            .frame(minHeight: 50).padding(.horizontal, 12).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if field != (editor.stylePage ? .transparency : .review) { Divider().padding(.horizontal, 12) }
                }
            }.background(Color.videoTile.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
            if editor.stylePage {
                Button("恢复默认样式") { editor.prompt = .reset }.frame(minHeight: 44)
            }
            Text("启用翻译会将英文字幕发往所选服务商，快速预览和整轨精校可能分别计费。")
                .font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(selected.rawValue).font(.headline)
            Text(selected.help(editor.draft)).font(.subheadline).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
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
                                    .privacySensitive().textInputAutocapitalization(.never).autocorrectionDisabled()
                                HStack {
                                    Text("从剪贴板粘贴")
                                    Spacer()
                                    PasteButton(payloadType: String.self) { values in
                                        if let value = values.first { editor.key = value }
                                    }
                                }
                                Button("验证并获取模型", action: editor.submitKey).disabled(editor.key.trimmed.isEmpty)
                            } header: { Text(editor.draft.provider.label) } footer: {
                                Text("验证并选择模型后，按保存才会替换已保存的密钥。")
                            }
                            if !editor.draft.key.isEmpty {
                                Button("清除凭证", role: .destructive) { editor.prompt = .clear }
                            }
                        }.navigationTitle("API 密钥")
                    case .invalidKey:
                        question("请检查 API 密钥", "请使用不含空格的英文字符、数字或符号，最多 4096 个字符。") {
                            Button("重新输入") { editor.prompt = .key }
                        }
                    case .working:
                        ProgressView("正在获取 \(editor.draft.provider.label) 可用模型…")
                    case .failed(let text):
                        question("获取模型失败", text) {
                            Button("重试", action: editor.refresh)
                            Button("更换密钥") { editor.prompt = .key }
                        }
                    case .saveFailed(let text):
                        question("未能保存设置", text) { Button("重试", action: editor.save) }
                    case .clear:
                        question("清除 \(editor.draft.provider.label) 的凭证？", "保存后会移除本机当前账号下该服务的密钥和模型。其他服务不受影响。") {
                            Button("清除凭证", role: .destructive, action: editor.clearKey)
                        }
                    case .reset:
                        question("恢复默认字幕样式？", "重置颜色、字号、位置、控件避让和透明度。翻译服务与密钥保持不变。") {
                            Button("恢复默认", action: editor.resetStyle)
                        }
                    case .discard:
                        question("保存本次修改？", "保存后将在本机当前账号下生效。") {
                            Button("保存并返回", action: editor.save)
                            Button("放弃修改", role: .destructive, action: editor.abandon)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消", action: editor.cancel) } }
            .scrollContentBackground(.hidden)
        }
        .mobileEdgeBack(enabled: true, prefersNavigationPop: true) { editor.cancel() }
    }

    @ViewBuilder private func choices(_ field: StudioField) -> some View {
        List {
            ForEach(editor.choices.indices, id: \.self) { index in
                Button { editor.select(index, field: field) } label: {
                    HStack {
                        if field.isColor { Circle().fill(CaptionPalette.colors[index]).frame(width: 20, height: 20) }
                        Text(editor.choices[index]).foregroundStyle(Color.snow)
                        Spacer()
                        if index == editor.selected {
                            Image(systemName: "checkmark")
                        }
                    }.frame(minHeight: 40)
                }
            }
        }.navigationTitle(field.rawValue)
    }

    private func question<Actions: View>(_ title: String, _ message: String, @ViewBuilder actions: () -> Actions) -> some View {
        Form {
            Section { Text(message) } header: { Text(title).font(.headline) }
            Section { actions() }
        }
    }
}
