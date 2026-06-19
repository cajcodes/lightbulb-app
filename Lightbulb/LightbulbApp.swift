import SwiftUI

@main
struct LightbulbApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = LightbulbStore()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(store)
                .task {
                    await store.bootstrap()
                }
                .onOpenURL { url in
                    Task {
                        await store.handleIncomingURL(url)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task {
                        await store.refreshFromSharedStorage()
                    }
                }
        }
    }
}
