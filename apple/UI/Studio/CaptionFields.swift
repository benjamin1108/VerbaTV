import SwiftUI

enum CaptionPalette {
    static let labels = ["琥珀橙", "雪白", "明黄", "薄荷青", "天蓝", "珊瑚红", "浅紫", "青柠"]
    static let colors: [Color] = [0xFFB21C, 0xFFFFFF, 0xFFE562, 0x5DE8D0, 0x89CEFF, 0xFF947A, 0xD4B2FF, 0xCCF88A].map { Color(rgb: $0) }
    static let sizes = ["小", "较小", "标准", "较大", "大"]
    static let placements = ["底部", "底部偏上", "下三分之一", "居中", "顶部"]
    static let languages = ["简体中文", "繁體中文", "English", "日本語", "한국어", "Français", "Deutsch", "Español"]
    static let source = "At dusk, the lighthouse comes alive"
    static let examples = ["暮色降临，灯塔亮了", "暮色降臨，燈塔亮了", source, "夕暮れに灯台が輝き始める",
                           "해 질 녘, 등대가 빛나기 시작한다", "Au crépuscule, le phare s’allume",
                           "In der Dämmerung leuchtet der Leuchtturm", "Al anochecer, se enciende el faro"]
    static let targetSizes: [CGFloat] = [21, 24, 27, 31, 36]
    static let sourceSizes: [CGFloat] = [13, 15, 17, 20, 23]
    static let margins: [CGFloat] = [34, 61, 104, 0, 40]
}

enum StudioField: String, CaseIterable, Identifiable {
    case provider = "服务商", key = "API 密钥", model = "翻译模型", mode = "显示方式", language = "译文语言", review = "全局精校"
    case targetColor = "译文颜色", sourceColor = "原文颜色", targetSize = "译文字号", sourceSize = "原文字号"
    case placement = "字幕位置", avoidControls = "避让播放控件", transparency = "背景透明度"
    var id: String { rawValue }
    static let service: [StudioField] = [.provider, .key, .model, .mode, .language, .review]
    static let style: [StudioField] = [.targetColor, .sourceColor, .targetSize, .sourceSize, .placement, .avoidControls, .transparency]
    var isColor: Bool { self == .targetColor || self == .sourceColor }

    var choices: [String] {
        switch self {
        case .provider: return Provider.allCases.map(\.label)
        case .mode: return ["双语字幕", "仅显示译文", "关闭翻译"]
        case .language: return CaptionPalette.languages
        case .targetColor, .sourceColor: return CaptionPalette.labels
        case .targetSize, .sourceSize: return CaptionPalette.sizes
        case .placement: return CaptionPalette.placements
        case .avoidControls, .review: return ["关", "开"]
        case .transparency: return (0...10).map { "\($0 * 10)%" }
        case .model, .key: return []
        }
    }

    func index(_ profile: Profile) -> Int {
        let candidate: Int
        switch self {
        case .provider: candidate = Provider.allCases.firstIndex(of: profile.provider) ?? 0
        case .mode: candidate = CaptionMode.allCases.firstIndex(of: profile.mode) ?? 0
        case .language: candidate = CaptionPalette.languages.firstIndex(of: profile.language) ?? 0
        case .targetColor: candidate = profile.style.targetColor
        case .sourceColor: candidate = profile.style.sourceColor
        case .targetSize: candidate = profile.style.targetSize
        case .sourceSize: candidate = profile.style.sourceSize
        case .placement: candidate = profile.style.placement
        case .review: candidate = profile.reviewEnabled ? 1 : 0
        case .avoidControls: candidate = profile.style.avoidControls ? 1 : 0
        case .transparency: candidate = profile.style.transparency / 10
        case .model, .key: return 0
        }
        return choices.indices.contains(candidate) ? candidate : 0
    }

    func value(_ profile: Profile) -> String {
        switch self {
        case .key: return profile.key.isEmpty ? "输入密钥" : "••••••••"
        case .model: return profile.model.isEmpty ? "获取模型" : profile.model
        default: return choices[index(profile)]
        }
    }

    func choose(_ i: Int, in profile: inout Profile) {
        guard choices.indices.contains(i) else { return }
        switch self {
        case .provider: profile.provider = Provider.allCases[i]
        case .mode: profile.mode = CaptionMode.allCases[i]
        case .language: profile.language = CaptionPalette.languages[i]
        case .targetColor: profile.style.targetColor = i
        case .sourceColor: profile.style.sourceColor = i
        case .targetSize: profile.style.targetSize = i
        case .sourceSize: profile.style.sourceSize = i
        case .placement: profile.style.placement = i
        case .review: profile.reviewEnabled = i == 1
        case .avoidControls: profile.style.avoidControls = i == 1
        case .transparency: profile.style.transparency = 10 * i
        case .model, .key: break
        }
    }

    func adjust(_ offset: Int, in profile: inout Profile) {
        let count = choices.count
        guard count > 0 else { return }
        let step = index(profile) + offset
        let clamp = [.review, .targetSize, .sourceSize, .placement, .avoidControls, .transparency].contains(self)
        choose(clamp ? min(count - 1, max(0, step)) : (step + count) % count, in: &profile)
    }

    func help(_ profile: Profile) -> String {
        if (self == .sourceColor || self == .sourceSize) && profile.mode == .translation {
            return "当前仅显示译文。切换到双语字幕后，可看到英文原文的变化。"
        }
        switch self {
        case .provider:
            return profile.provider == .gemini
                ? "使用 Gemini API 密钥获取可用模型。开启后会发送字幕文本，费用由 Google 计算。"
                : "请选择与密钥对应的服务地域。北京与新加坡分别保存密钥，开启后会发送字幕文本，可能产生费用。"
        case .key: return "密钥在本机按账号加密保存。切换账号或服务时，不会把密钥交给另一家服务商。"
        case .model: return "每次打开都会从服务商重新获取可用模型。请选择可输出文本的对话模型。"
        case .mode: return "双语字幕将译文放在上方，英文原文放在下方。关闭翻译后使用播放器原有的字幕设置。"
        case .language: return "优先翻译人工英文字幕，其次使用自动英文字幕。未提供英文字幕的视频无法翻译。"
        case .targetColor, .sourceColor: return "选择颜色后，预览会立即更新。明亮画面下建议保留一些深色背景。"
        case .targetSize, .sourceSize: return "译文和原文的字号可单独调节。默认译文更大，方便阅读。"
        case .placement: return "选择字幕在画面中的位置。"
        case .review: return "默认只显示初翻。开启后，模型会参考全片英文分批精校，额外消耗用量。精校期间照常显示初翻。"
        case .avoidControls: return "开启时字幕自动让开播放控件。关闭后，暂停或打开控制栏时字幕保持原位。"
        case .transparency: return "数值越大，字幕背景越透明。调到 100% 时只保留文字和阴影。"
        }
    }
}

extension Profile {
    var studioStatus: String {
        if mode == .off { return "翻译已关闭" }
        if key.isEmpty { return "待设置密钥" }
        if model.isEmpty { return "待选择模型" }
        return "已配置"
    }
}
