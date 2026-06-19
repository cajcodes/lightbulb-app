import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class LightbulbStore {
    static let appGroupIdentifier = "group.com.cajcodes.lightbulb"

    var items: [LightbulbItem] = []
    var tags: [LightbulbTag] = []
    var selectedID: UUID?
    var focusedMapTagID: UUID?
    var searchText = ""
    var lastError: String?
    var didLoad = false
    var isSaving = false

    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let enrichmentService = EnrichmentService()
    @ObservationIgnored private let manualRelationshipReason = "Manually related by you."
    @ObservationIgnored private var lastArchiveSignature: ArchiveSignature?

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    var selectedItem: LightbulbItem? {
        guard let selectedID else { return activeItems.first ?? items.first }
        return items.first { $0.id == selectedID } ?? activeItems.first ?? items.first
    }

    func item(id: UUID) -> LightbulbItem? {
        items.first { $0.id == id }
    }

    var storageSummary: String {
        let attachmentCount = activeItems.reduce(0) { $0 + $1.attachments.count }
        let archiveText = archivedItems.isEmpty ? "" : ", \(archivedItems.count) archived"
        return "\(activeItems.count) lightbulbs, \(attachmentCount) attachments\(archiveText)"
    }

    var activeItems: [LightbulbItem] {
        items.filter { !$0.isArchived }
    }

    var archivedItems: [LightbulbItem] {
        items.filter(\.isArchived)
    }

    func bootstrap() async {
        guard !didLoad else { return }
        do {
            try migrateLegacyStorageIfNeeded()
            try prepareDirectories()
            try load()
            if items.isEmpty {
                selectedID = nil
                try save()
            } else {
                reconcileTagsWithItems()
                rebuildRelationships()
                selectedID = selectedID.flatMap { item(id: $0)?.id } ?? activeItems.first?.id ?? items.first?.id
                try save()
            }
            didLoad = true
            let pendingIDs = items
                .filter { $0.enrichmentState == .pending }
                .map(\.id)
            for id in pendingIDs {
                await enrich(itemID: id)
            }
        } catch {
            lastError = error.localizedDescription
            didLoad = true
        }
    }

    @discardableResult
    func capture(
        text: String,
        link: URL?,
        draftAttachments: [DraftAttachment],
        sourceApp: String = "Lightbulb",
        sourceURL: URL? = nil
    ) async throws -> LightbulbItem {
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
            item.enrichmentMessage = savedAttachments.isEmpty
                ? "Raw capture saved. Enrichment queued."
                : "Raw capture saved. Attachment text recognition queued."
            items.insert(item, at: 0)
            selectedID = item.id
            try save()

            Task {
                await processCapturedItem(itemID: item.id)
            }
            return item
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    func update(item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var edited = item
        edited.updatedAt = .now
        items[index] = edited
        do {
            rebuildRelationships()
            try save()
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
            if shouldReenrich {
                try save()
                await enrich(itemID: edited.id)
            } else {
                rebuildRelationships()
                try save()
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
        if let provenanceIndex = items[index].provenance.firstIndex(where: { $0.label == "Notes Updated" }) {
            items[index].provenance[provenanceIndex] = ProvenanceFact(label: "Notes Updated", value: Date.now.formatted(date: .abbreviated, time: .shortened), inferred: false)
        } else {
            items[index].provenance.append(
                ProvenanceFact(label: "Notes Updated", value: Date.now.formatted(date: .abbreviated, time: .shortened), inferred: false)
            )
        }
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
            selectedID = activeItems.first?.id ?? items.first?.id
        }
        do {
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func togglePinned(_ item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
        items[index].updatedAt = .now
        do {
            try save()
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
        let sourceItems = trimmed.isEmpty ? activeItems : items
        guard !trimmed.isEmpty else { return sourceItems }
        if meaning {
            return sourceItems.filter { enrichmentService.matchesMeaning(query: trimmed, item: $0) }
        }
        return sourceItems.filter { $0.searchableText.localizedCaseInsensitiveContains(trimmed) }
    }

    func tag(id: UUID) -> LightbulbTag? {
        tags.first { $0.id == id }
    }

    func tags(of type: LightbulbTagType, matching query: String = "") -> [LightbulbTag] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return tags
            .filter { tag in
                guard tag.type == type, !tag.isArchived else { return false }
                guard !trimmed.isEmpty else { return true }
                return tag.name.localizedCaseInsensitiveContains(trimmed) ||
                    tag.aliases.contains { $0.localizedCaseInsensitiveContains(trimmed) }
            }
            .sorted(by: tagSort)
    }

    func tags(for item: LightbulbItem, type: LightbulbTagType? = nil) -> [LightbulbTag] {
        let ids: [UUID]
        switch type {
        case .entity:
            ids = item.entityTagIDs
        case .topic:
            ids = item.topicTagIDs
        case nil:
            ids = item.entityTagIDs + item.topicTagIDs
        }
        return ids.compactMap(tag(id:))
    }

    func items(for tag: LightbulbTag, includeArchived: Bool = false) -> [LightbulbItem] {
        items
            .filter { includeArchived || !$0.isArchived }
            .filter { $0.tagIDs(for: tag.type).contains(tag.id) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func toggleFavorite(_ tag: LightbulbTag) {
        guard let index = tags.firstIndex(where: { $0.id == tag.id }) else { return }
        tags[index].isFavorite.toggle()
        tags[index].updatedAt = .now
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setDisplayMode(_ mode: TagDisplayMode, for tag: LightbulbTag) {
        guard let index = tags.firstIndex(where: { $0.id == tag.id }) else { return }
        tags[index].displayMode = mode
        tags[index].updatedAt = .now
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func rename(_ tag: LightbulbTag, to proposedName: String) {
        let name = TagNormalizer.displayName(proposedName, type: tag.type)
        let normalized = TagNormalizer.normalized(name)
        guard !normalized.isEmpty,
              let sourceIndex = tags.firstIndex(where: { $0.id == tag.id }) else {
            return
        }

        if let targetIndex = tags.firstIndex(where: { candidate in
            candidate.id != tag.id &&
            candidate.type == tag.type &&
            !candidate.isArchived &&
            (candidate.normalizedName == normalized || TagNormalizer.areSimilar(candidate.name, name))
        }) {
            mergeTag(sourceID: tag.id, into: tags[targetIndex].id, alias: tags[sourceIndex].name)
        } else {
            let oldName = tags[sourceIndex].name
            tags[sourceIndex].name = name
            tags[sourceIndex].normalizedName = normalized
            tags[sourceIndex].aliases = uniqueStrings(tags[sourceIndex].aliases + [oldName] + TagNormalizer.aliasCandidates(for: name))
            tags[sourceIndex].updatedAt = .now
            replaceTagName(oldName, with: name, type: tag.type, tagID: tag.id)
        }

        do {
            reconcileTagsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteTag(_ tag: LightbulbTag) {
        tags.removeAll { $0.id == tag.id }
        for index in items.indices {
            switch tag.type {
            case .entity:
                items[index].entityTagIDs.removeAll { $0 == tag.id }
                items[index].extractedEntities.removeAll { TagNormalizer.areSimilar($0, tag.name) }
            case .topic:
                items[index].topicTagIDs.removeAll { $0 == tag.id }
                items[index].suggestedTopics.removeAll { TagNormalizer.areSimilar($0, tag.name) }
            }
            items[index].generatedTags.removeAll { TagNormalizer.areSimilar($0, tag.name) }
        }
        do {
            reconcileTagsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func complete(_ item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let now = Date()
        items[index].isCompleted = true
        items[index].isArchived = true
        items[index].completedAt = now
        items[index].archivedAt = now
        items[index].updatedAt = now
        if selectedID == item.id {
            selectedID = activeItems.first?.id
        }
        do {
            reconcileTagsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func attachmentURL(for attachment: LightbulbAttachment) -> URL {
        attachmentsDirectory.appending(path: attachment.filename)
    }

    func handleIncomingURL(_ url: URL) async {
        guard url.scheme == "lightbulb" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let text = components?.queryItems?.first(where: { $0.name == "text" })?.value ?? url.absoluteString
        do {
            try await capture(text: text, link: nil, draftAttachments: [], sourceApp: "URL Scheme")
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshFromSharedStorage() async {
        do {
            try prepareDirectories()
            let signature = try archiveSignature()
            guard signature != lastArchiveSignature else { return }
            let currentSelection = selectedID
            try load()
            reconcileTagsWithItems()
            rebuildRelationships()
            selectedID = currentSelection.flatMap { item(id: $0)?.id } ?? activeItems.first?.id ?? items.first?.id
            try save()

            let pendingIDs = items
                .filter { $0.enrichmentState == .pending }
                .map(\.id)
            for id in pendingIDs {
                await enrich(itemID: id)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func enrich(itemID: UUID) async {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].enrichmentState = .pending
        items[index].enrichmentMessage = "Analyzing locally."
        try? save()

        let item = items[index]
        let draft = await enrichmentService.enrich(item: item, allItems: activeItems, existingTags: tags)
        guard let refreshedIndex = items.firstIndex(where: { $0.id == itemID }) else { return }

        let entityTagIDs = resolveTagIDs(for: draft.extractedEntities, type: .entity)
        let topicTagIDs = resolveTagIDs(for: draft.suggestedTopics, type: .topic)
        let entityNames = names(for: entityTagIDs)
        let topicNames = names(for: topicTagIDs)

        items[refreshedIndex].generatedTitle = draft.generatedTitle
        items[refreshedIndex].generatedSummary = draft.generatedSummary
        items[refreshedIndex].generatedTags = resolveKeywordNames(draft.generatedTags)
        items[refreshedIndex].extractedEntities = entityNames
        items[refreshedIndex].suggestedTopics = topicNames
        items[refreshedIndex].entityTagIDs = entityTagIDs
        items[refreshedIndex].topicTagIDs = topicTagIDs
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
        reconcileTagsWithItems()
        rebuildRelationships()
        try? save()
    }

    private func processCapturedItem(itemID: UUID) async {
        await recognizeAttachmentText(itemID: itemID)
        await enrich(itemID: itemID)
    }

    private func recognizeAttachmentText(itemID: UUID) async {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let attachments = items[index].attachments
        guard attachments.contains(where: { ($0.kind == .image || $0.kind == .screenshot) && $0.ocrText.isEmpty }) else {
            return
        }

        items[index].enrichmentMessage = "Reading attachment text."
        try? save()

        var updatedAttachments = attachments
        var didUpdate = false
        for attachmentIndex in updatedAttachments.indices {
            let attachment = updatedAttachments[attachmentIndex]
            guard (attachment.kind == .image || attachment.kind == .screenshot), attachment.ocrText.isEmpty else {
                continue
            }
            let url = attachmentURL(for: attachment)
            let data: Data
            do {
                data = try await Task.detached(priority: .utility) {
                    try Data(contentsOf: url)
                }.value
            } catch {
                continue
            }

            let ocrText = await Task.detached(priority: .utility) {
                await OCRService.recognizeText(in: data)
            }.value
            updatedAttachments[attachmentIndex].ocrText = ocrText
            updatedAttachments[attachmentIndex].imageDescription = ocrText.isEmpty
                ? "Image attachment. No readable text found."
                : "Image with readable text: \(ocrText.split(separator: "\n").prefix(2).joined(separator: " "))"
            didUpdate = true
        }

        guard didUpdate,
              let refreshedIndex = items.firstIndex(where: { $0.id == itemID }) else {
            return
        }
        items[refreshedIndex].attachments = updatedAttachments
        items[refreshedIndex].updatedAt = .now
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func rebuildRelationships() {
        var rebuilt = items
        for index in rebuilt.indices {
            guard !rebuilt[index].isArchived else { continue }
            let old = rebuilt[index].relationships
            let suggestions = enrichmentService.relationshipSuggestions(for: rebuilt[index], among: rebuilt.filter { !$0.isArchived })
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

    private func reconcileTagsWithItems() {
        deduplicateTags()

        for index in items.indices {
            let entityIDs = resolveTagIDs(
                for: items[index].extractedEntities,
                type: .entity,
                existingIDs: items[index].entityTagIDs
            )
            let topicIDs = resolveTagIDs(
                for: items[index].suggestedTopics,
                type: .topic,
                existingIDs: items[index].topicTagIDs
            )
            items[index].entityTagIDs = uniqueIDs(entityIDs)
            items[index].topicTagIDs = uniqueIDs(topicIDs)
            syncTagNames(forItemAt: index)
        }

        recalculateTagUsage()
        tags.sort(by: tagSort)
    }

    private func deduplicateTags() {
        var next: [LightbulbTag] = []
        var idMap: [UUID: UUID] = [:]

        for original in tags {
            var tag = original
            tag.name = TagNormalizer.displayName(tag.name, type: tag.type)
            tag.normalizedName = TagNormalizer.normalized(tag.name)
            tag.aliases = uniqueStrings(tag.aliases + TagNormalizer.aliasCandidates(for: tag.name))

            if let existingIndex = next.firstIndex(where: { existing in
                existing.type == tag.type &&
                (existing.normalizedName == tag.normalizedName || TagNormalizer.areSimilar(existing.name, tag.name))
            }) {
                idMap[tag.id] = next[existingIndex].id
                next[existingIndex].isFavorite = next[existingIndex].isFavorite || tag.isFavorite
                if tag.displayMode == .list {
                    next[existingIndex].displayMode = .list
                }
                next[existingIndex].isArchived = next[existingIndex].isArchived && tag.isArchived
                next[existingIndex].createdAt = min(next[existingIndex].createdAt, tag.createdAt)
                next[existingIndex].updatedAt = max(next[existingIndex].updatedAt, tag.updatedAt)
                next[existingIndex].aliases = uniqueStrings(next[existingIndex].aliases + tag.aliases + [tag.name])
            } else {
                next.append(tag)
            }
        }

        tags = next
        guard !idMap.isEmpty else { return }
        for index in items.indices {
            items[index].entityTagIDs = items[index].entityTagIDs.map { idMap[$0] ?? $0 }
            items[index].topicTagIDs = items[index].topicTagIDs.map { idMap[$0] ?? $0 }
        }
    }

    private func resolveTagIDs(
        for names: [String],
        type: LightbulbTagType,
        existingIDs: [UUID] = []
    ) -> [UUID] {
        var ids = existingIDs.filter { id in
            tag(id: id)?.type == type
        }
        for name in names {
            let cleaned = TagNormalizer.displayName(name, type: type)
            guard !TagNormalizer.normalized(cleaned).isEmpty else { continue }
            ids.append(ensureTag(named: cleaned, type: type))
        }
        return uniqueIDs(ids)
    }

    private func ensureTag(named name: String, type: LightbulbTagType) -> UUID {
        let displayName = TagNormalizer.displayName(name, type: type)
        if let index = reusableTagIndex(for: displayName, type: type) {
            tags[index].aliases = uniqueStrings(tags[index].aliases + TagNormalizer.aliasCandidates(for: displayName))
            return tags[index].id
        }

        let tag = LightbulbTag(
            name: displayName,
            type: type,
            aliases: TagNormalizer.aliasCandidates(for: displayName)
        )
        tags.append(tag)
        return tag.id
    }

    private func reusableTagIndex(for name: String, type: LightbulbTagType) -> Int? {
        let normalized = TagNormalizer.normalized(name)
        return tags.firstIndex { tag in
            guard tag.type == type, !tag.isArchived else { return false }
            if tag.normalizedName == normalized { return true }
            if tag.aliases.map(TagNormalizer.normalized).contains(normalized) { return true }
            if TagNormalizer.areSimilar(tag.name, name) { return true }
            return tag.aliases.contains { TagNormalizer.areSimilar($0, name) }
        }
    }

    private func recalculateTagUsage() {
        var counts: [UUID: Int] = [:]
        for item in activeItems {
            for id in Set(item.entityTagIDs + item.topicTagIDs) {
                counts[id, default: 0] += 1
            }
        }
        for index in tags.indices {
            tags[index].usageCount = counts[tags[index].id, default: 0]
        }
    }

    private func syncTagNames(forItemAt index: Int) {
        items[index].entityTagIDs = uniqueIDs(items[index].entityTagIDs.filter { tag(id: $0)?.type == .entity })
        items[index].topicTagIDs = uniqueIDs(items[index].topicTagIDs.filter { tag(id: $0)?.type == .topic })
        items[index].extractedEntities = names(for: items[index].entityTagIDs)
        items[index].suggestedTopics = names(for: items[index].topicTagIDs)
        items[index].generatedTags = resolveKeywordNames(items[index].generatedTags)
    }

    private func names(for ids: [UUID]) -> [String] {
        ids.compactMap { tag(id: $0)?.name }
    }

    private func resolveKeywordNames(_ values: [String]) -> [String] {
        let resolved = values.map { value in
            if let match = tags.first(where: { !$0.isArchived && TagNormalizer.areSimilar($0.name, value) }) {
                return match.name
            }
            return value
        }
        return uniqueStrings(resolved)
    }

    private func mergeTag(sourceID: UUID, into targetID: UUID, alias: String) {
        guard let targetIndex = tags.firstIndex(where: { $0.id == targetID }) else { return }
        tags[targetIndex].aliases = uniqueStrings(tags[targetIndex].aliases + [alias] + TagNormalizer.aliasCandidates(for: alias))
        tags[targetIndex].updatedAt = .now

        for index in items.indices {
            if items[index].entityTagIDs.contains(sourceID) {
                items[index].entityTagIDs.append(targetID)
                items[index].entityTagIDs.removeAll { $0 == sourceID }
            }
            if items[index].topicTagIDs.contains(sourceID) {
                items[index].topicTagIDs.append(targetID)
                items[index].topicTagIDs.removeAll { $0 == sourceID }
            }
        }
        tags.removeAll { $0.id == sourceID }
    }

    private func replaceTagName(_ oldName: String, with newName: String, type: LightbulbTagType, tagID: UUID) {
        for index in items.indices {
            let itemHasTag: Bool
            switch type {
            case .entity:
                itemHasTag = items[index].entityTagIDs.contains(tagID)
            case .topic:
                itemHasTag = items[index].topicTagIDs.contains(tagID)
            }
            guard itemHasTag else { continue }
            items[index].generatedTags = items[index].generatedTags.map {
                TagNormalizer.areSimilar($0, oldName) ? newName : $0
            }
        }
    }

    private func tagSort(_ lhs: LightbulbTag, _ rhs: LightbulbTag) -> Bool {
        if lhs.isFavorite != rhs.isFavorite {
            return lhs.isFavorite
        }
        if lhs.usageCount != rhs.usageCount {
            return lhs.usageCount > rhs.usageCount
        }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    private func uniqueIDs(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func uniqueStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = TagNormalizer.normalized(trimmed)
            guard !trimmed.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    private func persist(_ draftAttachments: [DraftAttachment]) async throws -> [LightbulbAttachment] {
        var attachments: [LightbulbAttachment] = []
        for draft in draftAttachments {
            let ext = UTType(mimeType: draft.mimeType)?.preferredFilenameExtension
                ?? URL(fileURLWithPath: draft.originalName).pathExtension
            let safeExtension = ext.isEmpty ? "dat" : ext
            let filename = "\(UUID().uuidString).\(safeExtension)"
            let url = attachmentsDirectory.appending(path: filename)
            try await Task.detached(priority: .userInitiated) {
                try draft.data.write(to: url, options: [.atomic])
            }.value

            let description = (draft.kind == .image || draft.kind == .screenshot)
                ? "Image attachment. Text recognition queued."
                : ""

            attachments.append(
                LightbulbAttachment(
                    kind: draft.kind,
                    filename: filename,
                    originalName: draft.originalName,
                    mimeType: draft.mimeType,
                    byteCount: draft.data.count,
                    ocrText: "",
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

    private func migrateLegacyStorageIfNeeded() throws {
        guard fileManager.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier) != nil,
              fileManager.fileExists(atPath: legacyArchiveURL.path(percentEncoded: false)) else {
            return
        }

        try fileManager.createDirectory(at: applicationDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)

        let legacyData = try Data(contentsOf: legacyArchiveURL)
        let legacyArchive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: legacyData)
        let currentArchive: LightbulbArchive
        if fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) {
            let currentData = try Data(contentsOf: archiveURL)
            currentArchive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: currentData)
        } else {
            currentArchive = LightbulbArchive(schemaVersion: 2, items: [], tags: [])
        }

        let existingIDs = Set(currentArchive.items.map(\.id))
        let missingItems = legacyArchive.items.filter { !existingIDs.contains($0.id) }
        if !missingItems.isEmpty || !fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) {
            let merged = LightbulbArchive(
                schemaVersion: max(2, currentArchive.schemaVersion, legacyArchive.schemaVersion),
                items: (currentArchive.items + missingItems).sorted { $0.createdAt > $1.createdAt },
                tags: currentArchive.tags + legacyArchive.tags
            )
            let data = try JSONEncoder.lightbulb.encode(merged)
            try data.write(to: archiveURL, options: [.atomic])
        }

        let legacyAttachments = legacyApplicationDirectory.appending(path: "Attachments", directoryHint: .isDirectory)
        guard fileManager.fileExists(atPath: legacyAttachments.path(percentEncoded: false)) else { return }
        let files = try fileManager.contentsOfDirectory(at: legacyAttachments, includingPropertiesForKeys: nil)
        for file in files {
            let destination = attachmentsDirectory.appending(path: file.lastPathComponent)
            if !fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
                try fileManager.copyItem(at: file, to: destination)
            }
        }
    }

    private func load() throws {
        guard fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) else {
            items = []
            tags = []
            lastArchiveSignature = nil
            return
        }
        let data = try Data(contentsOf: archiveURL)
        let archive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: data)
        items = archive.items.sorted { $0.createdAt > $1.createdAt }
        tags = archive.tags
        lastArchiveSignature = try archiveSignature()
    }

    private func save() throws {
        reconcileTagsWithItems()
        let archive = LightbulbArchive(schemaVersion: 2, items: items, tags: tags)
        let data = try JSONEncoder.lightbulb.encode(archive)
        try data.write(to: archiveURL, options: [.atomic])
        lastArchiveSignature = try archiveSignature()
    }

    private var applicationDirectory: URL {
        if let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier) {
            return groupURL.appending(path: "Lightbulb", directoryHint: .isDirectory)
        }
        return legacyApplicationDirectory
    }

    private var attachmentsDirectory: URL {
        applicationDirectory.appending(path: "Attachments", directoryHint: .isDirectory)
    }

    private var archiveURL: URL {
        applicationDirectory.appending(path: "lightbulbs.json")
    }

    private var legacyApplicationDirectory: URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Lightbulb", directoryHint: .isDirectory)
    }

    private var legacyArchiveURL: URL {
        legacyApplicationDirectory.appending(path: "lightbulbs.json")
    }

    private func archiveSignature() throws -> ArchiveSignature? {
        guard fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) else {
            return nil
        }
        let attributes = try fileManager.attributesOfItem(atPath: archiveURL.path(percentEncoded: false))
        let modifiedAt = attributes[.modificationDate] as? Date ?? .distantPast
        let size = attributes[.size] as? NSNumber
        return ArchiveSignature(modifiedAt: modifiedAt, size: size?.intValue ?? 0)
    }
}

private struct ArchiveSignature: Equatable {
    var modifiedAt: Date
    var size: Int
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
