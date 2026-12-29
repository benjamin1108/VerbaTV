import SwiftUI

struct TVModelBrowser: View {
    @ObservedObject var editor: StudioSession
    let u: CGFloat
    @State private var browser: ModelBrowser
    @FocusState private var focus: Focus?
    @State private var input: Input?
    @State private var value = ""
    @State private var invalid = false
    private enum Input { case search, custom }
    private enum Focus { case group, search, refresh, custom, list, field }

    init(editor: StudioSession, u: CGFloat) {
        self.editor = editor
        self.u = u
        _browser = State(initialValue: ModelBrowser(models: editor.catalog, current: editor.currentModel))
    }

    var body: some View {
        if let input {
            edit(input).tvBackAction { self.input = nil }
        } else {
            VStack(alignment: .leading, spacing: 12*u) {
                Text("选择翻译模型    ·    " + editor.draft.provider.label)
                    .font(.system(size: 22*u, weight: .medium))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 11*u) {
                        control("‹   \(browser.group)  ·  \(browser.visible.count)   ›", 218, .group) {
                            browser.changeGroup(browser.category + 1)
                        }
                        control(browser.query.isEmpty ? "搜索名称或型号" : "搜索   " + browser.query, 252, .search) {
                            start(.search)
                        }
                        control("刷新列表", 153, .refresh, editor.refresh)
                        control("自定义型号", 164, .custom) { start(.custom) }
                    }.focusSection()
                    HStack(alignment: .top, spacing: 15*u) {
                        list
                        detail
                    }.padding(.top, 15*u)
                    let current = browser.visible.isEmpty ? 0 : browser.index + 1
                    Text("\(current) / \(browser.visible.count)        上下选择    ·    左右换组    ·    翻页键翻页    ·    确认使用    ·    返回取消")
                        .font(.system(size: 13*u)).foregroundStyle(Color.quiet)
                        .frame(height: 24*u).padding(.top, 8*u)
                }.frame(width: 820*u, height: 376*u, alignment: .topLeading)
            }
            .onAppear { DispatchQueue.main.async { focus = .list } }
            .tvBackAction(editor.cancel)
        }
    }

    private func control(_ label: String, _ width: CGFloat, _ id: Focus, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).lineLimit(1).frame(width: width*u, height: 41*u)
        }.verbaButton(.secondary, unit: u).focused($focus, equals: id)
    }

    private var list: some View {
        Button {
            if let item = browser.picked { editor.selectModel(item.id) }
            else { focus = .search }
        } label: {
            VStack(spacing: 4*u) {
                if browser.visible.isEmpty {
                    Text("没有匹配的模型\n按上键修改搜索，或按左右键切换分组")
                        .font(.system(size: 16*u)).foregroundStyle(Color.secondaryText)
                        .multilineTextAlignment(.center).frame(width: 481*u, height: 280*u)
                } else {
                    ForEach(0..<ModelBrowser.rows, id: \.self) { slot in
                        let position = browser.first + slot
                        if browser.visible.indices.contains(position) { row(browser.visible[position], index: position) }
                    }
                }
            }
            .frame(width: 481*u, height: 285*u, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModelViewportStyle())
        .focused($focus, equals: .list)
        .accessibilityLabel(browser.picked.map { "\($0.title)，\($0.id)，\($0.purpose)" } ?? "无匹配模型")
        .onMoveCommand { move in
            switch move {
            case .left: browser.changeGroup(browser.category - 1)
            case .right: browser.changeGroup(browser.category + 1)
            case .up: if browser.index == 0 { focus = .search } else { browser.move(-1) }
            case .down: browser.move(1)
            default: break
            }
        }
        .onKeyPress(.pageUp) { browser.move(-ModelBrowser.rows); return .handled }
        .onKeyPress(.pageDown) { browser.move(ModelBrowser.rows); return .handled }
    }

    private func row(_ item: ModelInfo, index: Int) -> some View {
        let current = item.id == browser.current
        let active = browser.index == index
        let selected = active && focus == .list
        let badge = current ? "已选择" : item.recommended ? "字幕建议" : item.purpose
        return VStack(alignment: .leading, spacing: u) {
            HStack {
                Text(item.title).font(.system(size: 16*u, weight: .medium))
                    .foregroundStyle(selected ? Color.ink : Color.snow)
                Spacer()
                Text(badge).font(.system(size: 12*u))
                    .foregroundStyle(selected ? Color.ink : current || item.recommended ? .seaGlass : .secondaryText)
            }
            Text(item.id).font(.system(size: 12*u)).truncationMode(.middle)
                .foregroundStyle(selected ? Color(rgb: 0x214650) : .quiet)
        }
        .lineLimit(1).padding(.horizontal, 14*u)
        .frame(width: 481*u, height: 53*u, alignment: .leading)
        .background(selected ? Color.seaGlass : Color(rgb: active ? 0x214248 : 0x152336),
                    in: RoundedRectangle(cornerRadius: 10*u))
    }

    private var detail: some View {
        let item = browser.picked
        return VStack(alignment: .leading, spacing: 0) {
            Text(item.map { $0.family + "   /   " + $0.purpose } ?? "搜索提示")
                .font(.system(size: 13*u)).foregroundStyle(Color.seaGlass).frame(height: 22*u)
            Text(item?.title ?? "试试其他关键词")
                .font(.system(size: 19*u, weight: .medium)).frame(height: 28*u).padding(.top, 5*u)
            Text(item?.source ?? "").font(.system(size: 13*u)).foregroundStyle(Color.secondaryText)
                .frame(height: 21*u).padding(.top, 3*u)
            Text(item?.id ?? "").font(.system(size: 12*u, design: .monospaced))
                .foregroundStyle(Color.quiet).truncationMode(.middle).frame(height: 21*u).padding(.top, u)
            Text(item?.details ?? "可按名称、系列或型号搜索。\n清空搜索可恢复全部结果。")
                .font(.system(size: 14*u)).lineSpacing(3*u).lineLimit(nil).minimumScaleFactor(0.78)
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 150*u, alignment: .topLeading)
                .padding(.top, 12*u)
        }
        .lineLimit(1).padding(.horizontal, 17*u).padding(.top, 12*u)
        .frame(width: 324*u, height: 281*u, alignment: .topLeading)
        .background(Color(rgb: 0x0A1522), in: RoundedRectangle(cornerRadius: 14*u))
        .overlay(RoundedRectangle(cornerRadius: 14*u).strokeBorder(Color(rgb: 0x34475B), lineWidth: u))
    }

    private func start(_ mode: Input) {
        invalid = false
        value = mode == .custom ? browser.current : browser.query
        input = mode
    }

    private func edit(_ mode: Input) -> some View {
        let custom = mode == .custom
        let help = custom ? "仅填写当前服务商的模型 ID。此型号未经目录验证，请自行确认文本和 JSON 输出权限。"
            : "搜索所有分组，可组合输入系列、名称或型号。清空后显示全部。"
        return VStack(alignment: .leading, spacing: 14*u) {
            Text(custom ? "自定义型号" : "搜索模型").font(.system(size: 22*u, weight: .medium))
            Text(invalid ? "请输入有效的模型 ID，不能包含网址或空格。" : help)
                .font(.system(size: 15*u)).foregroundStyle(invalid ? Color.warning : Color.secondaryText)
            TextField(custom ? "模型 ID" : "输入关键词", text: $value)
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: .field)
                .submitLabel(custom ? .done : .search).onSubmit { apply(mode) }
            HStack {
                Button { apply(mode) } label: {
                    Text(custom ? "使用此型号" : "搜索").frame(maxWidth: .infinity).frame(height: 42*u)
                }.verbaButton(.primary, unit: u)
                if !custom {
                    Button { value = ""; apply(mode) } label: { Text("清空").frame(width: 110*u, height: 42*u) }
                        .verbaButton(.secondary, unit: u)
                }
                Button { input = nil } label: { Text("取消").frame(width: 136*u, height: 42*u) }
                    .verbaButton(.secondary, unit: u)
            }
        }
        .frame(width: 515*u)
        .onAppear { DispatchQueue.main.async { focus = .field } }
    }

    private func apply(_ mode: Input) {
        if mode == .custom {
            let id = value.trimmed
            guard ModelInfo.custom(id, provider: editor.draft.provider) else { invalid = true; focus = .field; return }
            editor.selectModel(id)
        } else {
            browser.search(value)
            input = nil
        }
    }
}

private struct ModelViewportStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
