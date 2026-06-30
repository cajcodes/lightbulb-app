import FoundationModels
import SwiftUI

struct AIStatusView: View {
    @Environment(LightbulbStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                statusCard
                localFirstCard
                demoChecklist
            }
            .padding(18)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Status")
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Apple Intelligence Path", systemImage: "sparkles")
                .font(.title3.weight(.bold))
            Text(modelStatus)
                .font(.body)
            Text("Lightbulb attempts Foundation Models first and keeps the fallback visible when the beta runtime cannot use it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var localFirstCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Local Store", systemImage: "lock.fill")
                .font(.headline)
            Text(store.storageSummary)
            Text("Captures live in Application Support with attachments copied into the app container. No backend, no third-party analytics, no third-party model API.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var demoChecklist: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Demo Flows", systemImage: "checklist")
                .font(.headline)
            ForEach([
                "Text capture",
                "Attachment capture",
                "OCR search",
                "Pasted URL capture",
                "AI fallback visibility",
                "Edit, archive, and restore",
                "Persistence after relaunch",
                "iPad circuits"
            ], id: \.self) { item in
                Label(item, systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var modelStatus: String {
        let model = SystemLanguageModel.default
        if model.isAvailable {
            return "Foundation Models reports available on this device."
        }
        return "Foundation Models reports unavailable here. This is expected on some simulator and beta configurations."
    }
}
