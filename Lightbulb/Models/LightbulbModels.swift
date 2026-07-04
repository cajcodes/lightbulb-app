import Foundation
import UniformTypeIdentifiers

enum AttachmentKind: String, Codable, CaseIterable, Hashable, Sendable {
    case image
    case screenshot
    case file
    case link
    case voice

    var label: String {
        switch self {
        case .image: "Image"
        case .screenshot: "Screenshot"
        case .file: "File"
        case .link: "Link"
        case .voice: "Voice"
        }
    }
}

enum EnrichmentState: String, Codable, Hashable, Sendable {
    case pending
    case complete
    case failed
    case unavailable

	    var label: String {
	        switch self {
	        case .pending: "Pending"
	        case .complete: "Complete"
	        case .failed: "Needs Retry"
	        case .unavailable: "Sorted Locally"
	        }
	    }
	}

enum LightbulbTagType: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case entity
    case topic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .entity: "Entities"
        case .topic: "Topics"
        }
    }

    var singularTitle: String {
        switch self {
        case .entity: "Entity"
        case .topic: "Topic"
        }
    }

    var symbol: String {
        switch self {
        case .entity: "person.text.rectangle"
        case .topic: "tag"
        }
    }
}

enum TagDisplayMode: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case collection
    case list

    var id: String { rawValue }

    var label: String {
        switch self {
        case .collection: "Collection"
        case .list: "List"
        }
    }

    var symbol: String {
        switch self {
        case .collection: "square.grid.2x2"
        case .list: "checklist"
        }
    }
}

enum LightbulbCircuitKind: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case idea
    case list

    var id: String { rawValue }

    var label: String {
        switch self {
        case .idea: "Idea Circuit"
        case .list: "List Circuit"
        }
    }

    var shortLabel: String {
        switch self {
        case .idea: "Idea"
        case .list: "List"
        }
    }

    var symbol: String {
        switch self {
        case .idea: "lightbulb"
        case .list: "checklist"
        }
    }
}

enum CircuitMembershipSource: String, Codable, CaseIterable, Hashable, Sendable {
    case modelSuggestion
    case explicitUser
    case capturedInCircuit
    case imported
    case facetBackfill

    var label: String {
        switch self {
        case .modelSuggestion: "Suggested"
        case .explicitUser: "Placed by You"
        case .capturedInCircuit: "Captured Here"
        case .imported: "Imported"
        case .facetBackfill: "Promoted from Facet"
        }
    }
}

struct CircuitMembership: Identifiable, Codable, Hashable, Sendable {
    var circuitID: UUID
    var source: CircuitMembershipSource
    var isLocked: Bool
    var needsConfirmation: Bool
    var confidence: Double
    var createdAt: Date
    var updatedAt: Date

    var id: UUID { circuitID }
    var isConfirmed: Bool { !needsConfirmation }

    init(
        circuitID: UUID,
        source: CircuitMembershipSource,
        isLocked: Bool = false,
        needsConfirmation: Bool = false,
        confidence: Double = 0.7,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.circuitID = circuitID
        self.source = source
        self.isLocked = isLocked
        self.needsConfirmation = needsConfirmation
        self.confidence = confidence
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case circuitID
        case source
        case isLocked
        case needsConfirmation
        case confidence
        case createdAt
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        circuitID = try container.decode(UUID.self, forKey: .circuitID)
        source = try container.decodeIfPresent(CircuitMembershipSource.self, forKey: .source) ?? .modelSuggestion
        isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        needsConfirmation = try container.decodeIfPresent(Bool.self, forKey: .needsConfirmation) ?? false
        confidence = try container.decodeIfPresent(Double.self, forKey: .confidence) ?? 0.7
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

struct LightbulbCircuit: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var normalizedName: String
    var kind: LightbulbCircuitKind
    var symbolName: String
    var colorName: String
    var isPinned: Bool
    var isArchived: Bool
    var isProposed: Bool
    var digestSummary: String
    var digestSignature: String
    var createdAt: Date
    var updatedAt: Date
    var usageCount: Int
    var aliases: [String]

    init(
        id: UUID = UUID(),
        name: String,
        normalizedName: String? = nil,
        kind: LightbulbCircuitKind = .idea,
        symbolName: String? = nil,
        colorName: String? = nil,
        isPinned: Bool = false,
        isArchived: Bool = false,
        isProposed: Bool = false,
        digestSummary: String = "",
        digestSignature: String = "",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        usageCount: Int = 0,
        aliases: [String] = []
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.normalizedName = normalizedName ?? TagNormalizer.normalized(name)
        self.kind = kind
        self.symbolName = symbolName ?? Self.defaultSymbol(for: name, kind: kind)
        self.colorName = colorName ?? Self.defaultColorName(for: name)
        self.isPinned = isPinned
        self.isArchived = isArchived
        self.isProposed = isProposed
        self.digestSummary = digestSummary
        self.digestSignature = digestSignature
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.usageCount = usageCount
        self.aliases = aliases
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case normalizedName
        case kind
        case symbolName
        case colorName
        case isPinned
        case isArchived
        case isProposed
        case digestSummary
        case digestSignature
        case createdAt
        case updatedAt
        case usageCount
        case aliases
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Untitled Circuit"
        normalizedName = try container.decodeIfPresent(String.self, forKey: .normalizedName) ?? TagNormalizer.normalized(name)
        kind = try container.decodeIfPresent(LightbulbCircuitKind.self, forKey: .kind) ?? .idea
        symbolName = try container.decodeIfPresent(String.self, forKey: .symbolName) ?? Self.defaultSymbol(for: name, kind: kind)
        colorName = try container.decodeIfPresent(String.self, forKey: .colorName) ?? Self.defaultColorName(for: name)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        isProposed = try container.decodeIfPresent(Bool.self, forKey: .isProposed) ?? false
        digestSummary = try container.decodeIfPresent(String.self, forKey: .digestSummary) ?? ""
        digestSignature = try container.decodeIfPresent(String.self, forKey: .digestSignature) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        usageCount = try container.decodeIfPresent(Int.self, forKey: .usageCount) ?? 0
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }

    nonisolated static func defaultSymbol(for name: String, kind: LightbulbCircuitKind) -> String {
        if kind == .list { return "checklist" }
        let normalized = TagNormalizer.normalized(name)
        if normalized.contains("research") { return "magnifyingglass" }
        if normalized.contains("book") || normalized.contains("novel") || normalized.contains("writing") { return "book.closed" }
        if normalized.contains("shop") || normalized.contains("business") { return "briefcase" }
        if normalized.contains("travel") { return "airplane" }
        if normalized.contains("health") { return "heart" }
        return "lightbulb"
    }

    nonisolated static func defaultColorName(for name: String) -> String {
        let palette = ["orange", "teal", "blue", "green", "pink", "indigo", "mint", "red", "cyan", "purple"]
        let total = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[abs(total) % palette.count]
    }
}

struct LightbulbTag: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var normalizedName: String
    var type: LightbulbTagType
    var isFavorite: Bool
    var displayMode: TagDisplayMode
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date
    var usageCount: Int
    var aliases: [String]

    init(
        id: UUID = UUID(),
        name: String,
        normalizedName: String? = nil,
        type: LightbulbTagType,
        isFavorite: Bool = false,
        displayMode: TagDisplayMode = .collection,
        isArchived: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        usageCount: Int = 0,
        aliases: [String] = []
    ) {
        self.id = id
        self.name = name
        self.normalizedName = normalizedName ?? TagNormalizer.normalized(name)
        self.type = type
        self.isFavorite = isFavorite
        self.displayMode = displayMode
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.usageCount = usageCount
        self.aliases = aliases
    }
}

enum TagNormalizer {
    nonisolated static func normalized(_ value: String) -> String {
        let folded = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let stripped = String(folded.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " })
        let collapsed = stripped
            .split(separator: " ")
            .map(String.init)
            .joined(separator: " ")
        return singularized(collapsed)
    }

    nonisolated static func displayName(_ value: String, type: LightbulbTagType) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return type == .entity ? "Untitled Entity" : "untitled topic" }
        return trimmed
    }

    nonisolated static func areSimilar(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(lhs)
        let right = normalized(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        if left == right { return true }
        return aliasGroup(for: left)?.contains(right) == true ||
            aliasGroup(for: right)?.contains(left) == true
    }

    nonisolated static func aliasCandidates(for value: String) -> [String] {
        let normalizedValue = normalized(value)
        guard let group = aliasGroup(for: normalizedValue) else { return [] }
        return Array(group.subtracting([normalizedValue])).sorted()
    }

    nonisolated private static func singularized(_ value: String) -> String {
        guard value.count > 3 else { return value }
        if value.hasSuffix("ies") {
            return String(value.dropLast(3)) + "y"
        }
        if value.hasSuffix("es") {
            return String(value.dropLast(2))
        }
        if value.hasSuffix("s"), !value.hasSuffix("ss") {
            return String(value.dropLast())
        }
        return value
    }

    nonisolated private static func aliasGroup(for normalizedValue: String) -> Set<String>? {
        aliasGroups.first { $0.contains(normalizedValue) }
    }

    nonisolated private static let aliasGroups: [Set<String>] = [
        ["grocery", "groceries", "shopping", "shopping list", "grocery item", "food item", "supermarket", "store list"],
        ["ai", "artificial intelligence", "machine intelligence"],
        ["foundation model", "foundationmodels", "apple foundation model"],
        ["todo", "to do", "task", "checklist"],
        ["claude", "anthropic claude"]
    ].map { Set($0.map(normalized)) }
}

struct DraftAttachment: Identifiable, Hashable, Sendable {
    var id = UUID()
    var kind: AttachmentKind
    var originalName: String
    var mimeType: String
    var data: Data
}

struct LightbulbAttachment: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var kind: AttachmentKind
    var filename: String
    var originalName: String
    var mimeType: String
    var byteCount: Int
    var ocrText: String
    var imageDescription: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        kind: AttachmentKind,
        filename: String,
        originalName: String,
        mimeType: String,
        byteCount: Int,
        ocrText: String = "",
        imageDescription: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.originalName = originalName
        self.mimeType = mimeType
        self.byteCount = byteCount
        self.ocrText = ocrText
        self.imageDescription = imageDescription
        self.createdAt = createdAt
    }
}

struct RelationshipSuggestion: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var targetID: UUID
    var targetTitle: String
    var reason: String
    var strength: Double
    var accepted: Bool
    var dismissed: Bool

    init(
        id: UUID = UUID(),
        targetID: UUID,
        targetTitle: String,
        reason: String,
        strength: Double,
        accepted: Bool = false,
        dismissed: Bool = false
    ) {
        self.id = id
        self.targetID = targetID
        self.targetTitle = targetTitle
        self.reason = reason
        self.strength = strength
        self.accepted = accepted
        self.dismissed = dismissed
    }
}

struct ProvenanceFact: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var label: String
    var value: String
    var inferred: Bool

    init(id: UUID = UUID(), label: String, value: String, inferred: Bool) {
        self.id = id
        self.label = label
        self.value = value
        self.inferred = inferred
    }
}

struct EnrichmentDraft: Codable, Hashable, Sendable {
    var generatedTitle: String
    var generatedSummary: String
    var generatedTags: [String]
    var extractedEntities: [String]
    var suggestedTopics: [String]
    var captureKind: String
    var captureIntent: String
    var timeSensitivity: String
    var suggestedCircuitNames: [String]
    var proposedCircuitName: String
    var confidence: Double
    var status: EnrichmentState
    var statusMessage: String
    var usedFoundationModels: Bool
}

struct ResurfacedLightbulb: Identifiable, Hashable, Sendable {
    var item: LightbulbItem
    var reason: String

    var id: UUID { item.id }
}

struct PendingCircuitSuggestion: Identifiable, Hashable, Sendable {
    var item: LightbulbItem
    var circuit: LightbulbCircuit
    var membership: CircuitMembership

    var id: String { "\(item.id.uuidString)-\(circuit.id.uuidString)" }
}

struct SearchMatchContext: Hashable, Sendable {
    var snippet: String
    var matchedTerms: [String]
    var isSemanticOnly: Bool

    static let empty = SearchMatchContext(snippet: "", matchedTerms: [], isSemanticOnly: false)
}

struct LightbulbItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var rawText: String
    var userTitle: String
    var userNotes: String
    var isPinned: Bool
    var linkURL: URL?
    var linkMetadataTitle: String
    var linkMetadataSummary: String
    var linkMetadataImageFilename: String
    var sourceApp: String
    var sourceURL: URL?
    var attachments: [LightbulbAttachment]
    var generatedTitle: String
    var generatedSummary: String
    var generatedTags: [String]
    var extractedEntities: [String]
    var suggestedTopics: [String]
    var captureKind: String
    var captureIntent: String
    var timeSensitivity: String
    var enrichmentConfidence: Double
    var entityTagIDs: [UUID]
    var topicTagIDs: [UUID]
    var circuitMemberships: [CircuitMembership]
    var relationships: [RelationshipSuggestion]
    var dismissedRelationshipTargetIDs: [UUID]
    var dismissedCircuitIDs: [UUID]
    var meaningVector: [Double]
    var meaningVectorModel: String
    var dominantLanguageCode: String
    var echoSourceID: UUID?
    var echoMessage: String
    var resurfacingSuppressedUntil: Date?
    var timelyNotificationScheduledAt: Date?
    var timelyNotificationDeliveredAt: Date?
    var reviewKeptAt: Date?
    var isArchived: Bool
    var isCompleted: Bool
    var archivedAt: Date?
    var completedAt: Date?
    var enrichmentState: EnrichmentState
    var enrichmentMessage: String
    var createdAt: Date
    var updatedAt: Date
    var provenance: [ProvenanceFact]

    init(
        id: UUID = UUID(),
        rawText: String,
        userTitle: String = "",
        userNotes: String = "",
        isPinned: Bool = false,
        linkURL: URL? = nil,
        linkMetadataTitle: String = "",
        linkMetadataSummary: String = "",
        linkMetadataImageFilename: String = "",
        sourceApp: String = "Lightbulb",
        sourceURL: URL? = nil,
        attachments: [LightbulbAttachment] = [],
        generatedTitle: String = "",
        generatedSummary: String = "",
        generatedTags: [String] = [],
        extractedEntities: [String] = [],
        suggestedTopics: [String] = [],
        captureKind: String = "other",
        captureIntent: String = "",
        timeSensitivity: String = "someday",
        enrichmentConfidence: Double = 0,
        entityTagIDs: [UUID] = [],
        topicTagIDs: [UUID] = [],
        circuitMemberships: [CircuitMembership] = [],
        relationships: [RelationshipSuggestion] = [],
        dismissedRelationshipTargetIDs: [UUID] = [],
        dismissedCircuitIDs: [UUID] = [],
        meaningVector: [Double] = [],
        meaningVectorModel: String = "",
        dominantLanguageCode: String = "",
        echoSourceID: UUID? = nil,
        echoMessage: String = "",
        resurfacingSuppressedUntil: Date? = nil,
        timelyNotificationScheduledAt: Date? = nil,
        timelyNotificationDeliveredAt: Date? = nil,
        reviewKeptAt: Date? = nil,
        isArchived: Bool = false,
        isCompleted: Bool = false,
        archivedAt: Date? = nil,
        completedAt: Date? = nil,
        enrichmentState: EnrichmentState = .pending,
        enrichmentMessage: String = "Saved raw capture. Enrichment has not run yet.",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        provenance: [ProvenanceFact] = []
    ) {
        self.id = id
        self.rawText = rawText
        self.userTitle = userTitle
        self.userNotes = userNotes
        self.isPinned = isPinned
        self.linkURL = linkURL
        self.linkMetadataTitle = linkMetadataTitle
        self.linkMetadataSummary = linkMetadataSummary
        self.linkMetadataImageFilename = linkMetadataImageFilename
        self.sourceApp = sourceApp
        self.sourceURL = sourceURL
        self.attachments = attachments
        self.generatedTitle = generatedTitle
        self.generatedSummary = generatedSummary
        self.generatedTags = generatedTags
        self.extractedEntities = extractedEntities
        self.suggestedTopics = suggestedTopics
        self.captureKind = captureKind
        self.captureIntent = captureIntent
        self.timeSensitivity = timeSensitivity
        self.enrichmentConfidence = enrichmentConfidence
        self.entityTagIDs = entityTagIDs
        self.topicTagIDs = topicTagIDs
        self.circuitMemberships = circuitMemberships
        self.relationships = relationships
        self.dismissedRelationshipTargetIDs = dismissedRelationshipTargetIDs
        self.dismissedCircuitIDs = dismissedCircuitIDs
        self.meaningVector = meaningVector
        self.meaningVectorModel = meaningVectorModel
        self.dominantLanguageCode = dominantLanguageCode
        self.echoSourceID = echoSourceID
        self.echoMessage = echoMessage
        self.resurfacingSuppressedUntil = resurfacingSuppressedUntil
        self.timelyNotificationScheduledAt = timelyNotificationScheduledAt
        self.timelyNotificationDeliveredAt = timelyNotificationDeliveredAt
        self.reviewKeptAt = reviewKeptAt
        self.isArchived = isArchived
        self.isCompleted = isCompleted
        self.archivedAt = archivedAt
        self.completedAt = completedAt
        self.enrichmentState = enrichmentState
        self.enrichmentMessage = enrichmentMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.provenance = provenance
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case rawText
        case userTitle
        case userNotes
        case isPinned
        case linkURL
        case linkMetadataTitle
        case linkMetadataSummary
        case linkMetadataImageFilename
        case sourceApp
        case sourceURL
        case attachments
        case generatedTitle
        case generatedSummary
        case generatedTags
        case extractedEntities
        case suggestedTopics
        case captureKind
        case captureIntent
        case timeSensitivity
        case enrichmentConfidence
        case entityTagIDs
        case topicTagIDs
        case circuitMemberships
        case relationships
        case dismissedRelationshipTargetIDs
        case dismissedCircuitIDs
        case meaningVector
        case meaningVectorModel
        case dominantLanguageCode
        case echoSourceID
        case echoMessage
        case resurfacingSuppressedUntil
        case timelyNotificationScheduledAt
        case timelyNotificationDeliveredAt
        case reviewKeptAt
        case isArchived
        case isCompleted
        case archivedAt
        case completedAt
        case enrichmentState
        case enrichmentMessage
        case createdAt
        case updatedAt
        case provenance
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        rawText = try container.decode(String.self, forKey: .rawText)
        userTitle = try container.decodeIfPresent(String.self, forKey: .userTitle) ?? ""
        userNotes = try container.decodeIfPresent(String.self, forKey: .userNotes) ?? ""
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        linkURL = try container.decodeIfPresent(URL.self, forKey: .linkURL)
        linkMetadataTitle = try container.decodeIfPresent(String.self, forKey: .linkMetadataTitle) ?? ""
        linkMetadataSummary = try container.decodeIfPresent(String.self, forKey: .linkMetadataSummary) ?? ""
        linkMetadataImageFilename = try container.decodeIfPresent(String.self, forKey: .linkMetadataImageFilename) ?? ""
        sourceApp = try container.decodeIfPresent(String.self, forKey: .sourceApp) ?? "Lightbulb"
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        attachments = try container.decodeIfPresent([LightbulbAttachment].self, forKey: .attachments) ?? []
        generatedTitle = try container.decodeIfPresent(String.self, forKey: .generatedTitle) ?? ""
        generatedSummary = try container.decodeIfPresent(String.self, forKey: .generatedSummary) ?? ""
        generatedTags = try container.decodeIfPresent([String].self, forKey: .generatedTags) ?? []
        extractedEntities = try container.decodeIfPresent([String].self, forKey: .extractedEntities) ?? []
        suggestedTopics = try container.decodeIfPresent([String].self, forKey: .suggestedTopics) ?? []
        captureKind = try container.decodeIfPresent(String.self, forKey: .captureKind) ?? "other"
        captureIntent = try container.decodeIfPresent(String.self, forKey: .captureIntent) ?? ""
        timeSensitivity = try container.decodeIfPresent(String.self, forKey: .timeSensitivity) ?? "someday"
        enrichmentConfidence = try container.decodeIfPresent(Double.self, forKey: .enrichmentConfidence) ?? 0
        entityTagIDs = try container.decodeIfPresent([UUID].self, forKey: .entityTagIDs) ?? []
        topicTagIDs = try container.decodeIfPresent([UUID].self, forKey: .topicTagIDs) ?? []
        circuitMemberships = try container.decodeIfPresent([CircuitMembership].self, forKey: .circuitMemberships) ?? []
        relationships = try container.decodeIfPresent([RelationshipSuggestion].self, forKey: .relationships) ?? []
        dismissedRelationshipTargetIDs = try container.decodeIfPresent([UUID].self, forKey: .dismissedRelationshipTargetIDs) ?? []
        dismissedCircuitIDs = try container.decodeIfPresent([UUID].self, forKey: .dismissedCircuitIDs) ?? []
        meaningVector = try container.decodeIfPresent([Double].self, forKey: .meaningVector) ?? []
        meaningVectorModel = try container.decodeIfPresent(String.self, forKey: .meaningVectorModel) ?? ""
        dominantLanguageCode = try container.decodeIfPresent(String.self, forKey: .dominantLanguageCode) ?? ""
        echoSourceID = try container.decodeIfPresent(UUID.self, forKey: .echoSourceID)
        echoMessage = try container.decodeIfPresent(String.self, forKey: .echoMessage) ?? ""
        resurfacingSuppressedUntil = try container.decodeIfPresent(Date.self, forKey: .resurfacingSuppressedUntil)
        timelyNotificationScheduledAt = try container.decodeIfPresent(Date.self, forKey: .timelyNotificationScheduledAt)
        timelyNotificationDeliveredAt = try container.decodeIfPresent(Date.self, forKey: .timelyNotificationDeliveredAt)
        reviewKeptAt = try container.decodeIfPresent(Date.self, forKey: .reviewKeptAt)
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        isCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        archivedAt = try container.decodeIfPresent(Date.self, forKey: .archivedAt)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        enrichmentState = try container.decodeIfPresent(EnrichmentState.self, forKey: .enrichmentState) ?? .pending
        enrichmentMessage = try container.decodeIfPresent(String.self, forKey: .enrichmentMessage) ?? "Saved raw capture. Enrichment has not run yet."
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        provenance = try container.decodeIfPresent([ProvenanceFact].self, forKey: .provenance) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(rawText, forKey: .rawText)
        try container.encode(userTitle, forKey: .userTitle)
        try container.encode(userNotes, forKey: .userNotes)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encodeIfPresent(linkURL, forKey: .linkURL)
        try container.encode(linkMetadataTitle, forKey: .linkMetadataTitle)
        try container.encode(linkMetadataSummary, forKey: .linkMetadataSummary)
        try container.encode(linkMetadataImageFilename, forKey: .linkMetadataImageFilename)
        try container.encode(sourceApp, forKey: .sourceApp)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(generatedTitle, forKey: .generatedTitle)
        try container.encode(generatedSummary, forKey: .generatedSummary)
        try container.encode(generatedTags, forKey: .generatedTags)
        try container.encode(extractedEntities, forKey: .extractedEntities)
        try container.encode(suggestedTopics, forKey: .suggestedTopics)
        try container.encode(captureKind, forKey: .captureKind)
        try container.encode(captureIntent, forKey: .captureIntent)
        try container.encode(timeSensitivity, forKey: .timeSensitivity)
        try container.encode(enrichmentConfidence, forKey: .enrichmentConfidence)
        try container.encode(entityTagIDs, forKey: .entityTagIDs)
        try container.encode(topicTagIDs, forKey: .topicTagIDs)
        try container.encode(circuitMemberships, forKey: .circuitMemberships)
        try container.encode(relationships, forKey: .relationships)
        try container.encode(dismissedRelationshipTargetIDs, forKey: .dismissedRelationshipTargetIDs)
        try container.encode(dismissedCircuitIDs, forKey: .dismissedCircuitIDs)
        try container.encode(meaningVectorModel, forKey: .meaningVectorModel)
        try container.encode(dominantLanguageCode, forKey: .dominantLanguageCode)
        try container.encodeIfPresent(echoSourceID, forKey: .echoSourceID)
        try container.encode(echoMessage, forKey: .echoMessage)
        try container.encodeIfPresent(resurfacingSuppressedUntil, forKey: .resurfacingSuppressedUntil)
        try container.encodeIfPresent(timelyNotificationScheduledAt, forKey: .timelyNotificationScheduledAt)
        try container.encodeIfPresent(timelyNotificationDeliveredAt, forKey: .timelyNotificationDeliveredAt)
        try container.encodeIfPresent(reviewKeptAt, forKey: .reviewKeptAt)
        try container.encode(isArchived, forKey: .isArchived)
        try container.encode(isCompleted, forKey: .isCompleted)
        try container.encodeIfPresent(archivedAt, forKey: .archivedAt)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
        try container.encode(enrichmentState, forKey: .enrichmentState)
        try container.encode(enrichmentMessage, forKey: .enrichmentMessage)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(provenance, forKey: .provenance)
    }
}

extension LightbulbItem {
    var displayTitle: String {
        if !userTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return userTitle
        }
        if !generatedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return generatedTitle
        }
        if !linkMetadataTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return linkMetadataTitle
        }
        if let host = linkURL?.host(), !host.isEmpty {
            return host
        }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return attachments.first?.originalName ?? "Untitled Lightbulb"
        }
        return trimmed.split(separator: " ").prefix(7).joined(separator: " ")
    }

    var searchableText: String {
        let attachmentText = attachments
            .flatMap { [$0.originalName, $0.ocrText, $0.imageDescription] }
            .joined(separator: " ")
        return [
            displayTitle,
            rawText,
            userNotes,
            linkURL?.absoluteString ?? "",
            linkMetadataTitle,
            linkMetadataSummary,
            sourceApp,
            generatedSummary,
            captureKind,
            captureIntent,
            timeSensitivity,
            generatedTags.joined(separator: " "),
            extractedEntities.joined(separator: " "),
            suggestedTopics.joined(separator: " "),
            attachmentText
        ].joined(separator: " ")
    }

    var allTags: [String] {
        Array(Set(generatedTags + extractedEntities + suggestedTopics)).sorted()
    }

    var hasAttachment: Bool {
        !attachments.isEmpty
    }

    func tagIDs(for type: LightbulbTagType) -> [UUID] {
        switch type {
        case .entity: entityTagIDs
        case .topic: topicTagIDs
        }
    }
}

struct LightbulbArchive: Codable, Sendable {
    var schemaVersion: Int
    var items: [LightbulbItem]
    var tags: [LightbulbTag]
    var circuits: [LightbulbCircuit]

    init(schemaVersion: Int, items: [LightbulbItem], tags: [LightbulbTag] = [], circuits: [LightbulbCircuit] = []) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.tags = tags
        self.circuits = circuits
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case items
        case tags
        case circuits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        items = try container.decodeIfPresent([LightbulbItem].self, forKey: .items) ?? []
        tags = try container.decodeIfPresent([LightbulbTag].self, forKey: .tags) ?? []
        circuits = try container.decodeIfPresent([LightbulbCircuit].self, forKey: .circuits) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(items, forKey: .items)
        try container.encode(tags, forKey: .tags)
        try container.encode(circuits, forKey: .circuits)
    }
}

struct IncomingSharedCapture: Codable, Sendable {
    var id: UUID
    var rawText: String
    var linkURL: URL?
    var sourceApp: String
    var sourceURL: URL?
    var attachments: [LightbulbAttachment]
    var createdAt: Date
    var provenance: [ProvenanceFact]

    init(
        id: UUID = UUID(),
        rawText: String,
        linkURL: URL?,
        sourceApp: String = "Share Sheet",
        sourceURL: URL?,
        attachments: [LightbulbAttachment],
        createdAt: Date = .now,
        provenance: [ProvenanceFact]
    ) {
        self.id = id
        self.rawText = rawText
        self.linkURL = linkURL
        self.sourceApp = sourceApp
        self.sourceURL = sourceURL
        self.attachments = attachments
        self.createdAt = createdAt
        self.provenance = provenance
    }
}
