import AppIntents
import SwiftUI
import WidgetKit

struct LightbulbWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
}

struct LightbulbWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> LightbulbWidgetEntry {
        LightbulbWidgetEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (LightbulbWidgetEntry) -> Void) {
        completion(LightbulbWidgetEntry(date: .now, snapshot: SharedSnapshotIO.readSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LightbulbWidgetEntry>) -> Void) {
        let snapshot = SharedSnapshotIO.readSnapshot()
        let nextRefresh = Calendar.current.date(byAdding: .hour, value: 6, to: .now) ?? .now.addingTimeInterval(21_600)
        completion(Timeline(entries: [LightbulbWidgetEntry(date: .now, snapshot: snapshot)], policy: .after(nextRefresh)))
    }
}

struct TodaySparkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.cajcodes.lightbulb.today-spark", provider: LightbulbWidgetProvider()) { entry in
            TodaySparkWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's Spark")
        .description("One resurfaced Lightbulb and a fast capture route.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct PinnedListWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.cajcodes.lightbulb.pinned-list", provider: LightbulbWidgetProvider()) { entry in
            PinnedListWidgetView(entry: entry)
        }
        .configurationDisplayName("Lightbulb List")
        .description("Check items from a pinned list.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct CaptureLightbulbControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.cajcodes.lightbulb.capture-control") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "lightbulb://capture")!)) {
                Label("Capture", systemImage: "lightbulb.fill")
            }
        }
        .displayName("Capture Lightbulb")
        .description("Open Lightbulb capture.")
    }
}

struct TodaySparkWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LightbulbWidgetEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Link(destination: URL(string: "lightbulb://capture")!) {
                Image(systemName: "lightbulb.fill")
                    .widgetAccentable()
            }
        case .accessoryRectangular:
            if let spark = entry.snapshot.spark {
                Link(destination: spark.url) {
                    Text(spark.title)
                        .lineLimit(2)
                }
            } else {
                Text("Capture something")
            }
        default:
            sparkCard
        }
    }

    private var sparkCard: some View {
        ZStack(alignment: .topLeading) {
            Color(lightbulbWidgetColorName: entry.snapshot.spark?.colorName ?? "orange")
                .opacity(0.16)
                .containerBackground(for: .widget) {
                    Color(lightbulbWidgetColorName: entry.snapshot.spark?.colorName ?? "orange").opacity(0.16)
                }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Today's Spark", systemImage: "sparkle.magnifyingglass")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Link(destination: URL(string: "lightbulb://capture")!) {
                        Image(systemName: "plus.circle.fill")
                    }
                    .font(.title3)
                }

                if let spark = entry.snapshot.spark {
                    Link(destination: spark.url) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(spark.title)
                                .font(.headline)
                                .lineLimit(2)
                            Text(spark.excerpt)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            if family == .systemMedium {
                                Text(spark.reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text("\(entry.snapshot.timelyCount) timely")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                } else {
                    Text("Nothing resurfaced today. Capture something.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
    }
}

struct PinnedListWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LightbulbWidgetEntry

    var body: some View {
        let list = entry.snapshot.pinnedLists.first
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(list?.name ?? "Pinned List", systemImage: list?.symbolName ?? "checklist")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Link(destination: list?.url ?? URL(string: "lightbulb://capture")!) {
                    Image(systemName: "arrow.up.forward.circle")
                }
            }

            if let list, !list.openItems.isEmpty {
                ForEach(list.openItems.prefix(family == .systemLarge ? 8 : 4)) { item in
                    HStack(spacing: 8) {
                        Button(intent: CompleteWidgetListItemIntent(itemID: item.id.uuidString)) {
                            Image(systemName: "circle")
                        }
                        .buttonStyle(.plain)
                        Text(item.title)
                            .font(.subheadline)
                            .lineLimit(1)
                    }
                }
            } else {
                Text("Pin a list circuit in Lightbulb.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .containerBackground(for: .widget) {
            Color.orange.opacity(0.12)
        }
    }
}

struct CompleteWidgetListItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Lightbulb List Item"
    static let openAppWhenRun = false

    @Parameter(title: "Item ID")
    var itemID: String

    init() {
        itemID = ""
    }

    init(itemID: String) {
        self.itemID = itemID
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: itemID) else { return .result() }
        try SharedSnapshotIO.enqueueAction(WidgetAction(kind: .completeListItem, itemID: id))
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@main
struct LightbulbWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodaySparkWidget()
        PinnedListWidget()
        _ControlWidgetAdaptor(CaptureLightbulbControlWidget())
    }
}

private extension Color {
    init(lightbulbWidgetColorName name: String) {
        switch name {
        case "teal": self = .teal
        case "blue": self = .blue
        case "green": self = .green
        case "pink": self = .pink
        case "indigo": self = .indigo
        case "mint": self = .mint
        case "red": self = .red
        case "cyan": self = .cyan
        case "purple": self = .purple
        default: self = .orange
        }
    }
}
