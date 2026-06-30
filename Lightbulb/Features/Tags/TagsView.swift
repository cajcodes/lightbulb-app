import SwiftUI

struct TagsView: View {
    @Environment(LightbulbStore.self) private var store
    @State private var selectedType: LightbulbTagType = .entity
    @State private var query = ""
    @State private var sheet: TagsSheet?
    @State private var deleteCandidate: LightbulbTag?
    var onOpenItem: (LightbulbItem) -> Void = { _ in }
    var onOpenCircuit: (LightbulbCircuit) -> Void = { _ in }
    var onSettings: () -> Void = {}
    var showsSettingsButton = true

    var body: some View {
        List {
            Section {
                Picker("Facet Type", selection: $selectedType) {
                    ForEach(LightbulbTagType.allCases) { type in
                        Text(type.title).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("tag-type-picker")

                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter facets", text: $query)
                        .textInputAutocapitalization(.never)
                        .lightbulbTextInputSafety()
                        .accessibilityIdentifier("tag-filter-field")
                }
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if !favoriteTags.isEmpty {
                Section("Favorites") {
                    ForEach(favoriteTags) { tag in
                        tagRow(tag)
                    }
                }
            }

            Section(otherSectionTitle) {
                if otherTags.isEmpty {
                    ContentUnavailableView(
                        "No \(selectedType.title)",
                        systemImage: selectedType.symbol,
                        description: Text("New captures will add them here after enrichment.")
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(otherTags) { tag in
                        tagRow(tag)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.immediately)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Facets")
        .toolbar {
            if showsSettingsButton {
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
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .detail(let id):
                NavigationStack {
                    TagDetailView(tagID: id, onOpenItem: onOpenItem, onOpenCircuit: onOpenCircuit)
                }
                .presentationDetents([.large])
            case .rename(let id):
                NavigationStack {
                    RenameTagView(tagID: id)
                }
                .presentationDetents([.medium])
            }
        }
        .confirmationDialog(
            "Delete this facet?",
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { isPresented in
                    if !isPresented {
                        deleteCandidate = nil
                    }
                }
            ),
            titleVisibility: .visible,
            presenting: deleteCandidate
        ) { tag in
            Button("Delete Facet Association", role: .destructive) {
                store.deleteTag(tag)
                deleteCandidate = nil
            }
            Button("Cancel", role: .cancel) {
                deleteCandidate = nil
            }
        } message: { tag in
            Text("This removes \(tag.name) from matching lightbulbs. It will not delete the lightbulbs.")
        }
    }

    private var allTags: [LightbulbTag] {
        store.tags(of: selectedType, matching: query)
    }

    private var favoriteTags: [LightbulbTag] {
        allTags.filter(\.isFavorite)
    }

    private var otherTags: [LightbulbTag] {
        allTags.filter { !$0.isFavorite }
    }

    private var otherSectionTitle: String {
        favoriteTags.isEmpty ? selectedType.title : "All \(selectedType.title)"
    }

    private func tagRow(_ tag: LightbulbTag) -> some View {
        Button {
            sheet = .detail(tag.id)
        } label: {
            TagRowView(tag: tag)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                if let circuit = store.promoteTagToCircuit(tag) {
                    onOpenCircuit(circuit)
                }
            } label: {
                Label("Promote to Circuit", systemImage: "point.3.connected.trianglepath.dotted")
            }

            Button {
                sheet = .rename(tag.id)
            } label: {
                Label("Rename", systemImage: "pencil")
            }

            Button {
                store.toggleFavorite(tag)
            } label: {
                Label(tag.isFavorite ? "Unfavorite" : "Favorite", systemImage: tag.isFavorite ? "star.slash" : "star")
            }

            Button {
                store.setDisplayMode(.list, for: tag)
            } label: {
                Label("Set as List", systemImage: TagDisplayMode.list.symbol)
            }

            Button {
                store.setDisplayMode(.collection, for: tag)
            } label: {
                Label("Set as Collection", systemImage: TagDisplayMode.collection.symbol)
            }

            Button(role: .destructive) {
                deleteCandidate = tag
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityIdentifier("tag-row-\(tag.id.uuidString)")
    }
}

private enum TagsSheet: Identifiable {
    case detail(UUID)
    case rename(UUID)

    var id: String {
        switch self {
        case .detail(let id): "detail-\(id.uuidString)"
        case .rename(let id): "rename-\(id.uuidString)"
        }
    }
}

private struct TagRowView: View {
    let tag: LightbulbTag

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(.orange.opacity(tag.isFavorite ? 0.28 : 0.16))
                Image(systemName: tag.type.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(tag.name)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text("\(tag.usageCount) active")
                    Label(tag.displayMode.label, systemImage: tag.displayMode.symbol)
                        .labelStyle(.titleAndIcon)
                    if tag.isFavorite {
                        Label("Favorite", systemImage: "star.fill")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }
}

private struct TagDetailView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tagID: UUID
    let onOpenItem: (LightbulbItem) -> Void
    let onOpenCircuit: (LightbulbCircuit) -> Void
    @State private var isShowingRename = false

    var body: some View {
        Group {
            if let tag = store.tag(id: tagID) {
                tagContent(tag)
            } else {
                ContentUnavailableView("Facet Missing", systemImage: "tag.slash")
            }
        }
    }

    @ViewBuilder
    private func tagContent(_ tag: LightbulbTag) -> some View {
        let items = store.items(for: tag)
        List {
            Section {
                HStack(spacing: 12) {
                    Label(tag.type.singularTitle, systemImage: tag.type.symbol)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Picker("Display", selection: displayModeBinding(for: tag)) {
                        ForEach(TagDisplayMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 230)
                    .accessibilityIdentifier("tag-display-mode-picker")
                }
            }

            if items.isEmpty {
                ContentUnavailableView("Nothing Active", systemImage: "checkmark.circle", description: Text("Completed list items are archived, not deleted."))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if tag.displayMode == .list {
                Section {
                    ForEach(items) { item in
                        TagChecklistRow(item: item) {
                            store.complete(item)
                        } onOpen: {
                            open(item)
                        }
                    }
                }
            } else {
                Section {
                    ForEach(items) { item in
                        Button {
                            open(item)
                        } label: {
                            LightbulbCard(item: item, compact: true)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(tag.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") {
                    dismiss()
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if let circuit = store.promoteTagToCircuit(tag) {
                        onOpenCircuit(circuit)
                        dismiss()
                    }
                } label: {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                }
                .accessibilityLabel("Promote to Circuit")
                .accessibilityIdentifier("promote-facet-circuit-button")

                Button {
                    isShowingRename = true
                } label: {
                    Image(systemName: "pencil")
                }
                .accessibilityLabel("Rename Facet")
                .accessibilityIdentifier("rename-tag-button")

                Button {
                    store.toggleFavorite(tag)
                } label: {
                    Image(systemName: tag.isFavorite ? "star.fill" : "star")
                }
                .accessibilityLabel(tag.isFavorite ? "Unfavorite Facet" : "Favorite Facet")

                Button {
                    store.setDisplayMode(tag.displayMode == .list ? .collection : .list, for: tag)
                } label: {
                    Image(systemName: tag.displayMode == .list ? TagDisplayMode.collection.symbol : TagDisplayMode.list.symbol)
                }
                .accessibilityLabel(tag.displayMode == .list ? "Use Collection Mode" : "Use List Mode")
            }
        }
        .sheet(isPresented: $isShowingRename) {
            NavigationStack {
                RenameTagView(tagID: tag.id)
            }
            .presentationDetents([.medium])
        }
    }

    private func displayModeBinding(for tag: LightbulbTag) -> Binding<TagDisplayMode> {
        Binding {
            store.tag(id: tag.id)?.displayMode ?? tag.displayMode
        } set: { mode in
            store.setDisplayMode(mode, for: tag)
        }
    }

    private func open(_ item: LightbulbItem) {
        dismiss()
        Task { @MainActor in
            onOpenItem(item)
        }
    }
}

private struct TagChecklistRow: View {
    let item: LightbulbItem
    let onComplete: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                onComplete()
            } label: {
                Image(systemName: "circle")
                    .font(.title3)
                    .foregroundStyle(.orange)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(item.displayTitle)")
            .accessibilityIdentifier("complete-tag-item-\(item.id.uuidString)")

            Button {
                onOpen()
            } label: {
                Text(item.displayTitle)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 5)
    }
}

private struct RenameTagView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tagID: UUID
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Facet name", text: $name)
                    .textInputAutocapitalization(.words)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier("rename-tag-field")
            } footer: {
                Text("Renaming to an existing similar tag merges the two sets of lightbulbs.")
            }
        }
        .navigationTitle("Rename Facet")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Rename") {
                    save()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .task {
            if let tag = store.tag(id: tagID) {
                name = tag.name
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            isFocused = true
        }
    }

    private func save() {
        guard let tag = store.tag(id: tagID) else {
            dismiss()
            return
        }
        store.rename(tag, to: name)
        dismiss()
    }
}
