import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case inbox = "Inbox"
    case search = "Search"
    case tags = "Tags"
    case map = "Map"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .inbox: "tray.full"
        case .search: "magnifyingglass"
        case .tags: "tag"
        case .map: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct AppRootView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedSection: AppSection = .inbox
    @State private var isShowingCapture = false
    @State private var isShowingSettings = false
    @State private var compactDetailSelection: CompactDetailSelection?

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    SidebarView(selectedSection: $selectedSection, isShowingCapture: $isShowingCapture, isShowingSettings: $isShowingSettings)
                } content: {
                    sectionContent
                        .navigationTitle(selectedSection.rawValue)
                } detail: {
                    if let item = store.selectedItem {
                        LightbulbDetailView(item: item, onOpenItem: openItem, onOpenTag: openRouteMap)
                    } else {
                        EmptyDetailView()
                    }
                }
            } else {
	                TabView(selection: $selectedSection) {
	                    NavigationStack {
	                        InboxView(isShowingCapture: $isShowingCapture, onOpenItem: openItem) {
	                            isShowingSettings = true
                        }
                    }
                    .tabItem { Label("Inbox", systemImage: AppSection.inbox.symbol) }
                    .tag(AppSection.inbox)

                    NavigationStack {
                        SearchView(onOpenItem: openItem, onOpenRouteMap: openRouteMap) {
                            isShowingSettings = true
                        }
                    }
                    .tabItem { Label("Search", systemImage: AppSection.search.symbol) }
                    .tag(AppSection.search)

                    NavigationStack {
                        TagsView(onOpenItem: openItem, onOpenRouteMap: openRouteMap) {
                            isShowingSettings = true
                        }
                    }
                    .tabItem { Label("Tags", systemImage: AppSection.tags.symbol) }
                    .tag(AppSection.tags)

                    NavigationStack {
                        RelationshipGraphView(onOpenItem: openItem) {
                            isShowingSettings = true
                        }
                    }
	                    .tabItem { Label("Map", systemImage: AppSection.map.symbol) }
	                    .tag(AppSection.map)
	                }
	                .toolbarBackground(Color(.systemGroupedBackground), for: .tabBar)
	                .toolbarBackground(.visible, for: .tabBar)
	            }
	        }
        .sheet(isPresented: $isShowingCapture) {
            CaptureComposerView()
        }
        .sheet(isPresented: $isShowingSettings) {
            NavigationStack {
                AIStatusView()
                    .navigationTitle("Settings")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") {
                                isShowingSettings = false
                            }
                        }
                    }
            }
        }
        .sheet(item: $compactDetailSelection) { selection in
            NavigationStack {
                if let item = store.item(id: selection.id) {
                    LightbulbDetailView(item: item, onOpenItem: openItem, onOpenTag: openRouteMap) {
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
	        .safeAreaInset(edge: .bottom) {
	            if horizontalSizeClass != .regular {
	                CenterCaptureButton(isShowingCapture: $isShowingCapture)
	                    .padding(.top, 8)
	                    .padding(.bottom, 10)
	            }
	        }
	    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .inbox:
            InboxView(isShowingCapture: $isShowingCapture, onOpenItem: { item in
                store.selectedID = item.id
            }, onSettings: {
                isShowingSettings = true
            })
        case .search:
            SearchView(onOpenItem: { item in
                store.selectedID = item.id
            }, onOpenRouteMap: { tag in
                openRouteMap(tag)
            }, onSettings: {
                isShowingSettings = true
            })
        case .tags:
            TagsView(onOpenItem: { item in
                store.selectedID = item.id
            }, onOpenRouteMap: { tag in
                openRouteMap(tag)
            }, onSettings: {
                isShowingSettings = true
            })
        case .map:
            RelationshipGraphView(onOpenItem: { item in
                store.selectedID = item.id
            }, onSettings: {
                isShowingSettings = true
            })
        }
    }

    private func openItem(_ item: LightbulbItem) {
        store.selectedID = item.id
        if horizontalSizeClass != .regular {
            compactDetailSelection = CompactDetailSelection(id: item.id)
        }
    }

    private func openRouteMap(_ tag: LightbulbTag) {
        store.focusedMapTagID = tag.id
        selectedSection = .map
        compactDetailSelection = nil
    }
}

private struct CompactDetailSelection: Identifiable {
    let id: UUID
}

private struct SidebarView: View {
    @Environment(LightbulbStore.self) private var store
    @Binding var selectedSection: AppSection
    @Binding var isShowingCapture: Bool
    @Binding var isShowingSettings: Bool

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

                Button {
                    isShowingSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }

            Section("Recent") {
                ForEach(store.activeItems.prefix(8)) { item in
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

private struct CenterCaptureButton: View {
    @Binding var isShowingCapture: Bool

    var body: some View {
        Button {
            isShowingCapture = true
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .background(.orange.gradient, in: Circle())
                .shadow(color: .orange.opacity(0.32), radius: 18, x: 0, y: 8)
        }
        .accessibilityLabel("New Lightbulb")
        .accessibilityIdentifier("center-capture-button")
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
