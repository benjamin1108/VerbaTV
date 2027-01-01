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
                Section("排序与范围") {
                    picker(.sort)
                    picker(.kind)
                    picker(.date)
                    picker(.length).disabled(!draft.filtersVideo)
                }

                Section {
                    ForEach(SearchFilters.Feature.allCases) { tag in
                        Toggle(
                            tag.rawValue,
                            isOn: Binding(
                                get: { draft.features.contains(tag) },
                                set: { value in
                                    if draft.features.contains(tag) != value { draft.toggle(tag) }
                                }
                            )
                        )
                        .disabled(!draft.filtersVideo)
                    }
                } header: {
                    Text("画质与视频特征")
                } footer: {
                    if !draft.filtersVideo {
                        Text("仅在搜索类型为「视频」或「全部」时可按时长与画质特征筛选。")
                    }
                }

                Section {
                    Button("重置筛选", role: .destructive) {
                        draft = SearchFilters()
                    }
                    .disabled(!draft.active)
                }
            }
            .navigationTitle("搜索筛选")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(Color.mobileCanvas)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        browse.apply(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(.mobileAccent)
    }

    private func picker(_ field: SearchFilters.Field) -> some View {
        Picker(field.rawValue, selection: $draft[field]) {
            ForEach(field.labels.indices, id: \.self) { i in
                Text(field.labels[i]).tag(i)
            }
        }
    }
}
