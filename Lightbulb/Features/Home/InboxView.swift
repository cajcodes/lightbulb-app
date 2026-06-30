import SwiftUI

struct InboxView: View {
    @Environment(LightbulbStore.self) private var store
    @Binding var isShowingCapture: Bool
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onSettings: () -> Void = {}
    @State private var undoArchivedItem: LightbulbItem?

    var body: some View {
        List {
            Section {
                localStatusRow
                    .listRowInsets(EdgeInsets(top: 8, leading: 18, bottom: 4, trailing: 18))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if !pinnedItems.isEmpty {
                Section("Pinned") {
                    PinnedNotesRow(items: pinnedItems, onOpenItem: onOpenItem)
                        .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 10, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            if store.activeItems.contains(where: { $0.enrichmentState == .pending }) {
                Section {
                    pendingSection
                        .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 10, trailing: 18))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            Section("Active") {
                let feedItems = store.activeFeedItems()
                if feedItems.isEmpty {
                    ContentUnavailableView("No Lightbulbs Yet", systemImage: "lightbulb", description: Text("Tap New to save a thought instantly."))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(feedItems) { item in
                    Button {
                        onOpenItem(item)
                    } label: {
                        LightbulbCard(item: item)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            store.togglePinned(item)
                        } label: {
                            Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin.fill")
                        }
                        .tint(.orange)
                        .accessibilityIdentifier("pin-lightbulb-\(item.id.uuidString)")
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            undoArchivedItem = item
                            store.archive(item)
                        } label: {
                            Label("Archive", systemImage: "archivebox")
                        }
                        .tint(.blue)
                        .accessibilityIdentifier("archive-lightbulb-\(item.id.uuidString)")
                    }
                    .accessibilityIdentifier("lightbulb-card-\(item.id.uuidString)")
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.plain)
        .safeAreaPadding(.bottom, 82)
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
        .navigationTitle("Lightbulb")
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
        }
    }

    private var pinnedItems: [LightbulbItem] {
        store.activeItems.filter(\.isPinned)
    }

    private var localStatusRow: some View {
        HStack(spacing: 12) {
            Image("HeroGlow")
                .resizable()
                .scaledToFill()
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(store.storageSummary)
                    .font(.subheadline.weight(.semibold))
                Text("Saved locally. Enriched after capture.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

	    private var pendingSection: some View {
	        let pendingCount = store.activeItems.filter { $0.enrichmentState == .pending }.count
	        return HStack(spacing: 12) {
	            Image(systemName: "wand.and.stars")
	                .font(.title3.weight(.semibold))
	                .foregroundStyle(.orange)
	                .frame(width: 34, height: 34)
	                .background(.orange.opacity(0.12), in: Circle())
	            VStack(alignment: .leading, spacing: 2) {
	                Text("Quietly Sorting")
	                    .font(.subheadline.weight(.semibold))
	                Text("\(pendingCount) saved \(pendingCount == 1 ? "capture" : "captures") being enriched.")
	                    .font(.caption)
	                    .foregroundStyle(.secondary)
	            }
	            Spacer(minLength: 8)
	        }
	        .padding(12)
	        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
	    }
	}

private struct PinnedNotesRow: View {
    let items: [LightbulbItem]
    let onOpenItem: (LightbulbItem) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(items) { item in
                    Button {
                        onOpenItem(item)
                    } label: {
                        PinnedNoteCard(item: item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pinned-lightbulb-\(item.id.uuidString)")
                }
            }
            .padding(.trailing, 18)
        }
    }
}

private struct PinnedNoteCard: View {
    let item: LightbulbItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "pin.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Text(item.createdAt, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(item.displayTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Text(item.generatedSummary.isEmpty ? item.rawText : item.generatedSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(width: 210, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
