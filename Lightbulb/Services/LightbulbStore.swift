import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class LightbulbStore {
    static let appGroupIdentifier = "group.com.cajcodes.lightbulb"

    var items: [LightbulbItem] = []
    var tags: [LightbulbTag] = []
    var circuits: [LightbulbCircuit] = []
    var selectedID: UUID?
    var focusedMapTagID: UUID?
    var focusedCircuitID: UUID?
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

    var activeCircuits: [LightbulbCircuit] {
        circuits
            .filter { !$0.isArchived && !$0.isProposed }
            .sorted(by: circuitSort)
    }

    var visibleCircuits: [LightbulbCircuit] {
        activeCircuits.filter { $0.usageCount > 0 || $0.isPinned }
    }

    func activeFeedItems(limit: Int = 48) -> [LightbulbItem] {
        let active = activeItems
        var result: [LightbulbItem] = []

        appendUnique(active.filter(\.isPinned).sorted { $0.updatedAt > $1.updatedAt }, to: &result)
        appendUnique(active.sorted { $0.createdAt > $1.createdAt }.prefix(24), to: &result)

        let recentlyActiveCircuitIDs = Set(
            active
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(30)
                .flatMap(\.circuitMemberships)
                .map(\.circuitID)
        )
        let circuitItems = active.filter { item in
            item.circuitMemberships.contains { recentlyActiveCircuitIDs.contains($0.circuitID) }
        }
        appendUnique(circuitItems.sorted { relationshipScore($0) > relationshipScore($1) }.prefix(18), to: &result)

        let resurfacing = active
            .filter { item in
                !result.contains(where: { $0.id == item.id }) &&
                !item.relationships.filter { !$0.dismissed }.isEmpty
            }
            .sorted { lhs, rhs in
                let lhsScore = relationshipScore(lhs) + ageNudge(lhs)
                let rhsScore = relationshipScore(rhs) + ageNudge(rhs)
                return lhsScore > rhsScore
            }
        appendUnique(resurfacing.prefix(8), to: &result)

        return Array(result.prefix(limit))
    }

    func bootstrap() async {
        guard !didLoad else { return }
        do {
            try migrateLegacyStorageIfNeeded()
            try prepareDirectories()
            try load()
            try drainIncomingCaptures()
            if items.isEmpty {
                selectedID = nil
                try save()
            } else {
                reconcileTagsWithItems()
                reconcileCircuitsWithItems()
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

    func archive(_ item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let now = Date()
        items[index].isArchived = true
        items[index].isCompleted = false
        items[index].archivedAt = now
        items[index].updatedAt = now
        if selectedID == item.id {
            selectedID = activeItems.first?.id
        }
        do {
            reconcileTagsWithItems()
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func restore(_ item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isArchived = false
        items[index].isCompleted = false
        items[index].archivedAt = nil
        items[index].completedAt = nil
        items[index].updatedAt = .now
        selectedID = item.id
        do {
            reconcileTagsWithItems()
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func delete(_ item: LightbulbItem) {
        permanentlyDelete(item)
    }

    func permanentlyDelete(_ item: LightbulbItem) {
        for attachment in item.attachments {
            try? fileManager.removeItem(at: attachmentURL(for: attachment))
        }
        items.removeAll { $0.id == item.id }
        for index in items.indices {
            items[index].dismissedRelationshipTargetIDs.removeAll { $0 == item.id }
            items[index].relationships.removeAll { $0.targetID == item.id }
        }
        if selectedID == item.id {
            selectedID = activeItems.first?.id ?? items.first?.id
        }
        do {
            reconcileTagsWithItems()
            reconcileCircuitsWithItems()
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
        let targetID = relationship.targetID
        items[itemIndex].relationships[relationshipIndex].dismissed = true
        items[itemIndex].relationships[relationshipIndex].accepted = false
        items[itemIndex].dismissedRelationshipTargetIDs = uniqueIDs(items[itemIndex].dismissedRelationshipTargetIDs + [targetID])
        items[itemIndex].updatedAt = .now
        if let targetIndex = items.firstIndex(where: { $0.id == targetID }) {
            items[targetIndex].dismissedRelationshipTargetIDs = uniqueIDs(items[targetIndex].dismissedRelationshipTargetIDs + [item.id])
            if let reverseIndex = items[targetIndex].relationships.firstIndex(where: { $0.targetID == item.id }) {
                items[targetIndex].relationships[reverseIndex].dismissed = true
                items[targetIndex].relationships[reverseIndex].accepted = false
            }
            items[targetIndex].updatedAt = .now
        }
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
        items[itemIndex].dismissedRelationshipTargetIDs.removeAll { $0 == target.id }
        items[targetIndex].dismissedRelationshipTargetIDs.removeAll { $0 == item.id }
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
            return searchResults(for: trimmed, includeArchived: true)
        }
        return sourceItems.filter { $0.searchableText.localizedCaseInsensitiveContains(trimmed) }
    }

    func searchResults(for query: String, includeArchived: Bool, limit: Int? = nil) -> [LightbulbItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = includeArchived ? items : activeItems
        guard !trimmed.isEmpty else {
            return Array(source.sorted { $0.createdAt > $1.createdAt }.prefix(limit ?? source.count))
        }
        let scored = source.compactMap { item -> (LightbulbItem, Double)? in
            let score = searchScore(query: trimmed, item: item)
            guard score > 0 else { return nil }
            return (item, score)
        }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.0.isArchived != rhs.0.isArchived { return !lhs.0.isArchived }
            return lhs.0.updatedAt > rhs.0.updatedAt
        }.map(\.0)
        return Array(sorted.prefix(limit ?? sorted.count))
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

    func circuit(id: UUID) -> LightbulbCircuit? {
        circuits.first { $0.id == id }
    }

    func circuits(for item: LightbulbItem) -> [LightbulbCircuit] {
        item.circuitMemberships
            .compactMap { membership in circuit(id: membership.circuitID) }
            .filter { !$0.isArchived }
            .sorted(by: circuitSort)
    }

    func membership(for item: LightbulbItem, circuitID: UUID) -> CircuitMembership? {
        item.circuitMemberships.first { $0.circuitID == circuitID }
    }

    func items(for circuit: LightbulbCircuit, includeArchived: Bool = false) -> [LightbulbItem] {
        items
            .filter { includeArchived || !$0.isArchived }
            .filter { item in
                item.circuitMemberships.contains { $0.circuitID == circuit.id }
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.createdAt > rhs.createdAt
            }
    }

    func circuitSearchResults(matching query: String, limit: Int = 8) -> [LightbulbCircuit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(activeCircuits.prefix(limit))
        }
        let normalized = TagNormalizer.normalized(trimmed)
        return Array(
            activeCircuits
                .filter { circuit in
                    circuit.name.localizedCaseInsensitiveContains(trimmed) ||
                    circuit.normalizedName.contains(normalized) ||
                    circuit.aliases.contains { $0.localizedCaseInsensitiveContains(trimmed) }
                }
                .prefix(limit)
        )
    }

    @discardableResult
    func createCircuit(named proposedName: String, kind: LightbulbCircuitKind = .idea, isPinned: Bool = false) -> LightbulbCircuit? {
        let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = TagNormalizer.normalized(name)
        guard !normalized.isEmpty else { return nil }
        let id = ensureCircuit(named: name, kind: kind, isPinned: isPinned)
        do {
            reconcileCircuitsWithItems()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
        return circuit(id: id)
    }

    @discardableResult
    func promoteTagToCircuit(_ tag: LightbulbTag) -> LightbulbCircuit? {
        let kind: LightbulbCircuitKind = tag.displayMode == .list ? .list : .idea
        let circuitID = ensureCircuit(named: tag.name, kind: kind, isPinned: tag.isFavorite)
        for index in items.indices where items[index].tagIDs(for: tag.type).contains(tag.id) {
            upsertCircuitMembership(
                itemIndex: index,
                circuitID: circuitID,
                source: .facetBackfill,
                isLocked: false,
                confidence: tag.isFavorite ? 0.92 : 0.74
            )
        }
        do {
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
        return circuit(id: circuitID)
    }

    func add(_ item: LightbulbItem, to circuit: LightbulbCircuit) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        upsertCircuitMembership(
            itemIndex: index,
            circuitID: circuit.id,
            source: .explicitUser,
            isLocked: true,
            confidence: 1
        )
        items[index].dismissedCircuitIDs.removeAll { $0 == circuit.id }
        items[index].updatedAt = .now
        do {
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func remove(_ item: LightbulbItem, from circuit: LightbulbCircuit) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].circuitMemberships.removeAll { $0.circuitID == circuit.id }
        items[index].dismissedCircuitIDs = uniqueIDs(items[index].dismissedCircuitIDs + [circuit.id])
        items[index].updatedAt = .now
        do {
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func rename(_ circuit: LightbulbCircuit, to proposedName: String) {
        guard let index = circuits.firstIndex(where: { $0.id == circuit.id }) else { return }
        let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = TagNormalizer.normalized(name)
        guard !normalized.isEmpty else { return }
        if let targetIndex = circuits.firstIndex(where: { candidate in
            candidate.id != circuit.id &&
            !candidate.isArchived &&
            candidate.normalizedName == normalized
        }) {
            mergeCircuit(sourceID: circuit.id, into: circuits[targetIndex].id, alias: circuits[index].name)
        } else {
            let oldName = circuits[index].name
            circuits[index].name = name
            circuits[index].normalizedName = normalized
            circuits[index].aliases = uniqueStrings(circuits[index].aliases + [oldName])
            circuits[index].symbolName = LightbulbCircuit.defaultSymbol(for: name, kind: circuits[index].kind)
            circuits[index].updatedAt = .now
        }
        do {
            reconcileCircuitsWithItems()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setKind(_ kind: LightbulbCircuitKind, for circuit: LightbulbCircuit) {
        guard let index = circuits.firstIndex(where: { $0.id == circuit.id }) else { return }
        circuits[index].kind = kind
        circuits[index].symbolName = LightbulbCircuit.defaultSymbol(for: circuits[index].name, kind: kind)
        circuits[index].updatedAt = .now
        do {
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func togglePinned(_ circuit: LightbulbCircuit) {
        guard let index = circuits.firstIndex(where: { $0.id == circuit.id }) else { return }
        circuits[index].isPinned.toggle()
        circuits[index].updatedAt = .now
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func generateSyntheticLibrary(count: Int) {
        let boundedCount = min(max(count, 100), 10_000)
        let now = Date()
        let circuitSpecs: [(String, LightbulbCircuitKind)] = [
            ("Lightbulb research", .idea),
            ("Black Harbour", .idea),
            ("Groceries", .list),
            ("Shop", .idea),
            ("Writing", .idea),
            ("House", .idea),
            ("Web research", .idea),
            ("To Do", .list)
        ]
        circuits = circuitSpecs.map { name, kind in
            LightbulbCircuit(name: name, kind: kind, isPinned: name == "Lightbulb research" || name == "Groceries")
        }
        let circuitIDs = Dictionary(uniqueKeysWithValues: circuits.map { ($0.name, $0.id) })

        items = (0..<boundedCount).map { index in
            let spec = circuitSpecs[index % circuitSpecs.count]
            let circuitID = circuitIDs[spec.0]!
            let isList = spec.1 == .list
            let createdAt = now.addingTimeInterval(Double(-index) * 2_700)
            let raw: String
            if spec.0 == "Groceries" {
                raw = ["milk", "eggs", "coffee", "beans", "paper towels", "bananas"][index % 6]
            } else if spec.0 == "Black Harbour" {
                raw = "Character note \(index): a dockside clue that changes how the town remembers the missing boat."
            } else if spec.0 == "Lightbulb research" {
                raw = "Research note \(index): capture should save instantly, then sort into circuits after the fact."
            } else {
                raw = "\(spec.0) note \(index): useful saved thought with enough detail to search later."
            }
            return LightbulbItem(
                rawText: raw,
                generatedTitle: isList ? raw.capitalized : "\(spec.0) \(index)",
                generatedSummary: isList ? "Checklist item saved for later." : "Synthetic scale-test bulb for \(spec.0).",
                generatedTags: [spec.0],
                suggestedTopics: [spec.0],
                captureKind: isList ? "list item" : "idea",
                captureIntent: isList ? "buy" : "remember",
                timeSensitivity: isList ? "soon" : "someday",
                enrichmentConfidence: 0.8,
                circuitMemberships: [
                    CircuitMembership(
                        circuitID: circuitID,
                        source: .imported,
                        isLocked: false,
                        confidence: 0.9,
                        createdAt: createdAt,
                        updatedAt: createdAt
                    )
                ],
                createdAt: createdAt,
                updatedAt: createdAt,
                provenance: [
                    ProvenanceFact(label: "Source", value: "Scale Test", inferred: false)
                ]
            )
        }
        selectedID = items.first?.id
        do {
            reconcileCircuitsWithItems()
            if boundedCount > 2_000 {
                seedSyntheticRelationships()
            } else {
                rebuildRelationships()
            }
            try save()
        } catch {
            lastError = error.localizedDescription
        }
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
            reconcileCircuitsWithItems()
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
            let hasIncoming = try hasIncomingCaptures()
            guard signature != lastArchiveSignature || hasIncoming else { return }
            let currentSelection = selectedID
            try load()
            try drainIncomingCaptures()
            reconcileTagsWithItems()
            reconcileCircuitsWithItems()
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
        items[refreshedIndex].captureKind = draft.captureKind
        items[refreshedIndex].captureIntent = draft.captureIntent
        items[refreshedIndex].timeSensitivity = draft.timeSensitivity
        items[refreshedIndex].enrichmentConfidence = draft.confidence
        items[refreshedIndex].entityTagIDs = entityTagIDs
        items[refreshedIndex].topicTagIDs = topicTagIDs
        applyCircuitSuggestions(draft: draft, itemIndex: refreshedIndex)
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
        let activeItems = items.filter { !$0.isArchived }
        let candidateIndex = RelationshipCandidateIndex(items: activeItems)
        for index in rebuilt.indices {
            guard !rebuilt[index].isArchived else { continue }
            guard !isListItem(rebuilt[index]) else {
                rebuilt[index].relationships = rebuilt[index].relationships.filter(\.accepted)
                continue
            }
            let old = rebuilt[index].relationships
            let tombstones = Set(rebuilt[index].dismissedRelationshipTargetIDs)
            let candidates = candidateIndex.candidates(for: rebuilt[index], excluding: tombstones, limit: 60)
                .filter { !tombstones.contains($0.id) && !isListItem($0) }
            let suggestions = enrichmentService.relationshipSuggestions(for: rebuilt[index], among: candidates)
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
            next.removeAll { tombstones.contains($0.targetID) }
            let existingTargetIDs = Set(next.map(\.targetID))
            let acceptedManual = old.filter { relationship in
                relationship.accepted &&
                relationship.reason == manualRelationshipReason &&
                !existingTargetIDs.contains(relationship.targetID)
            }
            next.append(contentsOf: acceptedManual)
            rebuilt[index].relationships = Array(
                next
                    .sorted { lhs, rhs in
                        if lhs.accepted != rhs.accepted { return lhs.accepted }
                        return lhs.strength > rhs.strength
                    }
                    .prefix(8)
            )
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

    private func applyCircuitSuggestions(draft: EnrichmentDraft, itemIndex: Int) {
        guard items.indices.contains(itemIndex) else { return }
        let locked = items[itemIndex].circuitMemberships.filter { membership in
            membership.isLocked && circuit(id: membership.circuitID) != nil
        }
        let dismissed = Set(items[itemIndex].dismissedCircuitIDs)
        var next = locked
        var proposedNames = draft.suggestedCircuitNames
        if !draft.proposedCircuitName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            proposedNames.append(draft.proposedCircuitName)
        }

        if proposedNames.isEmpty {
            proposedNames = inferredCircuitNames(for: items[itemIndex])
        }

        for name in proposedNames {
            let kind = inferredCircuitKind(for: name, item: items[itemIndex])
            let confidence = circuitConfidence(for: name, item: items[itemIndex], draftConfidence: draft.confidence)
            guard confidence >= 0.62 || kind == .list else { continue }
            let circuitID = ensureCircuit(named: name, kind: kind)
            guard !dismissed.contains(circuitID),
                  !next.contains(where: { $0.circuitID == circuitID }) else {
                continue
            }
            next.append(
                CircuitMembership(
                    circuitID: circuitID,
                    source: .modelSuggestion,
                    isLocked: false,
                    confidence: confidence
                )
            )
        }

        for circuit in matchingExistingCircuits(for: items[itemIndex]) {
            guard !dismissed.contains(circuit.id),
                  !next.contains(where: { $0.circuitID == circuit.id }) else {
                continue
            }
            next.append(
                CircuitMembership(
                    circuitID: circuit.id,
                    source: .modelSuggestion,
                    isLocked: false,
                    confidence: 0.78
                )
            )
        }

        items[itemIndex].circuitMemberships = uniqueMemberships(next)
    }

    private func reconcileCircuitsWithItems() {
        deduplicateCircuits()

        for index in items.indices {
            items[index].circuitMemberships = uniqueMemberships(
                items[index].circuitMemberships.filter { membership in
                    circuit(id: membership.circuitID) != nil &&
                    !items[index].dismissedCircuitIDs.contains(membership.circuitID)
                }
            )

            let lockedIDs = Set(items[index].circuitMemberships.filter(\.isLocked).map(\.circuitID))
            let existingIDs = Set(items[index].circuitMemberships.map(\.circuitID))
            for circuit in matchingExistingCircuits(for: items[index]) {
                guard !existingIDs.contains(circuit.id),
                      !lockedIDs.contains(circuit.id),
                      !items[index].dismissedCircuitIDs.contains(circuit.id) else {
                    continue
                }
                items[index].circuitMemberships.append(
                    CircuitMembership(
                        circuitID: circuit.id,
                        source: .modelSuggestion,
                        isLocked: false,
                        confidence: 0.72
                    )
                )
            }

            if items[index].circuitMemberships.isEmpty {
                for name in inferredCircuitNames(for: items[index]) {
                    let kind = inferredCircuitKind(for: name, item: items[index])
                    guard kind == .list || shouldPromoteToCircuit(name) else { continue }
                    let circuitID = ensureCircuit(named: name, kind: kind)
                    guard !items[index].dismissedCircuitIDs.contains(circuitID) else { continue }
                    items[index].circuitMemberships.append(
                        CircuitMembership(
                            circuitID: circuitID,
                            source: .facetBackfill,
                            isLocked: false,
                            confidence: kind == .list ? 0.94 : 0.7
                        )
                    )
                }
            }
        }

        recalculateCircuitUsage()
        circuits.sort(by: circuitSort)
    }

    private func deduplicateCircuits() {
        var next: [LightbulbCircuit] = []
        var idMap: [UUID: UUID] = [:]

        for original in circuits {
            var circuit = original
            circuit.name = circuit.name.trimmingCharacters(in: .whitespacesAndNewlines)
            circuit.normalizedName = TagNormalizer.normalized(circuit.name)
            guard !circuit.normalizedName.isEmpty else { continue }

            if let existingIndex = next.firstIndex(where: { existing in
                existing.normalizedName == circuit.normalizedName ||
                existing.aliases.map(TagNormalizer.normalized).contains(circuit.normalizedName)
            }) {
                idMap[circuit.id] = next[existingIndex].id
                next[existingIndex].isPinned = next[existingIndex].isPinned || circuit.isPinned
                next[existingIndex].kind = next[existingIndex].kind == .list || circuit.kind == .list ? .list : .idea
                next[existingIndex].isArchived = next[existingIndex].isArchived && circuit.isArchived
                next[existingIndex].isProposed = next[existingIndex].isProposed && circuit.isProposed
                next[existingIndex].createdAt = min(next[existingIndex].createdAt, circuit.createdAt)
                next[existingIndex].updatedAt = max(next[existingIndex].updatedAt, circuit.updatedAt)
                next[existingIndex].aliases = uniqueStrings(next[existingIndex].aliases + circuit.aliases + [circuit.name])
            } else {
                next.append(circuit)
            }
        }

        circuits = next
        guard !idMap.isEmpty else { return }
        for index in items.indices {
            items[index].circuitMemberships = items[index].circuitMemberships.map { membership in
                var membership = membership
                membership.circuitID = idMap[membership.circuitID] ?? membership.circuitID
                return membership
            }
            items[index].dismissedCircuitIDs = items[index].dismissedCircuitIDs.map { idMap[$0] ?? $0 }
        }
    }

    @discardableResult
    private func ensureCircuit(named proposedName: String, kind: LightbulbCircuitKind, isPinned: Bool = false) -> UUID {
        let name = normalizedCircuitDisplayName(proposedName, kind: kind)
        let normalized = TagNormalizer.normalized(name)
        if let index = circuits.firstIndex(where: { circuit in
            circuit.normalizedName == normalized ||
            circuit.aliases.map(TagNormalizer.normalized).contains(normalized)
        }) {
            circuits[index].kind = circuits[index].kind == .list || kind == .list ? .list : circuits[index].kind
            circuits[index].isPinned = circuits[index].isPinned || isPinned
            circuits[index].isArchived = false
            circuits[index].updatedAt = .now
            return circuits[index].id
        }

        let circuit = LightbulbCircuit(
            name: name,
            kind: kind,
            isPinned: isPinned
        )
        circuits.append(circuit)
        return circuit.id
    }

    private func upsertCircuitMembership(
        itemIndex: Int,
        circuitID: UUID,
        source: CircuitMembershipSource,
        isLocked: Bool,
        confidence: Double
    ) {
        guard items.indices.contains(itemIndex) else { return }
        if let membershipIndex = items[itemIndex].circuitMemberships.firstIndex(where: { $0.circuitID == circuitID }) {
            items[itemIndex].circuitMemberships[membershipIndex].source = source
            items[itemIndex].circuitMemberships[membershipIndex].isLocked = isLocked
            items[itemIndex].circuitMemberships[membershipIndex].confidence = confidence
            items[itemIndex].circuitMemberships[membershipIndex].updatedAt = .now
        } else {
            items[itemIndex].circuitMemberships.append(
                CircuitMembership(
                    circuitID: circuitID,
                    source: source,
                    isLocked: isLocked,
                    confidence: confidence
                )
            )
        }
    }

    private func mergeCircuit(sourceID: UUID, into targetID: UUID, alias: String) {
        guard let targetIndex = circuits.firstIndex(where: { $0.id == targetID }) else { return }
        circuits[targetIndex].aliases = uniqueStrings(circuits[targetIndex].aliases + [alias])
        circuits[targetIndex].updatedAt = .now
        for index in items.indices {
            if items[index].circuitMemberships.contains(where: { $0.circuitID == sourceID }) {
                items[index].circuitMemberships.removeAll { $0.circuitID == sourceID }
                upsertCircuitMembership(
                    itemIndex: index,
                    circuitID: targetID,
                    source: .explicitUser,
                    isLocked: true,
                    confidence: 1
                )
            }
            items[index].dismissedCircuitIDs = items[index].dismissedCircuitIDs.map { $0 == sourceID ? targetID : $0 }
        }
        circuits.removeAll { $0.id == sourceID }
    }

    private func recalculateCircuitUsage() {
        var counts: [UUID: Int] = [:]
        for item in activeItems {
            for membership in item.circuitMemberships {
                counts[membership.circuitID, default: 0] += 1
            }
        }
        for index in circuits.indices {
            circuits[index].usageCount = counts[circuits[index].id, default: 0]
        }
    }

    private func matchingExistingCircuits(for item: LightbulbItem) -> [LightbulbCircuit] {
        let searchable = item.searchableText
        let values = item.suggestedTopics + item.generatedTags + item.extractedEntities
        return activeCircuits.filter { circuit in
            guard !item.dismissedCircuitIDs.contains(circuit.id) else { return false }
            if searchable.localizedCaseInsensitiveContains(circuit.name) { return true }
            if values.contains(where: { TagNormalizer.areSimilar($0, circuit.name) }) { return true }
            return circuit.aliases.contains { searchable.localizedCaseInsensitiveContains($0) }
        }
    }

    private func inferredCircuitNames(for item: LightbulbItem) -> [String] {
        let values = item.suggestedTopics + item.generatedTags
        let listNames = values.filter { inferredCircuitKind(for: $0, item: item) == .list }
        if !listNames.isEmpty { return uniqueStrings(listNames.map(listCircuitName)) }
        return uniqueStrings(values.filter(shouldPromoteToCircuit))
    }

    private func inferredCircuitKind(for name: String, item: LightbulbItem) -> LightbulbCircuitKind {
        let normalized = TagNormalizer.normalized(name)
        let text = TagNormalizer.normalized(item.searchableText)
        if normalized.contains("grocery") ||
            normalized.contains("shopping") ||
            normalized.contains("todo") ||
            normalized.contains("checklist") ||
            text.contains("pick up") ||
            text.contains("buy ") ||
            item.captureIntent == "buy" {
            return .list
        }
        return .idea
    }

    private func listCircuitName(_ name: String) -> String {
        let normalized = TagNormalizer.normalized(name)
        if normalized.contains("grocery") || normalized.contains("shopping") {
            return "Groceries"
        }
        if normalized.contains("todo") || normalized.contains("task") || normalized.contains("checklist") {
            return "To Do"
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New List" : trimmed
    }

    private func normalizedCircuitDisplayName(_ name: String, kind: LightbulbCircuitKind) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return kind == .list ? "New List" : "New Circuit"
        }
        if kind == .list {
            return listCircuitName(trimmed)
        }
        return trimmed
    }

    private func shouldPromoteToCircuit(_ name: String) -> Bool {
        let normalized = TagNormalizer.normalized(name)
        guard normalized.count > 3 else { return false }
        if Self.genericFacetNames.contains(normalized) { return false }
        if normalized.contains("research") || normalized.contains("project") || normalized.contains("novel") || normalized.contains("book") {
            return true
        }
        if activeCircuits.contains(where: { TagNormalizer.areSimilar($0.name, name) }) {
            return true
        }
        return false
    }

    private func circuitConfidence(for name: String, item: LightbulbItem, draftConfidence: Double) -> Double {
        if inferredCircuitKind(for: name, item: item) == .list { return 0.96 }
        if matchingExistingCircuits(for: item).contains(where: { TagNormalizer.areSimilar($0.name, name) }) { return 0.86 }
        if shouldPromoteToCircuit(name) { return max(0.66, draftConfidence) }
        return min(0.58, draftConfidence)
    }

    private func uniqueMemberships(_ memberships: [CircuitMembership]) -> [CircuitMembership] {
        var byID: [UUID: CircuitMembership] = [:]
        for membership in memberships {
            if let existing = byID[membership.circuitID] {
                if membership.isLocked && !existing.isLocked {
                    byID[membership.circuitID] = membership
                } else if membership.confidence > existing.confidence {
                    byID[membership.circuitID] = membership
                }
            } else {
                byID[membership.circuitID] = membership
            }
        }
        return Array(byID.values).sorted { lhs, rhs in
            if lhs.isLocked != rhs.isLocked { return lhs.isLocked }
            return lhs.confidence > rhs.confidence
        }
    }

    private func seedSyntheticRelationships() {
        let grouped = Dictionary(grouping: items.indices) { index in
            items[index].circuitMemberships.first?.circuitID
        }
        for (_, indices) in grouped {
            let ordered = indices.sorted { items[$0].createdAt > items[$1].createdAt }
            for (offset, index) in ordered.enumerated() {
                guard !isListItem(items[index]) else {
                    items[index].relationships = []
                    continue
                }
                let neighbors = [offset + 1, offset + 2]
                    .filter { ordered.indices.contains($0) }
                    .map { ordered[$0] }
                items[index].relationships = neighbors.map { neighborIndex in
                    RelationshipSuggestion(
                        targetID: items[neighborIndex].id,
                        targetTitle: items[neighborIndex].displayTitle,
                        reason: "Useful because both belong to the same circuit.",
                        strength: 0.72
                    )
                }
            }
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

    private func appendUnique<S: Sequence>(_ source: S, to result: inout [LightbulbItem]) where S.Element == LightbulbItem {
        var seen = Set(result.map(\.id))
        for item in source where seen.insert(item.id).inserted {
            result.append(item)
        }
    }

    private func relationshipScore(_ item: LightbulbItem) -> Double {
        item.relationships
            .filter { !$0.dismissed }
            .reduce(0) { total, relationship in
                total + relationship.strength + (relationship.accepted ? 0.5 : 0)
            }
    }

    private func ageNudge(_ item: LightbulbItem) -> Double {
        let days = max(1, Date.now.timeIntervalSince(item.createdAt) / 86_400)
        return min(0.5, log(days) / 10)
    }

    private func searchScore(query: String, item: LightbulbItem) -> Double {
        let normalizedQuery = query.lowercased()
        let queryTerms = Set(enrichmentService.keywords(from: query))
        let searchable = item.searchableText.lowercased()
        var score: Double = 0

        if searchable.localizedCaseInsensitiveContains(normalizedQuery) {
            score += 2.6
        }
        if item.displayTitle.localizedCaseInsensitiveContains(query) {
            score += 1.4
        }

        let itemTerms = Set(enrichmentService.keywords(from: item.searchableText))
        let overlap = queryTerms.intersection(itemTerms)
        if !queryTerms.isEmpty {
            score += Double(overlap.count) / Double(queryTerms.count) * 1.8
        }

        for circuit in circuits(for: item) {
            if circuit.name.localizedCaseInsensitiveContains(query) ||
                query.localizedCaseInsensitiveContains(circuit.name) {
                score += 1.6
            }
        }

        let facetText = (item.suggestedTopics + item.extractedEntities + item.generatedTags).joined(separator: " ")
        if facetText.localizedCaseInsensitiveContains(query) {
            score += 1.1
        }

        if enrichmentService.matchesMeaning(query: query, item: item) {
            score += 0.9
        }

        if item.hasAttachment && ["screenshot", "photo", "image", "subtitle", "file"].contains(where: normalizedQuery.contains) {
            score += 0.7
        }

        if item.isPinned { score += 0.35 }
        if item.isArchived { score -= 0.2 }
        return score
    }

    private func relationshipCandidates(for item: LightbulbItem, in pool: [LightbulbItem]) -> [LightbulbItem] {
        let sourceTerms = Set(enrichmentService.keywords(from: item.searchableText))
        let sourceCircuits = Set(item.circuitMemberships.map(\.circuitID))
        let sourceFacets = Set((item.suggestedTopics + item.extractedEntities).map(TagNormalizer.normalized))
        let sourceDomain = item.sourceURL?.host() ?? item.linkURL?.host()

        let scored = pool.compactMap { candidate -> (LightbulbItem, Double)? in
            guard candidate.id != item.id, !candidate.isArchived else { return nil }
            var score: Double = 0
            let sharedCircuits = sourceCircuits.intersection(Set(candidate.circuitMemberships.map(\.circuitID))).count
            score += Double(sharedCircuits) * 1.3

            let candidateFacets = Set((candidate.suggestedTopics + candidate.extractedEntities).map(TagNormalizer.normalized))
            score += Double(sourceFacets.intersection(candidateFacets).count) * 0.75

            let candidateTerms = Set(enrichmentService.keywords(from: candidate.searchableText))
            let termOverlap = sourceTerms.intersection(candidateTerms).count
            score += min(1.0, Double(termOverlap) / 4.0)

            if let sourceDomain,
               sourceDomain == (candidate.sourceURL?.host() ?? candidate.linkURL?.host()) {
                score += 0.7
            }

            let hoursApart = abs(item.createdAt.timeIntervalSince(candidate.createdAt)) / 3600
            if hoursApart < 6 { score += 0.25 }
            if item.relationships.contains(where: { $0.targetID == candidate.id && $0.accepted }) {
                score += 4
            }

            guard score > 0.25 else { return nil }
            return (candidate, score)
        }

        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(60)
            .map(\.0)
    }

    private func isListItem(_ item: LightbulbItem) -> Bool {
        circuits(for: item).contains { $0.kind == .list }
    }

    private func circuitSort(_ lhs: LightbulbCircuit, _ rhs: LightbulbCircuit) -> Bool {
        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
        if lhs.kind != rhs.kind { return lhs.kind == .idea }
        if lhs.usageCount != rhs.usageCount { return lhs.usageCount > rhs.usageCount }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    private static let genericFacetNames: Set<String> = [
        "capture flow",
        "design",
        "personal note",
        "personal notes",
        "web research",
        "business development",
        "apple intelligence",
        "inbox",
        "idea",
        "ideas",
        "misc",
        "other",
        "reference",
        "task"
    ]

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
        try fileManager.createDirectory(at: incomingDirectory, withIntermediateDirectories: true)
    }

    private func hasIncomingCaptures() throws -> Bool {
        guard fileManager.fileExists(atPath: incomingDirectory.path(percentEncoded: false)) else {
            return false
        }
        return try fileManager.contentsOfDirectory(at: incomingDirectory, includingPropertiesForKeys: nil)
            .contains { $0.pathExtension == "json" }
    }

    private func drainIncomingCaptures() throws {
        guard fileManager.fileExists(atPath: incomingDirectory.path(percentEncoded: false)) else {
            return
        }
        let files = try fileManager.contentsOfDirectory(at: incomingDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return }

        var didInsert = false
        for file in files {
            let data = try Data(contentsOf: file)
            let capture = try JSONDecoder.lightbulb.decode(IncomingSharedCapture.self, from: data)
            if !items.contains(where: { $0.id == capture.id }) {
                let item = LightbulbItem(
                    id: capture.id,
                    rawText: capture.rawText,
                    linkURL: capture.linkURL,
                    sourceApp: capture.sourceApp,
                    sourceURL: capture.sourceURL,
                    attachments: capture.attachments,
                    enrichmentState: .pending,
                    enrichmentMessage: capture.attachments.isEmpty
                        ? "Shared capture saved. Enrichment queued."
                        : "Shared capture saved. Attachment text recognition queued.",
                    createdAt: capture.createdAt,
                    updatedAt: capture.createdAt,
                    provenance: capture.provenance
                )
                items.insert(item, at: 0)
                selectedID = item.id
                didInsert = true
            }
            try? fileManager.removeItem(at: file)
        }

        if didInsert {
            items.sort { $0.createdAt > $1.createdAt }
        }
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
            currentArchive = LightbulbArchive(schemaVersion: 3, items: [], tags: [], circuits: [])
        }

        let existingIDs = Set(currentArchive.items.map(\.id))
        let missingItems = legacyArchive.items.filter { !existingIDs.contains($0.id) }
        if !missingItems.isEmpty || !fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) {
            let merged = LightbulbArchive(
                schemaVersion: max(3, currentArchive.schemaVersion, legacyArchive.schemaVersion),
                items: (currentArchive.items + missingItems).sorted { $0.createdAt > $1.createdAt },
                tags: currentArchive.tags + legacyArchive.tags,
                circuits: currentArchive.circuits + legacyArchive.circuits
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
            circuits = []
            lastArchiveSignature = nil
            return
        }
        let data = try Data(contentsOf: archiveURL)
        let archive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: data)
        items = archive.items.sorted { $0.createdAt > $1.createdAt }
        tags = archive.tags
        circuits = archive.circuits
        lastArchiveSignature = try archiveSignature()
    }

    private func save() throws {
        reconcileTagsWithItems()
        reconcileCircuitsWithItems()
        let archive = LightbulbArchive(schemaVersion: 3, items: items, tags: tags, circuits: circuits)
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

    private var incomingDirectory: URL {
        applicationDirectory.appending(path: "Incoming", directoryHint: .isDirectory)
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

private struct RelationshipCandidateIndex {
    private let lookup: [UUID: LightbulbItem]
    private let byCircuit: [UUID: [UUID]]
    private let byFacet: [String: [UUID]]
    private let byDomain: [String: [UUID]]
    private let recentIDs: [UUID]

    init(items: [LightbulbItem]) {
        lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        recentIDs = items
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(120)
            .map(\.id)

        var circuitIndex: [UUID: [UUID]] = [:]
        var facetIndex: [String: [UUID]] = [:]
        var domainIndex: [String: [UUID]] = [:]

        for item in items {
            for membership in item.circuitMemberships {
                circuitIndex[membership.circuitID, default: []].append(item.id)
            }
            for facet in item.suggestedTopics + item.extractedEntities {
                let normalized = TagNormalizer.normalized(facet)
                guard !normalized.isEmpty else { continue }
                facetIndex[normalized, default: []].append(item.id)
            }
            if let domain = item.sourceURL?.host() ?? item.linkURL?.host() {
                domainIndex[domain, default: []].append(item.id)
            }
        }

        byCircuit = circuitIndex
        byFacet = facetIndex
        byDomain = domainIndex
    }

    func candidates(for item: LightbulbItem, excluding excludedIDs: Set<UUID>, limit: Int) -> [LightbulbItem] {
        var scores: [UUID: Double] = [:]

        func add(_ ids: [UUID], score: Double) {
            for id in ids where id != item.id && !excludedIDs.contains(id) {
                scores[id, default: 0] += score
            }
        }

        for membership in item.circuitMemberships {
            add(byCircuit[membership.circuitID] ?? [], score: membership.isLocked ? 2.2 : 1.5)
        }
        for facet in item.suggestedTopics + item.extractedEntities {
            add(byFacet[TagNormalizer.normalized(facet)] ?? [], score: 0.9)
        }
        if let domain = item.sourceURL?.host() ?? item.linkURL?.host() {
            add(byDomain[domain] ?? [], score: 0.75)
        }
        let acceptedIDs = item.relationships
            .filter(\.accepted)
            .map(\.targetID)
        add(acceptedIDs, score: 5)
        add(recentIDs, score: 0.18)

        return scores
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                let lhsDate = lookup[lhs.key]?.createdAt ?? .distantPast
                let rhsDate = lookup[rhs.key]?.createdAt ?? .distantPast
                return lhsDate > rhsDate
            }
            .prefix(limit)
            .compactMap { lookup[$0.key] }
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
