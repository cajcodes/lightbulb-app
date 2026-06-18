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
        case .unavailable: "Local Fallback"
        }
    }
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
    var linkURL: URL?
    var sourceApp: String
    var sourceURL: URL?
    var attachments: [LightbulbAttachment]
    var generatedTitle: String
    var generatedSummary: String
    var generatedTags: [String]
    var extractedEntities: [String]
    var suggestedTopics: [String]
    var relationships: [RelationshipSuggestion]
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
        linkURL: URL? = nil,
        sourceApp: String = "Lightbulb",
        sourceURL: URL? = nil,
        attachments: [LightbulbAttachment] = [],
        generatedTitle: String = "",
        generatedSummary: String = "",
        generatedTags: [String] = [],
        extractedEntities: [String] = [],
        suggestedTopics: [String] = [],
        relationships: [RelationshipSuggestion] = [],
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
        self.linkURL = linkURL
        self.sourceApp = sourceApp
        self.sourceURL = sourceURL
        self.attachments = attachments
        self.generatedTitle = generatedTitle
        self.generatedSummary = generatedSummary
        self.generatedTags = generatedTags
        self.extractedEntities = extractedEntities
        self.suggestedTopics = suggestedTopics
        self.relationships = relationships
        self.enrichmentState = enrichmentState
        self.enrichmentMessage = enrichmentMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.provenance = provenance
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
        Array(Set(generatedTags + suggestedTopics)).sorted()
    }

    var hasAttachment: Bool {
        !attachments.isEmpty
    }
}

struct LightbulbArchive: Codable, Sendable {
    var schemaVersion: Int
    var items: [LightbulbItem]
}
