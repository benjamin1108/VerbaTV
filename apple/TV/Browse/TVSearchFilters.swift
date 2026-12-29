import SwiftUI

struct TVSearchFilters: View {
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var nav: TVNavigation
    @State private var draft: SearchFilters

    init(_ filters: SearchFilters) {
        _draft = State(initialValue: filters)
    }

    var body: some View {
        TVSheet(title: "搜索筛选", width: 1520, close: nav.pop) {
            VStack(spacing: 18) {
                row(.date)
                row(.length).disabled(!draft.filtersVideo)
                row(.kind)
                HStack(spacing: 12) {
                    title("视频特征")
                    ForEach(SearchFilters.Feature.allCases) { feature in
                        option(feature.rawValue, selected: draft.features.contains(feature)) { draft.toggle(feature) }
                    }
                }.focusSection().disabled(!draft.filtersVideo)
                row(.sort)
                HStack(spacing: 20) {
                    Text(draft.filtersVideo ? "可同时选择多项视频特征。" : "频道与播放列表不支持时长或视频特征。")
                        .font(.system(size: 27)).foregroundStyle(Color.secondaryText)
                    Spacer()
                    Button { draft = SearchFilters() } label: { Text("重置").frame(width: 190, height: 84) }
                        .verbaButton(.secondary)
                    Button {
                        browse.apply(draft)
                        nav.pop()
                    } label: { Text("应用").frame(width: 238, height: 84) }.verbaButton(.primary)
                }.padding(.top, 22)
            }.padding(.top, 14)
        }
    }

    private func title(_ label: String) -> some View {
        Text(label).font(.system(size: 30)).frame(width: 176, alignment: .leading)
    }

    private func row(_ field: SearchFilters.Field) -> some View {
        HStack(spacing: 12) {
            title(field.rawValue)
            ForEach(field.labels.indices, id: \.self) { i in
                option(field.labels[i], selected: draft[field] == i) { draft[field] = i }
            }
        }.focusSection()
    }

    private func option(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if selected { Image(systemName: "checkmark").font(.system(size: 22, weight: .bold)) }
                Text(label).font(.system(size: 29, weight: .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 74)
        }.verbaButton(.tab, selected: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
