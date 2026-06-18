import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class LightbulbStore {
    var items: [LightbulbItem] = []
    var selectedID: UUID?
    var searchText = ""
    var lastError: String?
    var didLoad = false
    var isSaving = false

    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let enrichmentService = EnrichmentService()
    @ObservationIgnored private let manualRelationshipReason = "Manually related by you."

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    var selectedItem: LightbulbItem? {
        guard let selectedID else { return items.first }
        return items.first { $0.id == selectedID } ?? items.first
    }

    func item(id: UUID) -> LightbulbItem? {
        items.first { $0.id == id }
    }

    var storageSummary: String {
        let attachmentCount = items.reduce(0) { $0 + $1.attachments.count }
        return "\(items.count) lightbulbs, \(attachmentCount) attachments"
    }

    func bootstrap() async {
        guard !didLoad else { return }
        do {
            try prepareDirectories()
            try load()
            if items.isEmpty {
                items = SampleContentFactory.seedItems()
                selectedID = items.first?.id
                try save()
                rebuildRelationships()
            } else {
                selectedID = items.first?.id
            }
            didLoad = true
        } catch {
            lastError = error.localizedDescription
            didLoad = true
        }
    }

    func capture(
        text: String,
        link: URL?,
        draftAttachments: [DraftAttachment],
        sourceApp: String = "Lightbulb",
        sourceURL: URL? = nil
    ) async {
        isSaving = true
        defer { isSaving = false }

        do {
            try prepareDirectories()
            let savedAttachments = try await persist(draftAttachments)
            let now = Date()
            var provenance = [
                ProvenanceFact(label: "Captured", value: now.formatted(date: .abbreviated, time: .shortened), inferred: false),
                ProvenanceFact(label: "Source", value: sourceApp, inferred: false)
            ]
            if let link {
                provenance.append(ProvenanceFact(label: "Pasted Link", value: link.absoluteString, inferred: false))
            }
            if !savedAttachments.isEmpty {
                provenance.append(ProvenanceFact(label: "Attachments", value: "\(savedAttachments.count)", inferred: false))
            }

            var item = LightbulbItem(
                rawText: text.trimmingCharacters(in: .whitespacesAndNewlines),
                linkURL: link,
                sourceApp: sourceApp,
                sourceURL: sourceURL,
                attachments: savedAttachments,
                createdAt: now,
                updatedAt: now,
                provenance: provenance
            )
            item.enrichmentMessage = "Raw capture saved. Enrichment queued."
            items.insert(item, at: 0)
            selectedID = item.id
            try save()

            await enrich(itemID: item.id)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func update(item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var edited = item
        edited.updatedAt = .now
        items[index] = edited
        do {
            try save()
            rebuildRelationships()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func updateAndReenrichIfNeeded(item: LightbulbItem, shouldReenrich: Bool) async {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var edited = item
        edited.updatedAt = .now
        if shouldReenrich {
            edited.enrichmentState = .pending
            edited.enrichmentMessage = "Changes saved. Re-running enrichment."
        }
        items[index] = edited
        do {
            try save()
            if shouldReenrich {
                await enrich(itemID: edited.id)
            } else {
                rebuildRelationships()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func updateNotes(for item: LightbulbItem, notes: String) async {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              items[index].userNotes != notes else {
            return
        }
        items[index].userNotes = notes
        items[index].updatedAt = .now
        items[index].enrichmentState = .pending
        items[index].enrichmentMessage = "Notes saved. Re-running enrichment."
        items[index].provenance.append(
            ProvenanceFact(label: "Notes Updated", value: Date.now.formatted(date: .abbreviated, time: .shortened), inferred: false)
        )
        do {
            try save()
            await enrich(itemID: item.id)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func delete(_ item: LightbulbItem) {
        for attachment in item.attachments {
            try? fileManager.removeItem(at: attachmentURL(for: attachment))
        }
        items.removeAll { $0.id == item.id }
        if selectedID == item.id {
            selectedID = items.first?.id
        }
        do {
            try save()
            rebuildRelationships()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func retryEnrichment(for item: LightbulbItem) async {
        await enrich(itemID: item.id)
    }

    func acceptRelationship(_ relationship: RelationshipSuggestion, for item: LightbulbItem) {
        guard let itemIndex = items.firstIndex(where: { $0.id == item.id }),
              let relationshipIndex = items[itemIndex].relationships.firstIndex(where: { $0.id == relationship.id }) else {
            return
        }
        items[itemIndex].relationships[relationshipIndex].accepted = true
        items[itemIndex].relationships[relationshipIndex].dismissed = false
        items[itemIndex].updatedAt = .now
        try? save()
    }

    func dismissRelationship(_ relationship: RelationshipSuggestion, for item: LightbulbItem) {
        guard let itemIndex = items.firstIndex(where: { $0.id == item.id }),
              let relationshipIndex = items[itemIndex].relationships.firstIndex(where: { $0.id == relationship.id }) else {
            return
        }
        items[itemIndex].relationships[relationshipIndex].dismissed = true
        items[itemIndex].relationships[relationshipIndex].accepted = false
        items[itemIndex].updatedAt = .now
        try? save()
    }

    func relate(_ item: LightbulbItem, to target: LightbulbItem) {
        guard item.id != target.id,
              let itemIndex = items.firstIndex(where: { $0.id == item.id }),
              let targetIndex = items.firstIndex(where: { $0.id == target.id }) else {
            return
        }

        upsertManualRelationship(from: itemIndex, to: target)
        upsertManualRelationship(from: targetIndex, to: items[itemIndex])
        items[itemIndex].updatedAt = .now
        items[targetIndex].updatedAt = .now

        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func filteredItems(for query: String, meaning: Bool) -> [LightbulbItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        if meaning {
            return items.filter { enrichmentService.matchesMeaning(query: trimmed, item: $0) }
        }
        return items.filter { $0.searchableText.localizedCaseInsensitiveContains(trimmed) }
    }

    func attachmentURL(for attachment: LightbulbAttachment) -> URL {
        attachmentsDirectory.appending(path: attachment.filename)
    }

    func makeSampleAttachment() -> DraftAttachment {
        SampleContentFactory.sampleScreenshotAttachment()
    }

    func handleIncomingURL(_ url: URL) async {
        guard url.scheme == "lightbulb" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let text = components?.queryItems?.first(where: { $0.name == "text" })?.value ?? url.absoluteString
        await capture(text: text, link: nil, draftAttachments: [], sourceApp: "URL Scheme")
    }

    private func enrich(itemID: UUID) async {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].enrichmentState = .pending
        items[index].enrichmentMessage = "Analyzing locally."
        try? save()

        let item = items[index]
        let draft = await enrichmentService.enrich(item: item, allItems: items)
        guard let refreshedIndex = items.firstIndex(where: { $0.id == itemID }) else { return }

        items[refreshedIndex].generatedTitle = draft.generatedTitle
        items[refreshedIndex].generatedSummary = draft.generatedSummary
        items[refreshedIndex].generatedTags = draft.generatedTags
        items[refreshedIndex].extractedEntities = draft.extractedEntities
        items[refreshedIndex].suggestedTopics = draft.suggestedTopics
        items[refreshedIndex].enrichmentState = draft.status
        items[refreshedIndex].enrichmentMessage = draft.statusMessage
        items[refreshedIndex].updatedAt = .now
        items[refreshedIndex].provenance.append(
            ProvenanceFact(
                label: draft.usedFoundationModels ? "AI Path" : "AI Fallback",
                value: draft.usedFoundationModels ? "Apple Foundation Models" : "Local deterministic enrichment",
                inferred: true
            )
        )
        rebuildRelationships()
        try? save()
    }

    private func rebuildRelationships() {
        var rebuilt = items
        for index in rebuilt.indices {
            let old = rebuilt[index].relationships
            let suggestions = enrichmentService.relationshipSuggestions(for: rebuilt[index], among: rebuilt)
            var next = suggestions.map { suggestion in
                if let existing = old.first(where: { $0.targetID == suggestion.targetID }) {
                    if existing.accepted, existing.reason == manualRelationshipReason {
                        var kept = existing
                        kept.targetTitle = suggestion.targetTitle
                        return kept
                    }
                    var kept = suggestion
                    kept.id = existing.id
                    kept.accepted = existing.accepted
                    kept.dismissed = existing.dismissed
                    return kept
                }
                return suggestion
            }
            let existingTargetIDs = Set(next.map(\.targetID))
            let acceptedManual = old.filter { relationship in
                relationship.accepted &&
                relationship.reason == manualRelationshipReason &&
                !existingTargetIDs.contains(relationship.targetID)
            }
            next.append(contentsOf: acceptedManual)
            rebuilt[index].relationships = next
        }
        items = rebuilt
    }

    private func upsertManualRelationship(from itemIndex: Int, to target: LightbulbItem) {
        if let relationshipIndex = items[itemIndex].relationships.firstIndex(where: { $0.targetID == target.id }) {
            items[itemIndex].relationships[relationshipIndex].targetTitle = target.displayTitle
            items[itemIndex].relationships[relationshipIndex].reason = manualRelationshipReason
            items[itemIndex].relationships[relationshipIndex].strength = 1
            items[itemIndex].relationships[relationshipIndex].accepted = true
            items[itemIndex].relationships[relationshipIndex].dismissed = false
        } else {
            items[itemIndex].relationships.append(
                RelationshipSuggestion(
                    targetID: target.id,
                    targetTitle: target.displayTitle,
                    reason: manualRelationshipReason,
                    strength: 1,
                    accepted: true
                )
            )
        }
    }

    private func persist(_ draftAttachments: [DraftAttachment]) async throws -> [LightbulbAttachment] {
        var attachments: [LightbulbAttachment] = []
        for draft in draftAttachments {
            let ext = UTType(mimeType: draft.mimeType)?.preferredFilenameExtension
                ?? URL(fileURLWithPath: draft.originalName).pathExtension
            let safeExtension = ext.isEmpty ? "dat" : ext
            let filename = "\(UUID().uuidString).\(safeExtension)"
            let url = attachmentsDirectory.appending(path: filename)
            try draft.data.write(to: url, options: [.atomic])

            var ocrText = ""
            var description = ""
            if draft.kind == .image || draft.kind == .screenshot {
                ocrText = await OCRService.recognizeText(in: draft.data)
                description = ocrText.isEmpty
                    ? "Image attachment. No readable text found yet."
                    : "Image with readable text: \(ocrText.split(separator: "\n").prefix(2).joined(separator: " "))"
            }

            attachments.append(
                LightbulbAttachment(
                    kind: draft.kind,
                    filename: filename,
                    originalName: draft.originalName,
                    mimeType: draft.mimeType,
                    byteCount: draft.data.count,
                    ocrText: ocrText,
                    imageDescription: description
                )
            )
        }
        return attachments
    }

    private func prepareDirectories() throws {
        try fileManager.createDirectory(at: applicationDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
    }

    private func load() throws {
        guard fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) else {
            items = []
            return
        }
        let data = try Data(contentsOf: archiveURL)
        let archive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: data)
        items = archive.items.sorted { $0.createdAt > $1.createdAt }
    }

    private func save() throws {
        let archive = LightbulbArchive(schemaVersion: 1, items: items)
        let data = try JSONEncoder.lightbulb.encode(archive)
        try data.write(to: archiveURL, options: [.atomic])
    }

    private var applicationDirectory: URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Lightbulb", directoryHint: .isDirectory)
    }

    private var attachmentsDirectory: URL {
        applicationDirectory.appending(path: "Attachments", directoryHint: .isDirectory)
    }

    private var archiveURL: URL {
        applicationDirectory.appending(path: "lightbulbs.json")
    }
}

private extension JSONEncoder {
    static var lightbulb: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var lightbulb: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
