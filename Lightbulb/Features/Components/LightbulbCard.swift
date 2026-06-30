import SwiftUI

struct LightbulbCard: View {
    @Environment(LightbulbStore.self) private var store
    let item: LightbulbItem
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(iconGradient)
                    Image(systemName: item.hasAttachment ? "paperclip" : "lightbulb.fill")
                        .foregroundStyle(.white)
                        .font(.system(size: 18, weight: .semibold))
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.displayTitle)
                        .font(compact ? .headline : .title3.weight(.semibold))
                        .lineLimit(2)
                    Text(item.generatedSummary.isEmpty ? item.rawText : item.generatedSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(compact ? 2 : 3)
                }
            }

            if !circuitLabels.isEmpty {
                CircuitLabelCloud(circuits: circuitLabels)
            } else if !item.allTags.isEmpty {
                TagCloud(tags: Array(item.allTags.prefix(compact ? 2 : 4)))
            }

            HStack(spacing: 10) {
                Label(item.enrichmentState.label, systemImage: statusSymbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(statusColor)
                if item.isArchived {
                    Label(item.isCompleted ? "Completed" : "Archived", systemImage: item.isCompleted ? "checkmark.circle" : "archivebox")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(item.createdAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var circuitLabels: [LightbulbCircuit] {
        Array(store.circuits(for: item).prefix(compact ? 3 : 5))
    }

    private var iconGradient: LinearGradient {
        LinearGradient(
            colors: [.orange, .yellow.opacity(0.85), .teal.opacity(0.75)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var statusSymbol: String {
        switch item.enrichmentState {
        case .pending: "clock"
        case .complete: "checkmark.seal"
        case .failed: "exclamationmark.triangle"
        case .unavailable: "wand.and.stars.inverse"
        }
    }

    private var statusColor: Color {
        switch item.enrichmentState {
        case .pending: .secondary
        case .complete: .green
        case .failed: .red
        case .unavailable: .orange
        }
    }
}

private struct CircuitLabelCloud: View {
    let circuits: [LightbulbCircuit]

    var body: some View {
        FlowLayout(spacing: 7) {
            ForEach(circuits) { circuit in
                Label(circuit.name, systemImage: circuit.symbolName)
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color(lightbulbCircuitColorName: circuit.colorName).opacity(0.14), in: Capsule())
                    .foregroundStyle(Color(lightbulbCircuitColorName: circuit.colorName))
            }
        }
    }
}

struct TagCloud: View {
    let tags: [String]

    var body: some View {
        FlowLayout(spacing: 7) {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.thinMaterial, in: Capsule())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
