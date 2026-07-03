import SwiftUI

struct SearchView: View {
    @Environment(LightbulbStore.self) private var store
    @AppStorage("lightbulb.recentSearches") private var recentSearchesRaw = ""
    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var undoArchivedItem: LightbulbItem?
    @FocusState private var isSearchFocused: Bool
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onOpenCircuit: (LightbulbCircuit) -> Void = { _ in }
    var onSettings: () -> Void = {}

    var body: some View {
        List {
            Section {
                searchControls
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptySearchState
            } else {
                let circuitResults = store.circuitSearchResults(matching: query, limit: 5)
                if !circuitResults.isEmpty {
                    Section("Circuits") {
                        ForEach(circuitResults) { circuit in
                            Button {
                                rememberSearch(query)
                                onOpenCircuit(circuit)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: circuit.symbolName)
                                        .foregroundStyle(Color(lightbulbCircuitColorName: circuit.colorName))
                                        .frame(width: 30, height: 30)
                                        .background(Color(lightbulbCircuitColorName: circuit.colorName).opacity(0.12), in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(circuit.name)
                                            .font(.subheadline.weight(.semibold))
                                        Text("\(circuit.usageCount) bulb\(circuit.usageCount == 1 ? "" : "s")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(10)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        }
                    }
                }

                let results = scopedResults
                Section(results.isEmpty ? "No Matches" : "\(results.count) Matches") {
                    ForEach(results) { item in
                        resultRow(item)
                    }
                }
            }
        }
        .listStyle(.plain)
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
        .overlay(alignment: .bottom) {
            if let undoArchivedItem {
                ArchiveUndoBanner(
                    title: undoArchivedItem.displayTitle,
                    actionTitle: "Undo",
                    onAction: {
                        store.restore(undoArchivedItem)
                    },
                    onDismiss: {
                        self.undoArchivedItem = nil
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("I remember something about...", text: $query)
                    .textInputAutocapitalization(.never)
                    .lightbulbTextInputSafety()
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        rememberSearch(query)
                        isSearchFocused = false
                    }
                    .accessibilityIdentifier("search-field")
            }
            scopeChips
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var scopeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { value in
                    Button {
                        scope = value
                    } label: {
                        Label(value.label, systemImage: value.symbol)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .foregroundStyle(scope == value ? .white : .secondary)
                            .background(scope == value ? AnyShapeStyle(Color.orange.gradient) : AnyShapeStyle(.regularMaterial), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var emptySearchState: some View {
        if !recentSearches.isEmpty {
            Section("Recent Searches") {
                ForEach(recentSearches, id: \.self) { value in
                    Button {
                        query = value
                        rememberSearch(value)
                    } label: {
                        Label(value, systemImage: "clock.arrow.circlepath")
                    }
                }
            }
        }

        if !usefulCircuits.isEmpty {
            Section("Active Circuits") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(usefulCircuits) { circuit in
                            Button {
                                onOpenCircuit(circuit)
                            } label: {
                                Label(circuit.name, systemImage: circuit.symbolName)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(.regularMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }

        Section("Active") {
            ForEach(store.activeFeedItems(limit: 8)) { item in
                resultRow(item)
            }
        }
    }

    private func resultRow(_ item: LightbulbItem) -> some View {
        Button {
            rememberSearch(query)
            onOpenItem(item)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                LightbulbCard(item: item, compact: true)
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let context = store.searchMatchContext(query: query, item: item)
                    if !context.snippet.isEmpty {
                        HStack(spacing: 6) {
                            if context.isSemanticOnly {
                                Text("similar idea")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .background(.thinMaterial, in: Capsule())
                            }
                            highlightedSnippet(context)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if item.isArchived {
                Button {
                    store.restore(item)
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
                .tint(.green)
            } else {
                Button {
                    store.togglePinned(item)
                } label: {
                    Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin.fill")
                }
                .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: !item.isArchived) {
            if item.isArchived {
                Button(role: .destructive) {
                    store.permanentlyDelete(item)
                } label: {
                    Label("Delete Forever", systemImage: "trash")
                }
            } else {
                Button {
                    undoArchivedItem = item
                    store.archive(item)
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
                .tint(.blue)
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var usefulCircuits: [LightbulbCircuit] {
        Array(store.visibleCircuits.prefix(8))
    }

    private var scopedResults: [LightbulbItem] {
        store.searchResults(for: query, includeArchived: true)
            .filter { scope.includes($0, store: store) }
    }

    private var recentSearches: [String] {
        recentSearchesRaw
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private func rememberSearch(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 1 else { return }
        var values = recentSearches.filter { !$0.localizedCaseInsensitiveCompare(trimmed).isSame }
        values.insert(trimmed, at: 0)
        recentSearchesRaw = values.prefix(5).joined(separator: "\n")
    }

    private func highlightedSnippet(_ context: SearchMatchContext) -> Text {
        guard let term = context.matchedTerms.first(where: { !$0.isEmpty }) else {
            return Text(context.snippet)
        }
        var attributed = AttributedString(context.snippet)
        if let range = attributed.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return Text(attributed)
    }
}

private enum SearchScope: String, CaseIterable, Identifiable {
    case all
    case bulbs
    case lists
    case links
    case attachments
    case archived

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "All"
        case .bulbs: "Bulbs"
        case .lists: "Lists"
        case .links: "Links"
        case .attachments: "Attachments"
        case .archived: "Archived"
        }
    }

    var symbol: String {
        switch self {
        case .all: "line.3.horizontal.decrease.circle"
        case .bulbs: "lightbulb"
        case .lists: "checklist"
        case .links: "link"
        case .attachments: "paperclip"
        case .archived: "archivebox"
        }
    }

    func includes(_ item: LightbulbItem, store: LightbulbStore) -> Bool {
        switch self {
        case .all:
            true
        case .bulbs:
            !item.isArchived
        case .lists:
            store.circuits(for: item).contains { $0.kind == .list }
        case .links:
            item.linkURL != nil || item.sourceURL != nil
        case .attachments:
            item.hasAttachment
        case .archived:
            item.isArchived
        }
    }
}

private extension ComparisonResult {
    var isSame: Bool { self == .orderedSame }
}
