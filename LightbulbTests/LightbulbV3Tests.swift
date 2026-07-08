import XCTest
@testable import Lightbulb

final class LightbulbV3Tests: XCTestCase {
    @MainActor
    func testArchiveEncodingOmitsMeaningVectorArrays() throws {
        let item = LightbulbItem(
            rawText: "remember the lighthouse podcast angle",
            generatedTitle: "Lighthouse podcast",
            meaningVector: [0.1, 0.2, 0.3],
            meaningVectorModel: "test-vector"
        )
        let data = try JSONEncoder.lightbulbV3.encode(LightbulbArchive(schemaVersion: 3, items: [item]))
        let encoded = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(encoded.contains("\"meaningVector\""))
        XCTAssertTrue(encoded.contains("test-vector"))
    }

    func testTagNormalizerKeepsKnownAliasesTogether() {
        XCTAssertTrue(TagNormalizer.areSimilar("Groceries", "shopping list"))
        XCTAssertTrue(TagNormalizer.areSimilar("to dos", "task"))
        XCTAssertFalse(TagNormalizer.areSimilar("shop", "workshop"))
    }

    @MainActor
    func testGroceryHeuristicsIgnoreStoryIdeasAndSharedArticles() {
        let story = LightbulbItem(
            rawText: "ship city story idea: recovery group on moon gabriel visits.",
            generatedTitle: "moon recovery group story",
            generatedSummary: "ship city story idea: recovery group on moon gabriel visits.",
            generatedTags: ["idea", "remember", "soon"],
            extractedEntities: ["gabriel"],
            suggestedTopics: ["ai"],
            captureKind: "idea",
            captureIntent: "remember"
        )
        XCTAssertFalse(CaptureListHeuristics.hasGrocerySignal(item: story))
        XCTAssertFalse(CaptureListHeuristics.matchesListCircuit(named: "Groceries", item: story))

        let sharedArticle = LightbulbItem(
            rawText: "Article questioning if moral ambition can replace effective altruism.",
            linkURL: URL(string: "https://example.com/effective-altruism"),
            linkMetadataTitle: "Effective altruism and moral ambition",
            generatedSummary: "Article questioning if moral ambition can replace effective altruism.",
            generatedTags: ["article", "reference"],
            suggestedTopics: ["ethics"],
            captureKind: "reference",
            captureIntent: "remember"
        )
        XCTAssertFalse(CaptureListHeuristics.hasGrocerySignal(item: sharedArticle))
        XCTAssertFalse(CaptureListHeuristics.matchesListCircuit(named: "Groceries", item: sharedArticle))

        let coffeeMeeting = LightbulbItem(rawText: "coffee with Sam about the map pitch")
        XCTAssertFalse(CaptureListHeuristics.hasGrocerySignal(item: coffeeMeeting))
        XCTAssertFalse(CaptureListHeuristics.matchesListCircuit(named: "Groceries", item: coffeeMeeting))
    }

    @MainActor
    func testGroceryHeuristicsStillCatchActualGroceryNotes() {
        let item = LightbulbItem(
            rawText: "need to buy milk and eggs",
            captureKind: "list item",
            captureIntent: "buy"
        )

        XCTAssertTrue(CaptureListHeuristics.hasGrocerySignal(item: item))
        XCTAssertTrue(CaptureListHeuristics.matchesListCircuit(named: "Groceries", item: item))

        let bareBeans = LightbulbItem(
            rawText: "beans",
            generatedSummary: "Saved observation of the word 'beans'.",
            generatedTags: ["ai", "beans"],
            suggestedTopics: ["ai"],
            captureKind: "observation",
            captureIntent: "remember"
        )
        XCTAssertTrue(CaptureListHeuristics.hasGrocerySignal(item: bareBeans))
        XCTAssertTrue(CaptureListHeuristics.matchesListCircuit(named: "Groceries", item: bareBeans))
    }

    @MainActor
    func testWeakAIFacetsRequireExplicitAISourceEvidence() {
        let beans = LightbulbItem(
            rawText: "beans",
            generatedSummary: "Saved observation of the word 'beans'.",
            generatedTags: ["ai", "beans"],
            suggestedTopics: ["ai"]
        )
        XCTAssertFalse(CaptureFacetHeuristics.hasAISignal(item: beans))
        XCTAssertEqual(CaptureFacetHeuristics.filteredFacets(["ai", "beans"], item: beans), ["beans"])
        XCTAssertFalse(CaptureFacetHeuristics.allowsCircuitName("ai", item: beans))

        let prompt = LightbulbItem(rawText: "ChatGPT prompt for meal planning")
        XCTAssertTrue(CaptureFacetHeuristics.hasAISignal(item: prompt))
        XCTAssertEqual(CaptureFacetHeuristics.filteredFacets(["ai", "prompt"], item: prompt), ["ai", "prompt"])
        XCTAssertTrue(CaptureFacetHeuristics.allowsCircuitName("AI", item: prompt))
    }

    @MainActor
    func testLocalEnrichmentDoesNotReuseAITopicForBeans() {
        let service = EnrichmentService()
        let draft = service.makeLocalDraft(
            for: LightbulbItem(rawText: "beans"),
            allItems: [],
            existingTags: [
                LightbulbTag(name: "ai", type: .topic, isFavorite: true, usageCount: 20)
            ],
            existingCircuits: [
                LightbulbCircuit(name: "Groceries", kind: .list),
                LightbulbCircuit(name: "ai")
            ],
            statusMessage: "test"
        )

        XCTAssertFalse(draft.generatedTags.contains { TagNormalizer.areSimilar($0, "ai") })
        XCTAssertFalse(draft.suggestedTopics.contains { TagNormalizer.areSimilar($0, "ai") })
        XCTAssertTrue(draft.suggestedTopics.contains { TagNormalizer.areSimilar($0, "groceries") })
        XCTAssertTrue(draft.suggestedCircuitNames.contains { TagNormalizer.areSimilar($0, "Groceries") })
        XCTAssertFalse(draft.suggestedCircuitNames.contains { TagNormalizer.areSimilar($0, "ai") })
    }

    @MainActor
    func testSearchFindsSyntheticCircuitContent() {
        let store = LightbulbStore(storageDirectory: temporaryDirectory())
        let circuit = LightbulbCircuit(name: "Black Harbour")
        store.circuits = [circuit]
        store.items = [
            LightbulbItem(
                rawText: "dockside clue about the missing boat",
                generatedTitle: "Black Harbour scene",
                circuitMemberships: [
                    CircuitMembership(circuitID: circuit.id, source: .imported, confidence: 0.9)
                ],
                enrichmentState: .complete
            )
        ]
        let results = store.searchResults(for: "dockside missing boat", includeArchived: false, limit: 5)
        XCTAssertTrue(results.contains { $0.displayTitle.localizedCaseInsensitiveContains("Black Harbour") })
    }

    @MainActor
    func testCircuitMergeRemapsMemberships() {
        let store = LightbulbStore(storageDirectory: temporaryDirectory())
        let source = LightbulbCircuit(name: "Errands", kind: .list)
        let target = LightbulbCircuit(name: "To Do", kind: .list)
        store.circuits = [source, target]
        let item = LightbulbItem(
            rawText: "pick up dry cleaning",
            circuitMemberships: [
                CircuitMembership(circuitID: source.id, source: .explicitUser, isLocked: true, confidence: 1)
            ],
            enrichmentState: .complete
        )
        store.items = [item]
        store.merge(source, into: target)
        XCTAssertTrue(store.items[0].circuitMemberships.contains { $0.circuitID == target.id })
        XCTAssertFalse(store.circuits.contains { $0.id == source.id })
    }

    @MainActor
    func testSnapshotRecoveryRestoresCorruptedArchive() throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let archiveURL = directory.appending(path: "lightbulbs.json")
        let snapshotsURL = directory.appending(path: "Snapshots", directoryHint: .isDirectory)
        let archive = LightbulbArchive(schemaVersion: 3, items: [LightbulbItem(rawText: "saved before corruption")])
        try JSONEncoder.lightbulbV3.encode(archive).write(to: archiveURL, options: [.atomic])
        let snapshots = ArchiveSnapshotStore(fileManager: .default, snapshotsDirectory: snapshotsURL, maximumSnapshots: 5)
        try snapshots.rotateCurrentArchiveIfNeeded(at: archiveURL)
        try "not json".data(using: .utf8)?.write(to: archiveURL, options: [.atomic])

        let recovered = snapshots.newestDecodableSnapshot()
        XCTAssertEqual(recovered?.archive.items.first?.rawText, "saved before corruption")
    }

    @MainActor
    func testBareCaptureURLRequestsComposerWithoutSavingURLText() async {
        let store = LightbulbStore(storageDirectory: temporaryDirectory())

        await store.handleIncomingURL(URL(string: "lightbulb://capture")!)

        XCTAssertTrue(store.shouldOpenCapture)
        XCTAssertNotNil(store.capturePresentationRequestID)
        XCTAssertTrue(store.items.isEmpty)
    }

    @MainActor
    func testCaptureURLWithTextSavesProvidedText() async {
        let store = LightbulbStore(storageDirectory: temporaryDirectory())

        await store.handleIncomingURL(URL(string: "lightbulb://capture?text=V3%20route%20check")!)

        XCTAssertFalse(store.shouldOpenCapture)
        XCTAssertNil(store.capturePresentationRequestID)
        XCTAssertEqual(store.items.first?.rawText, "V3 route check")
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "LightbulbTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}
