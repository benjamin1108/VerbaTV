import SwiftUI

struct MobileModelBrowser: View {
    @ObservedObject var editor: StudioSession
    @State private var browser: ModelBrowser
    @State private var search = ""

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
                NavigationLink("自定义型号") { ManualModel(editor: editor) }
            } footer: {
                Text("字幕建议依据厂商返回的文本生成能力筛选。结构化输出优先，翻译质量和费用请自行确认。")
            }
            Section("\(editor.draft.provider.label)   ·   \(browser.visible.count) 个模型") {
                if browser.visible.isEmpty {
                    Text("没有匹配的模型。试试其他关键词或切换分组。").foregroundStyle(Color.secondaryText)
                    Button("清空搜索") { search = ""; browser.search("") }
                }
                ForEach(browser.visible) { item in
                    NavigationLink {
                        ModelDetail(item: item, editor: editor)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.title).font(.headline).lineLimit(2)
                                Spacer(minLength: 8)
                                Text(badge(item)).font(.caption)
                                    .foregroundStyle(item.recommended || item.id == browser.current ? Color.seaGlass : .secondaryText)
                                    .fixedSize()
                            }
                            Text(item.id).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(Color.secondaryText)
                        }.padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("选择翻译模型")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索名称、系列或型号")
        .onChange(of: search) { _, value in
            browser.search(value)
            if value.utf16.count > 96 { search = browser.query }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新列表", systemImage: "arrow.clockwise", action: editor.refresh)
            }
        }
    }

    private func badge(_ item: ModelInfo) -> String {
        item.id == browser.current ? "已选择" : item.recommended ? ModelInfo.picks : item.purpose
    }
}

private struct ModelDetail: View {
    let item: ModelInfo
    @ObservedObject var editor: StudioSession

    var body: some View {
        Form {
            Section(item.family + "  /  " + item.purpose) {
                Text(item.title).font(.headline)
                Text(item.source)
                Text(item.id).font(.callout.monospaced()).textSelection(.enabled)
            }
            Section("厂商目录信息") { Text(item.details).lineSpacing(5) }
            Button("使用此模型") { editor.selectModel(item.id) }
        }.navigationTitle("模型详情")
    }
}

private struct ManualModel: View {
    @ObservedObject var editor: StudioSession
    @State private var value = ""
    private var valid: Bool { ModelInfo.custom(value.trimmed, provider: editor.draft.provider) }

    var body: some View {
        Form {
            Section {
                TextField("模型 ID", text: $value).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.body.monospaced())
                if !value.isEmpty && !valid { Text("请输入有效的模型 ID，不能包含网址或空格。").foregroundStyle(Color.warning) }
            } header: {
                Text(editor.draft.provider.label)
            } footer: {
                Text("此型号不会经过目录验证。请确认它属于当前服务商，并支持所需的文本和 JSON 输出。")
            }
            Button("使用此型号") { editor.selectModel(value.trimmed) }.disabled(!valid)
        }
        .onAppear { value = editor.currentModel }
        .navigationTitle("自定义型号")
    }
}
