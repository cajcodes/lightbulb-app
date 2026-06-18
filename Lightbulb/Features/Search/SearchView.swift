import SwiftUI

struct SearchView: View {
    @Environment(LightbulbStore.self) private var store
    @State private var query = ""
    @State private var useMeaningSearch = true
    var onOpenItem: (LightbulbItem) -> Void = { _ in }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                searchControls

                let results = store.filteredItems(for: query, meaning: useMeaningSearch)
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
            .padding(18)
            .padding(.bottom, 96)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Search")
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("I remember something about...", text: $query)
                    .textInputAutocapitalization(.never)
                    .lightbulbTextInputSafety()
                    .accessibilityIdentifier("search-field")
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Toggle(isOn: $useMeaningSearch) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Meaning Search")
                        .font(.subheadline.weight(.semibold))
                    Text("Uses local semantic fallback when Foundation Models is unavailable.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .padding(14)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}
