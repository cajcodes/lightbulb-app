import Foundation
import FoundationModels
import NaturalLanguage

struct EnrichmentService: Sendable {
    func enrich(item: LightbulbItem, allItems: [LightbulbItem]) async -> EnrichmentDraft {
        let fallback = makeLocalDraft(for: item, allItems: allItems, statusMessage: "Foundation Models unavailable. Used private local enrichment.")

        guard SystemLanguageModel.default.isAvailable else {
            return fallback
        }

        do {
            let session = LanguageModelSession(
                model: .default,
                instructions: """
                You organize private saved ideas. Preserve uncertainty. Do not invent facts.
                Return exactly these lines:
                Title: short title
                Summary: one sentence
                Tags: comma separated lower-case tags
                Topics: comma separated topics
                Entities: comma separated people, companies, places, products, dates, or projects found in the source
                """
            )

            let response = try await session.respond(to: prompt(for: item))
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
                status: .complete,
                statusMessage: "Enriched with Apple Foundation Models on this device.",
                usedFoundationModels: true
            )
        } catch {
            return makeLocalDraft(
                for: item,
                allItems: allItems,
                statusMessage: "Foundation Models could not complete in this beta run. Used private local enrichment."
            )
        }
    }

    func makeLocalDraft(for item: LightbulbItem, allItems: [LightbulbItem], statusMessage: String) -> EnrichmentDraft {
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
        let tags = Array(tokens.prefix(8)).sorted()

        return EnrichmentDraft(
            generatedTitle: title.isEmpty ? "Untitled Lightbulb" : title,
            generatedSummary: summary,
            generatedTags: tags.isEmpty ? ["capture"] : tags,
            extractedEntities: entities,
            suggestedTopics: topics.isEmpty ? ["Inbox"] : topics,
            status: .unavailable,
            statusMessage: statusMessage,
            usedFoundationModels: false
        )
    }

    func relationshipSuggestions(for item: LightbulbItem, among items: [LightbulbItem]) -> [RelationshipSuggestion] {
        let sourceTerms = Set(keywords(from: item.searchableText))
        guard !sourceTerms.isEmpty else { return [] }

        return items
            .filter { $0.id != item.id }
            .compactMap { other -> RelationshipSuggestion? in
                let otherTerms = Set(keywords(from: other.searchableText))
                let overlap = sourceTerms.intersection(otherTerms)
                let score = Double(overlap.count) / Double(max(4, min(sourceTerms.count, otherTerms.count)))
                guard score >= 0.18 || !Set(item.suggestedTopics).intersection(other.suggestedTopics).isEmpty else {
                    return nil
                }
                let shared = overlap.prefix(3).sorted().joined(separator: ", ")
                let reason = shared.isEmpty
                    ? "Both sit near \(Set(item.suggestedTopics).intersection(other.suggestedTopics).sorted().joined(separator: ", "))."
                    : "Shared signals: \(shared)."
                return RelationshipSuggestion(
                    targetID: other.id,
                    targetTitle: other.displayTitle,
                    reason: reason,
                    strength: min(1, max(score, 0.22))
                )
            }
            .sorted { $0.strength > $1.strength }
            .prefix(4)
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

    private func prompt(for item: LightbulbItem) -> String {
        let attachmentText = item.attachments.map { attachment in
            """
            Attachment: \(attachment.originalName)
            OCR: \(attachment.ocrText)
            Description: \(attachment.imageDescription)
            """
        }.joined(separator: "\n")

        return """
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
