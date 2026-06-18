import SwiftUI

struct InboxView: View {
    @Environment(LightbulbStore.self) private var store
    @Binding var isShowingCapture: Bool
    var onOpenItem: (LightbulbItem) -> Void = { _ in }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HeaderCard(isShowingCapture: $isShowingCapture)

                if store.items.contains(where: { $0.enrichmentState != .complete }) {
                    pendingSection
                }

                Text("Recent")
                    .font(.title3.weight(.bold))
                    .padding(.top, 4)

                ForEach(store.items) { item in
                    Button {
                        onOpenItem(item)
                    } label: {
                        LightbulbCard(item: item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lightbulb-card-\(item.id.uuidString)")
                }
            }
            .padding(18)
            .padding(.bottom, 96)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Lightbulb")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isShowingCapture = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New Lightbulb")
                .accessibilityIdentifier("new-capture-button")
            }
        }
    }

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Quietly Sorting", systemImage: "wand.and.stars")
                .font(.headline)
            ForEach(store.items.filter { $0.enrichmentState != .complete }.prefix(3)) { item in
                HStack {
                    Text(item.displayTitle)
                        .lineLimit(1)
                    Spacer()
                    Text(item.enrichmentState.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct HeaderCard: View {
    @Environment(LightbulbStore.self) private var store
    @Binding var isShowingCapture: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image("HeroGlow")
                .resizable()
                .scaledToFill()
                .frame(height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Throw anything in.")
                            .font(.title.bold())
                        Text("Trust it will make sense later.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(18)
                }

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.storageSummary)
                        .font(.headline)
                    Text("Raw captures are stored locally before enrichment.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    isShowingCapture = true
                } label: {
                    Label("Capture", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("hero-capture-button")
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
