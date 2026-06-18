import SwiftUI

struct RelationshipGraphView: View {
    @Environment(LightbulbStore.self) private var store
    var onOpenItem: (LightbulbItem) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Idea Map")
                .font(.largeTitle.bold())
                .padding(.horizontal, 18)
                .padding(.top, 18)
            Text("A spatial pass over saved captures. Stronger suggested relationships draw brighter lines.")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)

            GeometryReader { proxy in
                let nodes = graphNodes(in: proxy.size)
                ZStack {
                    Canvas { context, size in
                        drawConnections(context: context, nodes: nodes)
                    }
                    ForEach(nodes) { node in
                        GraphNodeView(node: node)
                            .position(node.point)
                            .onTapGesture {
                                onOpenItem(node.item)
                            }
                    }
                }
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(18)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Map")
    }

    private func graphNodes(in size: CGSize) -> [GraphNode] {
        let items = Array(store.items.prefix(10))
        guard !items.isEmpty else { return [] }
        let horizontalInset: CGFloat = 112
        let verticalInset: CGFloat = 132
        let usableWidth = max(140, size.width - horizontalInset * 2)
        let usableHeight = max(140, size.height - verticalInset * 2)
        let radius = max(84, min(usableWidth, usableHeight) * 0.38)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        return items.enumerated().map { index, item in
            let angle = (Double(index) / Double(max(1, items.count))) * Double.pi * 2 - Double.pi / 2
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            let clampedPoint = CGPoint(
                x: min(max(point.x, horizontalInset), max(horizontalInset, size.width - horizontalInset)),
                y: min(max(point.y, verticalInset), max(verticalInset, size.height - verticalInset))
            )
            return GraphNode(id: item.id, item: item, point: clampedPoint)
        }
    }

    private func drawConnections(context: GraphicsContext, nodes: [GraphNode]) {
        let lookup = Dictionary(uniqueKeysWithValues: nodes.map { ($0.item.id, $0) })
        for node in nodes {
            for relationship in node.item.relationships where !relationship.dismissed {
                guard let target = lookup[relationship.targetID] else { continue }
                var path = Path()
                path.move(to: node.point)
                path.addLine(to: target.point)
                let alpha = min(0.85, max(0.18, relationship.strength))
                context.stroke(
                    path,
                    with: .color(.orange.opacity(alpha)),
                    style: StrokeStyle(lineWidth: 2 + relationship.strength * 4, lineCap: .round)
                )
            }
        }
    }
}

private struct GraphNode: Identifiable {
    let id: UUID
    let item: LightbulbItem
    let point: CGPoint
}

private struct GraphNodeView: View {
    let node: GraphNode

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(.orange.gradient)
                    .shadow(color: .orange.opacity(0.28), radius: 16)
                Image(systemName: node.item.hasAttachment ? "paperclip" : "lightbulb.fill")
                    .foregroundStyle(.white)
                    .font(.headline)
            }
            .frame(width: 56, height: 56)

            Text(node.item.displayTitle)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(width: 126)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(node.item.displayTitle)
    }
}
