import Foundation

/// SearchPresenter allows one value in each row and a set of features.
/// Values below follow MediaServiceCore's SearchFilterHelper, including the
/// non-numeric ordering of the "4–20 minutes" and "most viewed" wire values.
struct SearchFilters: Equatable {
    enum Field: String, CaseIterable, Identifiable {
        case date = "上传时间", length = "时长", kind = "类型", sort = "排序"
        var id: String { rawValue }
        var labels: [String] {
            switch self {
            case .date: return ["不限", "一小时内", "今天", "本周", "本月", "今年"]
            case .length: return ["不限", "4 分钟以内", "4 至 20 分钟", "20 分钟以上"]
            case .kind: return ["全部", "视频", "频道", "播放列表", "电影"]
            case .sort: return ["相关程度", "上传时间", "观看次数", "评分"]
            }
        }
    }

    enum Feature: String, CaseIterable, Identifiable {
        case live = "直播", ultraHD = "4K", hdr = "HDR"
        var id: String { rawValue }
    }

    private var values = [Field: Int]()
    private(set) var features = Set<Feature>()
    var filtersVideo: Bool { self[.kind] == 0 || self[.kind] == 1 || self[.kind] == 4 }
    var active: Bool { !values.isEmpty || !features.isEmpty }

    subscript(field: Field) -> Int {
        get { values[field] ?? 0 }
        set {
            guard field.labels.indices.contains(newValue) else { return }
            values[field] = newValue == 0 ? nil : newValue
            if !filtersVideo {
                values[.length] = nil
                features.removeAll()
            }
        }
    }

    mutating func toggle(_ feature: Feature) {
        guard filtersVideo else { return }
        if !features.insert(feature).inserted { features.remove(feature) }
    }

    var summary: String {
        let rows = Field.allCases.compactMap { row in values[row].map { row.labels[$0] } }
        let tags = Feature.allCases.filter(features.contains).map(\.rawValue)
        return (rows + tags).joined(separator: " · ")
    }

    /// YouTube's search params consist of a sort value and a length-delimited
    /// filter message. All supported fields fit in one byte except the HDR tag.
    var params: String? {
        guard active else { return nil }
        let order: UInt8 = [0, 2, 3, 1][self[.sort]]
        let duration: UInt8 = [0, 1, 3, 2][self[.length]]
        let date = UInt8(self[.date])
        var kind = UInt8(self[.kind])
        if kind == 0, date != 0 || duration != 0 || order == 3 || order == 1 { kind = 1 }
        var filters = [UInt8]()
        if date != 0 { filters += [8, date] }
        if kind != 0 { filters += [16, kind] }
        if duration != 0 { filters += [24, duration] }
        if features.contains(.live) { filters += [64, 1] }
        if features.contains(.ultraHD) { filters += [112, 1] }
        if features.contains(.hdr) { filters += [200, 1, 1] }
        var wire: [UInt8] = order == 0 ? [] : [8, order]
        if !filters.isEmpty { wire += [18, UInt8(filters.count)] + filters }
        return Data(wire).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    }
}
