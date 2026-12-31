import SwiftUI

struct TVStudioPrompt: View {
    @ObservedObject var editor: StudioSession
    let prompt: StudioSession.Prompt
    let u: CGFloat
    @FocusState private var selected: Int?
    private var width: CGFloat {
        if case .choose(let field) = prompt { return (field == .model ? 866 : 364)*u }
        if prompt == .phone { return 740*u }
        return 520*u
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.64).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 15*u) {
                switch prompt {
                case .phone: TVPhonePrompt(editor: editor, u: u)
                case .key:
                    heading(editor.draft.provider.label + " 的密钥", "输入新密钥并验证。选择模型并保存后生效。")
                    SecureField("输入 API 密钥", text: $editor.key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .privacySensitive().onSubmit { if !editor.key.trimmed.isEmpty { editor.submitKey() } }
                    HStack {
                        action("验证并获取模型", true, editor.submitKey).disabled(editor.key.trimmed.isEmpty)
                        if !editor.draft.key.isEmpty {
                            action("清除凭证", false) { editor.prompt = .clear }
                        }
                        action("取消", false, editor.cancel)
                    }
                case .clear:
                    heading("清除 \(editor.draft.provider.label) 的凭证？", "保存后，当前账号下该服务的密钥和模型选择将一并清除。其他服务不受影响。")
                    HStack { action("保留", true, editor.cancel); action("清除凭证", false, editor.clearKey) }
                case .reset:
                    heading("恢复默认字幕样式？", "还原字幕颜色、字号、位置、控件避让和背景透明度。当前翻译服务、模型与密钥不会改变。")
                    HStack { action("恢复默认", true, editor.resetStyle); action("取消", false, editor.cancel) }
                case .discard:
                    heading("保存本次修改？", "保存后，当前账号的模型、凭证和字幕样式将在这台电视上生效。")
                    HStack { action("保存并返回", true, editor.save); action("放弃修改", false, editor.abandon) }
                case .invalidKey:
                    heading("请检查 API 密钥", "请使用不含空格的英文字符、数字或符号，最多 4096 个字符。")
                    HStack {
                        action("重新输入", true) { editor.prompt = .key }
                        action("取消", false, editor.cancel)
                    }
                case .working:
                    heading("正在获取模型", "正在连接 \(editor.draft.provider.label)，读取最新可用模型。")
                    HStack { ProgressView(); action("取消", false, editor.cancel) }
                case .failed(let message):
                    heading("获取模型失败", message)
                    HStack {
                        action("重试", true, editor.refresh)
                        action("更换密钥", false) { editor.prompt = .key }
                        action("取消", false, editor.cancel)
                    }
                case .saveFailed(let message):
                    heading("未能保存设置", message)
                    HStack { action("返回修改", true, editor.cancel); action("重试", false, editor.save) }
                case .choose(let field):
                    if field == .model { TVModelBrowser(editor: editor, u: u) }
                    else { picker(field) }
                }
            }
            .padding(22*u).frame(width: width)
            .background(Color(rgb: 0x101C29), in: RoundedRectangle(cornerRadius: 20*u))
            .overlay(RoundedRectangle(cornerRadius: 20*u).stroke(Color(rgb: 0x34475B), lineWidth: u))
        }
    }

    private func heading(_ title: String, _ details: String) -> some View {
        VStack(alignment: .leading, spacing: 7*u) {
            Text(title).font(.system(size: 22*u, weight: .medium))
            if !details.isEmpty {
                Text(details).font(.system(size: 14*u)).foregroundStyle(Color.secondaryText)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func action(_ label: String, _ main: Bool, _ apply: @escaping () -> Void) -> some View {
        Button(action: apply) { Text(label).frame(maxWidth: .infinity).frame(height: 42*u) }
            .verbaButton(main ? .primary : .secondary, unit: u)
    }

    @ViewBuilder
    private func picker(_ field: StudioField) -> some View {
        let page = 8
        let count = editor.choices.count
        heading(field.rawValue, "")
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { i in
                        Button { editor.select(i, field: field) } label: {
                            HStack {
                                if field.isColor {
                                    Circle().fill(CaptionPalette.colors[i]).frame(width: 15*u, height: 15*u)
                                }
                                Text(editor.choices[i]).truncationMode(.middle)
                                Spacer()
                                if editor.selected == i {
                                    Image(systemName: "checkmark").foregroundStyle(Color.seaGlass)
                                }
                            }.padding(.horizontal, 12*u).frame(height: 43*u)
                        }
                        .verbaButton(.row, unit: u).focused($selected, equals: i).id(i)
                        .onMoveCommand { move in
                            let step: Int
                            switch move {
                            case .left: step = -page
                            case .right: step = page
                            case .up: step = -1
                            case .down: step = 1
                            default: return
                            }
                            let destination = min(count - 1, max(0, i + step))
                            if destination < count { reader.scrollTo(destination) }
                            selected = destination
                        }
                    }
                }
            }.frame(height: CGFloat(min(page,count))*43*u)
            .onAppear {
                reader.scrollTo(editor.selected)
                DispatchQueue.main.async { selected = editor.selected }
            }
        }
    }
}
