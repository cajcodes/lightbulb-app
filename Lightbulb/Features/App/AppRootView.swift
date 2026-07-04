import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case inbox = "Inbox"
    case search = "Search"
    case capture = "New"
    case circuits = "Circuits"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .inbox: "tray.full"
        case .search: "magnifyingglass"
        case .capture: "plus.circle.fill"
        case .circuits: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct AppRootView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedSection: AppSection = .inbox
    @State private var isShowingCapture = false
    @State private var isShowingSettings = false
    @State private var isShowingOnboarding = false
    @State private var compactDetailSelection: CompactDetailSelection?

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                if selectedSection == .circuits {
                    NavigationSplitView {
                        SidebarView(selectedSection: $selectedSection, isShowingCapture: $isShowingCapture, isShowingSettings: $isShowingSettings)
                    } detail: {
                        NavigationStack {
                            CircuitsView(onOpenItem: openItem) {
                                isShowingSettings = true
                            }
                        }
                    }
                } else {
                    NavigationSplitView {
                        SidebarView(selectedSection: $selectedSection, isShowingCapture: $isShowingCapture, isShowingSettings: $isShowingSettings)
                    } content: {
                        sectionContent
                            .navigationTitle(selectedSection.rawValue)
                            .toolbar {
                                ToolbarItem(placement: .topBarLeading) {
                                    regularSectionSwitcher
                                }
                            }
                    } detail: {
                        if let item = store.selectedItem {
                            LightbulbDetailView(item: item, onOpenItem: openItem, onOpenCircuit: openCircuit)
                        } else {
                            EmptyDetailView()
                        }
                    }
                }
            } else {
	                TabView(selection: tabSelection) {
	                    NavigationStack {
	                        InboxView(isShowingCapture: $isShowingCapture, onOpenItem: openItem) {
	                            isShowingSettings = true
                        }
                    }
                    .tabItem { Label("Inbox", systemImage: AppSection.inbox.symbol) }
                    .tag(AppSection.inbox)

                    NavigationStack {
                        SearchView(onOpenItem: openItem, onOpenCircuit: openCircuit) {
                            isShowingSettings = true
                        }
                    }
                    .tabItem { Label("Search", systemImage: AppSection.search.symbol) }
                    .tag(AppSection.search)

                    NavigationStack {
                        Color.clear
                            .accessibilityHidden(true)
                    }
                    .tabItem { Label("New", systemImage: AppSection.capture.symbol) }
                    .tag(AppSection.capture)

                    NavigationStack {
                        CircuitsView(onOpenItem: openItem) {
                            isShowingSettings = true
                        }
                    }
	                    .tabItem { Label("Circuits", systemImage: AppSection.circuits.symbol) }
	                    .tag(AppSection.circuits)
	                }
	                .toolbarBackground(Color(.systemGroupedBackground), for: .tabBar)
	                .toolbarBackground(.visible, for: .tabBar)
	            }
	        }
        .sheet(isPresented: $isShowingCapture) {
            CaptureComposerView()
        }
        .sheet(isPresented: $isShowingOnboarding) {
            OnboardingView {
                store.hasCompletedOnboarding = true
                isShowingOnboarding = false
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            NavigationStack {
                SettingsView(onOpenItem: openItem, onOpenCircuit: openCircuit)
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
        .onAppear {
            isShowingOnboarding = !store.hasCompletedOnboarding
            presentCaptureRequestIfNeeded()
        }
        .onChange(of: store.focusedCircuitID) { _, newValue in
            if newValue != nil {
                selectedSection = .circuits
            }
        }
        .onChange(of: store.shouldOpenCapture) { _, shouldOpen in
            guard shouldOpen else { return }
            presentCaptureRequestIfNeeded()
        }
        .task(id: store.capturePresentationRequestID) {
            presentCaptureRequestIfNeeded()
        }
        .sheet(item: $compactDetailSelection) { selection in
            NavigationStack {
                if let item = store.item(id: selection.id) {
                    LightbulbDetailView(item: item, onOpenItem: openItem, onOpenCircuit: openCircuit) {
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
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .capture:
            EmptyView()
        case .inbox:
            InboxView(isShowingCapture: $isShowingCapture, onOpenItem: { item in
                store.selectedID = item.id
            }, onSettings: {
                isShowingSettings = true
            })
        case .search:
            SearchView(onOpenItem: { item in
                store.selectedID = item.id
            }, onOpenCircuit: { circuit in
                openCircuit(circuit)
            }, onSettings: {
                isShowingSettings = true
            })
        case .circuits:
            CircuitsView(onOpenItem: { item in
                store.selectedID = item.id
            }, onSettings: {
                isShowingSettings = true
            })
        }
    }

    private var regularSectionSwitcher: some View {
        Menu {
            Button {
                isShowingCapture = true
            } label: {
                Label("New Lightbulb", systemImage: AppSection.capture.symbol)
            }

            Divider()

            ForEach(AppSection.allCases.filter { $0 != .capture }) { section in
                Button {
                    selectedSection = section
                } label: {
                    Label(section.rawValue, systemImage: section.symbol)
                }
            }

            Divider()

            Button {
                isShowingSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        } label: {
            Label("Views", systemImage: selectedSection.symbol)
        }
        .accessibilityIdentifier("regular-section-switcher")
    }

    private func openItem(_ item: LightbulbItem) {
        store.selectedID = item.id
        if horizontalSizeClass != .regular {
            compactDetailSelection = CompactDetailSelection(id: item.id)
        }
    }

    private func openCircuit(_ circuit: LightbulbCircuit) {
        store.focusedCircuitID = circuit.id
        selectedSection = .circuits
        compactDetailSelection = nil
    }

    private func presentCaptureRequestIfNeeded() {
        guard store.shouldOpenCapture || store.capturePresentationRequestID != nil else { return }
        isShowingCapture = true
        store.consumeCapturePresentationRequest()
    }

    private var tabSelection: Binding<AppSection> {
        Binding {
            selectedSection
        } set: { newValue in
            if newValue == .capture {
                isShowingCapture = true
            } else {
                selectedSection = newValue
            }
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
                ForEach(AppSection.allCases.filter { $0 != .capture }) { section in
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

private struct EmptyDetailView: View {
    var body: some View {
        ContentUnavailableView("No Lightbulb Selected", systemImage: "lightbulb", description: Text("Capture something or pick an item from the list."))
    }
}

private struct OnboardingView: View {
    let finish: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                OnboardingCard(symbol: "plus.circle.fill", title: "Capture First", text: "Save the rough thought before deciding what it is.")
                OnboardingCard(symbol: "square.grid.2x2", title: "Add the Surfaces", text: "Widgets, Share Sheet, and Shortcuts make Lightbulb useful outside the app.")
                OnboardingCard(symbol: "lock.shield", title: "Private by Default", text: "Your library stays on your devices, with export and optional app lock when you want them.")
                Spacer()
            }
            .padding(22)
            .navigationTitle("Lightbulb")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Done", action: finish)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: finish) {
                    Text("Start Capturing")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .padding()
                .background(.thinMaterial)
            }
        }
    }
}

private struct OnboardingCard: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.orange)
                .frame(width: 42, height: 42)
                .background(.orange.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
