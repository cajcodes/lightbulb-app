import SwiftUI
import LocalAuthentication

@main
struct LightbulbApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = LightbulbStore()
    @State private var isPrivacyUnlocked = false

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(store)
                .overlay {
                    if store.isAppLockEnabled && !isPrivacyUnlocked {
                        PrivacyLockView {
                            await authenticateForPrivacy()
                        }
                    }
                }
                .task {
                    await store.bootstrap()
                    if store.isAppLockEnabled {
                        await authenticateForPrivacy()
                    }
                }
                .onOpenURL { url in
                    Task {
                        await store.handleIncomingURL(url)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    Task {
                        if phase == .active {
                            await store.refreshFromSharedStorage()
                            if store.isAppLockEnabled && !isPrivacyUnlocked {
                                await authenticateForPrivacy()
                            }
                        } else {
                            isPrivacyUnlocked = false
                            await store.flushPendingSave()
                        }
                    }
                }
        }
    }

    @MainActor
    private func authenticateForPrivacy() async {
        guard store.isAppLockEnabled else {
            isPrivacyUnlocked = true
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) ||
                context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isPrivacyUnlocked = true
            return
        }
        let success = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your saved Lightbulbs.")) == true
        isPrivacyUnlocked = success
    }
}

private struct PrivacyLockView: View {
    let unlock: () async -> Void
    @State private var isUnlocking = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Lightbulb Locked")
                    .font(.title2.weight(.bold))
                Button {
                    Task {
                        isUnlocking = true
                        await unlock()
                        isUnlocking = false
                    }
                } label: {
                    if isUnlocking {
                        ProgressView()
                    } else {
                        Label("Unlock", systemImage: "faceid")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .task {
            await unlock()
        }
    }
}
