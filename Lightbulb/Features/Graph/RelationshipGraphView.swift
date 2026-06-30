import SwiftUI

struct CircuitsView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedCircuitKey: String?
    @State private var selectedItemID: UUID?
    @State private var undoArchivedItem: LightbulbItem?
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onSettings: () -> Void = {}

    var body: some View {
        let model = CircuitBoardModel(
            items: store.activeItems,
            circuits: store.activeCircuits,
            forcedCircuitID: store.focusedCircuitID,
            maxCircuits: horizontalSizeClass == .regular ? 12 : 7
        )

        Group {
            if model.nodes.isEmpty {
                ContentUnavailableView("No Circuits Yet", systemImage: "point.3.connected.trianglepath.dotted", description: Text("Capture something and Lightbulb will place it when the signal is clear."))
                    .background(Color(.systemGroupedBackground))
            } else if horizontalSizeClass == .regular {
                regularLayout(model)
            } else {
                compactLayout(model)
            }
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottom) {
            if let undoArchivedItem {
                ArchiveUndoBanner(
                    title: undoArchivedItem.displayTitle,
                    actionTitle: "Undo",
                    onAction: {
                        store.restore(undoArchivedItem)
                    },
                    onDismiss: {
                        self.undoArchivedItem = nil
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle("Circuits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    onSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settings-button")
            }
        }
        .onAppear {
            syncFocusedCircuit(with: model)
        }
        .onChange(of: store.focusedCircuitID) { _, _ in
            syncFocusedCircuit(with: model)
        }
    }

    private func compactLayout(_ model: CircuitBoardModel) -> some View {
        List {
            Section {
                circuitSummary(model)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                circuitPicker(model)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if model.selectedLine(for: selectedCircuitKey)?.kind == .list {
                Section("Checklist") {
                    ForEach(model.directNodes(for: selectedCircuitKey)) { node in
                        CircuitChecklistRow(item: node.item) {
                            store.complete(node.item)
                        } onOpen: {
                            onOpenItem(node.item)
                        }
                    }
                }
            } else {
                Section(sectionTitle(in: model)) {
                    ForEach(model.visibleNodes(for: selectedCircuitKey)) { node in
                        CircuitNodeRow(
                            node: node,
                            lines: model.lines,
                            selectedCircuitKey: selectedCircuitKey,
                            selectedItemID: selectedItemID,
                            connections: model.connections(for: node.item, selectedCircuitKey: selectedCircuitKey),
                            onSelect: {
                                withAnimation(.snappy) {
                                    selectedItemID = selectedItemID == node.id ? nil : node.id
                                }
                            },
                            onOpenItem: onOpenItem
                        )
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                store.togglePinned(node.item)
                            } label: {
                                Label(node.item.isPinned ? "Unpin" : "Pin", systemImage: node.item.isPinned ? "pin.slash" : "pin.fill")
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                undoArchivedItem = node.item
                                store.archive(node.item)
                            } label: {
                                Label("Archive", systemImage: "archivebox")
                            }
                            .tint(.blue)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private func regularLayout(_ model: CircuitBoardModel) -> some View {
        HStack(spacing: 0) {
            CircuitSidebar(
                lines: model.lines,
                selectedCircuitKey: selectedCircuitKey,
                onSelect: selectCircuit
            )
            .frame(width: 260)
            .background(.regularMaterial)

            Divider()

            compactLayout(model)
        }
    }

    private func circuitPicker(_ model: CircuitBoardModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                CircuitChip(
                    title: "Active",
                    symbol: "sparkle.magnifyingglass",
                    color: .secondary,
                    isSelected: selectedCircuitKey == nil,
                    count: model.nodes.count
                ) {
                    selectCircuit(nil)
                }

                ForEach(model.lines) { line in
                    CircuitChip(
                        title: line.name,
                        symbol: line.symbol,
                        color: line.color,
                        isSelected: selectedCircuitKey == line.id,
                        count: line.itemCount
                    ) {
                        selectCircuit(line.id)
                    }
                    .accessibilityIdentifier("circuit-chip-\(line.id)")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func circuitSummary(_ model: CircuitBoardModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedCircuitName(in: model))
                        .font(.title2.weight(.bold))
                    Text(summaryText(in: model))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if model.hasInbox {
                Label("Unsure captures stay in Inbox until a circuit is clear.", systemImage: "tray")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func selectedCircuitName(in model: CircuitBoardModel) -> String {
        model.selectedLine(for: selectedCircuitKey)?.name ?? "Active"
    }

    private func summaryText(in model: CircuitBoardModel) -> String {
        if let line = model.selectedLine(for: selectedCircuitKey) {
            if line.kind == .list {
                return "\(line.itemCount) open item\(line.itemCount == 1 ? "" : "s")."
            }
            let visibleCount = model.visibleNodes(for: selectedCircuitKey).count
            return "\(line.itemCount) direct, \(max(0, visibleCount - line.itemCount)) connected outsider\(visibleCount - line.itemCount == 1 ? "" : "s")."
        }
        let junctions = model.nodes.filter(\.isJunction).count
        return "\(model.lines.count) circuits, \(model.nodes.count) active bulbs, \(junctions) junctions."
    }

    private func sectionTitle(in model: CircuitBoardModel) -> String {
        model.selectedLine(for: selectedCircuitKey) == nil ? "Around Active" : "Bulbs"
    }

    private func selectCircuit(_ key: String?) {
        withAnimation(.snappy) {
            selectedCircuitKey = key
            selectedItemID = nil
            store.focusedCircuitID = key.flatMap(UUID.init(uuidString:))
        }
    }

    private func syncFocusedCircuit(with model: CircuitBoardModel) {
        guard let focusedCircuitID = store.focusedCircuitID else { return }
        let key = focusedCircuitID.uuidString
        guard model.selectedLine(for: key) != nil else { return }
        selectedCircuitKey = key
    }
}

private struct CircuitSidebar: View {
    let lines: [CircuitLine]
    let selectedCircuitKey: String?
    let onSelect: (String?) -> Void

    var body: some View {
        List {
            Section {
                Button {
                    onSelect(nil)
                } label: {
                    Label("Active", systemImage: "sparkle.magnifyingglass")
                }
                .fontWeight(selectedCircuitKey == nil ? .semibold : .regular)
            }

            Section("Circuits") {
                ForEach(lines) { line in
                    Button {
                        onSelect(line.id)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(line.color)
                                .frame(width: selectedCircuitKey == line.id ? 13 : 10, height: selectedCircuitKey == line.id ? 13 : 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.name)
                                    .lineLimit(1)
                                Text("\(line.itemCount) active")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .fontWeight(selectedCircuitKey == line.id ? .semibold : .regular)
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct CircuitNodeRow: View {
    let node: CircuitNode
    let lines: [CircuitLine]
    let selectedCircuitKey: String?
    let selectedItemID: UUID?
    let connections: [CircuitConnection]
    let onSelect: () -> Void
    let onOpenItem: (LightbulbItem) -> Void

    private var isSelected: Bool {
        selectedItemID == node.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CircuitTraces(node: node, lines: lines, selectedCircuitKey: selectedCircuitKey)
                    .frame(width: min(80, CGFloat(max(1, lines.count)) * 14 + 10))

                Button(action: onSelect) {
                    CircuitBulbCard(
                        node: node,
                        lines: lines,
                        selectedCircuitKey: selectedCircuitKey,
                        isSelected: isSelected,
                        connectionCount: connections.count
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(node.item.displayTitle), \(node.lineIDs.count) circuits")
                .accessibilityHint("Selects this bulb and shows around-this-bulb connections.")
                .accessibilityIdentifier("circuit-bulb-\(node.item.id.uuidString)")
            }

            if isSelected {
                AroundBulbPanel(
                    item: node.item,
                    connections: connections,
                    selectedCircuitKey: selectedCircuitKey,
                    onOpenItem: onOpenItem
                )
                .padding(.leading, min(92, CGFloat(max(1, lines.count)) * 14 + 24))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct CircuitBulbCard: View {
    let node: CircuitNode
    let lines: [CircuitLine]
    let selectedCircuitKey: String?
    let isSelected: Bool
    let connectionCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(node.item.displayTitle)
                        .font(.headline)
                        .lineLimit(2)
                    Text(node.item.generatedSummary.isEmpty ? node.item.rawText : node.item.generatedSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 10)

                Image(systemName: node.item.hasAttachment ? "paperclip" : "lightbulb.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryColor)
                    .frame(width: 32, height: 32)
                    .background(primaryColor.opacity(0.12), in: Circle())
            }

            FlowLayout(spacing: 6) {
                ForEach(lineLabels.prefix(4)) { line in
                    Label(line.name, systemImage: line.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(line.color.opacity(line.id == selectedCircuitKey ? 0.22 : 0.13), in: Capsule())
                        .foregroundStyle(line.color)
                }

                if node.isJunction {
                    Label("Junction", systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                        .foregroundStyle(.secondary)
                }

                if connectionCount > 0 {
                    Label("\(connectionCount) connections", systemImage: "link")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isSelected ? primaryColor.opacity(0.65) : .white.opacity(0.13), lineWidth: isSelected ? 1.6 : 1)
        }
    }

    private var lineLabels: [CircuitLine] {
        node.lineIDs.compactMap { id in
            lines.first { $0.id == id }
        }
    }

    private var primaryColor: Color {
        if let selectedCircuitKey,
           node.lineIDs.contains(selectedCircuitKey),
           let line = lines.first(where: { $0.id == selectedCircuitKey }) {
            return line.color
        }
        return lineLabels.first?.color ?? .orange
    }
}

private struct AroundBulbPanel: View {
    let item: LightbulbItem
    let connections: [CircuitConnection]
    let selectedCircuitKey: String?
    let onOpenItem: (LightbulbItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Around This Bulb")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onOpenItem(item)
                } label: {
                    Label("Open", systemImage: "arrow.up.right")
                        .labelStyle(.titleAndIcon)
                }
                .font(.caption.weight(.semibold))
            }

            if connections.isEmpty {
                Text("No strong connections yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                connectionGroup("Direct", directConnections)
                connectionGroup("Junctions", junctionConnections)
                connectionGroup("Sideways Spark", sidewaysSpark)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func connectionGroup(_ title: String, _ values: [CircuitConnection]) -> some View {
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(values) { connection in
                    connectionRow(connection)
                }
            }
        }
    }

    private func connectionRow(_ connection: CircuitConnection) -> some View {
        Button {
            onOpenItem(connection.target)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: connection.symbol)
                        .foregroundStyle(connection.color)
                    Text(connection.target.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                }
                Text(connection.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var directConnections: [CircuitConnection] {
        Array(connections.filter { $0.isAccepted || $0.strength >= 0.72 }.prefix(3))
    }

    private var junctionConnections: [CircuitConnection] {
        let used = Set(directConnections.map(\.id))
        return Array(
            connections
                .filter { !used.contains($0.id) && $0.crossesCircuit(selectedCircuitKey) }
                .prefix(2)
        )
    }

    private var sidewaysSpark: [CircuitConnection] {
        let used = Set((directConnections + junctionConnections).map(\.id))
        return Array(connections.filter { !used.contains($0.id) }.prefix(1))
    }
}

private struct CircuitTraces: View {
    let node: CircuitNode
    let lines: [CircuitLine]
    let selectedCircuitKey: String?

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(lines.prefix(6)) { line in
                let belongs = node.lineIDs.contains(line.id)
                VStack(spacing: 0) {
                    Capsule()
                        .fill(line.color.opacity(lineOpacity(for: line, belongs: belongs)))
                        .frame(width: belongs ? 5 : 3, height: 20)
                    Circle()
                        .fill(belongs ? line.color : Color(.separator))
                        .frame(width: belongs ? 11 : 6, height: belongs ? 11 : 6)
                        .overlay {
                            if belongs && node.isJunction {
                                Circle()
                                    .stroke(.primary.opacity(0.42), lineWidth: 1.5)
                            }
                        }
                    Capsule()
                        .fill(line.color.opacity(lineOpacity(for: line, belongs: belongs)))
                        .frame(width: belongs ? 5 : 3, height: 56)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func lineOpacity(for line: CircuitLine, belongs: Bool) -> Double {
        guard belongs else { return 0.12 }
        guard let selectedCircuitKey else { return 0.74 }
        return selectedCircuitKey == line.id ? 0.95 : 0.28
    }
}

private struct CircuitChip: View {
    let title: String
    let symbol: String
    let color: Color
    let isSelected: Bool
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .foregroundStyle(isSelected ? .white : color)
            .background(
                Capsule()
                    .fill(isSelected ? AnyShapeStyle(color.gradient) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)))
            )
            .overlay {
                Capsule()
                    .stroke(color.opacity(isSelected ? 0.0 : 0.35), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct CircuitChecklistRow: View {
    let item: LightbulbItem
    let onComplete: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onComplete) {
                Image(systemName: "circle")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(item.displayTitle)")

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !item.generatedSummary.isEmpty {
                        Text(item.generatedSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 5)
    }
}

private struct CircuitBoardModel {
    let lines: [CircuitLine]
    let nodes: [CircuitNode]
    let hasInbox: Bool
    private let lineLookup: [String: CircuitLine]
    private let itemLookup: [UUID: LightbulbItem]
    private let connectionLookup: [UUID: [CircuitConnection]]

    init(items: [LightbulbItem], circuits: [LightbulbCircuit], forcedCircuitID: UUID?, maxCircuits: Int) {
        let activeItems = items
            .filter { !$0.isArchived }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.createdAt > rhs.createdAt
            }
        let activeCircuitIDs = Set(activeItems.flatMap { $0.circuitMemberships.map(\.circuitID) })
        var selectedCircuits = circuits
            .filter { !$0.isArchived && (activeCircuitIDs.contains($0.id) || $0.isPinned || $0.id == forcedCircuitID) }
            .sorted { lhs, rhs in
                let lhsForced = lhs.id == forcedCircuitID
                let rhsForced = rhs.id == forcedCircuitID
                if lhsForced != rhsForced { return lhsForced }
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                if lhs.usageCount != rhs.usageCount { return lhs.usageCount > rhs.usageCount }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        selectedCircuits = Array(selectedCircuits.prefix(maxCircuits))

        let circuitLines = selectedCircuits.map(CircuitLine.init)
        let circuitLineIDs = Set(circuitLines.map(\.id))
        let hasUnassigned = activeItems.contains { item in
            Self.lineIDs(for: item, availableLineIDs: circuitLineIDs).isEmpty
        }
        var finalLines = circuitLines
        if hasUnassigned {
            finalLines.append(.inbox)
        }

        let finalLineIDs = Set(finalLines.map(\.id))
        let builtNodes = activeItems.map { item in
            let ids = Self.lineIDs(for: item, availableLineIDs: finalLineIDs)
            return CircuitNode(
                item: item,
                lineIDs: ids.isEmpty ? [CircuitLine.inbox.id] : Self.orderedLineIDs(ids, lines: finalLines)
            )
        }

        for index in finalLines.indices {
            finalLines[index].itemCount = builtNodes.filter { $0.lineIDs.contains(finalLines[index].id) }.count
        }

        let finalLookup = Dictionary(uniqueKeysWithValues: finalLines.map { ($0.id, $0) })
        lines = finalLines
        lineLookup = finalLookup
        hasInbox = hasUnassigned
        itemLookup = Dictionary(uniqueKeysWithValues: activeItems.map { ($0.id, $0) })
        connectionLookup = Self.makeConnections(items: activeItems)

        nodes = builtNodes
        .sorted { lhs, rhs in
            let lhsLineIndex = finalLines.firstIndex { lhs.lineIDs.contains($0.id) } ?? Int.max
            let rhsLineIndex = finalLines.firstIndex { rhs.lineIDs.contains($0.id) } ?? Int.max
            if lhsLineIndex != rhsLineIndex {
                return lhsLineIndex < rhsLineIndex
            }
            return lhs.item.createdAt > rhs.item.createdAt
        }
    }

    func selectedLine(for key: String?) -> CircuitLine? {
        guard let key else { return nil }
        return lineLookup[key]
    }

    func directNodes(for selectedCircuitKey: String?) -> [CircuitNode] {
        guard let selectedCircuitKey else { return nodes }
        return nodes.filter { $0.lineIDs.contains(selectedCircuitKey) }
    }

    func visibleNodes(for selectedCircuitKey: String?) -> [CircuitNode] {
        guard let selectedCircuitKey else { return Array(nodes.prefix(80)) }
        let direct = directNodes(for: selectedCircuitKey)
        let directIDs = Set(direct.map(\.id))
        let connectedIDs = Set(direct.flatMap { node in
            connections(for: node.item, selectedCircuitKey: selectedCircuitKey)
                .filter { $0.isAccepted || $0.isStrong }
                .map(\.target.id)
        })
        return nodes.filter { node in
            directIDs.contains(node.id) || connectedIDs.contains(node.id)
        }
    }

    func connections(for item: LightbulbItem, selectedCircuitKey: String?) -> [CircuitConnection] {
        let connections = connectionLookup[item.id] ?? []
        let visible = connections.filter { connection in
            if connection.isAccepted || connection.isStrong {
                return true
            }
            guard let selectedCircuitKey else { return false }
            return lineIDs(for: connection.target).contains(selectedCircuitKey)
        }
        return visible.sorted { lhs, rhs in
            if lhs.isAccepted != rhs.isAccepted { return lhs.isAccepted }
            return lhs.strength > rhs.strength
        }
    }

    private func lineIDs(for item: LightbulbItem) -> [String] {
        Self.lineIDs(for: item, availableLineIDs: Set(lines.map(\.id)))
    }

    private static func lineIDs(for item: LightbulbItem, availableLineIDs: Set<String>) -> [String] {
        item.circuitMemberships
            .map { $0.circuitID.uuidString }
            .filter { availableLineIDs.contains($0) }
    }

    private static func orderedLineIDs(_ ids: [String], lines: [CircuitLine]) -> [String] {
        let order = Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($1.id, $0) })
        let unique = Array(NSOrderedSet(array: ids)) as? [String] ?? ids
        return unique.sorted { (order[$0] ?? Int.max) < (order[$1] ?? Int.max) }
    }

    private static func makeConnections(items: [LightbulbItem]) -> [UUID: [CircuitConnection]] {
        let lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var bestByPair: [String: CircuitConnection] = [:]

        for source in items {
            for relationship in source.relationships where !relationship.dismissed {
                guard let target = lookup[relationship.targetID] else { continue }
                let pairID = CircuitConnection.pairID(source.id, target.id)
                let connection = CircuitConnection(source: source, target: target, relationship: relationship)
                if let existing = bestByPair[pairID] {
                    bestByPair[pairID] = connection.ranksAbove(existing) ? connection : existing
                } else {
                    bestByPair[pairID] = connection
                }
            }
        }

        var result: [UUID: [CircuitConnection]] = [:]
        for connection in bestByPair.values {
            result[connection.source.id, default: []].append(connection)
            result[connection.target.id, default: []].append(connection.reversed())
        }
        return result
    }
}

private struct CircuitLine: Identifiable {
    static let inbox = CircuitLine(
        id: "inbox",
        circuitID: nil,
        name: "Inbox",
        symbol: "tray",
        kind: .idea,
        color: .secondary,
        itemCount: 0
    )

    let id: String
    let circuitID: UUID?
    let name: String
    let symbol: String
    let kind: LightbulbCircuitKind
    let color: Color
    var itemCount: Int

    init(circuit: LightbulbCircuit) {
        id = circuit.id.uuidString
        circuitID = circuit.id
        name = circuit.name
        symbol = circuit.symbolName
        kind = circuit.kind
        color = Color(lightbulbCircuitColorName: circuit.colorName)
        itemCount = circuit.usageCount
    }

    private init(id: String, circuitID: UUID?, name: String, symbol: String, kind: LightbulbCircuitKind, color: Color, itemCount: Int) {
        self.id = id
        self.circuitID = circuitID
        self.name = name
        self.symbol = symbol
        self.kind = kind
        self.color = color
        self.itemCount = itemCount
    }
}

private struct CircuitNode: Identifiable {
    var id: UUID { item.id }
    let item: LightbulbItem
    let lineIDs: [String]

    var isJunction: Bool {
        lineIDs.count > 1
    }
}

private struct CircuitConnection: Identifiable {
    let id: String
    let source: LightbulbItem
    let target: LightbulbItem
    let reason: String
    let strength: Double
    let isAccepted: Bool

    var isStrong: Bool {
        strength >= 0.58
    }

    var symbol: String {
        isAccepted ? "link.circle.fill" : "sparkle.magnifyingglass"
    }

    var color: Color {
        isAccepted ? .orange : .secondary
    }

    init(source: LightbulbItem, target: LightbulbItem, relationship: RelationshipSuggestion) {
        id = Self.pairID(source.id, target.id)
        self.source = source
        self.target = target
        reason = relationship.reason
        strength = relationship.strength
        isAccepted = relationship.accepted
    }

    private init(id: String, source: LightbulbItem, target: LightbulbItem, reason: String, strength: Double, isAccepted: Bool) {
        self.id = id
        self.source = source
        self.target = target
        self.reason = reason
        self.strength = strength
        self.isAccepted = isAccepted
    }

    static func pairID(_ lhs: UUID, _ rhs: UUID) -> String {
        [lhs.uuidString, rhs.uuidString].sorted().joined(separator: "-")
    }

    func reversed() -> CircuitConnection {
        CircuitConnection(id: id, source: target, target: source, reason: reason, strength: strength, isAccepted: isAccepted)
    }

    func ranksAbove(_ other: CircuitConnection) -> Bool {
        if isAccepted != other.isAccepted { return isAccepted }
        return strength > other.strength
    }

    func crossesCircuit(_ selectedCircuitKey: String?) -> Bool {
        guard let selectedCircuitKey else { return false }
        let sourceIDs = Set(source.circuitMemberships.map { $0.circuitID.uuidString })
        let targetIDs = Set(target.circuitMemberships.map { $0.circuitID.uuidString })
        return sourceIDs.contains(selectedCircuitKey) && !targetIDs.contains(selectedCircuitKey)
    }
}
