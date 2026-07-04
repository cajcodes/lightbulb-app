import Foundation

enum SharedLightbulbPaths {
    static let appGroupIdentifier = "group.com.cajcodes.lightbulb"
    static let snapshotFilename = "widget-snapshot.json"
    static let actionDirectoryName = "WidgetActions"

    static func applicationDirectory(fileManager: FileManager = .default) -> URL? {
        fileManager
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appending(path: "Lightbulb", directoryHint: .isDirectory)
    }

    static func snapshotURL(fileManager: FileManager = .default) -> URL? {
        applicationDirectory(fileManager: fileManager)?
            .appending(path: snapshotFilename)
    }

    static func actionDirectory(fileManager: FileManager = .default) -> URL? {
        applicationDirectory(fileManager: fileManager)?
            .appending(path: actionDirectoryName, directoryHint: .isDirectory)
    }
}

struct WidgetSnapshot: Codable, Hashable, Sendable {
    var generatedAt: Date
    var spark: WidgetBulbSnapshot?
    var timelyCount: Int
    var pinnedLists: [WidgetCircuitSnapshot]
    var recentBulbs: [WidgetBulbSnapshot]

    static let empty = WidgetSnapshot(
        generatedAt: .distantPast,
        spark: nil,
        timelyCount: 0,
        pinnedLists: [],
        recentBulbs: []
    )
}

struct WidgetBulbSnapshot: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var title: String
    var excerpt: String
    var reason: String
    var circuitName: String
    var colorName: String
    var symbolName: String
    var isTimely: Bool
    var url: URL
}

struct WidgetCircuitSnapshot: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var colorName: String
    var symbolName: String
    var openItems: [WidgetBulbSnapshot]
    var url: URL
}

enum WidgetActionKind: String, Codable, Sendable {
    case completeListItem
}

struct WidgetAction: Codable, Sendable {
    var id: UUID
    var kind: WidgetActionKind
    var itemID: UUID
    var createdAt: Date

    init(id: UUID = UUID(), kind: WidgetActionKind, itemID: UUID, createdAt: Date = .now) {
        self.id = id
        self.kind = kind
        self.itemID = itemID
        self.createdAt = createdAt
    }
}

enum SharedSnapshotIO {
    static func readSnapshot(fileManager: FileManager = .default) -> WidgetSnapshot {
        guard let url = SharedLightbulbPaths.snapshotURL(fileManager: fileManager),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder.lightbulbShared.decode(WidgetSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }

    static func writeSnapshot(_ snapshot: WidgetSnapshot, fileManager: FileManager = .default) throws {
        guard let url = SharedLightbulbPaths.snapshotURL(fileManager: fileManager) else { return }
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder.lightbulbShared.encode(snapshot)
        try data.write(to: url, options: [.atomic])
    }

    static func enqueueAction(_ action: WidgetAction, fileManager: FileManager = .default) throws {
        guard let directory = SharedLightbulbPaths.actionDirectory(fileManager: fileManager) else { return }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(action.id.uuidString).json")
        let data = try JSONEncoder.lightbulbShared.encode(action)
        try data.write(to: url, options: [.atomic])
    }
}

private extension JSONEncoder {
    static var lightbulbShared: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var lightbulbShared: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
