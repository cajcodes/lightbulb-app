import SwiftUI

struct InboxView: View {
    @Environment(LightbulbStore.self) private var store
    @Binding var isShowingCapture: Bool
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onSettings: () -> Void = {}
    @State private var undoArchivedItem: LightbulbItem?
    @State private var isShowingReview = false

    var body: some View {
        let pinned = pinnedItems
        let pinnedIDs = Set(pinned.map(\.id))
        let decisionItems = store.needsDecisionItems().filter { !pinnedIDs.contains($0.id) }
        let decisionIDs = Set(decisionItems.map(\.id))
        let timely = store.timelyItems().filter { !pinnedIDs.contains($0.id) && !decisionIDs.contains($0.id) }
        let timelyIDs = Set(timely.map(\.id))
        let excludedBeforeRecent = pinnedIDs.union(decisionIDs).union(timelyIDs)
        let recent = store.recentItems(limit: 24, excluding: excludedBeforeRecent)
        let recentIDs = Set(recent.map(\.id))
        let resurfaced = store.resurfacedItems(limit: 3, excluding: excludedBeforeRecent.union(recentIDs))

        List {
            Section {
                localStatusRow
                    .listRowInsets(EdgeInsets(top: 8, leading: 18, bottom: 4, trailing: 18))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if store.reviewCandidates().count >= 10 {
                Section {
                    Button {
                        isShowingReview = true
                    } label: {
                        Label("2-minute tidy?", systemImage: "sparkles.rectangle.stack")
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 10, trailing: 18))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }

            if !pinned.isEmpty {
                Section("Pinned") {
                    PinnedNotesRow(items: pinned, onOpenItem: onOpenItem)
                        .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 10, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            if !decisionItems.isEmpty {
                Section("Needs a decision") {
                    ForEach(decisionItems) { item in
                        decisionRow(item)
                    }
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

            if !timely.isEmpty {
                Section("Timely") {
                    ForEach(timely) { item in
                        feedRow(item)
                    }
                }
            }

            Section("Recent") {
                if recent.isEmpty && pinned.isEmpty && decisionItems.isEmpty && timely.isEmpty {
                    ContentUnavailableView("No Lightbulbs Yet", systemImage: "lightbulb", description: Text("Tap New to save a thought instantly."))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(recent) { item in
                        feedRow(item)
                    }
                }
            }

            if !resurfaced.isEmpty {
                Section("Resurfaced") {
                    ForEach(resurfaced) { surfaced in
                        resurfacedRow(surfaced)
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
        .sheet(isPresented: $isShowingReview) {
            ReviewSessionView(onOpenItem: onOpenItem)
        }
    }

    private var pinnedItems: [LightbulbItem] {
        store.activeItems.filter(\.isPinned)
    }

    private func feedRow(_ item: LightbulbItem) -> some View {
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

    private func resurfacedRow(_ resurfaced: ResurfacedLightbulb) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                onOpenItem(resurfaced.item)
            } label: {
                LightbulbCard(item: resurfaced.item)
            }
            .buttonStyle(.plain)

            Label(resurfaced.reason, systemImage: "sparkle.magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                store.togglePinned(resurfaced.item)
            } label: {
                Label(resurfaced.item.isPinned ? "Unpin" : "Pin", systemImage: resurfaced.item.isPinned ? "pin.slash" : "pin.fill")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                store.suppressResurfacing(resurfaced.item)
            } label: {
                Label("Not Relevant", systemImage: "eye.slash")
            }
            .tint(.gray)
            Button {
                undoArchivedItem = resurfaced.item
                store.archive(resurfaced.item)
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
            .tint(.blue)
        }
        .accessibilityIdentifier("resurfaced-lightbulb-\(resurfaced.item.id.uuidString)")
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func decisionRow(_ item: LightbulbItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                onOpenItem(item)
            } label: {
                LightbulbCard(item: item, compact: true)
            }
            .buttonStyle(.plain)

            ForEach(store.pendingCircuitSuggestions(for: item)) { suggestion in
                HStack(spacing: 10) {
                    Label(suggestion.circuit.name, systemImage: suggestion.circuit.symbolName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(lightbulbCircuitColorName: suggestion.circuit.colorName))
                    Spacer()
                    Button {
                        store.confirmCircuitSuggestion(suggestion)
                    } label: {
                        Label("Confirm", systemImage: "checkmark.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Confirm \(suggestion.circuit.name)")
                    Button {
                        store.rejectCircuitSuggestion(suggestion)
                    } label: {
                        Label("Reject", systemImage: "xmark.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Reject \(suggestion.circuit.name)")
                }
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if item.enrichmentState == .failed {
                Button {
                    Task { await store.retryEnrichment(for: item) }
                } label: {
                    Label("Retry enrichment", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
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

private struct ReviewSessionView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onOpenItem: (LightbulbItem) -> Void
    @State private var index = 0

    private var candidates: [LightbulbItem] {
        store.reviewCandidates(limit: 10)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let item = candidates[safe: index] {
                    LightbulbCard(item: item)
                        .padding(.horizontal)
                    suggestionActions(for: item)
                    HStack(spacing: 12) {
                        Button {
                            store.keepForReview(item)
                            advance()
                        } label: {
                            Label("Keep", systemImage: "checkmark")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            store.archive(item)
                            advance()
                        } label: {
                            Label("Archive", systemImage: "archivebox")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    }
                } else {
                    ContentUnavailableView("Done", systemImage: "checkmark.circle", description: Text("See you next week."))
                }
            }
            .padding(.vertical, 24)
            .navigationTitle("Tidy")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func suggestionActions(for item: LightbulbItem) -> some View {
        let suggestions = store.pendingCircuitSuggestions(for: item)
        if let suggestion = suggestions.first {
            Button {
                store.confirmCircuitSuggestion(suggestion)
                advance()
            } label: {
                Label("File to \(suggestion.circuit.name)", systemImage: suggestion.circuit.symbolName)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(lightbulbCircuitColorName: suggestion.circuit.colorName))
            .padding(.horizontal)
        } else {
            Button {
                onOpenItem(item)
                dismiss()
            } label: {
                Label("Choose Circuit", systemImage: "folder.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)
        }
    }

    private func advance() {
        if index >= candidates.count - 1 {
            index = candidates.count
        }
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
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
