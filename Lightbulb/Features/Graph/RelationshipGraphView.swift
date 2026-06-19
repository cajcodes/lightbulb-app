import SwiftUI

struct RelationshipGraphView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedRouteID: String?
    @State private var selectedStationID: UUID?
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onSettings: () -> Void = {}

    var body: some View {
        let model = TransitMapModel(
            items: store.activeItems,
            tags: store.tags,
            forcedTagID: store.focusedMapTagID,
            maxRoutes: horizontalSizeClass == .regular ? 9 : 5
        )

        Group {
            if model.stations.isEmpty {
                ContentUnavailableView("No Stations Yet", systemImage: "map", description: Text("New lightbulbs will appear here after capture."))
                    .background(Color(.systemGroupedBackground))
            } else if horizontalSizeClass == .regular {
                regularLayout(model)
            } else {
                compactLayout(model)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Map")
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
            syncForcedRoute(with: model)
        }
        .onChange(of: store.focusedMapTagID) { _, _ in
            syncForcedRoute(with: model)
        }
    }

    private func compactLayout(_ model: TransitMapModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                    Section {
                        routeSummary(model)

                        ForEach(model.visibleStations(for: selectedRouteID)) { station in
	                        TransitStationRow(
	                            station: station,
	                            routes: model.routes,
	                            selectedRouteID: selectedRouteID,
	                            selectedStationID: selectedStationID,
	                            connections: model.connections(for: station.item, selectedRouteID: selectedRouteID),
	                            onSelectStation: {
	                                withAnimation(.snappy) {
	                                    if selectedStationID == station.id {
	                                        selectedStationID = nil
	                                    } else {
	                                        selectedStationID = station.id
	                                        proxy.scrollTo(station.id, anchor: .center)
	                                    }
	                                }
	                            },
	                            onOpenItem: onOpenItem
	                        )
                            .id(station.id)
                        }
                    } header: {
                        routePicker(model)
                            .padding(.top, 8)
                            .background(Color(.systemGroupedBackground))
                    }
	                }
	                .padding(.horizontal, 16)
	                .padding(.bottom, 168)
	            }
            .onChange(of: selectedRouteID) { _, _ in
                guard let first = model.visibleStations(for: selectedRouteID).first else { return }
                withAnimation(.snappy) {
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
        }
    }

    private func regularLayout(_ model: TransitMapModel) -> some View {
        HStack(spacing: 0) {
            RouteSidebar(
                routes: model.routes,
                selectedRouteID: selectedRouteID,
                onSelect: selectRoute
            )
            .frame(width: 250)
            .background(.regularMaterial)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    routeSummary(model)

                    ForEach(model.visibleStations(for: selectedRouteID)) { station in
	                        TransitStationRow(
	                            station: station,
	                            routes: model.routes,
	                            selectedRouteID: selectedRouteID,
	                            selectedStationID: selectedStationID,
                            connections: model.connections(for: station.item, selectedRouteID: selectedRouteID),
                            onSelectStation: {
	                                withAnimation(.snappy) {
	                                    selectedStationID = selectedStationID == station.id ? nil : station.id
	                                }
	                            },
	                            onOpenItem: onOpenItem
	                        )
                    }
                }
                .padding(18)
                .padding(.bottom, 96)
            }
        }
    }

    private func routePicker(_ model: TransitMapModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                RouteChip(
                    title: "All",
                    symbol: "map",
                    color: .secondary,
                    isSelected: selectedRouteID == nil,
                    count: model.stations.count
                ) {
                    selectRoute(nil)
                }
                ForEach(model.routes) { route in
                    RouteChip(
                        title: route.name,
                        symbol: route.symbol,
                        color: route.color,
                        isSelected: selectedRouteID == route.id,
                        count: route.stationCount
                    ) {
                        selectRoute(route.id)
                    }
                    .accessibilityIdentifier("route-chip-\(route.id)")
                }
            }
            .padding(.horizontal, 1)
            .padding(.vertical, 8)
        }
    }

    private func routeSummary(_ model: TransitMapModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedRouteName(in: model))
                        .font(.title2.weight(.bold))
                    Text(routeSummaryText(in: model))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if model.routes.contains(where: \.isFallback) {
                Label("Unassigned captures stay visible instead of disappearing.", systemImage: "tray")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func selectedRouteName(in model: TransitMapModel) -> String {
        guard let selectedRouteID, let route = model.route(id: selectedRouteID) else {
            return "Transit Map"
        }
        return route.name
    }

    private func routeSummaryText(in model: TransitMapModel) -> String {
        if let selectedRouteID, let route = model.route(id: selectedRouteID) {
            let nearby = model.visibleStations(for: selectedRouteID).filter(\.isInterchange).count
            if nearby > 0 {
                return "\(route.stationCount) stations, \(nearby) interchanges."
            }
            return "\(route.stationCount) stations on this route."
        }
        let interchangeCount = model.stations.filter(\.isInterchange).count
        return "\(model.routes.count) routes, \(model.stations.count) stations, \(interchangeCount) interchanges."
    }

    private func selectRoute(_ id: String?) {
        withAnimation(.snappy) {
            selectedRouteID = id
            selectedStationID = nil
            store.focusedMapTagID = id.flatMap { TransitRoute.tagID(from: $0) }
        }
    }

    private func syncForcedRoute(with model: TransitMapModel) {
        guard let tagID = store.focusedMapTagID else { return }
        let routeID = TransitRoute.routeID(for: tagID)
        guard model.route(id: routeID) != nil else { return }
        selectedRouteID = routeID
    }
}

private struct RouteSidebar: View {
    let routes: [TransitRoute]
    let selectedRouteID: String?
    let onSelect: (String?) -> Void

    var body: some View {
        List {
            Section {
                Button {
                    onSelect(nil)
                } label: {
                    Label("All Routes", systemImage: "map")
                }
                .fontWeight(selectedRouteID == nil ? .semibold : .regular)
            }

            Section("Routes") {
                ForEach(routes) { route in
                    Button {
                        onSelect(route.id)
                    } label: {
                        HStack(spacing: 10) {
                            RouteDot(color: route.color, isSelected: selectedRouteID == route.id)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(route.name)
                                    .lineLimit(1)
                                Text("\(route.stationCount) stations")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .fontWeight(selectedRouteID == route.id ? .semibold : .regular)
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct TransitStationRow: View {
    let station: TransitStation
    let routes: [TransitRoute]
	let selectedRouteID: String?
	let selectedStationID: UUID?
	let connections: [TransitConnection]
	let onSelectStation: () -> Void
	let onOpenItem: (LightbulbItem) -> Void

    private var isSelected: Bool {
        selectedStationID == station.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                RouteLanes(
                    station: station,
                    routes: routes,
                    selectedRouteID: selectedRouteID
                )
                .frame(width: min(76, CGFloat(max(1, routes.count)) * 14 + 10))

                Button {
                    onSelectStation()
                } label: {
                    StationCard(
                        station: station,
                        routes: routes,
                        selectedRouteID: selectedRouteID,
                        isSelected: isSelected,
                        connectionCount: connections.count
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint("Selects this station and shows nearby lightbulbs.")
                .accessibilityIdentifier("transit-station-\(station.item.id.uuidString)")
            }

            if isSelected {
	                StationNearbyPanel(
	                    station: station,
	                    routes: routes,
	                    connections: connections,
	                    onOpenItem: onOpenItem
	                )
                .padding(.leading, min(88, CGFloat(max(1, routes.count)) * 14 + 22))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var accessibilityLabel: String {
        let routeText = station.routeIDs.compactMap { id in
            routes.first { $0.id == id }?.name
        }.joined(separator: ", ")
        let interchangeText = station.isInterchange ? ", interchange" : ""
        return "\(station.item.displayTitle), \(routeText)\(interchangeText)"
    }
}

private struct StationCard: View {
    let station: TransitStation
    let routes: [TransitRoute]
    let selectedRouteID: String?
    let isSelected: Bool
    let connectionCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.item.displayTitle)
                        .font(.headline)
                        .lineLimit(2)
                    Text(station.item.generatedSummary.isEmpty ? station.item.rawText : station.item.generatedSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 10)

                Image(systemName: station.item.hasAttachment ? "paperclip" : "smallcircle.filled.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryColor)
                    .frame(width: 32, height: 32)
                    .background(primaryColor.opacity(0.12), in: Circle())
            }

            FlowLayout(spacing: 6) {
                ForEach(routeLabels.prefix(4), id: \.id) { route in
                    Label(route.name, systemImage: route.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(route.color.opacity(route.id == selectedRouteID ? 0.22 : 0.13), in: Capsule())
                        .foregroundStyle(route.color)
                }

                if station.isInterchange {
                    Label("Interchange", systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                        .foregroundStyle(.secondary)
                }

                if connectionCount > 0 {
                    Label("\(connectionCount) nearby", systemImage: "link")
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

    private var routeLabels: [TransitRoute] {
        station.routeIDs.compactMap { id in
            routes.first { $0.id == id }
        }
    }

    private var primaryColor: Color {
        if let selectedRouteID,
           station.routeIDs.contains(selectedRouteID),
           let route = routes.first(where: { $0.id == selectedRouteID }) {
            return route.color
        }
        return routeLabels.first?.color ?? .orange
    }
}

private struct StationNearbyPanel: View {
	let station: TransitStation
	let routes: [TransitRoute]
	let connections: [TransitConnection]
	let onOpenItem: (LightbulbItem) -> Void

	var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Nearby")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onOpenItem(station.item)
                } label: {
                    Label("Open", systemImage: "arrow.up.right")
                        .labelStyle(.titleAndIcon)
                }
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("open-transit-station-\(station.item.id.uuidString)")
            }

            if connections.isEmpty {
                Text("No strong nearby stations yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(connections.prefix(4)) { connection in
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
            }

	        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct RouteLanes: View {
    let station: TransitStation
    let routes: [TransitRoute]
    let selectedRouteID: String?

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(routes.prefix(5)) { route in
                let belongs = station.routeIDs.contains(route.id)
                VStack(spacing: 0) {
                    Capsule()
                        .fill(route.color.opacity(lineOpacity(for: route, belongs: belongs)))
                        .frame(width: belongs ? 5 : 3, height: 20)
                    Circle()
                        .fill(belongs ? route.color : Color(.separator))
                        .frame(width: belongs ? 11 : 6, height: belongs ? 11 : 6)
                        .overlay {
                            if belongs && station.isInterchange {
                                Circle()
                                    .stroke(.primary.opacity(0.42), lineWidth: 1.5)
                            }
                        }
                    Capsule()
                        .fill(route.color.opacity(lineOpacity(for: route, belongs: belongs)))
                        .frame(width: belongs ? 5 : 3, height: 56)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func lineOpacity(for route: TransitRoute, belongs: Bool) -> Double {
        guard belongs else { return 0.12 }
        guard let selectedRouteID else { return 0.74 }
        return selectedRouteID == route.id ? 0.95 : 0.28
    }
}

private struct RouteChip: View {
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

private struct RouteDot: View {
    let color: Color
    let isSelected: Bool

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: isSelected ? 13 : 10, height: isSelected ? 13 : 10)
            .overlay {
                Circle()
                    .stroke(.primary.opacity(isSelected ? 0.32 : 0), lineWidth: 2)
            }
    }
}

private struct TransitMapModel {
    let routes: [TransitRoute]
    let stations: [TransitStation]
    private let routeLookup: [String: TransitRoute]
    private let itemLookup: [UUID: LightbulbItem]
    private let edgeLookup: [UUID: [TransitConnection]]

    init(items: [LightbulbItem], tags: [LightbulbTag], forcedTagID: UUID?, maxRoutes: Int) {
        let activeItems = items
            .filter { !$0.isArchived }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned
                }
                return lhs.createdAt > rhs.createdAt
            }
        let forcedRouteID = forcedTagID.map(TransitRoute.routeID(for:))
        let candidates = TransitRoute.makeRoutes(
            from: tags,
            items: activeItems,
            forcedTagID: forcedTagID,
            maxRoutes: maxRoutes
        )
        var nextRoutes = candidates
        let candidateIDs = Set(candidates.map(\.id))
        let hasUnassigned = activeItems.contains { item in
            TransitMapModel.routeIDs(for: item, candidateIDs: candidateIDs).isEmpty
        }
        if hasUnassigned {
            nextRoutes.append(.inbox(stationCount: 0, colorIndex: nextRoutes.count))
        }
        let finalRoutes = nextRoutes.enumerated().map { index, route in
            var route = route
            route.colorIndex = index
            route.stationCount = activeItems.filter { item in
                let ids = TransitMapModel.routeIDs(for: item, candidateIDs: Set(nextRoutes.map(\.id)))
                return ids.contains(route.id)
            }.count
            return route
        }
        let finalRouteIDs = Set(finalRoutes.map(\.id))
        let finalRouteLookup = Dictionary(uniqueKeysWithValues: finalRoutes.map { ($0.id, $0) })

        let finalStations = activeItems.map { item in
            let routeIDs = TransitMapModel.routeIDs(for: item, candidateIDs: finalRouteIDs)
            let stationRouteIDs = routeIDs.isEmpty ? [TransitRoute.inboxID] : routeIDs
            return TransitStation(
                item: item,
                routeIDs: TransitMapModel.orderedRouteIDs(stationRouteIDs, routes: finalRoutes),
                forcedRouteID: forcedRouteID
            )
        }
        .sorted { lhs, rhs in
            let lhsRouteIndex = finalRoutes.firstIndex { lhs.routeIDs.contains($0.id) } ?? Int.max
            let rhsRouteIndex = finalRoutes.firstIndex { rhs.routeIDs.contains($0.id) } ?? Int.max
            if lhsRouteIndex != rhsRouteIndex {
                return lhsRouteIndex < rhsRouteIndex
            }
            return lhs.item.createdAt > rhs.item.createdAt
        }

        routes = finalRoutes
        stations = finalStations
        routeLookup = finalRouteLookup
        itemLookup = Dictionary(uniqueKeysWithValues: activeItems.map { ($0.id, $0) })
        edgeLookup = TransitMapModel.makeConnections(items: activeItems)
    }

    func route(id: String?) -> TransitRoute? {
        guard let id else { return nil }
        return routeLookup[id]
    }

    func visibleStations(for selectedRouteID: String?) -> [TransitStation] {
        guard let selectedRouteID else { return stations }
        let direct = stations.filter { $0.routeIDs.contains(selectedRouteID) }
        let directIDs = Set(direct.map(\.id))
        let bridgeIDs = Set(direct.flatMap { station in
            connections(for: station.item, selectedRouteID: selectedRouteID)
                .filter { $0.isAccepted || $0.isStrong }
                .map(\.target.id)
        })
        return stations.filter { station in
            directIDs.contains(station.id) || bridgeIDs.contains(station.id)
        }
    }

    func connections(for item: LightbulbItem, selectedRouteID: String?) -> [TransitConnection] {
        let connections = edgeLookup[item.id] ?? []
        let visible = connections.filter { connection in
            if connection.isAccepted || connection.isStrong {
                return true
            }
            guard let selectedRouteID else { return false }
            return routeIDs(for: connection.target).contains(selectedRouteID)
        }
        return visible.sorted { lhs, rhs in
            if lhs.isAccepted != rhs.isAccepted {
                return lhs.isAccepted
            }
            return lhs.strength > rhs.strength
        }
    }

    private func routeIDs(for item: LightbulbItem) -> [String] {
        let allRouteIDs = Set(routes.map(\.id))
        return Self.routeIDs(for: item, candidateIDs: allRouteIDs)
    }

    private static func routeIDs(for item: LightbulbItem, candidateIDs: Set<String>) -> [String] {
        let tagIDs = item.topicTagIDs + item.entityTagIDs
        return tagIDs
            .map(TransitRoute.routeID(for:))
            .filter { candidateIDs.contains($0) }
    }

    private static func orderedRouteIDs(_ ids: [String], routes: [TransitRoute]) -> [String] {
        let routeOrder = Dictionary(uniqueKeysWithValues: routes.enumerated().map { ($1.id, $0) })
        let unique = Array(NSOrderedSet(array: ids)) as? [String] ?? ids
        return unique.sorted { (routeOrder[$0] ?? Int.max) < (routeOrder[$1] ?? Int.max) }
    }

    private static func makeConnections(items: [LightbulbItem]) -> [UUID: [TransitConnection]] {
        let lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var bestByPair: [String: TransitConnection] = [:]

        for source in items {
            for relationship in source.relationships where !relationship.dismissed {
                guard let target = lookup[relationship.targetID] else { continue }
                let pairID = TransitConnection.pairID(source.id, target.id)
                let connection = TransitConnection(source: source, target: target, relationship: relationship)
                if let existing = bestByPair[pairID] {
                    bestByPair[pairID] = connection.ranksAbove(existing) ? connection : existing
                } else {
                    bestByPair[pairID] = connection
                }
            }
        }

        var result: [UUID: [TransitConnection]] = [:]
        for connection in bestByPair.values {
            result[connection.source.id, default: []].append(connection)
            result[connection.target.id, default: []].append(connection.reversed())
        }
        return result
    }
}

private struct TransitRoute: Identifiable {
    static let inboxID = "route-inbox"
    let id: String
    let tagID: UUID?
    let name: String
    let symbol: String
    let type: LightbulbTagType?
    let isFavorite: Bool
    let isFallback: Bool
    var stationCount: Int
    var colorIndex: Int

    var color: Color {
        Self.palette[colorIndex % Self.palette.count]
    }

    static func routeID(for tagID: UUID) -> String {
        "tag-\(tagID.uuidString)"
    }

    static func tagID(from routeID: String) -> UUID? {
        guard routeID.hasPrefix("tag-") else { return nil }
        return UUID(uuidString: String(routeID.dropFirst(4)))
    }

    static func inbox(stationCount: Int, colorIndex: Int) -> TransitRoute {
        TransitRoute(
            id: inboxID,
            tagID: nil,
            name: "Inbox",
            symbol: "tray",
            type: nil,
            isFavorite: false,
            isFallback: true,
            stationCount: stationCount,
            colorIndex: colorIndex
        )
    }

    static func makeRoutes(from tags: [LightbulbTag], items: [LightbulbItem], forcedTagID: UUID?, maxRoutes: Int) -> [TransitRoute] {
        let activeTagIDs = Set(items.flatMap { $0.topicTagIDs + $0.entityTagIDs })
        let sortedTags = tags
            .filter { !$0.isArchived && $0.usageCount > 0 && activeTagIDs.contains($0.id) }
            .sorted { lhs, rhs in
                let lhsForced = lhs.id == forcedTagID
                let rhsForced = rhs.id == forcedTagID
                if lhsForced != rhsForced { return lhsForced }
                if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
                if lhs.type != rhs.type { return lhs.type == .topic }
                if lhs.usageCount != rhs.usageCount { return lhs.usageCount > rhs.usageCount }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

        let meaningful = sortedTags.filter { tag in
            tag.id == forcedTagID ||
            tag.isFavorite ||
            tag.usageCount > 1 ||
            tag.type == .topic
        }
        let source = meaningful.isEmpty ? sortedTags : meaningful
        return Array(source.prefix(maxRoutes)).enumerated().map { index, tag in
            TransitRoute(
                id: routeID(for: tag.id),
                tagID: tag.id,
                name: tag.name,
                symbol: tag.isFavorite ? "star.fill" : tag.type.symbol,
                type: tag.type,
                isFavorite: tag.isFavorite,
                isFallback: false,
                stationCount: tag.usageCount,
                colorIndex: index
            )
        }
    }

    private static let palette: [Color] = [
        .orange,
        .teal,
        .pink,
        .blue,
        .green,
        .indigo,
        .mint,
        .red,
        .cyan
    ]
}

private struct TransitStation: Identifiable {
    var id: UUID { item.id }
    let item: LightbulbItem
    let routeIDs: [String]
    let forcedRouteID: String?

    var isInterchange: Bool {
        routeIDs.count > 1
    }
}

private struct TransitConnection: Identifiable {
    let id: String
    let source: LightbulbItem
    let target: LightbulbItem
    let reason: String
    let strength: Double
    let isAccepted: Bool

    var isStrong: Bool {
        strength >= 0.55
    }

    var symbol: String {
        isAccepted ? "link.circle.fill" : "sparkle.magnifyingglass"
    }

    var color: Color {
        isAccepted ? .orange : .secondary
    }

    init(source: LightbulbItem, target: LightbulbItem, relationship: RelationshipSuggestion) {
        self.id = Self.pairID(source.id, target.id)
        self.source = source
        self.target = target
        self.reason = relationship.reason
        self.strength = relationship.strength
        self.isAccepted = relationship.accepted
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

    func reversed() -> TransitConnection {
        TransitConnection(id: id, source: target, target: source, reason: reason, strength: strength, isAccepted: isAccepted)
    }

    func ranksAbove(_ other: TransitConnection) -> Bool {
        if isAccepted != other.isAccepted {
            return isAccepted
        }
        return strength > other.strength
    }
}
