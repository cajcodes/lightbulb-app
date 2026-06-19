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
    var status: EnrichmentState
    var statusMessage: String
    var usedFoundationModels: Bool
}

struct LightbulbItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var rawText: String
    var userTitle: String
    var userNotes: String
    var isPinned: Bool
    var linkURL: URL?
    var sourceApp: String
    var sourceURL: URL?
    var attachments: [LightbulbAttachment]
    var generatedTitle: String
    var generatedSummary: String
    var generatedTags: [String]
    var extractedEntities: [String]
    var suggestedTopics: [String]
    var entityTagIDs: [UUID]
    var topicTagIDs: [UUID]
    var relationships: [RelationshipSuggestion]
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
        sourceApp: String = "Lightbulb",
        sourceURL: URL? = nil,
        attachments: [LightbulbAttachment] = [],
        generatedTitle: String = "",
        generatedSummary: String = "",
        generatedTags: [String] = [],
        extractedEntities: [String] = [],
        suggestedTopics: [String] = [],
        entityTagIDs: [UUID] = [],
        topicTagIDs: [UUID] = [],
        relationships: [RelationshipSuggestion] = [],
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
        self.sourceApp = sourceApp
        self.sourceURL = sourceURL
        self.attachments = attachments
        self.generatedTitle = generatedTitle
        self.generatedSummary = generatedSummary
        self.generatedTags = generatedTags
        self.extractedEntities = extractedEntities
        self.suggestedTopics = suggestedTopics
        self.entityTagIDs = entityTagIDs
        self.topicTagIDs = topicTagIDs
        self.relationships = relationships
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
        case sourceApp
        case sourceURL
        case attachments
        case generatedTitle
        case generatedSummary
        case generatedTags
        case extractedEntities
        case suggestedTopics
        case entityTagIDs
        case topicTagIDs
        case relationships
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
        sourceApp = try container.decodeIfPresent(String.self, forKey: .sourceApp) ?? "Lightbulb"
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        attachments = try container.decodeIfPresent([LightbulbAttachment].self, forKey: .attachments) ?? []
        generatedTitle = try container.decodeIfPresent(String.self, forKey: .generatedTitle) ?? ""
        generatedSummary = try container.decodeIfPresent(String.self, forKey: .generatedSummary) ?? ""
        generatedTags = try container.decodeIfPresent([String].self, forKey: .generatedTags) ?? []
        extractedEntities = try container.decodeIfPresent([String].self, forKey: .extractedEntities) ?? []
        suggestedTopics = try container.decodeIfPresent([String].self, forKey: .suggestedTopics) ?? []
        entityTagIDs = try container.decodeIfPresent([UUID].self, forKey: .entityTagIDs) ?? []
        topicTagIDs = try container.decodeIfPresent([UUID].self, forKey: .topicTagIDs) ?? []
        relationships = try container.decodeIfPresent([RelationshipSuggestion].self, forKey: .relationships) ?? []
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
        try container.encode(sourceApp, forKey: .sourceApp)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(generatedTitle, forKey: .generatedTitle)
        try container.encode(generatedSummary, forKey: .generatedSummary)
        try container.encode(generatedTags, forKey: .generatedTags)
        try container.encode(extractedEntities, forKey: .extractedEntities)
        try container.encode(suggestedTopics, forKey: .suggestedTopics)
        try container.encode(entityTagIDs, forKey: .entityTagIDs)
        try container.encode(topicTagIDs, forKey: .topicTagIDs)
        try container.encode(relationships, forKey: .relationships)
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
            sourceApp,
            generatedSummary,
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

    init(schemaVersion: Int, items: [LightbulbItem], tags: [LightbulbTag] = []) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.tags = tags
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case items
        case tags
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        items = try container.decodeIfPresent([LightbulbItem].self, forKey: .items) ?? []
        tags = try container.decodeIfPresent([LightbulbTag].self, forKey: .tags) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(items, forKey: .items)
        try container.encode(tags, forKey: .tags)
    }
}
