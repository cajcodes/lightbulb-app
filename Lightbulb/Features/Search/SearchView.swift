import SwiftUI

struct SearchView: View {
    @Environment(LightbulbStore.self) private var store
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onOpenRouteMap: (LightbulbTag) -> Void = { _ in }
    var onSettings: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                searchControls

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emptySearchState
                } else {
                    let results = store.filteredItems(for: query, meaning: true)
                    Text(results.isEmpty ? "No Matches" : "\(results.count) Matches")
                        .font(.headline)

                    ForEach(results) { item in
                        Button {
                            onOpenItem(item)
                        } label: {
                            LightbulbCard(item: item, compact: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(18)
            .padding(.bottom, 96)
        }
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onChanged { _ in
                    isSearchFocused = false
                }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            isSearchFocused = false
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Search")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    onSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settings-button")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    isSearchFocused = false
                }
            }
        }
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("I remember something about...", text: $query)
                    .textInputAutocapitalization(.never)
                    .lightbulbTextInputSafety()
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        isSearchFocused = false
                    }
                    .accessibilityIdentifier("search-field")
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        }
    }

    private var emptySearchState: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !usefulTags.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Useful Routes")
                        .font(.headline)
                    FlowLayout(spacing: 8) {
                        ForEach(usefulTags) { tag in
                            Button {
                                onOpenRouteMap(tag)
                            } label: {
                                Label(tag.name, systemImage: tag.isFavorite ? "star.fill" : tag.type.symbol)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(.regularMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Recent")
                    .font(.headline)
                ForEach(store.activeItems.prefix(6)) { item in
                    Button {
                        onOpenItem(item)
                    } label: {
                        LightbulbCard(item: item, compact: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var usefulTags: [LightbulbTag] {
        Array(
            store.tags
                .filter { !$0.isArchived && $0.usageCount > 0 }
                .sorted { lhs, rhs in
                    if lhs.isFavorite != rhs.isFavorite {
                        return lhs.isFavorite
                    }
                    if lhs.usageCount != rhs.usageCount {
                        return lhs.usageCount > rhs.usageCount
                    }
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
                .prefix(8)
        )
    }
}
