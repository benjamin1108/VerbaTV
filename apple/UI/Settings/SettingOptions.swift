import SwiftUI

enum SettingOptions {
    static let speeds: [Double] = [0.25,0.5,0.75,1,1.1,1.25,1.5,1.75,2]
    static let quality = [0,2160,1440,1080,720,480,360,240,144]
    static let connections = Array(0...8)
    static func concurrency(_ value: Int) -> String {
        value == 0 ? "自动" : value == 1 ? "单路" : "最多 \(value) 路"
    }
    static let seek = [5,10,15,20,30,60]
    static let seconds = [3,5,8,10,15,30]
    static let languages = ["zh-CN","zh-TW","en","ja","ko","fr","de","es","it","pt","ru","hi","ar"]
    static let regions = ["US","CN","HK","TW","SG","JP","KR","GB","CA","AU","DE","FR","ES","IN","BR"]
    static let locale = Locale(identifier: "zh-Hans")
    static func language(_ code: String) -> String { locale.localizedString(forIdentifier: code) ?? code }
    static func country(_ code: String) -> String { locale.localizedString(forRegionCode: code) ?? code }
    static func speed(_ value: Double) -> String { String(format: "%g×", value) }
    static func resolution(_ value: Int) -> String { value == 0 ? "自动" : "\(value)p" }
    static var version: String {
        let keys = Bundle.main.infoDictionary
        return (keys?["CFBundleShortVersionString"] as? String ?? "") + " (" + (keys?["CFBundleVersion"] as? String ?? "") + ")"
    }
}

struct ChoiceMenu: Identifiable {
    let id = UUID()
    let title: String
    let items: [String]
    let selected: Int?
    let onSelect: (Int) -> Void
}
