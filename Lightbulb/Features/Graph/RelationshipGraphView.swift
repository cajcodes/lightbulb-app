import SwiftUI

struct CircuitsView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selected: CircuitSelection = .inbox
    @State private var searchText = ""
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onSettings: () -> Void = {}

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularLayout
            } else {
                compactLayout
            }
        }
        .background(Color(.systemGroupedBackground))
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
        .onAppear(perform: syncFocusedCircuit)
        .onChange(of: store.focusedCircuitID) { _, _ in
            syncFocusedCircuit()
        }
    }

    private var compactLayout: some View {
        List {
            circuitRows(navigation: true)
        }
        .listStyle(.plain)
        .searchable(text: $searchText, prompt: "Find a circuit")
        .navigationDestination(for: CircuitSelection.self) { selection in
            CircuitDetailScreen(selection: selection, onOpenItem: onOpenItem)
        }
    }

    private var regularLayout: some View {
        HStack(spacing: 0) {
            List {
                circuitRows(navigation: false)
            }
            .listStyle(.sidebar)
            .searchable(text: $searchText, prompt: "Find a circuit")
            .frame(minWidth: 270, idealWidth: 310, maxWidth: 360)
            .background(.regularMaterial)

            Divider()

            CircuitDetailScreen(selection: selected, onOpenItem: onOpenItem)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func circuitRows(navigation: Bool) -> some View {
        Section {
            circuitRow(selection: .inbox, navigation: navigation)
                .accessibilityIdentifier("circuit-chip-inbox")
        }

        if filteredCircuits.isEmpty {
            Section {
                ContentUnavailableView("No Circuits Yet", systemImage: "point.3.connected.trianglepath.dotted", description: Text("Lightbulb will create circuits when it has enough signal."))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section("Circuits") {
                ForEach(filteredCircuits) { circuit in
                    circuitRow(selection: .circuit(circuit.id), navigation: navigation)
                        .accessibilityIdentifier("circuit-chip-\(circuit.id.uuidString)")
                }
            }
        }
    }

    private func circuitRow(selection: CircuitSelection, navigation: Bool) -> some View {
        let row = CircuitListRow(selection: selection)
            .contentShape(Rectangle())

        if navigation {
            return AnyView(
                NavigationLink(value: selection) {
                    row
                }
            )
        }

        return AnyView(
            Button {
                self.selected = selection
                store.focusedCircuitID = selection.circuitID
            } label: {
                row
            }
            .buttonStyle(.plain)
            .fontWeight(self.selected == selection ? .semibold : .regular)
        )
    }

    private var filteredCircuits: [LightbulbCircuit] {
        let sorted = store.activeCircuits.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            let lhsDate = store.items(for: lhs).first?.updatedAt ?? lhs.updatedAt
            let rhsDate = store.items(for: rhs).first?.updatedAt ?? rhs.updatedAt
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter { circuit in
            circuit.name.localizedCaseInsensitiveContains(trimmed) ||
            circuit.aliases.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private func syncFocusedCircuit() {
        if let focusedCircuitID = store.focusedCircuitID,
           store.circuit(id: focusedCircuitID) != nil {
            selected = .circuit(focusedCircuitID)
        } else if case .circuit(let id) = selected, store.circuit(id: id) == nil {
            selected = .inbox
        }
    }
}

private enum CircuitSelection: Hashable, Identifiable {
    case inbox
    case circuit(UUID)

    var id: String {
        switch self {
        case .inbox:
            "inbox"
        case .circuit(let id):
            id.uuidString
        }
    }

    var circuitID: UUID? {
        if case .circuit(let id) = self { return id }
        return nil
    }
}

private struct CircuitListRow: View {
    @Environment(LightbulbStore.self) private var store
    let selection: CircuitSelection

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(count)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.thinMaterial, in: Capsule())
        }
        .padding(.vertical, 4)
    }

    private var circuit: LightbulbCircuit? {
        selection.circuitID.flatMap(store.circuit(id:))
    }

    private var title: String {
        circuit?.name ?? "Inbox / Unfiled"
    }

    private var symbol: String {
        circuit?.symbolName ?? "tray"
    }

    private var color: Color {
        circuit.map { Color(lightbulbCircuitColorName: $0.colorName) } ?? .secondary
    }

    private var count: Int {
        if let circuit {
            return store.items(for: circuit).count
        }
        return store.unfiledItems().count
    }

    private var isPinned: Bool {
        circuit?.isPinned == true
    }

    private var hint: String {
        if let circuit {
            let members = store.items(for: circuit)
            if let latest = members.first {
                return latest.displayTitle
            }
            return circuit.kind == .list ? "No open items" : "No bulbs yet"
        }
        let unfiled = store.unfiledItems(limit: 1)
        return unfiled.first?.displayTitle ?? "Unfiled bulbs stay honest here"
    }
}

private struct CircuitDetailScreen: View {
    @Environment(LightbulbStore.self) private var store
    let selection: CircuitSelection
    var onOpenItem: (LightbulbItem) -> Void
    @State private var isShowingCapture = false
    @State private var renamingCircuit: LightbulbCircuit?
    @State private var mergingCircuit: LightbulbCircuit?
    @State private var undoArchivedItem: LightbulbItem?

    var body: some View {
        List {
            if let circuit {
                Section {
                    circuitHeader(circuit)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                let suggestions = store.allPendingCircuitSuggestions().filter { $0.circuit.id == circuit.id }
                if !suggestions.isEmpty {
                    Section("Suggested") {
                        ForEach(suggestions) { suggestion in
                            suggestionRow(suggestion)
                        }
                    }
                }

                if circuit.kind == .list {
                    Section("Open Items") {
                        ForEach(members) { item in
                            CircuitChecklistRow(item: item) {
                                store.complete(item)
                            } onOpen: {
                                onOpenItem(item)
                            }
                            .accessibilityIdentifier("circuit-bulb-\(item.id.uuidString)")
                        }
                    }
                } else {
                    Section("Members") {
                        ForEach(members) { item in
                            itemRow(item)
                        }
                    }
                }
            } else {
                Section {
                    inboxHeader
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                Section("Unfiled") {
                    ForEach(store.unfiledItems()) { item in
                        itemRow(item)
                    }
                }
            }
        }
        .listStyle(.plain)
        .safeAreaPadding(.bottom, 78)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(circuit?.name ?? "Inbox / Unfiled")
        .navigationBarTitleDisplayMode(.inline)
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
        .sheet(isPresented: $isShowingCapture) {
            CaptureComposerView(preselectedCircuit: circuit)
        }
        .sheet(item: $renamingCircuit) { circuit in
            RenameCircuitSheet(circuit: circuit)
        }
        .sheet(item: $mergingCircuit) { circuit in
            MergeCircuitSheet(source: circuit)
        }
    }

    private var circuit: LightbulbCircuit? {
        selection.circuitID.flatMap(store.circuit(id:))
    }

    private var members: [LightbulbItem] {
        guard let circuit else { return [] }
        return store.items(for: circuit)
    }

    private func circuitHeader(_ circuit: LightbulbCircuit) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: circuit.symbolName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(lightbulbCircuitColorName: circuit.colorName))
                    .frame(width: 44, height: 44)
                    .background(Color(lightbulbCircuitColorName: circuit.colorName).opacity(0.14), in: Circle())
                Spacer()
                circuitMenu(circuit)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(circuit.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Text("\(members.count) \(circuit.kind == .list ? "open item" : "bulb")\(members.count == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if circuit.kind == .idea {
                Text(store.circuitDigest(for: circuit))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Button {
                isShowingCapture = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                    Text("Capture")
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .accessibilityIdentifier("capture-in-circuit-button")
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var inboxHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Inbox / Unfiled", systemImage: "tray")
                .font(.title2.weight(.bold))
            Text("Bulbs stay here when Lightbulb does not have enough signal to file them.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func circuitMenu(_ circuit: LightbulbCircuit) -> some View {
        Menu {
            ShareLink(item: circuitShareText(circuit)) {
                Label("Share Circuit", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button {
                renamingCircuit = circuit
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                store.togglePinned(circuit)
            } label: {
                Label(circuit.isPinned ? "Unpin" : "Pin", systemImage: circuit.isPinned ? "pin.slash" : "pin")
            }
            Picker("Kind", selection: Binding(
                get: { circuit.kind },
                set: { store.setKind($0, for: circuit) }
            )) {
                ForEach(LightbulbCircuitKind.allCases) { kind in
                    Label(kind.shortLabel, systemImage: kind.symbol)
                        .tag(kind)
                }
            }
            Button {
                mergingCircuit = circuit
            } label: {
                Label("Merge Into...", systemImage: "arrow.triangle.merge")
            }
            Button(role: .destructive) {
                store.archive(circuit)
            } label: {
                Label("Archive Circuit", systemImage: "archivebox")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
        }
        .accessibilityLabel("Circuit Actions")
    }

    private func circuitShareText(_ circuit: LightbulbCircuit) -> String {
        var lines = [
            "# \(circuit.name)",
            "",
            "\(members.count) \(circuit.kind == .list ? "open item" : "bulb")\(members.count == 1 ? "" : "s")"
        ]

        if circuit.kind == .idea {
            let digest = store.circuitDigest(for: circuit)
            if !digest.isEmpty {
                lines.append(contentsOf: ["", digest])
            }
        }

        if !members.isEmpty {
            lines.append(contentsOf: ["", "## Lightbulbs"])
            for item in members.prefix(50) {
                lines.append("- \(item.displayTitle)")
                let summary = item.generatedSummary.trimmingCharacters(in: .whitespacesAndNewlines)
                if !summary.isEmpty {
                    lines.append("  \(summary)")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    private func itemRow(_ item: LightbulbItem) -> some View {
        Button {
            onOpenItem(item)
        } label: {
            LightbulbCard(item: item, compact: true)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                store.togglePinned(item)
            } label: {
                Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin.fill")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                undoArchivedItem = item
                store.archive(item)
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
            .tint(.blue)
        }
        .accessibilityIdentifier("circuit-bulb-\(item.id.uuidString)")
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func suggestionRow(_ suggestion: PendingCircuitSuggestion) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.item.displayTitle)
                    .font(.subheadline.weight(.semibold))
                Text("\(Int(suggestion.membership.confidence * 100))% confidence")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                store.confirmCircuitSuggestion(suggestion)
            } label: {
                Label("Confirm", systemImage: "checkmark.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            Button {
                store.rejectCircuitSuggestion(suggestion)
            } label: {
                Label("Reject", systemImage: "xmark.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
        }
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

private struct RenameCircuitSheet: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let circuit: LightbulbCircuit
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Circuit name", text: $name)
                    .textInputAutocapitalization(.words)
                    .lightbulbTextInputSafety()
            }
            .navigationTitle("Rename Circuit")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.rename(circuit, to: name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                name = circuit.name
            }
        }
    }
}

private struct MergeCircuitSheet: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let source: LightbulbCircuit

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.activeCircuits.filter { $0.id != source.id }) { target in
                    Button {
                        store.merge(source, into: target)
                        dismiss()
                    } label: {
                        Label(target.name, systemImage: target.symbolName)
                    }
                }
            }
            .navigationTitle("Merge Into")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
