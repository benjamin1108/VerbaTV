import SwiftUI

struct MobileModelBrowser: View {
    @ObservedObject var editor: StudioSession
    @State private var browser: ModelBrowser
    @State private var search = ""
    @State private var inspecting: ModelInfo?

    init(editor: StudioSession) {
        self.editor = editor
        _browser = State(initialValue: ModelBrowser(models: editor.catalog, current: editor.currentModel))
    }

    var body: some View {
        List {
            Section {
                Picker("模型分组", selection: Binding(get: { browser.category }, set: { browser.changeGroup($0) })) {
                    ForEach(browser.groups.indices, id: \.self) { i in Text(browser.groups[i]).tag(i) }
                }
                NavigationLink("手动输入自定义模型 ID") { ManualModel(editor: editor) }
            } footer: {
                Text("轻触任意模型即可直接选用；点击右侧详情图标可查看厂商目录说明。")
            }

            Section("\(editor.draft.provider.label) · \(browser.visible.count) 个可用模型") {
                if browser.visible.isEmpty {
                    Text("没有匹配的模型，请尝试其他关键词或切换模型分组。")
                        .foregroundStyle(Color.mobileMuted)
                    Button("清空搜索条件") { search = ""; browser.search("") }
                }
                ForEach(browser.visible) { item in
                    let isCurrent = item.id == browser.current
                    HStack(spacing: 10) {
                        Button {
                            editor.selectModel(item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(isCurrent ? Color.mobileAccent : Color.snow)
                                        .lineLimit(2)
                                    Spacer(minLength: 6)
                                    Text(badge(item))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(item.recommended || isCurrent ? Color.mobileAccent : Color.mobileMuted)
                                        .fixedSize()
                                }
                                Text(item.id)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(Color.mobileMuted)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            inspecting = item
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 17))
                                .foregroundStyle(Color.mobileMuted)
                                .frame(width: 36, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看 \(item.title) 详情")
                    }
                }
            }
        }
        .navigationTitle("选择翻译模型")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索模型名称、系列或 ID")
        .onChange(of: search) { _, value in
            browser.search(value)
            if value.utf16.count > 96 { search = browser.query }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新列表", systemImage: "arrow.clockwise", action: editor.refresh)
            }
        }
        .sheet(item: $inspecting) { item in
            NavigationStack {
                ModelDetail(item: item, editor: editor)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { inspecting = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(Color.mobileCanvas)
        }
    }

    private func badge(_ item: ModelInfo) -> String {
        item.id == browser.current ? "当前使用" : item.recommended ? ModelInfo.picks : item.purpose
    }
}

private struct ModelDetail: View {
    let item: ModelInfo
    @ObservedObject var editor: StudioSession

    var body: some View {
        Form {
            Section(item.family + " / " + item.purpose) {
                Text(item.title).font(.headline)
                Text(item.source)
                Text(item.id).font(.callout.monospaced()).textSelection(.enabled)
            }
            Section("厂商目录信息") { Text(item.details).lineSpacing(5) }
            Button("选用此模型") { editor.selectModel(item.id) }
        }
        .navigationTitle("模型详情")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
    }
}

private struct ManualModel: View {
    @ObservedObject var editor: StudioSession
    @State private var value = ""
    private var valid: Bool { ModelInfo.custom(value.trimmed, provider: editor.draft.provider) }

    var body: some View {
        Form {
            Section {
                TextField("输入模型 ID", text: $value)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                if !value.isEmpty && !valid {
                    Text("请输入有效的模型 ID，不能包含网址或空格。")
                        .foregroundStyle(Color.warning)
                }
            } header: {
                Text(editor.draft.provider.label)
            } footer: {
                Text("手动输入的型号不会经过目录校验，请确认其归属当前服务商并支持结构化文本输出。")
            }
            Button("使用此型号") { editor.selectModel(value.trimmed) }
                .disabled(!valid)
        }
        .onAppear { value = editor.currentModel }
        .navigationTitle("自定义模型 ID")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
    }
}
