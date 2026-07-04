import QuickLook
import SwiftUI

struct LightbulbDetailView: View {
    @Environment(LightbulbStore.self) private var store
    let item: LightbulbItem
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onOpenCircuit: (LightbulbCircuit) -> Void = { _ in }
    var onDeleted: () -> Void = {}

    @State private var editableTitle = ""
    @State private var editableRawText = ""
    @State private var editableNotes = ""
    @State private var circuitQuery = ""
    @State private var relationshipQuery = ""
    @State private var notesSaveState: NotesSaveState = .idle
    @State private var seededNotesItemID: UUID?
    @State private var isConfirmingDelete = false
    @State private var previewURL: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                titleBlock
                notesBlock
                circuitBlock
                rawEditor
                metadataBlock
                attachmentBlock
                relationshipBlock
                provenanceBlock
            }
            .padding(20)
            .padding(.bottom, 80)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Lightbulb")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    saveEdits()
                } label: {
                    Label("Save Edits", systemImage: "checkmark")
                }
                .accessibilityIdentifier("save-edits-button")

                Button {
                    if item.isArchived {
                        store.restore(item)
                    } else {
                        store.archive(item)
                        onDeleted()
                    }
                } label: {
                    Label(item.isArchived ? "Restore" : "Archive", systemImage: item.isArchived ? "arrow.uturn.backward" : "archivebox")
                }
                .accessibilityIdentifier(item.isArchived ? "restore-lightbulb-button" : "archive-lightbulb-button")

                Menu {
                    ShareLink(item: shareText) {
                        Label("Share as Text", systemImage: "square.and.arrow.up")
                    }

                    Button(role: .destructive) {
                        isConfirmingDelete = true
                    } label: {
                        Label("Delete Forever", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More Actions")
            }
        }
        .confirmationDialog("Permanently delete this Lightbulb?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Forever", role: .destructive) {
                store.permanentlyDelete(item)
                onDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Archive keeps it recoverable. Permanent delete removes the lightbulb and its attachments.")
        }
        .quickLookPreview($previewURL)
        .task(id: item.id) {
            editableTitle = item.userTitle
            editableRawText = item.rawText
            editableNotes = item.userNotes
            relationshipQuery = ""
            circuitQuery = ""
            notesSaveState = .idle
            seededNotesItemID = item.id
        }
        .task(id: editableNotes) {
            await autosaveNotes()
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.displayTitle)
                        .font(.largeTitle.bold())
                    Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(item: item)
            }

            TextField("Optional title override", text: $editableTitle)
                .textFieldStyle(.roundedBorder)
                .lightbulbTextInputSafety()
                .accessibilityIdentifier("title-override-field")
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var shareText: String {
        var lines = ["# \(item.displayTitle)", "", item.rawText]
        if !item.userNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("Notes: \(item.userNotes)")
        }
        if let linkURL = item.linkURL {
            lines.append("")
            lines.append(linkURL.absoluteString)
        }
        return lines.joined(separator: "\n")
    }

    private var rawEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Raw Capture", systemImage: "doc.text")
                .font(.headline)
            TextEditor(text: $editableRawText)
                .frame(minHeight: 150)
                .padding(10)
                .scrollContentBackground(.hidden)
                .lightbulbTextInputSafety()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("raw-text-editor")
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var notesBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Add Notes", systemImage: "square.and.pencil")
                    .font(.title3.weight(.bold))
                Spacer()
                NotesSaveStatusView(state: notesSaveState)
            }

            TextEditor(text: $editableNotes)
                .frame(minHeight: 132)
                .padding(10)
                .scrollContentBackground(.hidden)
                .lightbulbTextInputSafety()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if editableNotes.isEmpty {
                        Text("Add notes")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityIdentifier("additional-notes-editor")
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var metadataBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Profile", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await store.retryEnrichment(for: item) }
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .font(.subheadline)
            }

            Text(item.enrichmentMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if !item.generatedSummary.isEmpty {
                Text(item.generatedSummary)
                    .font(.body)
            }

            FlowLayout(spacing: 7) {
                if !item.captureKind.isEmpty {
                    Text(item.captureKind)
                        .profileChip()
                }
                if !item.captureIntent.isEmpty {
                    Text(item.captureIntent)
                        .profileChip()
                }
                if !item.timeSensitivity.isEmpty {
                    Text(item.timeSensitivity)
                        .profileChip()
                }
            }

            if !item.extractedEntities.isEmpty {
                LabeledMetadata(title: "Entities", values: item.extractedEntities)
            }

            if !item.suggestedTopics.isEmpty {
                LabeledMetadata(title: "Topics", values: item.suggestedTopics)
            }

            if let linkURL = item.linkURL {
                Link(linkURL.absoluteString, destination: linkURL)
                    .font(.callout)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var circuitBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Circuits", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.headline)
                Spacer()
                if store.circuits(for: item).isEmpty {
                    Text("Inbox")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }

            let itemCircuits = store.circuits(for: item)
            if !itemCircuits.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(itemCircuits) { circuit in
                        CircuitMembershipPill(
                            circuit: circuit,
                            membership: store.membership(for: item, circuitID: circuit.id),
                            onOpen: {
                                onOpenCircuit(circuit)
                            },
                            onRemove: {
                                store.remove(item, from: circuit)
                            }
                        )
                    }
                }
            }

            let pendingSuggestions = store.pendingCircuitSuggestions(for: item)
            if !pendingSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Suggested")
                        .font(.subheadline.weight(.semibold))
                    ForEach(pendingSuggestions) { suggestion in
                        HStack(spacing: 10) {
                            Label(suggestion.circuit.name, systemImage: suggestion.circuit.symbolName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(lightbulbCircuitColorName: suggestion.circuit.colorName))
                            Text("\(Int(suggestion.membership.confidence * 100))%")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                store.confirmCircuitSuggestion(suggestion)
                            } label: {
                                Label("Confirm", systemImage: "checkmark.circle")
                            }
                            .font(.caption.weight(.medium))
                            Button {
                                store.rejectCircuitSuggestion(suggestion)
                            } label: {
                                Label("Reject", systemImage: "xmark.circle")
                            }
                            .font(.caption.weight(.medium))
                        }
                        .padding(10)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Add to a circuit", text: $circuitQuery)
                    .textInputAutocapitalization(.words)
                    .lightbulbTextInputSafety()
                    .accessibilityIdentifier("circuit-search-field")
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            ForEach(circuitResults) { circuit in
                Button {
                    store.add(item, to: circuit)
                    circuitQuery = ""
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: circuit.symbolName)
                            .foregroundStyle(Color(lightbulbCircuitColorName: circuit.colorName))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(circuit.name)
                                .font(.subheadline.weight(.semibold))
                            Text(circuit.kind.shortLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus.circle")
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if shouldOfferNewCircuit {
                Button {
                    if let circuit = store.createCircuit(named: circuitQuery, kind: proposedCircuitKind) {
                        store.add(item, to: circuit)
                        circuitQuery = ""
                    }
                } label: {
                    Label("Create \(circuitQuery.trimmingCharacters(in: .whitespacesAndNewlines))", systemImage: proposedCircuitKind.symbol)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("create-circuit-button")
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var attachmentBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Attachments", systemImage: "paperclip")
                .font(.headline)

            if item.attachments.isEmpty {
                Text("No attachments on this Lightbulb.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(item.attachments) { attachment in
                    AttachmentRow(item: item, attachment: attachment) { url in
                        previewURL = url
                    }
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var relationshipBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Related Ideas", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.headline)

            manualRelationshipSearch

            let visible = item.relationships.filter { !$0.dismissed }
            if visible.isEmpty {
                Text("No strong relationships yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(visible) { relationship in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            if let target = store.item(id: relationship.targetID) {
                                onOpenItem(target)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(relationship.targetTitle)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("open-related-\(relationship.targetID.uuidString)")
                        Text(relationship.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button {
                                store.acceptRelationship(relationship, for: item)
                            } label: {
                                Label(relationship.accepted ? "Connected" : "Connect", systemImage: relationship.accepted ? "checkmark.circle.fill" : "link")
                            }
                            Button {
                                store.dismissRelationship(relationship, for: item)
                            } label: {
                                Label("Dismiss", systemImage: "xmark.circle")
                            }
                        }
                        .font(.caption.weight(.medium))
                    }
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var manualRelationshipSearch: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search lightbulbs to relate", text: $relationshipQuery)
                    .textInputAutocapitalization(.never)
                    .lightbulbTextInputSafety()
                    .accessibilityIdentifier("relationship-search-field")
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            ForEach(relationshipResults) { candidate in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(candidate.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(candidate.generatedSummary.isEmpty ? candidate.rawText : candidate.generatedSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    let linked = isRelated(candidate)
                    Button {
                        store.relate(item, to: candidate)
                        relationshipQuery = ""
                    } label: {
                        Label(linked ? "Related" : "Relate", systemImage: linked ? "checkmark.circle.fill" : "link.badge.plus")
                    }
                    .font(.caption.weight(.medium))
                    .disabled(linked)
                    .accessibilityIdentifier("relate-\(candidate.id.uuidString)")
                }
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var provenanceBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Provenance", systemImage: "lock.doc")
                .font(.headline)
            ForEach(item.provenance) { fact in
                HStack(alignment: .top) {
                    Text(fact.label)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(fact.value)
                        .multilineTextAlignment(.trailing)
                    if fact.inferred {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Inferred")
                    }
                }
                .font(.subheadline)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func saveEdits() {
        var edited = item
        edited.userTitle = editableTitle
        edited.rawText = editableRawText
        edited.userNotes = editableNotes
        let shouldReenrich = editableRawText != item.rawText || editableNotes != item.userNotes
        Task {
            await store.updateAndReenrichIfNeeded(item: edited, shouldReenrich: shouldReenrich)
        }
    }

    private var relationshipResults: [LightbulbItem] {
        let trimmed = relationshipQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return Array(
            store.filteredItems(for: trimmed, meaning: true)
                .filter { !$0.isArchived && $0.id != item.id }
                .prefix(5)
        )
    }

    private var circuitResults: [LightbulbCircuit] {
        let trimmed = circuitQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let existingIDs = Set(item.circuitMemberships.map(\.circuitID))
        return store.circuitSearchResults(matching: trimmed)
            .filter { !existingIDs.contains($0.id) }
    }

    private var shouldOfferNewCircuit: Bool {
        let trimmed = circuitQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 2 else { return false }
        return !store.activeCircuits.contains { TagNormalizer.areSimilar($0.name, trimmed) }
    }

    private var proposedCircuitKind: LightbulbCircuitKind {
        let normalized = TagNormalizer.normalized(circuitQuery)
        if normalized.contains("grocery") || normalized.contains("shopping") || normalized.contains("todo") || normalized.contains("checklist") {
            return .list
        }
        return .idea
    }

    private func isRelated(_ candidate: LightbulbItem) -> Bool {
        item.relationships.contains { relationship in
            relationship.targetID == candidate.id && !relationship.dismissed
        }
    }

    private func autosaveNotes() async {
        guard seededNotesItemID == item.id,
              editableNotes != item.userNotes else {
            return
        }
        notesSaveState = .saving
        do {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, seededNotesItemID == item.id else { return }
            await store.updateNotes(for: item, notes: editableNotes)
            guard !Task.isCancelled else { return }
            notesSaveState = .saved
        } catch is CancellationError {
            return
        } catch {
            notesSaveState = .failed(error.localizedDescription)
        }
    }
}

private enum NotesSaveState: Equatable {
    case idle
    case saving
    case saved
    case failed(String)
}

private struct NotesSaveStatusView: View {
    let state: NotesSaveState

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .saving:
            Label("Re-enriching", systemImage: "sparkles")
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
        case .saved:
            Label("Saved", systemImage: "checkmark.circle")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .failed:
            Label("Not saved", systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
        }
    }
}

private struct StatusPill: View {
    let item: LightbulbItem

    var body: some View {
        Text(item.enrichmentState.label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.thinMaterial, in: Capsule())
    }
}

private struct LabeledMetadata: View {
    let title: String
    let values: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            TagCloud(tags: values)
        }
    }
}

private struct CircuitMembershipPill: View {
    let circuit: LightbulbCircuit
    let membership: CircuitMembership?
    let onOpen: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Menu {
                Button(action: onOpen) {
                    Label("Open Circuit", systemImage: circuit.symbolName)
                }
                Button(role: .destructive, action: onRemove) {
                    Label("Remove from Circuit", systemImage: "minus.circle")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: circuit.symbolName)
                    Text(circuit.name)
                        .lineLimit(1)
                    if membership?.isLocked == true {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                    }
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(Color(lightbulbCircuitColorName: circuit.colorName))
                .background(Color(lightbulbCircuitColorName: circuit.colorName).opacity(0.14), in: Capsule())
                .accessibilityLabel("\(circuit.name), \(membership?.source.label ?? "Circuit")")
            }
            Text(membershipLabel)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private var membershipLabel: String {
        guard let membership else { return "Circuit" }
        if membership.needsConfirmation { return "Needs confirmation" }
        return membership.source.label
    }
}

private struct AttachmentRow: View {
    @Environment(LightbulbStore.self) private var store
    let item: LightbulbItem
    let attachment: LightbulbAttachment
    let onPreview: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if attachment.kind == .image || attachment.kind == .screenshot {
                    AsyncImage(url: store.attachmentURL(for: attachment)) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            Image(systemName: "photo").resizable().scaledToFit().padding(12)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Image(systemName: "doc")
                        .font(.title2)
                        .frame(width: 64, height: 64)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(attachment.originalName)
                        .font(.headline)
                    Text("\(attachment.kind.label) - \(attachment.byteCount / 1024) KB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Menu {
                    Button {
                        onPreview(url)
                    } label: {
                        Label("Preview", systemImage: "eye")
                    }
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Attachment Actions")
            }

            if !attachment.ocrText.isEmpty {
                Text("OCR")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(attachment.ocrText)
                    .font(.callout)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            onPreview(url)
        }
    }

    private var url: URL {
        store.attachmentURL(for: attachment)
    }
}
