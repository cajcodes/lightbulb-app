import Foundation
import FoundationModels
import NaturalLanguage

struct EnrichmentService: Sendable {
    func enrich(item: LightbulbItem, allItems: [LightbulbItem], existingTags: [LightbulbTag]) async -> EnrichmentDraft {
        let fallback = makeLocalDraft(
            for: item,
            allItems: allItems,
            existingTags: existingTags,
            statusMessage: "Foundation Models unavailable. Used private local enrichment."
        )

        guard SystemLanguageModel.default.isAvailable else {
            return fallback
        }

        do {
            let session = LanguageModelSession(
                model: .default,
                instructions: """
                You organize private saved ideas. Preserve uncertainty. Do not invent facts.
                Use existing tags whenever they reasonably apply. Do not create a new tag just to phrase something differently.
                Return exactly these lines:
                Kind: one of idea, task, list item, quote, reference, question, decision, observation, event, contact, other
                Intent: one of buy, create, research, remember, write, contact, visit, watch, decide, none
                Title: short title
                Summary: one sentence
                Tags: comma separated lower-case tags
                Topics: comma separated topics
                Entities: comma separated people, companies, places, products, dates, or projects found in the source
                Existing Circuits: comma separated existing circuit names that are clearly useful destinations, or none
                Proposed Circuit: one concise circuit name only when the bulb clearly belongs in a durable project/list context, otherwise none
                Time Sensitivity: now, soon, someday, or none
                Confidence: number from 0.0 to 1.0
                """
            )

            let response = try await session.respond(to: prompt(for: item, existingTags: existingTags))
            let parsed = parseModelResponse(response.content, fallback: fallback)
            if parsed.generatedTitle.isEmpty || parsed.generatedSummary.isEmpty {
                return fallback
            }
            return EnrichmentDraft(
                generatedTitle: parsed.generatedTitle,
                generatedSummary: parsed.generatedSummary,
                generatedTags: parsed.generatedTags,
                extractedEntities: parsed.extractedEntities,
                suggestedTopics: parsed.suggestedTopics,
                captureKind: parsed.captureKind,
                captureIntent: parsed.captureIntent,
                timeSensitivity: parsed.timeSensitivity,
                suggestedCircuitNames: parsed.suggestedCircuitNames,
                proposedCircuitName: parsed.proposedCircuitName,
                confidence: parsed.confidence,
                status: .complete,
                statusMessage: "Enriched with Apple Foundation Models on this device.",
                usedFoundationModels: true
            )
        } catch {
            return makeLocalDraft(
                for: item,
                allItems: allItems,
                existingTags: existingTags,
                statusMessage: "Foundation Models could not complete in this beta run. Used private local enrichment."
            )
        }
    }

    func makeLocalDraft(
        for item: LightbulbItem,
        allItems: [LightbulbItem],
        existingTags: [LightbulbTag] = [],
        statusMessage: String
    ) -> EnrichmentDraft {
        let notes = item.userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawText = item.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachmentText = item.attachments.map(\.ocrText).joined(separator: " ")
        let text = [notes, rawText, item.linkURL?.absoluteString ?? "", attachmentText]
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = Array(NSOrderedSet(array: keywords(from: notes) + keywords(from: text))) as? [String] ?? keywords(from: text)
        let host = item.linkURL?.host()
        let title: String
        if let host, !host.isEmpty {
            title = host.replacingOccurrences(of: "www.", with: "")
        } else if !item.attachments.isEmpty && rawText.isEmpty {
            title = item.attachments.first?.originalName.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: ".png", with: "") ?? "Captured attachment"
        } else {
            let titleSource = rawText.isEmpty ? text : rawText
            title = titleSource.split(separator: " ").prefix(6).joined(separator: " ").capitalized
        }

        let summary: String
        if !notes.isEmpty && !rawText.isEmpty {
            summary = "\(summarize(rawText)) Notes: \(summarize(notes))"
        } else {
            let summaryBase = text.isEmpty ? "An attachment-first capture saved for later review." : text
            summary = summarize(summaryBase)
        }
        let topics = inferTopics(from: tokens, text: text)
        let entities = extractEntities(from: [item.rawText, item.userNotes, attachmentText].joined(separator: " "))
        let tags = resolvedKeywords(Array(tokens.prefix(8)), existingTags: existingTags)
        let resolvedTopics = resolve(topics.isEmpty ? ["Inbox"] : topics, as: .topic, existingTags: existingTags)
        let resolvedEntities = resolve(entities, as: .entity, existingTags: existingTags)
        let kind = inferKind(from: text, hasAttachments: !item.attachments.isEmpty)
        let intent = inferIntent(from: text)
        let circuitNames = inferCircuitNames(from: text, topics: resolvedTopics, intent: intent)

        return EnrichmentDraft(
            generatedTitle: title.isEmpty ? "Untitled Lightbulb" : title,
            generatedSummary: summary,
            generatedTags: tags.isEmpty ? ["capture"] : tags,
            extractedEntities: resolvedEntities,
            suggestedTopics: resolvedTopics,
            captureKind: kind,
            captureIntent: intent,
            timeSensitivity: inferTimeSensitivity(from: text),
            suggestedCircuitNames: circuitNames,
            proposedCircuitName: circuitNames.first ?? "",
            confidence: circuitNames.isEmpty ? 0.52 : 0.76,
            status: .unavailable,
            statusMessage: statusMessage,
            usedFoundationModels: false
        )
    }

    func relationshipSuggestions(for item: LightbulbItem, among items: [LightbulbItem]) -> [RelationshipSuggestion] {
        let sourceTerms = Set(keywords(from: item.searchableText))

        return items
            .filter { $0.id != item.id }
            .compactMap { other -> RelationshipSuggestion? in
                let otherTerms = Set(keywords(from: other.searchableText))
                let overlap = sourceTerms.intersection(otherTerms)
                let entityOverlap = sharedNormalized(item.extractedEntities, other.extractedEntities)
                let topicOverlap = sharedNormalized(item.suggestedTopics, other.suggestedTopics)
                let sameDomain = sourceDomain(for: item) != nil && sourceDomain(for: item) == sourceDomain(for: other)
                let closeInTime = abs(item.createdAt.timeIntervalSince(other.createdAt)) < 60 * 60 * 4
                let termScore = Double(overlap.count) / Double(max(5, min(max(1, sourceTerms.count), max(1, otherTerms.count))))

                var score = min(0.26, termScore)
                score += Double(entityOverlap.count) * 0.28
                score += Double(topicOverlap.count) * 0.18
                if sameDomain { score += 0.22 }
                if closeInTime { score += 0.08 }
                score = min(1, score)

                guard score >= 0.42 else {
                    return nil
                }
                let reason = relationshipReason(
                    entityOverlap: entityOverlap,
                    topicOverlap: topicOverlap,
                    sameDomain: sameDomain ? sourceDomain(for: item) : nil,
                    termOverlap: Array(overlap.prefix(3)).sorted()
                )
                return RelationshipSuggestion(
                    targetID: other.id,
                    targetTitle: other.displayTitle,
                    reason: reason,
                    strength: min(1, max(score, 0.22))
                )
            }
            .sorted { $0.strength > $1.strength }
            .prefix(6)
            .map { $0 }
    }

    func matchesMeaning(query: String, item: LightbulbItem) -> Bool {
        let queryTerms = Set(keywords(from: query))
        guard !queryTerms.isEmpty else { return true }
        let itemTerms = Set(keywords(from: item.searchableText))
        let overlap = queryTerms.intersection(itemTerms)
        if !overlap.isEmpty { return true }

        let queryTopics = Set(inferTopics(from: Array(queryTerms), text: query))
        let itemTopics = Set(item.suggestedTopics)
        return !queryTopics.intersection(itemTopics).isEmpty
    }

    func keywords(from text: String) -> [String] {
        let lower = text.lowercased()
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = lower
        var terms: [String] = []
        tagger.enumerateTags(in: lower.startIndex..<lower.endIndex, unit: .word, scheme: .lemma, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            let raw = tag?.rawValue ?? String(lower[range])
            let cleaned = raw
                .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                .replacingOccurrences(of: "’", with: "'")
            if cleaned.count > 2, !Self.stopWords.contains(cleaned) {
                terms.append(cleaned)
            }
            return true
        }
        return Array(NSOrderedSet(array: terms)) as? [String] ?? terms
    }

    private func prompt(for item: LightbulbItem, existingTags: [LightbulbTag]) -> String {
        let attachmentText = item.attachments.map { attachment in
            """
            Attachment: \(attachment.originalName)
            OCR: \(attachment.ocrText)
            Description: \(attachment.imageDescription)
            """
        }.joined(separator: "\n")
        let entities = existingTags
            .filter { $0.type == .entity && !$0.isArchived }
            .sorted(by: tagSort)
            .prefix(30)
            .map { "\($0.id.uuidString): \($0.name)" }
            .joined(separator: "\n")
        let topics = existingTags
            .filter { $0.type == .topic && !$0.isArchived }
            .sorted(by: tagSort)
            .prefix(20)
            .map { "\($0.id.uuidString): \($0.name)" }
            .joined(separator: "\n")
        let candidateCircuits = relevantCircuitNames(for: item, existingTags: existingTags)
            .prefix(12)
            .joined(separator: "\n")

        return """
        Existing entity tags:
        \(entities.isEmpty ? "none" : entities)

        Existing topic tags:
        \(topics.isEmpty ? "none" : topics)

        Candidate circuits:
        \(candidateCircuits.isEmpty ? "none" : candidateCircuits)

        Prefer exact or near-match existing tags above. If an existing tag applies, return its exact name in Entities or Topics.
        Treat topics/entities as evidence. Only put durable project, list, story, research, or recurring contexts in Existing Circuits or Proposed Circuit.

        Raw text:
        \(item.rawText)

        Additional notes:
        \(item.userNotes.isEmpty ? "none" : item.userNotes)

        Link:
        \(item.linkURL?.absoluteString ?? "none")

        Attachments:
        \(attachmentText.isEmpty ? "none" : attachmentText)
        """
    }

    private func resolve(_ values: [String], as type: LightbulbTagType, existingTags: [LightbulbTag]) -> [String] {
        let resolved = values.map { value in
            if let match = existingTags.first(where: { $0.type == type && !$0.isArchived && TagNormalizer.areSimilar($0.name, value) }) {
                return match.name
            }
            return TagNormalizer.displayName(value, type: type)
        }
        return Array(NSOrderedSet(array: resolved)) as? [String] ?? resolved
    }

    private func resolvedKeywords(_ values: [String], existingTags: [LightbulbTag]) -> [String] {
        let resolved = values.map { value in
            if let match = existingTags.first(where: { !$0.isArchived && TagNormalizer.areSimilar($0.name, value) }) {
                return match.name
            }
            return value
        }
        return Array(NSOrderedSet(array: resolved)) as? [String] ?? resolved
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

    private func sharedNormalized(_ lhs: [String], _ rhs: [String]) -> [String] {
        let rhsNormalized = Set(rhs.map(TagNormalizer.normalized))
        return lhs.filter { rhsNormalized.contains(TagNormalizer.normalized($0)) }
    }

    private func sourceDomain(for item: LightbulbItem) -> String? {
        item.sourceURL?.host() ?? item.linkURL?.host()
    }

    private func relationshipReason(
        entityOverlap: [String],
        topicOverlap: [String],
        sameDomain: String?,
        termOverlap: [String]
    ) -> String {
        if !entityOverlap.isEmpty {
            return "Useful because both involve \(entityOverlap.prefix(2).joined(separator: ", "))."
        }
        if !topicOverlap.isEmpty {
            return "Useful in the same context: \(topicOverlap.prefix(2).joined(separator: ", "))."
        }
        if let sameDomain {
            return "Comes from the same source, \(sameDomain), and has matching content signals."
        }
        if !termOverlap.isEmpty {
            return "Worth checking for the matching signals: \(termOverlap.joined(separator: ", "))."
        }
        return "Worth checking because timing and content point in the same direction."
    }

    private func parseModelResponse(_ text: String, fallback: EnrichmentDraft) -> EnrichmentDraft {
        func value(after label: String) -> String {
            text.components(separatedBy: .newlines)
                .first { $0.lowercased().hasPrefix(label.lowercased() + ":") }?
                .components(separatedBy: ":")
                .dropFirst()
                .joined(separator: ":")
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        func list(_ label: String, fallback: [String]) -> [String] {
            let raw = value(after: label)
            let values = raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return values.isEmpty ? fallback : values
        }

        return EnrichmentDraft(
            generatedTitle: value(after: "Title").isEmpty ? fallback.generatedTitle : value(after: "Title"),
            generatedSummary: value(after: "Summary").isEmpty ? fallback.generatedSummary : value(after: "Summary"),
            generatedTags: list("Tags", fallback: fallback.generatedTags),
            extractedEntities: list("Entities", fallback: fallback.extractedEntities),
            suggestedTopics: list("Topics", fallback: fallback.suggestedTopics),
            captureKind: normalizedProfileValue(value(after: "Kind"), fallback: fallback.captureKind),
            captureIntent: normalizedProfileValue(value(after: "Intent"), fallback: fallback.captureIntent),
            timeSensitivity: normalizedProfileValue(value(after: "Time Sensitivity"), fallback: fallback.timeSensitivity),
            suggestedCircuitNames: list("Existing Circuits", fallback: fallback.suggestedCircuitNames)
                .filter { !$0.localizedCaseInsensitiveContains("none") },
            proposedCircuitName: normalizedOptionalValue(value(after: "Proposed Circuit"), fallback: fallback.proposedCircuitName),
            confidence: Double(value(after: "Confidence")) ?? fallback.confidence,
            status: .complete,
            statusMessage: "Enriched with Apple Foundation Models on this device.",
            usedFoundationModels: true
        )
    }

    private func summarize(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\n", with: " ")
        let firstSentence = normalized.components(separatedBy: CharacterSet(charactersIn: ".!?")).first ?? normalized
        let words = firstSentence.split(separator: " ").prefix(24).joined(separator: " ")
        if words.isEmpty {
            return "Saved for later review."
        }
        return words + (words.hasSuffix(".") ? "" : ".")
    }

    private func inferKind(from text: String, hasAttachments: Bool) -> String {
        let lower = text.lowercased()
        if lower.contains("\"") || lower.contains("quote") { return "quote" }
        if lower.contains("?") { return "question" }
        if lower.contains("buy ") || lower.contains("pick up") || lower.contains("milk") || lower.contains("eggs") { return "list item" }
        if lower.contains("todo") || lower.contains("call ") || lower.contains("email ") || lower.contains("finish ") { return "task" }
        if lower.contains("decided") || lower.contains("decision") { return "decision" }
        if lower.contains("article") || lower.contains("http") || lower.contains("research") { return "reference" }
        if hasAttachments { return "reference" }
        return lower.count < 80 ? "idea" : "observation"
    }

    private func inferIntent(from text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("buy ") || lower.contains("pick up") { return "buy" }
        if lower.contains("write") || lower.contains("novel") || lower.contains("character") { return "write" }
        if lower.contains("research") || lower.contains("article") || lower.contains("look up") { return "research" }
        if lower.contains("call ") || lower.contains("email ") || lower.contains("text ") { return "contact" }
        if lower.contains("watch") { return "watch" }
        if lower.contains("visit") || lower.contains("go to") { return "visit" }
        if lower.contains("decide") { return "decide" }
        if lower.contains("make") || lower.contains("build") || lower.contains("create") { return "create" }
        return "remember"
    }

    private func inferTimeSensitivity(from text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("today") || lower.contains("now") || lower.contains("asap") { return "now" }
        if lower.contains("tomorrow") || lower.contains("next week") || lower.contains("soon") { return "soon" }
        return "someday"
    }

    private func inferCircuitNames(from text: String, topics: [String], intent: String) -> [String] {
        let lower = text.lowercased()
        if intent == "buy" || lower.contains("grocery") || lower.contains("groceries") || lower.contains("milk") || lower.contains("eggs") {
            return ["Groceries"]
        }
        if lower.contains("black harbour") {
            return ["Black Harbour"]
        }
        if lower.contains("lightbulb") && (lower.contains("research") || lower.contains("app")) {
            return ["Lightbulb research"]
        }
        return topics.filter { topic in
            let normalized = TagNormalizer.normalized(topic)
            return normalized.contains("research") ||
                normalized.contains("project") ||
                normalized.contains("novel") ||
                normalized.contains("book")
        }
    }

    private func relevantCircuitNames(for item: LightbulbItem, existingTags: [LightbulbTag]) -> [String] {
        let text = item.searchableText
        let candidates = existingTags
            .filter { !$0.isArchived && ($0.isFavorite || $0.displayMode == .list || $0.usageCount > 1) }
            .filter { tag in
                text.localizedCaseInsensitiveContains(tag.name) ||
                    item.generatedTags.contains { TagNormalizer.areSimilar($0, tag.name) } ||
                    item.suggestedTopics.contains { TagNormalizer.areSimilar($0, tag.name) } ||
                    item.extractedEntities.contains { TagNormalizer.areSimilar($0, tag.name) }
            }
            .map(\.name)
        return Array(NSOrderedSet(array: candidates)) as? [String] ?? candidates
    }

    private func normalizedProfileValue(_ value: String, fallback: String) -> String {
        let normalized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalized.isEmpty || normalized == "none" ? fallback : normalized
    }

    private func normalizedOptionalValue(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.localizedCaseInsensitiveContains("none") {
            return fallback
        }
        return trimmed
    }

    private func inferTopics(from tokens: [String], text: String) -> [String] {
        let joined = Set(tokens)
        var topics: [String] = []
        func add(_ topic: String, when terms: [String]) {
            if terms.contains(where: { joined.contains($0) || text.localizedCaseInsensitiveContains($0) }) {
                topics.append(topic)
            }
        }
        add("Apple Intelligence", when: ["foundation", "model", "apple", "intelligence", "siri", "shortcut"])
        add("Capture Flow", when: ["capture", "inbox", "attachment", "screenshot", "quick", "save"])
        add("Web Research", when: ["safari", "link", "article", "website", "portfolio", "browser"])
        add("Business Development", when: ["client", "outreach", "job", "audit", "proposal", "portfolio"])
        add("Personal Notes", when: ["medical", "journal", "private", "family", "appointment"])
        add("Design", when: ["ux", "design", "interface", "layout", "glass", "ipad", "iphone"])
        add("groceries", when: ["grocery", "groceries", "milk", "eggs", "coffee", "beans", "shopping", "supermarket"])
        add("todo", when: ["todo", "task", "call", "email", "buy", "pick", "finish", "remember"])
        return Array(NSOrderedSet(array: topics)) as? [String] ?? topics
    }

    private func extractEntities(from text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var entities: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if tag == .personalName || tag == .placeName || tag == .organizationName {
                entities.append(String(text[range]))
            }
            return true
        }

        let datePattern = #"\b(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+\d{1,2}\b|\b\d{1,2}:\d{2}\b"#
        if let regex = try? NSRegularExpression(pattern: datePattern, options: [.caseInsensitive]) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            entities += regex.matches(in: text, range: range).compactMap {
                Range($0.range, in: text).map { String(text[$0]) }
            }
        }

        return Array(NSOrderedSet(array: entities)) as? [String] ?? entities
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "into", "about", "there",
        "their", "then", "than", "when", "where", "what", "could", "should", "would",
        "have", "has", "had", "been", "will", "just", "like", "need", "notes", "note",
        "idea", "ideas", "lightbulb", "saved", "save", "later", "make", "using", "used"
    ]
}
