import Foundation
import Observation
import UniformTypeIdentifiers
import WidgetKit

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
    var shouldOpenCapture = false
    var capturePresentationRequestID: UUID?
    var searchText = ""
    var lastError: String?
    var recoveryMessage: String?
    var didLoad = false
    var isSaving = false
    var lastSavedAt: Date?
    var lastWidgetSnapshotAt: Date?
    var lastExportURL: URL?

    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let applicationDirectoryOverride: URL?
    @ObservationIgnored private let disablesSystemIntegrations: Bool
    @ObservationIgnored private let enrichmentService = EnrichmentService()
    @ObservationIgnored private let meaningVectorService = MeaningVectorService()
    @ObservationIgnored private let meaningVectorSidecar = MeaningVectorSidecar()
    @ObservationIgnored private let spotlightIndexer = SpotlightIndexingService()
    @ObservationIgnored private let notificationCoordinator = TimelyNotificationCoordinator()
    @ObservationIgnored private let linkMetadataFetcher = LinkMetadataFetcher()
    @ObservationIgnored private let manualRelationshipReason = "Manually related by you."
    @ObservationIgnored private var lastArchiveSignature: ArchiveSignature?
    @ObservationIgnored private var pendingSaveTask: Task<Void, Never>?
    @ObservationIgnored private var lastSpotlightRefresh: Date?

    init(fileManager: FileManager = .default, storageDirectory: URL? = nil) {
        self.fileManager = fileManager
        applicationDirectoryOverride = storageDirectory
        disablesSystemIntegrations = storageDirectory != nil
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

    var persistenceSummary: String {
        if let recoveryMessage {
            return recoveryMessage
        }
        let savedText = lastSavedAt.map { "Saved \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not saved yet"
        let snapshotText = lastWidgetSnapshotAt.map { "snapshot \($0.formatted(date: .omitted, time: .shortened))" } ?? "snapshot pending"
        return "\(savedText); \(snapshotText)"
    }

    var syncSummary: String {
        "Off in this build. Use backup export/import between devices."
    }

    var isSpotlightEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "lightbulb.spotlight.enabled") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "lightbulb.spotlight.enabled")
            Task {
                if newValue {
                    await refreshSystemIndexesAndNotifications()
                } else {
                    await spotlightIndexer.clear()
                }
            }
        }
    }

    var areTimelyNotificationsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lightbulb.notifications.nudges.enabled") }
        set {
            UserDefaults.standard.set(newValue, forKey: "lightbulb.notifications.nudges.enabled")
            Task { await refreshSystemIndexesAndNotifications() }
        }
    }

    var isDailyDigestEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lightbulb.notifications.digest.enabled") }
        set {
            UserDefaults.standard.set(newValue, forKey: "lightbulb.notifications.digest.enabled")
            Task { await refreshSystemIndexesAndNotifications() }
        }
    }

    var hideNotificationContent: Bool {
        get { UserDefaults.standard.bool(forKey: "lightbulb.notifications.hideContent") }
        set {
            UserDefaults.standard.set(newValue, forKey: "lightbulb.notifications.hideContent")
            Task { await refreshSystemIndexesAndNotifications() }
        }
    }

    var isAppLockEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "lightbulb.lock.enabled") }
        set { UserDefaults.standard.set(newValue, forKey: "lightbulb.lock.enabled") }
    }

    var hasCompletedOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: "lightbulb.onboarding.complete") }
        set { UserDefaults.standard.set(newValue, forKey: "lightbulb.onboarding.complete") }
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

    func needsDecisionItems() -> [LightbulbItem] {
        activeItems
            .filter { item in
                item.enrichmentState == .failed ||
                item.circuitMemberships.contains(where: \.needsConfirmation)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func timelyItems(limit: Int = 8) -> [LightbulbItem] {
        let cutoff = Date.now.addingTimeInterval(-2 * 86_400)
        return Array(
            activeItems
                .filter { item in
                    guard !item.isPinned else { return false }
                    if item.timeSensitivity == "now" { return true }
                    return item.timeSensitivity == "soon" && item.createdAt <= cutoff
                }
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(limit)
        )
    }

    func recentItems(limit: Int = 24, excluding excludedIDs: Set<UUID> = []) -> [LightbulbItem] {
        Array(
            activeItems
                .filter { !excludedIDs.contains($0.id) }
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(limit)
        )
    }

    func resurfacedItems(limit: Int = 3, excluding excludedIDs: Set<UUID> = []) -> [ResurfacedLightbulb] {
        let now = Date.now
        let recentCutoff = now.addingTimeInterval(-7 * 86_400)
        let recent = Array(
            activeItems
                .filter { $0.createdAt >= recentCutoff || $0.updatedAt >= recentCutoff }
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(48)
        )
        let recentVectors = recent.map(\.meaningVector).filter { !$0.isEmpty }
        let daySeed = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        let candidateLimit = max(limit * 80, 240)
        let candidates = Array(
            activeItems
                .filter { item in
                    !excludedIDs.contains(item.id) &&
                    !item.isPinned &&
                    item.createdAt < recentCutoff &&
                    item.resurfacingSuppressedUntil.map({ $0 > now }) != true
                }
                .sorted { lhs, rhs in
                    let lhsNear = capturedNearThisDate(lhs)
                    let rhsNear = capturedNearThisDate(rhs)
                    if lhsNear != rhsNear { return lhsNear }
                    return lhs.updatedAt > rhs.updatedAt
                }
                .prefix(candidateLimit)
        )

        let scored = candidates.compactMap { item -> (ResurfacedLightbulb, Double)? in
            let relationship = strongestRecentRelationship(for: item, recentItems: recent)
            let semanticScore = bestSimilarity(vector: item.meaningVector, against: recentVectors)
            let anniversaryScore = capturedNearThisDate(item) ? 0.24 : 0
            let score = max(semanticScore, relationship?.strength ?? 0) + anniversaryScore + deterministicNudge(item.id, seed: daySeed)
            guard score >= 0.28 else { return nil }

            let reason: String
            if let relationship, relationship.strength >= semanticScore {
                reason = "Related to \"\(relationship.title)\" from \(relationship.dateText)."
            } else if semanticScore >= 0.34, let nearest = nearestRecentItem(toVector: item.meaningVector, recentItems: Array(recent.prefix(16)), excluding: item.id) {
                reason = "Similar to \"\(nearest.displayTitle)\" from \(nearest.createdAt.formatted(.dateTime.weekday(.wide)))."
            } else if capturedNearThisDate(item) {
                reason = "Saved around this date before."
            } else {
                reason = "Older bulb with fresh nearby signals."
            }

            return (ResurfacedLightbulb(item: item, reason: reason), score)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0.item.createdAt > rhs.0.item.createdAt
            }
            .prefix(limit)
            .map(\.0)
    }

    func activeFeedItems(limit: Int = 48) -> [LightbulbItem] {
        var result: [LightbulbItem] = []

        appendUnique(activeItems.filter(\.isPinned).sorted { $0.updatedAt > $1.updatedAt }, to: &result)
        appendUnique(needsDecisionItems(), to: &result)
        appendUnique(timelyItems(), to: &result)
        appendUnique(recentItems(limit: 30), to: &result)
        appendUnique(resurfacedItems(limit: 6).map(\.item), to: &result)

        return Array(result.prefix(limit))
    }

    func bootstrap() async {
        guard !didLoad else { return }
        do {
            try migrateLegacyStorageIfNeeded()
            try prepareDirectories()
            try load()
            try drainIncomingCaptures()
            try drainWidgetActions()
            if items.isEmpty {
                selectedID = nil
                try save()
            } else {
                let shouldSaveBeforeRender = activeItems.count <= 2_000
                reconcileTagsWithItems()
                reconcileCircuitsWithItems()
                rebuildRelationships()
                selectedID = selectedID.flatMap { item(id: $0)?.id } ?? activeItems.first?.id ?? items.first?.id
                if shouldSaveBeforeRender {
                    try save()
                }
            }
            didLoad = true
            let pendingIDs = pendingEnrichmentIDs()
            if !pendingIDs.isEmpty {
                Task {
                    for id in pendingIDs {
                        await enrich(itemID: id)
                    }
                }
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
        sourceURL: URL? = nil,
        preselectedCircuitID: UUID? = nil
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
            if let preselectedCircuitID, circuit(id: preselectedCircuitID) != nil {
                item.circuitMemberships = [
                    CircuitMembership(
                        circuitID: preselectedCircuitID,
                        source: .capturedInCircuit,
                        isLocked: true,
                        needsConfirmation: false,
                        confidence: 1,
                        createdAt: now,
                        updatedAt: now
                    )
                ]
            }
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
        saveSoon()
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
        let normalizedQuery = trimmed.lowercased()
        let queryTerms = Set(enrichmentService.keywords(from: trimmed))
        let queryVector = meaningVectorService.vector(for: trimmed).values
        let allowGeneratedSemanticVectors = source.count <= 2_000
        let scored = source.compactMap { item -> (LightbulbItem, Double)? in
            let score = searchScore(
                query: trimmed,
                normalizedQuery: normalizedQuery,
                queryTerms: queryTerms,
                queryVector: queryVector,
                allowGeneratedSemanticVectors: allowGeneratedSemanticVectors,
                item: item
            )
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

    func searchMatchContext(query: String, item: LightbulbItem) -> SearchMatchContext {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        let terms = enrichmentService.keywords(from: trimmed)
        let fields: [(label: String, value: String)] = [
            ("title", item.displayTitle),
            ("note", item.rawText),
            ("notes", item.userNotes),
            ("summary", item.generatedSummary),
            ("circuit", circuits(for: item).map(\.name).joined(separator: " ")),
            ("OCR", item.attachments.map(\.ocrText).joined(separator: " "))
        ]

        for field in fields where !field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if field.value.localizedCaseInsensitiveContains(trimmed) {
                return SearchMatchContext(
                    snippet: "\(field.label): \(snippet(from: field.value, around: trimmed))",
                    matchedTerms: [trimmed],
                    isSemanticOnly: false
                )
            }
            let matched = terms.filter { field.value.localizedCaseInsensitiveContains($0) }
            if !matched.isEmpty {
                return SearchMatchContext(
                    snippet: "\(field.label): \(snippet(from: field.value, around: matched[0]))",
                    matchedTerms: matched,
                    isSemanticOnly: false
                )
            }
        }

        let queryVector = meaningVectorService.vector(for: trimmed)
        let semanticSimilarity = meaningVectorService.similarity(queryVector.values, currentMeaningVector(for: item))
        if semanticSimilarity >= 0.34 {
            return SearchMatchContext(
                snippet: item.generatedSummary.isEmpty ? item.rawText : item.generatedSummary,
                matchedTerms: [],
                isSemanticOnly: true
            )
        }
        return .empty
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
            .filter(\.isConfirmed)
            .compactMap { membership in circuit(id: membership.circuitID) }
            .filter { !$0.isArchived }
            .sorted(by: circuitSort)
    }

    func membership(for item: LightbulbItem, circuitID: UUID) -> CircuitMembership? {
        item.circuitMemberships.first { $0.circuitID == circuitID }
    }

    func pendingCircuitSuggestions(for item: LightbulbItem) -> [PendingCircuitSuggestion] {
        item.circuitMemberships
            .filter(\.needsConfirmation)
            .compactMap { membership in
                guard let circuit = circuit(id: membership.circuitID), !circuit.isArchived else { return nil }
                return PendingCircuitSuggestion(item: item, circuit: circuit, membership: membership)
            }
            .sorted { lhs, rhs in
                if lhs.membership.confidence != rhs.membership.confidence {
                    return lhs.membership.confidence > rhs.membership.confidence
                }
                return lhs.circuit.name.localizedCaseInsensitiveCompare(rhs.circuit.name) == .orderedAscending
            }
    }

    func allPendingCircuitSuggestions() -> [PendingCircuitSuggestion] {
        needsDecisionItems().flatMap(pendingCircuitSuggestions(for:))
    }

    func confirmCircuitSuggestion(_ suggestion: PendingCircuitSuggestion) {
        guard let itemIndex = items.firstIndex(where: { $0.id == suggestion.item.id }),
              let membershipIndex = items[itemIndex].circuitMemberships.firstIndex(where: { $0.circuitID == suggestion.circuit.id }) else {
            return
        }
        items[itemIndex].circuitMemberships[membershipIndex].source = .explicitUser
        items[itemIndex].circuitMemberships[membershipIndex].isLocked = true
        items[itemIndex].circuitMemberships[membershipIndex].needsConfirmation = false
        items[itemIndex].circuitMemberships[membershipIndex].updatedAt = .now
        items[itemIndex].dismissedCircuitIDs.removeAll { $0 == suggestion.circuit.id }
        items[itemIndex].updatedAt = .now
        do {
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func rejectCircuitSuggestion(_ suggestion: PendingCircuitSuggestion) {
        guard let itemIndex = items.firstIndex(where: { $0.id == suggestion.item.id }) else { return }
        items[itemIndex].circuitMemberships.removeAll { $0.circuitID == suggestion.circuit.id }
        items[itemIndex].dismissedCircuitIDs = uniqueIDs(items[itemIndex].dismissedCircuitIDs + [suggestion.circuit.id])
        items[itemIndex].updatedAt = .now
        do {
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func suppressResurfacing(_ item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].resurfacingSuppressedUntil = Date.now.addingTimeInterval(120 * 86_400)
        items[index].updatedAt = .now
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func items(for circuit: LightbulbCircuit, includeArchived: Bool = false) -> [LightbulbItem] {
        items
            .filter { includeArchived || !$0.isArchived }
            .filter { item in
                item.circuitMemberships.contains { $0.circuitID == circuit.id && $0.isConfirmed }
            }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.createdAt > rhs.createdAt
            }
    }

    func unfiledItems(limit: Int? = nil) -> [LightbulbItem] {
        let result = activeItems
            .filter { item in
                !item.circuitMemberships.contains(where: \.isConfirmed)
            }
            .sorted { $0.createdAt > $1.createdAt }
        guard let limit else { return result }
        return Array(result.prefix(limit))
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

    func merge(_ source: LightbulbCircuit, into target: LightbulbCircuit) {
        guard source.id != target.id else { return }
        mergeCircuit(sourceID: source.id, into: target.id, alias: source.name)
        do {
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func archive(_ circuit: LightbulbCircuit) {
        guard let index = circuits.firstIndex(where: { $0.id == circuit.id }) else { return }
        circuits[index].isArchived = true
        circuits[index].updatedAt = .now
        if focusedCircuitID == circuit.id {
            focusedCircuitID = nil
        }
        do {
            reconcileCircuitsWithItems()
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func togglePinned(_ circuit: LightbulbCircuit) {
        guard let index = circuits.firstIndex(where: { $0.id == circuit.id }) else { return }
        circuits[index].isPinned.toggle()
        circuits[index].updatedAt = .now
        saveSoon()
    }

    func circuitDigest(for circuit: LightbulbCircuit) -> String {
        if let current = self.circuit(id: circuit.id), !current.digestSummary.isEmpty {
            return current.digestSummary
        }
        return deterministicDigest(for: circuit, members: items(for: circuit))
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
                enrichmentState: .complete,
                enrichmentMessage: "Scale-test item generated locally.",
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
        let pathComponents = url.pathComponents.filter { $0 != "/" }
        if url.host() == "bulb", let rawID = pathComponents.first, let id = UUID(uuidString: rawID) {
            selectedID = id
            return
        }
        if url.host() == "circuit", let rawID = pathComponents.first, let id = UUID(uuidString: rawID) {
            focusedCircuitID = id
            return
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if url.host() == "capture",
           components?.queryItems?.contains(where: { $0.name == "text" }) != true {
            requestCapturePresentation()
            return
        }
        let text = components?.queryItems?.first(where: { $0.name == "text" })?.value ?? url.absoluteString
        do {
            try await capture(text: text, link: nil, draftAttachments: [], sourceApp: "URL Scheme")
        } catch {
            lastError = error.localizedDescription
        }
    }

    func requestCapturePresentation() {
        shouldOpenCapture = true
        capturePresentationRequestID = UUID()
    }

    func consumeCapturePresentationRequest() {
        shouldOpenCapture = false
        capturePresentationRequestID = nil
    }

    func reviewCandidates(limit: Int = 10) -> [LightbulbItem] {
        let cutoff = Date.now.addingTimeInterval(-14 * 86_400)
        let pending = needsDecisionItems()
            .filter { !$0.isPinned && !$0.isArchived && $0.reviewKeptAt == nil }
        let stale = unfiledItems()
            .filter { !$0.isPinned && $0.createdAt <= cutoff && ($0.reviewKeptAt ?? .distantPast) <= cutoff }
            .sorted { $0.createdAt < $1.createdAt }
        return Array(appendReviewUnique(pending + stale).prefix(limit))
    }

    func keepForReview(_ item: LightbulbItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].reviewKeptAt = .now
        items[index].updatedAt = .now
        saveSoon()
    }

    func requestNotificationPermission() async -> Bool {
        let granted = await notificationCoordinator.requestAuthorization()
        if granted {
            areTimelyNotificationsEnabled = true
        }
        return granted
    }

    func exportLibraryArchive() throws -> URL {
        try save()
        let timestamp = Self.exportDateFormatter.string(from: .now)
        let url = exportsDirectory.appending(path: "Lightbulb-Library-\(timestamp).zip")
        let archiveData = try Data(contentsOf: archiveURL)
        try LibraryExporter(fileManager: fileManager).writeJSONZip(archiveData: archiveData, attachmentsDirectory: attachmentsDirectory, to: url)
        lastExportURL = url
        return url
    }

    func exportMarkdownFolder() throws -> URL {
        try save()
        let timestamp = Self.exportDateFormatter.string(from: .now)
        let url = exportsDirectory.appending(path: "Lightbulb-Markdown-\(timestamp)", directoryHint: .isDirectory)
        if fileManager.fileExists(atPath: url.path(percentEncoded: false)) {
            try fileManager.removeItem(at: url)
        }
        let circuitMap = Dictionary(uniqueKeysWithValues: items.map { item in
            (item.id, circuits(for: item))
        })
        try LibraryExporter(fileManager: fileManager).writeMarkdown(items: items, circuits: circuits, circuitsByItemID: circuitMap, to: url)
        lastExportURL = url
        return url
    }

    func importLibrary(from url: URL) async throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let archiveData: Data
        if url.pathExtension.localizedCaseInsensitiveCompare("zip") == .orderedSame {
            archiveData = try SimpleZipReader.data(named: "lightbulbs.json", in: data)
        } else {
            archiveData = data
        }
        let archive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: archiveData)
        mergeImportedArchive(archive)
        reconcileTagsWithItems()
        reconcileCircuitsWithItems()
        rebuildRelationships()
        try save()
    }

    func refreshFromSharedStorage() async {
        do {
            try prepareDirectories()
            let signature = try archiveSignature()
            let hasIncoming = try hasIncomingCaptures()
            let hasWidgetActions = try hasPendingWidgetActions()
            guard signature != lastArchiveSignature || hasIncoming || hasWidgetActions else { return }
            let currentSelection = selectedID
            try load()
            try drainIncomingCaptures()
            try drainWidgetActions()
            reconcileTagsWithItems()
            reconcileCircuitsWithItems()
            rebuildRelationships()
            selectedID = currentSelection.flatMap { item(id: $0)?.id } ?? activeItems.first?.id ?? items.first?.id
            if activeItems.count <= 2_000 {
                try save()
            }

            let pendingIDs = pendingEnrichmentIDs()
            if !pendingIDs.isEmpty {
                Task {
                    for id in pendingIDs {
                        await enrich(itemID: id)
                    }
                }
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
        let draft = await enrichmentService.enrich(
            item: item,
            allItems: activeItems,
            existingTags: tags,
            existingCircuits: activeCircuits
        )
        guard let refreshedIndex = items.firstIndex(where: { $0.id == itemID }) else { return }
        let sanitizedDraft = sanitizedEnrichmentDraft(draft, for: items[refreshedIndex])

        let entityTagIDs = resolveTagIDs(for: sanitizedDraft.extractedEntities, type: .entity)
        let topicTagIDs = resolveTagIDs(for: sanitizedDraft.suggestedTopics, type: .topic)
        let entityNames = names(for: entityTagIDs)
        let topicNames = names(for: topicTagIDs)

        items[refreshedIndex].generatedTitle = sanitizedDraft.generatedTitle
        items[refreshedIndex].generatedSummary = sanitizedDraft.generatedSummary
        items[refreshedIndex].generatedTags = resolveKeywordNames(sanitizedDraft.generatedTags)
        items[refreshedIndex].extractedEntities = entityNames
        items[refreshedIndex].suggestedTopics = topicNames
        items[refreshedIndex].captureKind = sanitizedDraft.captureKind
        items[refreshedIndex].captureIntent = sanitizedDraft.captureIntent
        items[refreshedIndex].timeSensitivity = sanitizedDraft.timeSensitivity
        items[refreshedIndex].enrichmentConfidence = sanitizedDraft.confidence
        items[refreshedIndex].entityTagIDs = entityTagIDs
        items[refreshedIndex].topicTagIDs = topicTagIDs
        updateMeaningVector(forItemAt: refreshedIndex)
        applyCircuitSuggestions(draft: sanitizedDraft, itemIndex: refreshedIndex)
        items[refreshedIndex].enrichmentState = sanitizedDraft.status
        items[refreshedIndex].enrichmentMessage = sanitizedDraft.statusMessage
        items[refreshedIndex].updatedAt = .now
        items[refreshedIndex].provenance.append(
            ProvenanceFact(
                label: sanitizedDraft.usedFoundationModels ? "AI Path" : "AI Fallback",
                value: sanitizedDraft.usedFoundationModels ? "Apple Foundation Models" : "Local deterministic enrichment",
                inferred: true
            )
        )
        reconcileTagsWithItems()
        rebuildRelationships()
        try? save()
    }

    private func sanitizedEnrichmentDraft(_ draft: EnrichmentDraft, for item: LightbulbItem) -> EnrichmentDraft {
        var sanitized = draft
        sanitized.generatedTags = CaptureFacetHeuristics.filteredFacets(draft.generatedTags, item: item)
        sanitized.suggestedTopics = CaptureFacetHeuristics.filteredFacets(draft.suggestedTopics, item: item)
        sanitized.suggestedCircuitNames = CaptureFacetHeuristics.filteredCircuitNames(draft.suggestedCircuitNames, item: item)
        if !CaptureFacetHeuristics.allowsCircuitName(draft.proposedCircuitName, item: item) {
            sanitized.proposedCircuitName = ""
        }
        return sanitized
    }

    private func processCapturedItem(itemID: UUID) async {
        await recognizeAttachmentText(itemID: itemID)
        await fetchLinkMetadata(itemID: itemID)
        await enrich(itemID: itemID)
        detectEcho(for: itemID)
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

    private func fetchLinkMetadata(itemID: UUID) async {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              let url = items[index].linkURL,
              items[index].linkMetadataTitle.isEmpty else {
            return
        }

        guard let metadata = await linkMetadataFetcher.metadata(for: url) else { return }
        guard let refreshedIndex = items.firstIndex(where: { $0.id == itemID }) else { return }
        if !metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items[refreshedIndex].linkMetadataTitle = metadata.title
        }
        items[refreshedIndex].linkMetadataSummary = metadata.summary
        items[refreshedIndex].updatedAt = .now
        try? save()
    }

    private func detectEcho(for itemID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let source = items[index]
        let sourceVector = currentMeaningVector(for: source)
        guard !sourceVector.isEmpty else { return }

        let match = activeItems
            .filter { $0.id != source.id && $0.createdAt < source.createdAt && !$0.meaningVector.isEmpty }
            .map { candidate in
                (candidate, meaningVectorService.similarity(sourceVector, candidate.meaningVector))
            }
            .filter { $0.1 >= 0.82 }
            .max { $0.1 < $1.1 }

        guard let match else { return }
        items[index].echoSourceID = match.0.id
        items[index].echoMessage = "You've sparked this before — \(match.0.createdAt.formatted(.dateTime.month(.abbreviated).day()))."
        items[index].relationships.append(
            RelationshipSuggestion(
                targetID: match.0.id,
                targetTitle: match.0.displayTitle,
                reason: "Recurring thought recognized locally.",
                strength: min(1, match.1),
                accepted: true
            )
        )
        try? save()
    }

    private func rebuildRelationships() {
        let activeItems = items.filter { !$0.isArchived }
        guard activeItems.count <= 2_000 else {
            pruneRelationshipsForLargeLibrary(activeItems: activeItems)
            return
        }

        var rebuilt = items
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
            let suggestions = uniqueRelationshipSuggestions(
                enrichmentService.relationshipSuggestions(for: rebuilt[index], among: candidates) +
                semanticRelationshipSuggestions(for: rebuilt[index], among: candidates)
            )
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

    private func pruneRelationshipsForLargeLibrary(activeItems: [LightbulbItem]) {
        let activeIDs = Set(activeItems.map(\.id))
        var rebuilt = items
        for index in rebuilt.indices {
            let tombstones = Set(rebuilt[index].dismissedRelationshipTargetIDs)
            rebuilt[index].relationships = Array(
                rebuilt[index].relationships
                    .filter { relationship in
                        activeIDs.contains(relationship.targetID) &&
                        !tombstones.contains(relationship.targetID) &&
                        !relationship.dismissed &&
                        (!isListItem(rebuilt[index]) || relationship.accepted)
                    }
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

    private func semanticRelationshipSuggestions(
        for item: LightbulbItem,
        among candidates: [LightbulbItem]
    ) -> [RelationshipSuggestion] {
        let sourceVector = currentMeaningVector(for: item)
        guard !sourceVector.isEmpty else { return [] }
        return candidates.compactMap { candidate -> RelationshipSuggestion? in
            let similarity = meaningVectorService.similarity(sourceVector, currentMeaningVector(for: candidate))
            guard similarity >= 0.46 else { return nil }
            return RelationshipSuggestion(
                targetID: candidate.id,
                targetTitle: candidate.displayTitle,
                reason: "Similar idea in different words.",
                strength: min(0.82, similarity)
            )
        }
    }

    private func uniqueRelationshipSuggestions(_ suggestions: [RelationshipSuggestion]) -> [RelationshipSuggestion] {
        var byTarget: [UUID: RelationshipSuggestion] = [:]
        for suggestion in suggestions {
            if let existing = byTarget[suggestion.targetID], existing.strength >= suggestion.strength {
                continue
            }
            byTarget[suggestion.targetID] = suggestion
        }
        return Array(byTarget.values).sorted { $0.strength > $1.strength }
    }

    private func applyCircuitSuggestions(draft: EnrichmentDraft, itemIndex: Int) {
        guard items.indices.contains(itemIndex) else { return }
        let preserved = items[itemIndex].circuitMemberships.filter { membership in
            circuit(id: membership.circuitID) != nil &&
            (membership.isLocked || membership.source != .modelSuggestion)
        }
        let dismissed = Set(items[itemIndex].dismissedCircuitIDs)
        var next = preserved
        let item = items[itemIndex]

        for candidate in circuitAssignmentCandidates(for: item, draft: draft) {
            let decision = circuitAssignmentDecision(for: candidate, item: item, draftConfidence: draft.confidence)
            guard decision.tier != .low else { continue }
            let circuitID = candidate.circuitID ?? ensureCircuit(named: candidate.name, kind: candidate.kind)
            guard !dismissed.contains(circuitID),
                  !next.contains(where: { $0.circuitID == circuitID }) else {
                continue
            }
            next.append(
                CircuitMembership(
                    circuitID: circuitID,
                    source: .modelSuggestion,
                    isLocked: false,
                    needsConfirmation: decision.tier == .medium,
                    confidence: decision.confidence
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
        }

        recalculateCircuitUsage()
        circuits.sort(by: circuitSort)
    }

    private func circuitAssignmentCandidates(for item: LightbulbItem, draft: EnrichmentDraft) -> [CircuitAssignmentCandidate] {
        var candidates: [CircuitAssignmentCandidate] = []
        var seen = Set<String>()

        func append(name: String, kind: LightbulbCircuitKind? = nil, source: CircuitAssignmentCandidate.Source) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = TagNormalizer.normalized(trimmed)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { return }
            if let circuit = activeCircuits.first(where: { TagNormalizer.areSimilar($0.name, trimmed) || $0.aliases.contains(where: { TagNormalizer.areSimilar($0, trimmed) }) }) {
                candidates.append(CircuitAssignmentCandidate(name: circuit.name, circuitID: circuit.id, kind: circuit.kind, source: source))
            } else {
                candidates.append(CircuitAssignmentCandidate(name: trimmed, circuitID: nil, kind: kind ?? inferredCircuitKind(for: trimmed, item: item), source: source))
            }
        }

        for name in draft.suggestedCircuitNames {
            append(name: name, source: .modelNamed)
        }
        if !draft.proposedCircuitName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(name: draft.proposedCircuitName, source: .modelProposed)
        }

        for circuit in activeCircuits {
            append(name: circuit.name, kind: circuit.kind, source: .existingCircuit)
        }

        if CaptureListHeuristics.hasGrocerySignal(item: item) {
            append(name: "Groceries", kind: .list, source: .listSignal)
        } else if CaptureListHeuristics.hasTodoSignal(item: item) {
            append(name: "To Do", kind: .list, source: .listSignal)
        }

        return candidates
    }

    private func circuitAssignmentDecision(
        for candidate: CircuitAssignmentCandidate,
        item: LightbulbItem,
        draftConfidence: Double
    ) -> CircuitAssignmentDecision {
        if CaptureFacetHeuristics.isWeakAIName(candidate.name),
           !CaptureFacetHeuristics.hasAISignal(item: item) {
            return CircuitAssignmentDecision(tier: .low, confidence: 0)
        }

        let nameMatch = candidate.circuitID.flatMap(circuit(id:)).map { circuitNameEvidence(circuit: $0, item: item) } ?? 0
        let facetMatch = candidate.circuitID.flatMap(circuit(id:)).map { facetEvidence(circuit: $0, item: item) } ?? facetEvidence(name: candidate.name, item: item)
        let listMatch = candidate.kind == .list && CaptureListHeuristics.matchesListCircuit(named: candidate.name, item: item) ? 0.95 : 0
        let semanticMatch = candidate.circuitID.flatMap { semanticSimilarity(item: item, circuitID: $0) } ?? 0

        var confidence = max(nameMatch, facetMatch, listMatch)
        if semanticMatch >= 0.62 {
            confidence = max(confidence, 0.88)
        } else if semanticMatch >= 0.48 {
            confidence = max(confidence, 0.68)
        }

        switch candidate.source {
        case .modelNamed:
            confidence = max(confidence, min(0.86, draftConfidence))
        case .modelProposed:
            confidence = max(confidence, min(0.72, draftConfidence - 0.08))
        case .listSignal:
            confidence = max(confidence, 0.95)
        case .existingCircuit:
            break
        }

        if candidate.kind == .list && listMatch == 0 {
            confidence = min(confidence, 0.56)
        }

        if isGenericCircuitName(candidate.name), listMatch == 0 {
            if facetMatch == 0, semanticMatch < 0.62 {
                confidence = min(confidence, 0.56)
            } else if nameMatch > 0 {
                confidence = min(confidence, max(0.72, semanticMatch))
            }
        }

        // Confidence scale: >=0.82 files silently, 0.62...0.81 asks the user, below 0.62 stays in Inbox.
        if confidence >= 0.82 {
            return CircuitAssignmentDecision(tier: .high, confidence: min(1, confidence))
        }
        if confidence >= 0.62 {
            return CircuitAssignmentDecision(tier: .medium, confidence: min(0.81, confidence))
        }
        return CircuitAssignmentDecision(tier: .low, confidence: max(0, confidence))
    }

    private func circuitNameEvidence(circuit: LightbulbCircuit, item: LightbulbItem) -> Double {
        if CaptureFacetHeuristics.isWeakAIName(circuit.name),
           !CaptureFacetHeuristics.hasAISignal(item: item) {
            return 0
        }
        let normalizedText = TagNormalizer.normalized(item.searchableText)
        let candidates = [circuit.name] + circuit.aliases
        guard candidates.contains(where: { containsCircuitPhrase($0, inNormalizedText: normalizedText) }) else {
            return 0
        }
        return isGenericCircuitName(circuit.name) ? 0.58 : 0.9
    }

    private func facetEvidence(circuit: LightbulbCircuit, item: LightbulbItem) -> Double {
        facetEvidence(name: circuit.name, item: item)
    }

    private func facetEvidence(name: String, item: LightbulbItem) -> Double {
        if CaptureFacetHeuristics.isWeakAIName(name),
           !CaptureFacetHeuristics.hasAISignal(item: item) {
            return 0
        }
        let values = item.suggestedTopics + item.generatedTags + item.extractedEntities
        guard values.contains(where: { TagNormalizer.areSimilar($0, name) }) else { return 0 }
        return isGenericCircuitName(name) ? 0.72 : 0.78
    }

    private func semanticSimilarity(item: LightbulbItem, circuitID: UUID) -> Double {
        let vectors = items
            .filter { !$0.isArchived && $0.id != item.id }
            .filter { candidate in
                candidate.circuitMemberships.contains { $0.circuitID == circuitID && $0.isConfirmed }
            }
            .prefix(30)
            .map { currentMeaningVector(for: $0) }
            .filter { !$0.isEmpty }
        let centroid = meaningVectorService.centroid(for: vectors)
        guard !centroid.isEmpty else { return 0 }
        return meaningVectorService.similarity(currentMeaningVector(for: item), centroid)
    }

    private func containsCircuitPhrase(_ phrase: String, inNormalizedText normalizedText: String) -> Bool {
        let normalizedPhrase = TagNormalizer.normalized(phrase)
        guard !normalizedPhrase.isEmpty else { return false }
        return " \(normalizedText) ".contains(" \(normalizedPhrase) ")
    }

    private func isGenericCircuitName(_ name: String) -> Bool {
        let normalized = TagNormalizer.normalized(name)
        if normalized.count < 5 { return true }
        return Self.genericCircuitNames.contains(normalized)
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
        confidence: Double,
        needsConfirmation: Bool = false
    ) {
        guard items.indices.contains(itemIndex) else { return }
        if let membershipIndex = items[itemIndex].circuitMemberships.firstIndex(where: { $0.circuitID == circuitID }) {
            items[itemIndex].circuitMemberships[membershipIndex].source = source
            items[itemIndex].circuitMemberships[membershipIndex].isLocked = isLocked
            items[itemIndex].circuitMemberships[membershipIndex].needsConfirmation = needsConfirmation
            items[itemIndex].circuitMemberships[membershipIndex].confidence = confidence
            items[itemIndex].circuitMemberships[membershipIndex].updatedAt = .now
        } else {
            items[itemIndex].circuitMemberships.append(
                CircuitMembership(
                    circuitID: circuitID,
                    source: source,
                    isLocked: isLocked,
                    needsConfirmation: needsConfirmation,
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
            for membership in item.circuitMemberships where membership.isConfirmed {
                counts[membership.circuitID, default: 0] += 1
            }
        }
        let shouldRefreshDigests = activeItems.count <= 2_000
        for index in circuits.indices {
            circuits[index].usageCount = counts[circuits[index].id, default: 0]
            if shouldRefreshDigests {
                refreshDigest(forCircuitAt: index)
            } else if circuits[index].kind == .idea, circuits[index].digestSummary.isEmpty {
                circuits[index].digestSummary = "\(circuits[index].usageCount) bulbs in this circuit."
                circuits[index].digestSignature = "large-library-\(circuits[index].usageCount)"
            }
        }
    }

    private func refreshDigest(forCircuitAt index: Int) {
        guard circuits.indices.contains(index), circuits[index].kind == .idea else {
            if circuits.indices.contains(index) {
                circuits[index].digestSummary = ""
                circuits[index].digestSignature = ""
            }
            return
        }
        let circuit = circuits[index]
        let members = items(for: circuit)
        let signature = members
            .map { "\($0.id.uuidString):\(Int($0.updatedAt.timeIntervalSince1970))" }
            .joined(separator: "|")
        guard circuits[index].digestSignature != signature else { return }
        circuits[index].digestSummary = deterministicDigest(for: circuit, members: members)
        circuits[index].digestSignature = signature
    }

    private func deterministicDigest(for circuit: LightbulbCircuit, members: [LightbulbItem]) -> String {
        guard !members.isEmpty else { return "No bulbs here yet." }
        if circuit.kind == .list {
            return "\(members.count) open item\(members.count == 1 ? "" : "s") in this list."
        }
        let weekAgo = Date.now.addingTimeInterval(-7 * 86_400)
        let newCount = members.filter { $0.createdAt >= weekAgo }.count
        let topics = Dictionary(grouping: members.flatMap { $0.suggestedTopics + $0.generatedTags }.map(TagNormalizer.normalized), by: { $0 })
            .mapValues(\.count)
            .filter { !$0.key.isEmpty && !Self.genericCircuitNames.contains($0.key) }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(2)
            .map { TagNormalizer.displayName($0.key, type: .topic) }

        let topicText = topics.isEmpty ? "\(members.count) saved bulb\(members.count == 1 ? "" : "s")" : "Mostly \(topics.joined(separator: " and "))"
        if newCount > 0 {
            return "\(topicText); \(newCount) new this week."
        }
        return "\(topicText); latest saved \(members.first?.createdAt.formatted(.dateTime.month(.abbreviated).day()) ?? "recently")."
    }

    private func inferredCircuitKind(for name: String, item: LightbulbItem) -> LightbulbCircuitKind {
        CaptureListHeuristics.inferredCircuitKind(for: name, item: item)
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

    private func snippet(from text: String, around term: String) -> String {
        let clean = text.replacingOccurrences(of: "\n", with: " ")
        guard let range = clean.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(clean.prefix(140))
        }
        let lowerBound = clean.index(range.lowerBound, offsetBy: -60, limitedBy: clean.startIndex) ?? clean.startIndex
        let upperBound = clean.index(range.upperBound, offsetBy: 80, limitedBy: clean.endIndex) ?? clean.endIndex
        let prefix = lowerBound == clean.startIndex ? "" : "..."
        let suffix = upperBound == clean.endIndex ? "" : "..."
        return prefix + String(clean[lowerBound..<upperBound]) + suffix
    }

    private func appendUnique<S: Sequence>(_ source: S, to result: inout [LightbulbItem]) where S.Element == LightbulbItem {
        var seen = Set(result.map(\.id))
        for item in source where seen.insert(item.id).inserted {
            result.append(item)
        }
    }

    private func appendReviewUnique(_ source: [LightbulbItem]) -> [LightbulbItem] {
        var seen = Set<UUID>()
        var result: [LightbulbItem] = []
        for item in source where seen.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }

    private func mergeImportedArchive(_ archive: LightbulbArchive) {
        var byItemID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        for incoming in archive.items {
            if var existing = byItemID[incoming.id] {
                existing.rawText = mergeUserText(existing.rawText, incoming.rawText, label: "Conflicted raw text")
                existing.userNotes = mergeUserText(existing.userNotes, incoming.userNotes, label: "Conflicted notes")
                existing.userTitle = mergeUserText(existing.userTitle, incoming.userTitle, label: "Conflicted title")
                existing.generatedTitle = newer(existing.updatedAt, incoming.updatedAt) ? existing.generatedTitle : incoming.generatedTitle
                existing.generatedSummary = newer(existing.updatedAt, incoming.updatedAt) ? existing.generatedSummary : incoming.generatedSummary
                existing.generatedTags = uniqueStrings(existing.generatedTags + incoming.generatedTags)
                existing.extractedEntities = uniqueStrings(existing.extractedEntities + incoming.extractedEntities)
                existing.suggestedTopics = uniqueStrings(existing.suggestedTopics + incoming.suggestedTopics)
                existing.attachments = Array(Set(existing.attachments + incoming.attachments))
                existing.circuitMemberships = uniqueMemberships(existing.circuitMemberships + incoming.circuitMemberships)
                existing.dismissedCircuitIDs = uniqueIDs(existing.dismissedCircuitIDs + incoming.dismissedCircuitIDs)
                existing.dismissedRelationshipTargetIDs = uniqueIDs(existing.dismissedRelationshipTargetIDs + incoming.dismissedRelationshipTargetIDs)
                existing.relationships = uniqueRelationshipSuggestions(existing.relationships + incoming.relationships)
                existing.isPinned = existing.isPinned || incoming.isPinned
                existing.isArchived = existing.isArchived && incoming.isArchived
                existing.updatedAt = max(existing.updatedAt, incoming.updatedAt)
                byItemID[incoming.id] = existing
            } else {
                byItemID[incoming.id] = incoming
            }
        }

        items = Array(byItemID.values).sorted { $0.createdAt > $1.createdAt }
        tags = tags + archive.tags
        circuits = circuits + archive.circuits
    }

    private func mergeUserText(_ lhs: String, _ rhs: String, label: String) -> String {
        let left = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        if left.isEmpty { return rhs }
        if right.isEmpty || left == right { return lhs }
        return "\(lhs)\n\n\(label):\n\(rhs)"
    }

    private func newer(_ lhs: Date, _ rhs: Date) -> Bool {
        lhs >= rhs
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

    private func updateMeaningVector(forItemAt index: Int) {
        guard items.indices.contains(index) else { return }
        let vector = meaningVectorService.vector(for: items[index].searchableText)
        items[index].meaningVector = vector.values
        items[index].meaningVectorModel = vector.model
        items[index].dominantLanguageCode = vector.languageCode
    }

    private func currentMeaningVector(for item: LightbulbItem) -> [Double] {
        if !item.meaningVector.isEmpty {
            return item.meaningVector
        }
        return meaningVectorService.vector(for: item.searchableText).values
    }

    private func bestSimilarity(for item: LightbulbItem, against vectors: [[Double]]) -> Double {
        let vector = currentMeaningVector(for: item)
        guard !vector.isEmpty else { return 0 }
        return bestSimilarity(vector: vector, against: vectors)
    }

    private func bestSimilarity(vector: [Double], against vectors: [[Double]]) -> Double {
        guard !vector.isEmpty else { return 0 }
        return vectors.map { meaningVectorService.similarity(vector, $0) }.max() ?? 0
    }

    private func nearestRecentItem(to item: LightbulbItem, recentItems: [LightbulbItem]) -> LightbulbItem? {
        let vector = currentMeaningVector(for: item)
        guard !vector.isEmpty else { return nil }
        return nearestRecentItem(toVector: vector, recentItems: recentItems, excluding: item.id)
    }

    private func nearestRecentItem(toVector vector: [Double], recentItems: [LightbulbItem], excluding excludedID: UUID) -> LightbulbItem? {
        guard !vector.isEmpty else { return nil }
        return recentItems
            .filter { $0.id != excludedID && !$0.meaningVector.isEmpty }
            .map { candidate in
                (candidate, meaningVectorService.similarity(vector, candidate.meaningVector))
            }
            .max { $0.1 < $1.1 }?
            .0
    }

    private func strongestRecentRelationship(
        for item: LightbulbItem,
        recentItems: [LightbulbItem]
    ) -> (title: String, strength: Double, dateText: String)? {
        let recentByID = Dictionary(uniqueKeysWithValues: recentItems.map { ($0.id, $0) })
        return item.relationships
            .filter { !$0.dismissed }
            .compactMap { relationship -> (title: String, strength: Double, dateText: String)? in
                guard let target = recentByID[relationship.targetID] else { return nil }
                return (
                    target.displayTitle,
                    relationship.strength + (relationship.accepted ? 0.2 : 0),
                    target.createdAt.formatted(.dateTime.weekday(.wide))
                )
            }
            .max { $0.strength < $1.strength }
    }

    private func capturedNearThisDate(_ item: LightbulbItem) -> Bool {
        let calendar = Calendar.current
        let current = calendar.dateComponents([.month, .day], from: Date.now)
        let captured = calendar.dateComponents([.month, .day], from: item.createdAt)
        guard current.month == captured.month else { return false }
        return abs((current.day ?? 0) - (captured.day ?? 0)) <= 3
    }

    private func deterministicNudge(_ id: UUID, seed: TimeInterval) -> Double {
        let value = id.uuidString.unicodeScalars.reduce(Int(seed).magnitude) { partial, scalar in
            partial &+ UInt(scalar.value)
        }
        return Double(value % 100) / 1_000
    }

    private func searchScore(
        query: String,
        normalizedQuery: String,
        queryTerms: Set<String>,
        queryVector: [Double],
        allowGeneratedSemanticVectors: Bool,
        item: LightbulbItem
    ) -> Double {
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

        if !queryVector.isEmpty, score < 3.2, (!item.meaningVector.isEmpty || allowGeneratedSemanticVectors) {
            let itemVector = currentMeaningVector(for: item)
            let semanticSimilarity = meaningVectorService.similarity(queryVector, itemVector)
            if semanticSimilarity >= 0.52 {
                score += 1.4
            } else if semanticSimilarity >= 0.38 {
                score += 0.65
            }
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

    private static let genericCircuitNames: Set<String> = [
        "shop", "home", "house", "work", "writing", "research", "book", "idea",
        "ideas", "note", "notes", "task", "todo", "list", "project", "misc", "other"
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
        try fileManager.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        if let actionDirectory = SharedLightbulbPaths.actionDirectory(fileManager: fileManager) {
            try fileManager.createDirectory(at: actionDirectory, withIntermediateDirectories: true)
        }
    }

    private func hasIncomingCaptures() throws -> Bool {
        guard fileManager.fileExists(atPath: incomingDirectory.path(percentEncoded: false)) else {
            return false
        }
        return try fileManager.contentsOfDirectory(at: incomingDirectory, includingPropertiesForKeys: nil)
            .contains { $0.pathExtension == "json" }
    }

    private func hasPendingWidgetActions() throws -> Bool {
        guard let actionDirectory = SharedLightbulbPaths.actionDirectory(fileManager: fileManager),
              fileManager.fileExists(atPath: actionDirectory.path(percentEncoded: false)) else {
            return false
        }
        return try fileManager.contentsOfDirectory(at: actionDirectory, includingPropertiesForKeys: nil)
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

    private func drainWidgetActions() throws {
        guard let actionDirectory = SharedLightbulbPaths.actionDirectory(fileManager: fileManager),
              fileManager.fileExists(atPath: actionDirectory.path(percentEncoded: false)) else {
            return
        }
        let files = try fileManager.contentsOfDirectory(at: actionDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return }

        var didMutate = false
        for file in files {
            defer { try? fileManager.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file),
                  let action = try? JSONDecoder.lightbulbV3.decode(WidgetAction.self, from: data) else {
                continue
            }
            switch action.kind {
            case .completeListItem:
                guard let index = items.firstIndex(where: { $0.id == action.itemID }),
                      !items[index].isArchived else { continue }
                let now = Date()
                items[index].isCompleted = true
                items[index].isArchived = true
                items[index].completedAt = now
                items[index].archivedAt = now
                items[index].updatedAt = now
                didMutate = true
            }
        }

        if didMutate {
            reconcileCircuitsWithItems()
            rebuildRelationships()
            try save()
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
        let archive: LightbulbArchive
        do {
            archive = try JSONDecoder.lightbulb.decode(LightbulbArchive.self, from: data)
            recoveryMessage = nil
        } catch {
            let snapshotStore = ArchiveSnapshotStore(fileManager: fileManager, snapshotsDirectory: snapshotsDirectory, maximumSnapshots: 5)
            guard let recovered = snapshotStore.newestDecodableSnapshot() else { throw error }
            archive = recovered.archive
            recoveryMessage = "Recovered from a local snapshot after the main archive could not be read."
            let recoveredData = try JSONEncoder.lightbulb.encode(recovered.archive)
            try recoveredData.write(to: archiveURL, options: [.atomic])
        }
        items = archive.items.sorted { $0.createdAt > $1.createdAt }
        tags = archive.tags
        circuits = archive.circuits
        hydrateMeaningVectorsFromSidecar()
        normalizeLoadedScaleTestItems()
        lastArchiveSignature = try archiveSignature()
    }

    private func hydrateMeaningVectorsFromSidecar() {
        let sidecar = meaningVectorSidecar.load(from: meaningVectorURL, fileManager: fileManager)
        guard !sidecar.isEmpty else { return }
        for index in items.indices {
            guard let stored = sidecar[items[index].id] else { continue }
            items[index].meaningVector = stored.values
            items[index].meaningVectorModel = stored.model
        }
    }

    private func normalizeLoadedScaleTestItems() {
        for index in items.indices where isScaleTestItem(items[index]) && items[index].enrichmentState == .pending {
            items[index].enrichmentState = .complete
            items[index].enrichmentMessage = "Scale-test item generated locally."
        }
    }

    private func isScaleTestItem(_ item: LightbulbItem) -> Bool {
        item.provenance.contains { $0.label == "Source" && $0.value == "Scale Test" }
    }

    private func pendingEnrichmentIDs() -> [UUID] {
        let limit = activeItems.count > 2_000 ? 25 : 200
        return items
            .filter { $0.enrichmentState == .pending && !isScaleTestItem($0) }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(limit)
            .map(\.id)
    }

    private func save() throws {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        reconcileTagsWithItems()
        reconcileCircuitsWithItems()
        let archive = LightbulbArchive(schemaVersion: 3, items: items, tags: tags, circuits: circuits)
        let data = try JSONEncoder.lightbulb.encode(archive)
        try meaningVectorSidecar.save(items: items, to: meaningVectorURL, fileManager: fileManager)
        let snapshots = ArchiveSnapshotStore(fileManager: fileManager, snapshotsDirectory: snapshotsDirectory, maximumSnapshots: 5)
        try snapshots.rotateCurrentArchiveIfNeeded(at: archiveURL)
        try data.write(to: archiveURL, options: [.atomic])
        lastArchiveSignature = try archiveSignature()
        lastSavedAt = .now
        if !disablesSystemIntegrations {
            try writeWidgetSnapshot()
            Task { await refreshSystemIndexesAndNotifications() }
        }
    }

    private func saveSoon() {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            await MainActor.run {
                guard let self else { return }
                do {
                    try self.save()
                } catch {
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    func flushPendingSave() async {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func writeWidgetSnapshot() throws {
        let resurfaced = resurfacedItems(limit: 1).first
        let spark = resurfaced.map { widgetBulbSnapshot(for: $0.item, reason: $0.reason) }
        let pinnedLists = activeCircuits
            .filter { $0.kind == .list && $0.isPinned }
            .prefix(4)
            .map { circuit in
                WidgetCircuitSnapshot(
                    id: circuit.id,
                    name: circuit.name,
                    colorName: circuit.colorName,
                    symbolName: circuit.symbolName,
                    openItems: items(for: circuit).prefix(5).map { widgetBulbSnapshot(for: $0, reason: "Pinned list item") },
                    url: URL(string: "lightbulb://circuit/\(circuit.id.uuidString)")!
                )
            }
        let snapshot = WidgetSnapshot(
            generatedAt: .now,
            spark: spark,
            timelyCount: timelyItems(limit: 20).count,
            pinnedLists: Array(pinnedLists),
            recentBulbs: recentItems(limit: 4).map { widgetBulbSnapshot(for: $0, reason: "Recently saved") }
        )
        try SharedSnapshotIO.writeSnapshot(snapshot, fileManager: fileManager)
        lastWidgetSnapshotAt = snapshot.generatedAt
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func widgetBulbSnapshot(for item: LightbulbItem, reason: String) -> WidgetBulbSnapshot {
        let circuit = circuits(for: item).first
        return WidgetBulbSnapshot(
            id: item.id,
            title: item.displayTitle,
            excerpt: item.generatedSummary.isEmpty ? String(item.rawText.prefix(120)) : item.generatedSummary,
            reason: reason,
            circuitName: circuit?.name ?? "Inbox",
            colorName: circuit?.colorName ?? "orange",
            symbolName: circuit?.symbolName ?? "lightbulb",
            isTimely: item.timeSensitivity == "now" || item.timeSensitivity == "soon",
            url: URL(string: "lightbulb://bulb/\(item.id.uuidString)")!
        )
    }

    private func refreshSystemIndexesAndNotifications() async {
        let circuitMap = Dictionary(uniqueKeysWithValues: items.map { item in
            (item.id, circuits(for: item))
        })
        await spotlightIndexer.updateIndex(
            items: items,
            circuitsByItemID: circuitMap,
            isEnabled: isSpotlightEnabled
        )
        await notificationCoordinator.refresh(
            items: items,
            settings: TimelyNotificationCoordinator.Settings(
                nudgesEnabled: areTimelyNotificationsEnabled,
                dailyDigestEnabled: isDailyDigestEnabled,
                hideContent: hideNotificationContent,
                digestHour: 9,
                digestMinute: 0
            )
        )
        lastSpotlightRefresh = .now
    }

    private var applicationDirectory: URL {
        if let applicationDirectoryOverride {
            return applicationDirectoryOverride
        }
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

    private var snapshotsDirectory: URL {
        applicationDirectory.appending(path: "Snapshots", directoryHint: .isDirectory)
    }

    private var exportsDirectory: URL {
        applicationDirectory.appending(path: "Exports", directoryHint: .isDirectory)
    }

    private var archiveURL: URL {
        applicationDirectory.appending(path: "lightbulbs.json")
    }

    private var meaningVectorURL: URL {
        applicationDirectory.appending(path: "meaning-vectors-v1.bin")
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

    private static let exportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()
}

private struct ArchiveSignature: Equatable {
    var modifiedAt: Date
    var size: Int
}

private struct CircuitAssignmentCandidate {
    enum Source {
        case modelNamed
        case modelProposed
        case existingCircuit
        case listSignal
    }

    var name: String
    var circuitID: UUID?
    var kind: LightbulbCircuitKind
    var source: Source
}

private struct CircuitAssignmentDecision {
    enum Tier {
        case high
        case medium
        case low
    }

    var tier: Tier
    var confidence: Double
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
