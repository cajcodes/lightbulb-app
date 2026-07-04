import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(LightbulbStore.self) private var store
    let onOpenItem: (LightbulbItem) -> Void
    let onOpenCircuit: (LightbulbCircuit) -> Void
    @State private var isConfirmingScaleLibrary = false
    @State private var exportedURL: URL?
    @State private var isImporting = false
    @State private var exportError: String?

    var body: some View {
        @Bindable var store = store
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
                SettingsRow(
                    title: "Persistence",
                    subtitle: store.persistenceSummary,
                    symbol: "externaldrive.badge.checkmark"
                )

                SettingsRow(
                    title: "Device Sync",
                    subtitle: store.syncSummary,
                    symbol: "arrow.triangle.2.circlepath"
                )
            } header: {
                Text("Trust")
            }

            Section {
                Button {
                    exportError = nil
                    do {
                        exportedURL = try store.exportLibraryArchive()
                    } catch {
                        exportError = error.localizedDescription
                    }
                } label: {
                    Label("Export Library Backup", systemImage: "archivebox.and.arrow.up")
                }

                Button {
                    exportError = nil
                    do {
                        exportedURL = try store.exportMarkdownFolder()
                    } catch {
                        exportError = error.localizedDescription
                    }
                } label: {
                    Label("Export Markdown Folder", systemImage: "doc.plaintext")
                }

                Button {
                    isImporting = true
                } label: {
                    Label("Import Backup", systemImage: "square.and.arrow.down")
                }

                if let exportedURL {
                    ShareLink(item: exportedURL) {
                        Label("Share Latest Export", systemImage: "square.and.arrow.up")
                    }
                }

                if let exportError {
                    Label(exportError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Export And Import")
            }

            Section {
                Toggle(isOn: $store.isSpotlightEnabled) {
                    SettingsRow(
                        title: "Show Bulbs in System Search",
                        subtitle: "Spotlight opens matching bulbs back in Lightbulb",
                        symbol: "magnifyingglass"
                    )
                }

                Toggle(isOn: $store.areTimelyNotificationsEnabled) {
                    SettingsRow(
                        title: "Timely Nudges",
                        subtitle: "At most one quiet reminder per day",
                        symbol: "bell"
                    )
                }

                Toggle(isOn: $store.isDailyDigestEnabled) {
                    SettingsRow(
                        title: "Daily Digest",
                        subtitle: "Off by default; one summary when there is something timely",
                        symbol: "sun.max"
                    )
                }

                Toggle(isOn: $store.hideNotificationContent) {
                    SettingsRow(
                        title: "Hide Notification Content",
                        subtitle: "Use private wording on the lock screen",
                        symbol: "eye.slash"
                    )
                }

                Toggle(isOn: $store.isAppLockEnabled) {
                    SettingsRow(
                        title: "App Lock",
                        subtitle: "Require Face ID, Touch ID, or passcode when returning",
                        symbol: "lock"
                    )
                }
            } header: {
                Text("System Surfaces")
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
                    Label("Generate 5,000 Test Bulbs", systemImage: "speedometer")
                }
                .accessibilityIdentifier("generate-scale-library-button")
            } header: {
                Text("Storage")
            } footer: {
                Text("The scale library is for stress-testing this disposable beta store. It replaces current test data.")
            }
        }
        .confirmationDialog("Replace current test data?", isPresented: $isConfirmingScaleLibrary, titleVisibility: .visible) {
            Button("Generate 5,000 Test Bulbs", role: .destructive) {
                store.generateSyntheticLibrary(count: 5_000)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This is intentionally destructive because the current Lightbulbs are throwaway test data.")
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json, .zip],
            allowsMultipleSelection: false
        ) { result in
            Task {
                do {
                    guard let url = try result.get().first else { return }
                    try await store.importLibrary(from: url)
                } catch {
                    exportError = error.localizedDescription
                }
            }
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
