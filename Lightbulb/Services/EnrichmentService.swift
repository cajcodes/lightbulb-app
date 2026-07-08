import Foundation
import FoundationModels
import NaturalLanguage

@Generable(description: "Structured local enrichment for one saved Lightbulb capture.")
private struct ModelEnrichmentDraft: Sendable {
    @Guide(description: "One of: idea, task, list item, quote, reference, question, decision, observation, event, contact, other.")
    var captureKind: String
    @Guide(description: "One of: buy, create, research, remember, write, contact, visit, watch, decide, none.")
    var captureIntent: String
    @Guide(description: "A short useful title. Do not invent facts.")
    var title: String
    @Guide(description: "One plain sentence describing what was saved.")
    var summary: String
    @Guide(description: "Lower-case keyword tags from the source text.")
    var tags: [String]
    @Guide(description: "Reusable topic names. Prefer exact existing topics when they apply.")
    var topics: [String]
    @Guide(description: "People, companies, places, products, dates, or project names explicitly present in the source.")
    var entities: [String]
    @Guide(description: "Existing circuit names that are clearly useful destinations. Use exact names from the candidate list.")
    var existingCircuits: [String]
    @Guide(description: "One durable new circuit name only if the capture clearly belongs in a recurring project/list context. Empty string otherwise.")
    var proposedCircuit: String
    @Guide(description: "One of: now, soon, someday, none.")
    var timeSensitivity: String
    @Guide(description: "Overall confidence from 0.0 to 1.0.")
    var confidence: Double
}

struct EnrichmentService: Sendable {
    func enrich(
        item: LightbulbItem,
        allItems: [LightbulbItem],
        existingTags: [LightbulbTag],
        existingCircuits: [LightbulbCircuit]
    ) async -> EnrichmentDraft {
        let fallback = makeLocalDraft(
            for: item,
            allItems: allItems,
            existingTags: existingTags,
            existingCircuits: existingCircuits,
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
                Use candidate circuits only when the source gives clear evidence.
                A wrong circuit is worse than leaving the capture in Inbox.
                """
            )

            let response = try await session.respond(
                to: prompt(for: item, existingTags: existingTags, existingCircuits: existingCircuits),
                generating: ModelEnrichmentDraft.self
            )
            let parsed = response.content
            let title = parsed.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = parsed.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty || summary.isEmpty {
                return fallback
            }
            let sourceText = CaptureSourceText.text(for: item)
            return EnrichmentDraft(
                generatedTitle: title,
                generatedSummary: summary,
                generatedTags: cleanedFacetList(parsed.tags, fallback: fallback.generatedTags, sourceText: sourceText),
                extractedEntities: cleanedList(parsed.entities, fallback: fallback.extractedEntities),
                suggestedTopics: cleanedFacetList(parsed.topics, fallback: fallback.suggestedTopics, sourceText: sourceText),
                captureKind: normalizedProfileValue(parsed.captureKind, fallback: fallback.captureKind),
                captureIntent: normalizedProfileValue(parsed.captureIntent, fallback: fallback.captureIntent),
                timeSensitivity: normalizedProfileValue(parsed.timeSensitivity, fallback: fallback.timeSensitivity),
                suggestedCircuitNames: cleanedCircuitList(parsed.existingCircuits, fallback: [], sourceText: sourceText),
                proposedCircuitName: cleanedCircuitName(parsed.proposedCircuit, sourceText: sourceText),
                confidence: min(1, max(0, parsed.confidence)),
                status: .complete,
                statusMessage: "Enriched with Apple Foundation Models on this device.",
                usedFoundationModels: true
            )
        } catch {
            return makeLocalDraft(
                for: item,
                allItems: allItems,
                existingTags: existingTags,
                existingCircuits: existingCircuits,
                statusMessage: "Foundation Models could not complete in this beta run. Used private local enrichment."
            )
        }
    }

    func makeLocalDraft(
        for item: LightbulbItem,
        allItems: [LightbulbItem],
        existingTags: [LightbulbTag] = [],
        existingCircuits: [LightbulbCircuit] = [],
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
        let topics = inferTopics(from: tokens, text: text, existingTags: existingTags, allItems: allItems)
        let entities = extractEntities(from: [item.rawText, item.userNotes, attachmentText].joined(separator: " "))
        let tags = resolvedKeywords(Array(tokens.prefix(8)), existingTags: existingTags)
        let resolvedTopics = resolve(topics, as: .topic, existingTags: existingTags)
        let sourceText = CaptureSourceText.text(for: item)
        let filteredTags = CaptureFacetHeuristics.filteredFacets(tags, sourceText: sourceText)
        let filteredTopics = CaptureFacetHeuristics.filteredFacets(resolvedTopics, sourceText: sourceText)
        let resolvedEntities = resolve(entities, as: .entity, existingTags: existingTags)
        let kind = inferKind(from: text, hasAttachments: !item.attachments.isEmpty)
        let intent = inferIntent(from: text)
        let circuitNames = inferCircuitNames(
            from: text,
            topics: filteredTopics,
            intent: intent,
            existingCircuits: existingCircuits
        )
        let confidence = localConfidence(
            text: text,
            topics: resolvedTopics,
            entities: resolvedEntities,
            circuitNames: circuitNames,
            intent: intent
        )

        return EnrichmentDraft(
            generatedTitle: title.isEmpty ? "Untitled Lightbulb" : title,
            generatedSummary: summary,
            generatedTags: filteredTags.isEmpty ? ["capture"] : filteredTags,
            extractedEntities: resolvedEntities,
            suggestedTopics: filteredTopics,
            captureKind: kind,
            captureIntent: intent,
            timeSensitivity: inferTimeSensitivity(from: text),
            suggestedCircuitNames: circuitNames,
            proposedCircuitName: circuitNames.first ?? "",
            confidence: confidence,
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

        let queryTopics = Set(inferTopics(from: Array(queryTerms), text: query, existingTags: [], allItems: []))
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

    private func prompt(
        for item: LightbulbItem,
        existingTags: [LightbulbTag],
        existingCircuits: [LightbulbCircuit]
    ) -> String {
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
        let candidateCircuits = relevantCircuitNames(for: item, existingCircuits: existingCircuits)
            .prefix(12)
            .joined(separator: "\n")
        let aiGuidance = CaptureFacetHeuristics.hasAISignal(item: item)
            ? "AI-related tags and circuits are allowed because the source explicitly mentions AI."
            : "Do not use AI, OpenAI, ChatGPT, LLM, or machine-learning tags or circuits unless the source explicitly mentions them."

        return """
        Existing entity tags:
        \(entities.isEmpty ? "none" : entities)

        Existing topic tags:
        \(topics.isEmpty ? "none" : topics)

        Candidate circuits:
        \(candidateCircuits.isEmpty ? "none" : candidateCircuits)

        Prefer exact or near-match existing tags above. If an existing tag applies, return its exact name in Entities or Topics.
        Treat topics/entities as evidence. Only put durable project, list, story, research, or recurring contexts in Existing Circuits or Proposed Circuit.
        \(aiGuidance)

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

    private func cleanedList(_ values: [String], fallback: [String]) -> [String] {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.localizedCaseInsensitiveContains("none") }
        let unique = Array(NSOrderedSet(array: cleaned)) as? [String] ?? cleaned
        return unique.isEmpty ? fallback : unique
    }

    private func cleanedFacetList(_ values: [String], fallback: [String], sourceText: String) -> [String] {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.localizedCaseInsensitiveContains("none") }
        let filtered = CaptureFacetHeuristics.filteredFacets(cleaned, sourceText: sourceText)
        let unique = Array(NSOrderedSet(array: filtered)) as? [String] ?? filtered
        return unique.isEmpty ? CaptureFacetHeuristics.filteredFacets(fallback, sourceText: sourceText) : unique
    }

    private func cleanedCircuitList(_ values: [String], fallback: [String], sourceText: String) -> [String] {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.localizedCaseInsensitiveContains("none") }
        let filtered = CaptureFacetHeuristics.filteredCircuitNames(cleaned, sourceText: sourceText)
        let unique = Array(NSOrderedSet(array: filtered)) as? [String] ?? filtered
        return unique.isEmpty ? fallback : unique
    }

    private func cleanedCircuitName(_ value: String, sourceText: String) -> String {
        let cleaned = normalizedOptionalValue(value, fallback: "")
        guard CaptureFacetHeuristics.allowsCircuitName(cleaned, sourceText: sourceText) else { return "" }
        return cleaned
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
        if hasListSignals(in: lower) { return "list item" }
        if lower.contains("todo") || lower.contains("call ") || lower.contains("email ") || lower.contains("finish ") { return "task" }
        if lower.contains("decided") || lower.contains("decision") { return "decision" }
        if lower.contains("article") || lower.contains("http") || lower.contains("research") { return "reference" }
        if hasAttachments { return "reference" }
        return lower.count < 80 ? "idea" : "observation"
    }

    private func inferIntent(from text: String) -> String {
        let lower = text.lowercased()
        if CaptureListHeuristics.hasGrocerySignal(text: lower) { return "buy" }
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
        if lower.contains("tomorrow") || lower.contains("next week") || lower.contains("this week") || lower.contains("soon") { return "soon" }
        return "someday"
    }

    private func inferCircuitNames(
        from text: String,
        topics: [String],
        intent: String,
        existingCircuits: [LightbulbCircuit]
    ) -> [String] {
        let normalizedText = TagNormalizer.normalized(text)
        var names: [String] = []

        for circuit in existingCircuits where !circuit.isArchived && !circuit.isProposed {
            let candidates = [circuit.name] + circuit.aliases
            if candidates.contains(where: { containsPhrase($0, inNormalizedText: normalizedText) }) {
                names.append(circuit.name)
                continue
            }
            if topics.contains(where: { TagNormalizer.areSimilar($0, circuit.name) }) {
                names.append(circuit.name)
            }
        }

        if names.isEmpty, CaptureListHeuristics.hasGrocerySignal(text: text, intent: intent) {
            if let existingList = existingCircuits.first(where: { circuit in
                circuit.kind == .list &&
                (TagNormalizer.areSimilar(circuit.name, "Groceries") ||
                 circuit.aliases.contains { TagNormalizer.areSimilar($0, "Groceries") })
            }) {
                names.append(existingList.name)
            } else {
                names.append("Groceries")
            }
        }

        return Array(NSOrderedSet(array: names)) as? [String] ?? names
    }

    private func relevantCircuitNames(for item: LightbulbItem, existingCircuits: [LightbulbCircuit]) -> [String] {
        let normalizedText = TagNormalizer.normalized(item.searchableText)
        let values = item.generatedTags + item.suggestedTopics + item.extractedEntities
        let candidates = existingCircuits
            .filter { !$0.isArchived && !$0.isProposed }
            .filter { circuit in
                if CaptureFacetHeuristics.isWeakAIName(circuit.name),
                   !CaptureFacetHeuristics.hasAISignal(item: item) {
                    return false
                }
                return ([circuit.name] + circuit.aliases).contains { containsPhrase($0, inNormalizedText: normalizedText) } ||
                    values.contains { TagNormalizer.areSimilar($0, circuit.name) }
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

    private func inferTopics(
        from tokens: [String],
        text: String,
        existingTags: [LightbulbTag],
        allItems: [LightbulbItem]
    ) -> [String] {
        let tokenSet = Set(tokens)
        var topics: [String] = []

        for tag in existingTags where tag.type == .topic && !tag.isArchived {
            let candidates = [tag.name] + tag.aliases
            if candidates.contains(where: { candidate in
                let parts = TagNormalizer.normalized(candidate).split(separator: " ").map(String.init)
                return !parts.isEmpty && parts.allSatisfy { tokenSet.contains($0) || text.localizedCaseInsensitiveContains($0) }
            }) {
                topics.append(tag.name)
            }
        }

        if topics.count < 4 {
            let repeatedTerms = frequentTerms(near: tokenSet, allItems: allItems)
            topics.append(contentsOf: repeatedTerms.map { TagNormalizer.displayName($0, type: .topic) })
        }

        if CaptureListHeuristics.hasGrocerySignal(text: text) {
            topics.append("groceries")
        }
        if CaptureListHeuristics.hasTodoSignal(text: text) || tokenSet.contains("todo") || tokenSet.contains("task") {
            topics.append("todo")
        }

        let uniqueTopics = Array(NSOrderedSet(array: topics)) as? [String] ?? topics
        return CaptureFacetHeuristics.filteredFacets(uniqueTopics, sourceText: text)
    }

    private func frequentTerms(near tokenSet: Set<String>, allItems: [LightbulbItem]) -> [String] {
        guard !tokenSet.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        for item in allItems.prefix(500) {
            let itemTerms = Set(keywords(from: item.searchableText))
            guard !tokenSet.intersection(itemTerms).isEmpty else { continue }
            for value in item.suggestedTopics + item.generatedTags {
                let normalized = TagNormalizer.normalized(value)
                guard !normalized.isEmpty, !Self.genericTopics.contains(normalized) else { continue }
                counts[value, default: 0] += 1
            }
        }
        return counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
            }
            .prefix(3)
            .map(\.key)
    }

    private func localConfidence(
        text: String,
        topics: [String],
        entities: [String],
        circuitNames: [String],
        intent: String
    ) -> Double {
        var confidence = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.36 : 0.52
        if !entities.isEmpty { confidence += 0.08 }
        if !topics.isEmpty { confidence += 0.08 }
        if !circuitNames.isEmpty { confidence += 0.12 }
        if intent != "remember" { confidence += 0.06 }
        return min(0.82, confidence)
    }

    private func hasListSignals(in lowercasedText: String) -> Bool {
        CaptureListHeuristics.hasAnyListSignal(text: lowercasedText)
    }

    private func containsPhrase(_ phrase: String, inNormalizedText normalizedText: String) -> Bool {
        let normalizedPhrase = TagNormalizer.normalized(phrase)
        guard !normalizedPhrase.isEmpty else { return false }
        let paddedText = " \(normalizedText) "
        return paddedText.contains(" \(normalizedPhrase) ")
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

    private static let genericTopics: Set<String> = [
        "inbox", "capture", "note", "notes", "idea", "ideas", "task", "todo", "other", "reference"
    ]
}

struct MeaningVector: Hashable, Sendable {
    var values: [Double]
    var model: String
    var languageCode: String
}

struct MeaningVectorService {
    private let fallbackDimension = 96
    private let fallbackModel = "lightbulb-keyword-96-v1"

    func vector(for text: String) -> MeaningVector {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return MeaningVector(values: [], model: fallbackModel, languageCode: "")
        }

        let language = dominantLanguage(for: trimmed)
        let languageCode = language.rawValue
        if language != .english,
           let embedding = NLEmbedding.sentenceEmbedding(for: language),
           let vector = embedding.vector(for: trimmed),
           !vector.isEmpty {
            return MeaningVector(
                values: normalized(vector),
                model: "nl-sentence-\(languageCode)-\(embedding.revision)-\(embedding.dimension)",
                languageCode: languageCode
            )
        }

        if language != .english {
            return MeaningVector(values: [], model: "no-sentence-embedding-\(languageCode)", languageCode: languageCode)
        }

        if let embedding = NLEmbedding.sentenceEmbedding(for: .english),
           let vector = embedding.vector(for: trimmed),
           !vector.isEmpty {
            return MeaningVector(
                values: normalized(vector),
                model: "nl-sentence-en-\(embedding.revision)-\(embedding.dimension)",
                languageCode: languageCode
            )
        }

        return MeaningVector(values: hashedVector(for: trimmed), model: fallbackModel, languageCode: languageCode)
    }

    func similarity(_ lhs: [Double], _ rhs: [Double]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        var dot = 0.0
        var lhsNorm = 0.0
        var rhsNorm = 0.0
        for index in lhs.indices {
            dot += lhs[index] * rhs[index]
            lhsNorm += lhs[index] * lhs[index]
            rhsNorm += rhs[index] * rhs[index]
        }
        guard lhsNorm > 0, rhsNorm > 0 else { return 0 }
        return dot / (sqrt(lhsNorm) * sqrt(rhsNorm))
    }

    func centroid(for vectors: [[Double]]) -> [Double] {
        guard let first = vectors.first, !first.isEmpty else { return [] }
        var totals = Array(repeating: 0.0, count: first.count)
        var count = 0.0
        for vector in vectors where vector.count == first.count {
            for index in vector.indices {
                totals[index] += vector[index]
            }
            count += 1
        }
        guard count > 0 else { return [] }
        return normalized(totals.map { $0 / count })
    }

    private func hashedVector(for text: String) -> [Double] {
        let terms = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 }
        guard !terms.isEmpty else { return [] }

        var vector = Array(repeating: 0.0, count: fallbackDimension)
        for term in terms {
            let hash = stableHash(term)
            let index = abs(hash) % fallbackDimension
            let sign = hash.isMultiple(of: 2) ? 1.0 : -1.0
            vector[index] += sign
        }
        return normalized(vector)
    }

    private func stableHash(_ value: String) -> Int {
        var hash = 2_166_136_261
        for scalar in value.unicodeScalars {
            hash ^= Int(scalar.value)
            hash = hash &* 16_777_619
        }
        return hash
    }

    private func normalized(_ vector: [Double]) -> [Double] {
        let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return vector }
        return vector.map { $0 / norm }
    }

    private func dominantLanguage(for text: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage ?? .english
    }
}
