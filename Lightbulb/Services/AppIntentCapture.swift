import AppIntents
import Foundation

struct AddLightbulbIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Lightbulb"
    static let description = IntentDescription("Save a quick text capture into Lightbulb.")
    static let openAppWhenRun = true

    @Parameter(title: "Text")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = LightbulbStore()
        await store.bootstrap()
        try await store.capture(text: text, link: nil, draftAttachments: [], sourceApp: "App Intent")
        return .result()
    }
}

struct SearchLightbulbIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Lightbulb"
    static let description = IntentDescription("Find saved Lightbulbs by phrase, topic, or rough memory.")
    static let openAppWhenRun = false

    @Parameter(title: "Query")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = LightbulbStore()
        await store.bootstrap()
        let results = store.searchResults(for: query, includeArchived: false, limit: 5)
        let summary = results.isEmpty
            ? "No Lightbulbs matched \(query)."
            : results.map(\.displayTitle).joined(separator: "\n")
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

struct TimelyLightbulbsIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Timely in Lightbulb?"
    static let description = IntentDescription("List the saved thoughts Lightbulb thinks are timely.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = LightbulbStore()
        await store.bootstrap()
        let items = store.timelyItems(limit: 6)
        let summary = items.isEmpty
            ? "Nothing is timely right now."
            : items.map(\.displayTitle).joined(separator: "\n")
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

struct LightbulbShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddLightbulbIntent(),
            phrases: [
                "Add to \(.applicationName)",
                "Capture in \(.applicationName)",
                "Save this in \(.applicationName)"
            ],
            shortTitle: "Add Lightbulb",
            systemImageName: "lightbulb"
        )

        AppShortcut(
            intent: SearchLightbulbIntent(),
            phrases: [
                "Search \(.applicationName)",
                "Find in \(.applicationName)"
            ],
            shortTitle: "Search Lightbulb",
            systemImageName: "magnifyingglass"
        )

        AppShortcut(
            intent: TimelyLightbulbsIntent(),
            phrases: [
                "What's timely in \(.applicationName)",
                "Show timely \(.applicationName)"
            ],
            shortTitle: "What's Timely",
            systemImageName: "bell"
        )
    }
}
