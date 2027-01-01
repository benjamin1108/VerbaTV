import CryptoKit
import Foundation

struct VerbaError: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

struct Clip: Identifiable, Hashable, Codable {
    let id: String
    var title: String
    var channel = ""
    var thumbnail: URL?
    var detail = ""
    var channelID = ""
    var duration = ""
    var isLive = false
    var playlist = ""
    var originalTitle: String?
    var originalThumbnail: URL?
}

struct Shelf: Identifiable {
    let id: String
    var title: String
    var items: [Clip]
    var next: FeedCursor?
}

struct Chapter: Identifiable, Hashable {
    let title: String
    let time: Double
    var id: Double { time }
}

enum BackgroundPlaybackMode: String, Codable, CaseIterable {
    case pip
    case audio
    case off

    var label: String {
        switch self {
        case .pip: return "画中画与后台音频"
        case .audio: return "仅后台音频"
        case .off: return "关闭"
        }
    }

    var shortLabel: String {
        switch self {
        case .pip: return "画中画"
        case .audio: return "仅后台音频"
        case .off: return "关闭"
        }
    }
}

struct Preferences: Codable, Equatable {
    var autoplay = true
    var rememberPosition = true
    var rememberShort = true
    var autoUpdate = true
    var speed = 1.0
    var quality = 0
    // Optional storage keeps profiles from versions without this setting decodable.
    var videoConnections: Int?
    var videoConcurrency: Int {
        get { min(8, max(0, videoConnections ?? 0)) }
        set { videoConnections = min(8, max(0, newValue)) }
    }
    private var mobileBackgroundMode: BackgroundPlaybackMode?
    var backgroundPlayback: BackgroundPlaybackMode {
        get { mobileBackgroundMode ?? .pip }
        set { mobileBackgroundMode = newValue == .pip ? nil : newValue }
    }
    private var mobileFullscreenFill: Bool?
    var fullscreenFill: Bool {
        get { mobileFullscreenFill ?? false }
        set { mobileFullscreenFill = newValue ? true : nil }
    }
    var language = "zh-CN"
    var region = "US"
    var sponsorSkip = false
    var deArrow = false
    var seekStep = 10
    var loop = false
}

struct Account: Identifiable, Codable, Equatable {
    let id: String
    let name: String
}

struct LoginCode {
    let url: URL
    let complete: URL?
    let code: String

    init?(_ reply: JSON) {
        func official(_ value: String) -> URL? {
            guard let url = URL(string: value), url.scheme == "https", let host = url.host,
                  url.user == nil, url.password == nil, url.port == nil,
                  host == "google.com" || host.hasSuffix(".google.com") || host == "youtube.com"
                  || host.hasSuffix(".youtube.com") else { return nil }
            return url
        }
        guard let base = official(reply.str("verification_url")) ?? official(reply.str("verification_uri")),
              !reply.str("user_code").isEmpty, !reply.str("device_code").isEmpty else { return nil }
        url = base
        complete = official(reply.str("verification_uri_complete")) ?? official(reply.str("verification_url_complete"))
        code = reply.str("user_code")
    }
}

enum Provider: String, Codable, CaseIterable {
    case beijing, singapore, gemini
    var label: String {
        switch self {
        case .beijing: return "百炼 · 北京"
        case .singapore: return "百炼 · 新加坡"
        case .gemini: return "Gemini"
        }
    }
    var base: String {
        switch self {
        case .beijing: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .singapore: return "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        }
    }
}

enum CaptionMode: String, Codable, CaseIterable {
    case bilingual, translation, off
    var label: String {
        switch self {
        case .bilingual: return "双语"
        case .translation: return "仅译文"
        case .off: return "关闭翻译"
        }
    }
}

struct CaptionStyle: Codable, Equatable {
    var targetColor = 0
    var sourceColor = 1
    var targetSize = 2
    var sourceSize = 2
    var placement = 0
    var transparency = 60
    // 旧账号没有此字段，沿用自动避让。
    private var controlsAvoidance: Bool?
    var avoidControls: Bool {
        get { controlsAvoidance ?? true }
        set { controlsAvoidance = newValue ? nil : false }
    }
}

struct Profile: Codable, Equatable {
    struct Slot: Codable, Equatable {
        var key = ""
        var model = ""
    }

    var owner = "guest"
    var provider = Provider.beijing
    var mode = CaptionMode.bilingual
    var language = "简体中文"
    var style = CaptionStyle()
    // Older profiles lack this key. Preserve their provider slots without enabling extra calls.
    private var globalReview: Bool?
    var reviewEnabled: Bool {
        get { globalReview ?? false }
        set { globalReview = newValue ? true : nil }
    }
    private var slots = [Provider: Slot]()
    var key: String {
        get { slots[provider]?.key ?? "" }
        set {
            let value = newValue.trimmed
            if value.isEmpty { slots[provider] = nil } else { slots[provider, default: Slot()].key = value }
        }
    }
    var model: String {
        get { slots[provider]?.model ?? "" }
        set { slots[provider, default: Slot()].model = newValue.trimmed }
    }
    var configured: Bool { mode != .off && !key.isEmpty && !model.isEmpty }
    init(owner: String = "guest") { self.owner = owner }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var digest: String {
        SHA256.hash(data: Data(utf8)).map { String(format: "%02x", $0) }.joined()
    }
    func replacingPattern(_ pattern: String, _ replacement: String = "") -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
    func matchesPattern(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
    func simplified(_ language: String) -> String {
        guard ["zh-CN", "zh-Hans", "zh-SG"].contains(language), matchesPattern(#"\p{Han}"#),
            !matchesPattern(#"[\u3040-\u30ff\uac00-\ud7a3]"#)
        else { return self }
        return applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? self
    }
}

typealias JSON = [String: Any]
extension Dictionary where Key == String, Value == Any {
    func object(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
    func str(_ key: String) -> String { self[key] as? String ?? "" }
    func num(_ key: String) -> Int { self[key] as? Int ?? Int(str(key)) ?? 0 }
    func rows(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
    func path(_ keys: String...) -> JSON { keys.reduce(self) { $0.object($1) } }
    var plain: String {
        if let s = self["simpleText"] as? String ?? self["content"] as? String { return s }
        return rows("runs").map { $0.str("text") }.joined()
    }
    func data() throws -> Data {
        try JSONSerialization.data(withJSONObject: self, options: [.withoutEscapingSlashes])
    }
}

extension Data {
    var json: JSON { (try? JSONSerialization.jsonObject(with: self)) as? JSON ?? [:] }
    var string: String { String(decoding: self, as: UTF8.self) }
}
