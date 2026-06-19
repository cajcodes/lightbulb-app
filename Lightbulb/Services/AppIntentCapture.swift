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
    }
}
