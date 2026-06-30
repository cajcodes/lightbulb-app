import SwiftUI

struct SettingsView: View {
    @Environment(LightbulbStore.self) private var store
    let onOpenItem: (LightbulbItem) -> Void
    let onOpenCircuit: (LightbulbCircuit) -> Void
    @State private var isConfirmingScaleLibrary = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ArchiveBrowserView(onOpenItem: onOpenItem)
                } label: {
                    SettingsRow(
                        title: "Archive",
                        subtitle: "\(store.archivedItems.count) archived or completed",
                        symbol: "archivebox"
                    )
                }

                NavigationLink {
                    TagsView(
                        onOpenItem: onOpenItem,
                        onOpenCircuit: onOpenCircuit,
                        showsSettingsButton: false
                    )
                    .navigationTitle("Facets")
                } label: {
                    SettingsRow(
                        title: "Facets",
                        subtitle: "Entities, topics, rename, merge, and cleanup",
                        symbol: "tag"
                    )
                }

                NavigationLink {
                    AIStatusView()
                        .navigationTitle("AI Status")
                } label: {
                    SettingsRow(
                        title: "AI Status",
                        subtitle: "Foundation Models and local fallback",
                        symbol: "sparkles"
                    )
                }
            }

            Section {
                HStack {
                    SettingsRow(
                        title: "Library",
                        subtitle: store.storageSummary,
                        symbol: "internaldrive"
                    )
                    Spacer()
                }

                Button(role: .destructive) {
                    isConfirmingScaleLibrary = true
                } label: {
                    Label("Generate 10,000 Test Bulbs", systemImage: "speedometer")
                }
                .accessibilityIdentifier("generate-scale-library-button")
            } header: {
                Text("Storage")
            } footer: {
                Text("The scale library is for stress-testing this disposable beta store. It replaces current test data.")
            }
        }
        .confirmationDialog("Replace current test data?", isPresented: $isConfirmingScaleLibrary, titleVisibility: .visible) {
            Button("Generate 10,000 Test Bulbs", role: .destructive) {
                store.generateSyntheticLibrary(count: 10_000)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This is intentionally destructive because the current Lightbulbs are throwaway test data.")
        }
    }
}

private struct SettingsRow: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.orange)
                .frame(width: 34, height: 34)
                .background(.orange.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ArchiveBrowserView: View {
    @Environment(LightbulbStore.self) private var store
    let onOpenItem: (LightbulbItem) -> Void
    @State private var query = ""
    @State private var deleteCandidate: LightbulbItem?

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search archive", text: $query)
                        .textInputAutocapitalization(.never)
                        .lightbulbTextInputSafety()
                        .accessibilityIdentifier("archive-search-field")
                }
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            Section(archiveTitle) {
                if archivedResults.isEmpty {
                    ContentUnavailableView("Archive Empty", systemImage: "archivebox", description: Text("Archived lightbulbs will stay recoverable here."))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(archivedResults) { item in
                        Button {
                            onOpenItem(item)
                        } label: {
                            LightbulbCard(item: item, compact: true)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                store.restore(item)
                            } label: {
                                Label("Restore", systemImage: "arrow.uturn.backward")
                            }
                            .tint(.green)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deleteCandidate = item
                            } label: {
                                Label("Delete Forever", systemImage: "trash")
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Archive")
        .confirmationDialog(
            "Permanently delete this Lightbulb?",
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { isPresented in
                    if !isPresented { deleteCandidate = nil }
                }
            ),
            titleVisibility: .visible,
            presenting: deleteCandidate
        ) { item in
            Button("Delete Forever", role: .destructive) {
                store.permanentlyDelete(item)
                deleteCandidate = nil
            }
            Button("Cancel", role: .cancel) {
                deleteCandidate = nil
            }
        } message: { _ in
            Text("This removes the lightbulb and its attachments. Archive is the recoverable option.")
        }
    }

    private var archivedResults: [LightbulbItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return store.archivedItems.sorted { ($0.archivedAt ?? $0.updatedAt) > ($1.archivedAt ?? $1.updatedAt) }
        }
        return store.searchResults(for: trimmed, includeArchived: true)
            .filter(\.isArchived)
    }

    private var archiveTitle: String {
        archivedResults.count == 1 ? "1 Item" : "\(archivedResults.count) Items"
    }
}
