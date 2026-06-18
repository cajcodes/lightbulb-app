import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case inbox = "Inbox"
    case search = "Search"
    case map = "Map"
    case status = "Status"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .inbox: "tray.full"
        case .search: "magnifyingglass"
        case .map: "point.3.connected.trianglepath.dotted"
        case .status: "sparkles"
        }
    }
}

struct AppRootView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedSection: AppSection = .inbox
    @State private var isShowingCapture = false
    @State private var compactDetailSelection: CompactDetailSelection?

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    SidebarView(selectedSection: $selectedSection, isShowingCapture: $isShowingCapture)
                } content: {
                    sectionContent
                        .navigationTitle(selectedSection.rawValue)
                } detail: {
                    if let item = store.selectedItem {
                        LightbulbDetailView(item: item)
                    } else {
                        EmptyDetailView()
                    }
                }
            } else {
                TabView(selection: $selectedSection) {
                    NavigationStack {
                        InboxView(isShowingCapture: $isShowingCapture, onOpenItem: openItem)
                    }
                    .tabItem { Label("Inbox", systemImage: AppSection.inbox.symbol) }
                    .tag(AppSection.inbox)

                    NavigationStack {
                        SearchView(onOpenItem: openItem)
                    }
                    .tabItem { Label("Search", systemImage: AppSection.search.symbol) }
                    .tag(AppSection.search)

                    NavigationStack {
                        RelationshipGraphView(onOpenItem: openItem)
                    }
                    .tabItem { Label("Map", systemImage: AppSection.map.symbol) }
                    .tag(AppSection.map)

                    NavigationStack {
                        AIStatusView()
                    }
                    .tabItem { Label("Status", systemImage: AppSection.status.symbol) }
                    .tag(AppSection.status)
                }
            }
        }
        .sheet(isPresented: $isShowingCapture) {
            CaptureComposerView()
        }
        .sheet(item: $compactDetailSelection) { selection in
            NavigationStack {
                if let item = store.item(id: selection.id) {
                    LightbulbDetailView(item: item) {
                        compactDetailSelection = nil
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") {
                                compactDetailSelection = nil
                            }
                        }
                    }
                } else {
                    EmptyDetailView()
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if horizontalSizeClass == .regular {
                FloatingCaptureButton(isShowingCapture: $isShowingCapture)
                    .padding(24)
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .inbox:
            InboxView(isShowingCapture: $isShowingCapture)
        case .search:
            SearchView()
        case .map:
            RelationshipGraphView()
        case .status:
            AIStatusView()
        }
    }

    private func openItem(_ item: LightbulbItem) {
        store.selectedID = item.id
        if horizontalSizeClass != .regular {
            compactDetailSelection = CompactDetailSelection(id: item.id)
        }
    }
}

private struct CompactDetailSelection: Identifiable {
    let id: UUID
}

private struct SidebarView: View {
    @Environment(LightbulbStore.self) private var store
    @Binding var selectedSection: AppSection
    @Binding var isShowingCapture: Bool

    var body: some View {
        List {
            Section {
                Button {
                    isShowingCapture = true
                } label: {
                    Label("New Lightbulb", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("new-capture-button")
            }

            Section("Views") {
                ForEach(AppSection.allCases) { section in
                    Button {
                        selectedSection = section
                    } label: {
                        Label(section.rawValue, systemImage: section.symbol)
                    }
                    .fontWeight(selectedSection == section ? .semibold : .regular)
                }
            }

            Section("Recent") {
                ForEach(store.items.prefix(8)) { item in
                    Button {
                        store.selectedID = item.id
                        selectedSection = .inbox
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.displayTitle)
                                .lineLimit(1)
                            Text(item.createdAt, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Lightbulb")
    }
}

private struct FloatingCaptureButton: View {
    @Binding var isShowingCapture: Bool

    var body: some View {
        Button {
            isShowingCapture = true
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.bold))
                .frame(width: 58, height: 58)
        }
        .buttonStyle(.borderedProminent)
        .clipShape(Circle())
        .shadow(color: .orange.opacity(0.26), radius: 20, x: 0, y: 10)
        .accessibilityLabel("New Lightbulb")
        .accessibilityIdentifier("new-capture-button")
    }
}

private struct EmptyDetailView: View {
    var body: some View {
        ContentUnavailableView("No Lightbulb Selected", systemImage: "lightbulb", description: Text("Capture something or pick an item from the list."))
    }
}
