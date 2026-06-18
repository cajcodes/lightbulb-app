import SwiftUI

@main
struct LightbulbApp: App {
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
        }
    }
}
