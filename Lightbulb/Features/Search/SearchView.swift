import SwiftUI

struct SearchView: View {
    @Environment(LightbulbStore.self) private var store
    @State private var query = ""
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
                let results = store.searchResults(for: query, includeArchived: true)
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

    @ViewBuilder
    private var emptySearchState: some View {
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
            onOpenItem(item)
        } label: {
            LightbulbCard(item: item, compact: true)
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
}
