import SwiftUI

struct MobileSearchFilters: View {
    @EnvironmentObject private var browse: BrowseState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SearchFilters

    init(_ filters: SearchFilters) {
        _draft = State(initialValue: filters)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    picker(.date)
                    picker(.length).disabled(!draft.filtersVideo)
                    picker(.kind)
                }
                Section {
                    ForEach(SearchFilters.Feature.allCases) { tag in
                        Toggle(tag.rawValue, isOn: Binding(get: { draft.features.contains(tag) }, set: { value in
                            if draft.features.contains(tag) != value { draft.toggle(tag) }
                        })).disabled(!draft.filtersVideo)
                    }
                } header: {
                    Text("视频特征")
                } footer: {
                    if !draft.filtersVideo { Text("频道与播放列表不支持时长或视频特征。") }
                }
                Section { picker(.sort) }
                Button("重置筛选") { draft = SearchFilters() }.disabled(!draft.active)
            }
            .navigationTitle("搜索筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { browse.apply(draft); dismiss() }
                }
            }
        }
    }

    private func picker(_ field: SearchFilters.Field) -> some View {
        Picker(field.rawValue, selection: $draft[field]) {
            ForEach(field.labels.indices, id: \.self) { i in Text(field.labels[i]).tag(i) }
        }
    }
}
