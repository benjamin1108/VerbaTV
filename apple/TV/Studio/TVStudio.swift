import SwiftUI

struct TVStudio: View {
    @ObservedObject private var model: VerbaModel
    @StateObject private var editor: StudioSession
    @FocusState private var focus: Focus?
    @State private var previousFocus: Focus?
    private enum Focus: Hashable { case tab(Bool), row(StudioField), save, reset, exit }
    init(model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        _editor = StateObject(wrappedValue: StudioSession(model: model, close: close))
    }

    private var fields: [StudioField] { editor.stylePage ? StudioField.style : StudioField.service }
    private var profile: Profile { editor.draft }

    var body: some View {
        GeometryReader { g in
            let u = min(g.size.width / 960, g.size.height / 540)
            ZStack {
                VerbaBackground()
                Group {
                    if editor.preview {
                        Button { editor.preview = false } label: {
                            StudioPreview(draft: profile, editingStyle: editor.stylePage, full: true)
                                .frame(width: 960 * u, height: 540 * u)
                        }.buttonStyle(NoZoomPreview())
                    } else {
                        studio(u).disabled(editor.prompt != nil)
                    }
                }
                if let prompt = editor.prompt {
                    TVStudioPrompt(editor: editor, prompt: prompt, u: u)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .foregroundStyle(Color.snow)
        }
        .ignoresSafeArea()
        .tvBackAction(enabled: editor.prompt != .choose(.model), editor.back)
        .onPlayPauseCommand { if editor.prompt == nil { editor.preview.toggle() } }
        .onChange(of: focus) { _, value in if let value { previousFocus = value } }
        .onChange(of: editor.prompt) { before, value in
            if value == nil {
                if before == .choose(.model), editor.selectedModel { previousFocus = .row(.model) }
                restoreFocus()
            }
        }
        .onChange(of: editor.preview) { _, value in if !value { restoreFocus() } }
        .onChange(of: model.profile.owner) { _, _ in editor.abandon() }
        .onDisappear { editor.cancel() }
        .onAppear { restoreFocus() }
    }

    private func restoreFocus() {
        let old = previousFocus ?? .row(.provider)
        DispatchQueue.main.async { focus = old }
    }

    private func studio(_ u: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            CaptionMark().frame(width: 34*u, height: 34*u).offset(x: 37*u, y: 24*u)
            Text("AI 双语字幕").font(.system(size: 27*u, weight: .medium))
                .frame(height: 51*u).offset(x: 83*u, y: 16*u)
            HStack(spacing: 15*u) {
                Spacer(minLength: 0)
                Text(profile.provider.label + "    ·    " + profile.studioStatus)
                    .foregroundStyle(profile.configured ? Color.seaGlass : Color.secondaryText)
                Text("当前账号   " + model.account)
            }
            .font(.system(size: 14*u)).lineLimit(1)
            .frame(width: 527*u, height: 35*u).offset(x: 397*u, y: 23*u)
            HStack(spacing: 2*u) {
                tab("翻译服务", style: false, u: u)
                tab("字幕样式", style: true, u: u)
            }
            .frame(width: 358*u, height: 46*u)
            .background(Color(rgb: 0x111F2C), in: RoundedRectangle(cornerRadius: 12*u))
            .overlay(RoundedRectangle(cornerRadius: 12*u).strokeBorder(Color.edge, lineWidth: u))
            .offset(x: 36*u, y: 81*u)
            VStack(spacing: 4*u) {
                ForEach(fields) { row($0, u: u) }
            }.offset(x: 36*u, y: 137*u)
            HStack(spacing: (editor.stylePage ? 8 : 11)*u) {
                Button(action: editor.save) {
                    Text("保存并返回").frame(width: (editor.stylePage ? 146 : 218)*u, height: 46*u)
                }.verbaButton(.primary, unit: u).focused($focus, equals: .save)
                if editor.stylePage {
                    Button { editor.prompt = .reset } label: {
                        Text("默认样式").frame(width: 104*u, height: 46*u)
                    }.verbaButton(unit: u).focused($focus, equals: .reset)
                }
                Button(action: editor.back) {
                    Text("取消").frame(width: (editor.stylePage ? 92 : 129)*u, height: 46*u)
                }.verbaButton(unit: u).focused($focus, equals: .exit)
            }.offset(x: 36*u, y: 456*u)
            StudioPreview(draft: profile, editingStyle: editor.stylePage)
                .frame(width: 496*u, height: 279*u).offset(x: 428*u, y: 82*u)
            explanation(u).offset(x: 430*u, y: 376*u)
        }
        .frame(width: 960*u, height: 540*u, alignment: .topLeading)
    }

    private func tab(_ label: String, style: Bool, u: CGFloat) -> some View {
        Button {
            editor.stylePage = style
            focus = .row(style ? .targetColor : .provider)
        } label: { Text(label).frame(width: 174*u, height: 38*u) }
            .verbaButton(.tab, selected: editor.stylePage == style, unit: u)
            .focused($focus, equals: .tab(style))
            .onChange(of: focus) { _, value in
                if value == .tab(style) { editor.stylePage = style }
            }
    }

    private func row(_ field: StudioField, u: CGFloat) -> some View {
        let toggle = field == .avoidControls || field == .review
        let step = !field.choices.isEmpty && !toggle
        let focused = focus == .row(field)
        return Button {
            if toggle { field.choose(1 - field.index(profile), in: &editor.draft) }
            else { editor.edit(field) }
        } label: {
            HStack(spacing: 6*u) {
                Text(field.rawValue).foregroundStyle(focused ? Color.snow : Color(rgb: 0xE3EBF3))
                Spacer(minLength: 10*u)
                if step { arrow("chevron.left", focused: focused, u: u) }
                if field.isColor {
                    Circle().fill(CaptionPalette.colors[field.index(profile)]).frame(width: 15*u, height: 15*u)
                }
                Text(field.value(profile)).font(.system(size: 15*u))
                    .foregroundStyle(focused ? Color.seaGlass : Color.secondaryText)
                    .truncationMode(.middle)
                if toggle {
                    Toggle(field.rawValue, isOn: .constant(field.index(profile) == 1))
                        .labelsHidden().allowsHitTesting(false).focusable(false).accessibilityHidden(true)
                } else { arrow("chevron.right", focused: focused, u: u) }
            }
            .padding(.horizontal, 15*u).frame(width: 358*u, height: (editor.stylePage ? 39 : 45)*u)
        }
        .verbaButton(.row, unit: u)
        .focused($focus, equals: .row(field))
        .accessibilityLabel(field.rawValue + "，" + field.value(profile))
        .onMoveCommand { command in
            guard let i = fields.firstIndex(of: field) else { return }
            switch command {
            case .left, .right: field.adjust(command == .left ? -1 : 1, in: &editor.draft)
            case .up: focus = i == 0 ? .tab(editor.stylePage) : .row(fields[i - 1])
            case .down: focus = i + 1 < fields.count ? .row(fields[i + 1]) : .save
            default: break
            }
        }
    }

    private func arrow(_ name: String, focused: Bool, u: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: 12*u))
            .foregroundStyle(focused ? Color.seaGlass : Color(rgb: 0x667D91))
    }

    private var help: (String, String, Bool) {
        switch focus {
        case .row(let field):
            let title = field == .provider ? profile.provider.label : field.rawValue
            return (title, field.help(profile), !field.choices.isEmpty)
        case .save:
            return ("保存到当前账号", "此电视会记住你为每个服务配置的密钥和模型。开启后，英文字幕将发往所选的翻译服务，可能产生费用。", false)
        case .reset: return ("恢复默认样式", "还原字幕颜色、字号、位置和背景。翻译服务不受影响。", false)
        case .exit: return ("取消并返回", "若有未保存修改，将询问是否保存或放弃。", false)
        default:
            return editor.stylePage
                ? ("字幕样式", "分别调整两行字幕的颜色和字号。右侧画面会随设置实时变化。", true)
                : ("翻译服务", "分别保存百炼与 Gemini 的密钥和模型，切换服务时无需重新输入。", true)
        }
    }

    private func explanation(_ u: CGFloat) -> some View {
        let info = help
        return VStack(alignment: .leading, spacing: 5*u) {
            Text(info.0).font(.system(size: 18*u, weight: .medium)).lineLimit(1).frame(height: 29*u)
            Text(info.1).font(.system(size: 14*u)).lineSpacing(3*u).foregroundStyle(Color.secondaryText)
                .frame(height: 60*u, alignment: .topLeading).lineLimit(3)
            Text((focus == .row(.avoidControls) || focus == .row(.review) ? "确定  切换开关" :
                info.2 ? "←  →  调整      确定  展开选项" : "↑  ↓  移动      确定  打开") + "      返回  退出      播放键  全屏预览")
                .foregroundStyle(Color.quiet).font(.system(size: 13*u)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(width: 492*u, alignment: .leading)
    }
}


/// The preview is already edge-to-edge. Focus must not crop its artwork or subtitles.
private struct NoZoomPreview: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
