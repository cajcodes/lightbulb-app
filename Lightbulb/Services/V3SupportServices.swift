import CoreSpotlight
import Foundation
import LinkPresentation
import UniformTypeIdentifiers
import UserNotifications

enum CaptureSourceText {
    static func text(for item: LightbulbItem) -> String {
        let attachmentText = item.attachments
            .flatMap { [$0.originalName, $0.ocrText, $0.imageDescription] }
            .joined(separator: " ")
        return [
            item.rawText,
            item.userTitle,
            item.userNotes,
            item.linkURL?.absoluteString ?? "",
            item.linkMetadataTitle,
            item.linkMetadataSummary,
            attachmentText
        ]
        .joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum CaptureListHeuristics {
    static func hasAnyListSignal(item: LightbulbItem) -> Bool {
        hasAnyListSignal(text: CaptureSourceText.text(for: item), intent: item.captureIntent, kind: item.captureKind)
    }

    static func hasGrocerySignal(item: LightbulbItem) -> Bool {
        hasGrocerySignal(text: CaptureSourceText.text(for: item), intent: item.captureIntent, kind: item.captureKind)
    }

    static func hasTodoSignal(item: LightbulbItem) -> Bool {
        hasTodoSignal(text: CaptureSourceText.text(for: item), intent: item.captureIntent, kind: item.captureKind)
    }

    static func hasAnyListSignal(text: String, intent: String = "", kind: String = "") -> Bool {
        hasGrocerySignal(text: text, intent: intent, kind: kind) ||
            hasTodoSignal(text: text, intent: intent, kind: kind) ||
            containsAnyPhrase(
                in: normalized(text),
                phrases: [
                    "shopping list",
                    "grocery list",
                    "task list",
                    "packing list",
                    "checklist",
                    "need to get",
                    "need to buy"
                ]
            ) ||
            normalized(intent) == "buy" ||
            normalized(kind) == "list item"
    }

    static func hasGrocerySignal(text: String, intent: String = "", kind: String = "") -> Bool {
        let normalizedText = normalized(text)
        if containsAnyPhrase(
            in: normalizedText,
            phrases: [
                "grocery",
                "groceries",
                "grocery shopping",
                "shopping list",
                "supermarket"
            ]
        ) {
            return true
        }

        let groceryItemCount = groceryItems.filter { containsWord($0, in: normalizedText) }.count
        if groceryItemCount >= 2 { return true }
        if groceryItemCount == 1 {
            if looksLikeBareGroceryItem(normalizedText) { return true }
            return containsAnyPhrase(
                in: normalizedText,
                phrases: ["buy", "pick up", "need to buy", "need to get", "out of", "shopping"]
            ) || normalized(intent) == "buy" || normalized(kind) == "list item"
        }
        return false
    }

    static func hasTodoSignal(text: String, intent: String = "", kind: String = "") -> Bool {
        let normalizedText = normalized(text)
        if containsAnyPhrase(
            in: normalizedText,
            phrases: [
                "todo",
                "to do",
                "task list",
                "checklist",
                "pick up",
                "remind me to"
            ]
        ) {
            return true
        }
        if normalized(kind) == "task" || normalized(kind) == "list item" {
            return true
        }
        return normalized(intent) == "buy" && !hasGrocerySignal(text: text, intent: intent, kind: kind)
    }

    static func matchesListCircuit(named name: String, item: LightbulbItem) -> Bool {
        let normalizedName = normalized(name)
        if isGroceryCircuitName(normalizedName) {
            return hasGrocerySignal(item: item)
        }
        if isTodoCircuitName(normalizedName) {
            return hasTodoSignal(item: item)
        }
        return hasAnyListSignal(item: item) &&
            containsAnyPhrase(in: normalized(CaptureSourceText.text(for: item)), phrases: [normalizedName])
    }

    static func inferredCircuitKind(for name: String, item: LightbulbItem) -> LightbulbCircuitKind {
        let normalizedName = normalized(name)
        if matchesListCircuit(named: name, item: item) ||
            (hasAnyListSignal(item: item) && normalizedName.contains("list")) ||
            (hasAnyListSignal(item: item) && normalizedName.contains("checklist")) {
            return .list
        }
        return .idea
    }

    private static let groceryItems = [
        "milk", "eggs", "coffee", "bread", "banana", "bananas", "beans",
        "paper towels", "cheese", "butter", "rice", "pasta", "cereal",
        "yogurt", "lettuce", "tomatoes", "apples", "chicken"
    ]

    private static let groceryQuantityWords: Set<String> = [
        "a", "an", "the", "some", "one", "two", "three", "four", "five",
        "can", "cans", "bag", "bags", "box", "boxes", "jar", "jars",
        "bottle", "bottles", "pack", "packs", "lb", "lbs", "pound", "pounds",
        "dozen"
    ]

    private static let groceryDescriptorWords: Set<String> = [
        "black", "red", "white", "green", "brown", "whole", "skim", "oat",
        "almond", "canned", "frozen", "fresh", "organic", "dry", "dried",
        "sliced", "shredded", "plain", "greek"
    ]

    private static func normalized(_ value: String) -> String {
        TagNormalizer.normalized(value)
    }

    private static func isGroceryCircuitName(_ normalizedName: String) -> Bool {
        normalizedName.contains("grocery") || normalizedName.contains("groceries") || normalizedName.contains("shopping")
    }

    private static func isTodoCircuitName(_ normalizedName: String) -> Bool {
        normalizedName.contains("todo") ||
            normalizedName.contains("to do") ||
            normalizedName.contains("task") ||
            normalizedName.contains("checklist")
    }

    private static func containsAnyPhrase(in text: String, phrases: [String]) -> Bool {
        phrases.contains { phrase in
            let normalizedPhrase = normalized(phrase)
            guard !normalizedPhrase.isEmpty else { return false }
            return text.range(
                of: #"(^|\W)\#(NSRegularExpression.escapedPattern(for: normalizedPhrase))(\W|$)"#,
                options: .regularExpression
            ) != nil
        }
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        text.range(
            of: #"(^|\W)\#(NSRegularExpression.escapedPattern(for: normalized(word)))(\W|$)"#,
            options: .regularExpression
        ) != nil
    }

    private static func looksLikeBareGroceryItem(_ text: String) -> Bool {
        let tokens = text
            .split(separator: " ")
            .map(String.init)
            .filter { token in
                Int(token) == nil && !groceryQuantityWords.contains(token)
            }
        guard !tokens.isEmpty, tokens.count <= 3 else { return false }

        let compact = tokens.joined(separator: " ")
        let normalizedItems = groceryItems.map(normalized)
        if normalizedItems.contains(compact) { return true }

        for item in normalizedItems {
            guard compact.hasSuffix(" \(item)") else { continue }
            let prefix = compact.dropLast(item.count).trimmingCharacters(in: .whitespaces)
            guard !prefix.isEmpty else { return true }
            let prefixTokens = prefix.split(separator: " ").map(String.init)
            if prefixTokens.allSatisfy({ groceryDescriptorWords.contains($0) }) {
                return true
            }
        }
        return false
    }
}

enum CaptureFacetHeuristics {
    static func hasAISignal(item: LightbulbItem) -> Bool {
        hasAISignal(text: CaptureSourceText.text(for: item))
    }

    static func hasAISignal(text: String) -> Bool {
        containsAnyPhrase(
            in: normalized(text),
            phrases: aiEvidencePhrases
        )
    }

    static func filteredFacets(_ values: [String], item: LightbulbItem) -> [String] {
        filteredFacets(values, sourceText: CaptureSourceText.text(for: item))
    }

    static func filteredFacets(_ values: [String], sourceText: String) -> [String] {
        guard !hasAISignal(text: sourceText) else { return values }
        return values.filter { !isWeakAIName($0) }
    }

    static func filteredCircuitNames(_ values: [String], item: LightbulbItem) -> [String] {
        filteredCircuitNames(values, sourceText: CaptureSourceText.text(for: item))
    }

    static func filteredCircuitNames(_ values: [String], sourceText: String) -> [String] {
        guard !hasAISignal(text: sourceText) else { return values }
        return values.filter { !isWeakAIName($0) }
    }

    static func allowsCircuitName(_ name: String, item: LightbulbItem) -> Bool {
        allowsCircuitName(name, sourceText: CaptureSourceText.text(for: item))
    }

    static func allowsCircuitName(_ name: String, sourceText: String) -> Bool {
        !isWeakAIName(name) || hasAISignal(text: sourceText)
    }

    static func isWeakAIName(_ name: String) -> Bool {
        let normalizedName = normalized(name)
        return weakAINames.contains(normalizedName) || TagNormalizer.areSimilar(normalizedName, "ai")
    }

    private static let aiEvidencePhrases = [
        "ai",
        "artificial intelligence",
        "machine learning",
        "machine intelligence",
        "llm",
        "large language model",
        "chatgpt",
        "openai",
        "claude",
        "gemini",
        "foundation model",
        "foundation models",
        "generative ai",
        "neural network",
        "prompt engineering",
        "apple intelligence"
    ]

    private static let weakAINames: Set<String> = Set(aiEvidencePhrases.map { TagNormalizer.normalized($0) })

    private static func normalized(_ value: String) -> String {
        TagNormalizer.normalized(value)
    }

    private static func containsAnyPhrase(in text: String, phrases: [String]) -> Bool {
        phrases.contains { phrase in
            let normalizedPhrase = normalized(phrase)
            guard !normalizedPhrase.isEmpty else { return false }
            return text.range(
                of: #"(^|\W)\#(NSRegularExpression.escapedPattern(for: normalizedPhrase))(\W|$)"#,
                options: .regularExpression
            ) != nil
        }
    }
}

struct MeaningVectorSidecar {
    private struct Archive: Codable {
        var schemaVersion: Int
        var vectors: [String: StoredVector]
    }

    private struct StoredVector: Codable {
        var model: String
        var values: [Float]
    }

    func load(from url: URL, fileManager: FileManager) -> [UUID: (values: [Double], model: String)] {
        guard fileManager.fileExists(atPath: url.path(percentEncoded: false)),
              let data = try? Data(contentsOf: url),
              let archive = try? PropertyListDecoder().decode(Archive.self, from: data) else {
            return [:]
        }

        var result: [UUID: (values: [Double], model: String)] = [:]
        for (key, stored) in archive.vectors {
            guard let id = UUID(uuidString: key), !stored.values.isEmpty else { continue }
            result[id] = (stored.values.map(Double.init), stored.model)
        }
        return result
    }

    func save(items: [LightbulbItem], to url: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var vectors: [String: StoredVector] = [:]
        for item in items where !item.meaningVector.isEmpty {
            vectors[item.id.uuidString] = StoredVector(
                model: item.meaningVectorModel,
                values: item.meaningVector.map(Float.init)
            )
        }
        let archive = Archive(schemaVersion: 1, vectors: vectors)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(archive)
        try data.write(to: url, options: [.atomic])
    }
}

struct ArchiveSnapshotStore {
    let fileManager: FileManager
    let snapshotsDirectory: URL
    let maximumSnapshots: Int

    func rotateCurrentArchiveIfNeeded(at archiveURL: URL) throws {
        guard fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false)) else { return }
        try fileManager.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true)

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let existingToday = try snapshotURLs().contains { url in
            let attributes = try? fileManager.attributesOfItem(atPath: url.path(percentEncoded: false))
            guard let modifiedAt = attributes?[.modificationDate] as? Date else { return false }
            return calendar.isDate(modifiedAt, inSameDayAs: today)
        }
        guard !existingToday else { return }

        let filename = "lightbulbs-\(Self.snapshotDateFormatter.string(from: .now)).json"
        let destination = snapshotsDirectory.appending(path: filename)
        if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
            try? fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: archiveURL, to: destination)
        try pruneSnapshots()
    }

    func newestDecodableSnapshot() -> (archive: LightbulbArchive, url: URL)? {
        for url in (try? snapshotURLs()) ?? [] {
            guard let data = try? Data(contentsOf: url),
                  let archive = try? JSONDecoder.lightbulbV3.decode(LightbulbArchive.self, from: data) else {
                continue
            }
            return (archive, url)
        }
        return nil
    }

    private func snapshotURLs() throws -> [URL] {
        guard fileManager.fileExists(atPath: snapshotsDirectory.path(percentEncoded: false)) else {
            return []
        }
        return try fileManager
            .contentsOfDirectory(at: snapshotsDirectory, includingPropertiesForKeys: [.contentModificationDateKey])
            .filter { $0.pathExtension == "json" }
            .sorted { lhs, rhs in
                let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lhsDate > rhsDate
            }
    }

    private func pruneSnapshots() throws {
        let snapshots = try snapshotURLs()
        guard snapshots.count > maximumSnapshots else { return }
        for url in snapshots.dropFirst(maximumSnapshots) {
            try? fileManager.removeItem(at: url)
        }
    }

    private static let snapshotDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()
}

struct SpotlightIndexingService {
    func updateIndex(
        items: [LightbulbItem],
        circuitsByItemID: [UUID: [LightbulbCircuit]],
        isEnabled: Bool
    ) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        if !isEnabled {
            try? await CSSearchableIndex.default().deleteAllSearchableItems()
            return
        }

        let activeItems = items.filter { !$0.isArchived && !$0.isCompleted }
        let searchableItems = activeItems.map { item in
            let circuits = circuitsByItemID[item.id] ?? []
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = item.displayTitle
            attributes.contentDescription = item.generatedSummary.isEmpty ? item.rawText : item.generatedSummary
            attributes.keywords = Array(Set(item.generatedTags + item.extractedEntities + item.suggestedTopics + circuits.map(\.name)))
            attributes.url = URL(string: "lightbulb://bulb/\(item.id.uuidString)")
            let searchable = CSSearchableItem(
                uniqueIdentifier: item.id.uuidString,
                domainIdentifier: "com.cajcodes.lightbulb.bulbs",
                attributeSet: attributes
            )
            searchable.expirationDate = .distantFuture
            return searchable
        }

        try? await CSSearchableIndex.default().indexSearchableItems(searchableItems)
        let activeIDs = Set(activeItems.map { $0.id.uuidString })
        let archivedIDs = items
            .filter { ($0.isArchived || $0.isCompleted) && !activeIDs.contains($0.id.uuidString) }
            .map { $0.id.uuidString }
        if !archivedIDs.isEmpty {
            try? await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: archivedIDs)
        }
    }

    func clear() async {
        try? await CSSearchableIndex.default().deleteAllSearchableItems()
    }
}

struct TimelyNotificationCoordinator {
    struct Settings: Sendable {
        var nudgesEnabled: Bool
        var dailyDigestEnabled: Bool
        var hideContent: Bool
        var digestHour: Int
        var digestMinute: Int
    }

    func refresh(items: [LightbulbItem], settings: Settings) async {
        guard settings.nudgesEnabled || settings.dailyDigestEnabled else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: pendingIdentifiers(from: items))
            return
        }

        let center = UNUserNotificationCenter.current()
        let authorization = await authorizationStatus(center: center)
        guard authorization == .authorized || authorization == .provisional else { return }

        if settings.nudgesEnabled {
            await scheduleSingleNudgeIfNeeded(items: items, center: center, hideContent: settings.hideContent)
        }
        if settings.dailyDigestEnabled {
            await scheduleDailyDigest(items: items, center: center, settings: settings)
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
    }

    private func scheduleSingleNudgeIfNeeded(items: [LightbulbItem], center: UNUserNotificationCenter, hideContent: Bool) async {
        let todayPrefix = "lightbulb-nudge-\(Self.dayFormatter.string(from: .now))"
        let pending = await center.pendingNotificationRequests()
        guard !pending.contains(where: { $0.identifier.hasPrefix(todayPrefix) }) else { return }

        let cutoff = Date.now.addingTimeInterval(-2 * 86_400)
        guard let item = items
            .filter({ !$0.isArchived && !$0.isCompleted && $0.timelyNotificationScheduledAt == nil })
            .filter({ $0.timeSensitivity == "now" || ($0.timeSensitivity == "soon" && $0.createdAt <= cutoff) })
            .sorted(by: { $0.createdAt < $1.createdAt })
            .first else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Lightbulb"
        content.body = hideContent ? "You have something timely saved." : "You wanted to remember: \(item.displayTitle)"
        content.sound = .default
        content.userInfo = ["url": "lightbulb://bulb/\(item.id.uuidString)"]

        let trigger = UNCalendarNotificationTrigger(dateMatching: civilizedDateComponents(), repeats: false)
        let request = UNNotificationRequest(
            identifier: "\(todayPrefix)-\(item.id.uuidString)",
            content: content,
            trigger: trigger
        )
        try? await center.add(request)
    }

    private func scheduleDailyDigest(items: [LightbulbItem], center: UNUserNotificationCenter, settings: Settings) async {
        let timelyCount = items.filter { !$0.isArchived && !$0.isCompleted && ($0.timeSensitivity == "now" || $0.timeSensitivity == "soon") }.count
        guard timelyCount > 0 else { return }
        center.removePendingNotificationRequests(withIdentifiers: ["lightbulb-daily-digest"])

        let content = UNMutableNotificationContent()
        content.title = "Lightbulb"
        content.body = settings.hideContent ? "Your daily Lightbulb digest is ready." : "\(timelyCount) timely saved \(timelyCount == 1 ? "thought" : "thoughts") today."
        content.sound = .default
        content.userInfo = ["url": "lightbulb://capture"]

        var components = DateComponents()
        components.hour = settings.digestHour
        components.minute = settings.digestMinute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: "lightbulb-daily-digest", content: content, trigger: trigger))
    }

    private func authorizationStatus(center: UNUserNotificationCenter) async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    private func pendingIdentifiers(from items: [LightbulbItem]) -> [String] {
        items.map { "lightbulb-nudge-\($0.id.uuidString)" } + ["lightbulb-daily-digest"]
    }

    private func civilizedDateComponents() -> DateComponents {
        let calendar = Calendar.current
        let now = Date()
        var target = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: now) ?? now.addingTimeInterval(900)
        if target <= now {
            target = calendar.date(byAdding: .day, value: 1, to: target) ?? now.addingTimeInterval(86_400)
        }
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: target)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

struct LinkMetadataFetcher {
    func metadata(for url: URL) async -> (title: String, summary: String)? {
        await withCheckedContinuation { continuation in
            let provider = LPMetadataProvider()
            provider.timeout = 4
            provider.startFetchingMetadata(for: url) { metadata, _ in
                guard let metadata else {
                    continuation.resume(returning: nil)
                    return
                }
                let title = metadata.title ?? ""
                let summary = metadata.originalURL?.host() ?? metadata.url?.host() ?? ""
                continuation.resume(returning: (title, summary))
            }
        }
    }
}

struct LibraryExporter {
    let fileManager: FileManager

    func writeJSONZip(archiveData: Data, attachmentsDirectory: URL, to destination: URL) throws {
        var entries = [ZipEntry(name: "lightbulbs.json", data: archiveData)]
        if fileManager.fileExists(atPath: attachmentsDirectory.path(percentEncoded: false)) {
            let attachmentURLs = try fileManager.contentsOfDirectory(at: attachmentsDirectory, includingPropertiesForKeys: nil)
            for url in attachmentURLs where !url.hasDirectoryPath {
                entries.append(ZipEntry(name: "Attachments/\(url.lastPathComponent)", data: try Data(contentsOf: url)))
            }
        }
        try SimpleZipWriter.write(entries: entries, to: destination)
    }

    func writeMarkdown(items: [LightbulbItem], circuits: [LightbulbCircuit], circuitsByItemID: [UUID: [LightbulbCircuit]], to destination: URL) throws {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let grouped = Dictionary(grouping: items.filter { !$0.isArchived }) { item -> String in
            circuitsByItemID[item.id]?.first?.name ?? "Inbox"
        }

        for (name, groupItems) in grouped {
            let safeName = name.replacingOccurrences(of: "/", with: "-")
            let url = destination.appending(path: "\(safeName).md")
            let body = markdownDocument(title: name, items: groupItems.sorted { $0.createdAt > $1.createdAt })
            try body.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func markdownDocument(title: String, items: [LightbulbItem]) -> String {
        var lines = ["# \(title)", ""]
        for item in items {
            lines.append("## \(item.displayTitle)")
            lines.append("")
            lines.append("- Saved: \(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
            if let link = item.linkURL {
                lines.append("- Link: \(link.absoluteString)")
            }
            lines.append("")
            lines.append(item.rawText)
            if !item.userNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("")
                lines.append("Notes: \(item.userNotes)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

private struct ZipEntry {
    var name: String
    var data: Data
}

private enum SimpleZipWriter {
    static func write(entries: [ZipEntry], to destination: URL) throws {
        var fileData = Data()
        var centralDirectory = Data()
        for entry in entries {
            let localOffset = UInt32(fileData.count)
            let nameData = Data(entry.name.utf8)
            let crc = CRC32.checksum(entry.data)
            let size = UInt32(entry.data.count)

            appendLocalHeader(to: &fileData, nameData: nameData, crc: crc, size: size)
            fileData.append(nameData)
            fileData.append(entry.data)

            appendCentralDirectoryHeader(to: &centralDirectory, nameData: nameData, crc: crc, size: size, localOffset: localOffset)
            centralDirectory.append(nameData)
        }

        let centralOffset = UInt32(fileData.count)
        let centralSize = UInt32(centralDirectory.count)
        fileData.append(centralDirectory)
        appendEndOfCentralDirectory(to: &fileData, entryCount: UInt16(entries.count), centralSize: centralSize, centralOffset: centralOffset)
        try fileData.write(to: destination, options: [.atomic])
    }

    private static func appendLocalHeader(to data: inout Data, nameData: Data, crc: UInt32, size: UInt32) {
        data.appendUInt32(0x04034b50)
        data.appendUInt16(20)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt32(crc)
        data.appendUInt32(size)
        data.appendUInt32(size)
        data.appendUInt16(UInt16(nameData.count))
        data.appendUInt16(0)
    }

    private static func appendCentralDirectoryHeader(to data: inout Data, nameData: Data, crc: UInt32, size: UInt32, localOffset: UInt32) {
        data.appendUInt32(0x02014b50)
        data.appendUInt16(20)
        data.appendUInt16(20)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt32(crc)
        data.appendUInt32(size)
        data.appendUInt32(size)
        data.appendUInt16(UInt16(nameData.count))
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt32(0)
        data.appendUInt32(localOffset)
    }

    private static func appendEndOfCentralDirectory(to data: inout Data, entryCount: UInt16, centralSize: UInt32, centralOffset: UInt32) {
        data.appendUInt32(0x06054b50)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(entryCount)
        data.appendUInt16(entryCount)
        data.appendUInt32(centralSize)
        data.appendUInt32(centralOffset)
        data.appendUInt16(0)
    }
}

enum SimpleZipReader {
    static func data(named requestedName: String, in archive: Data) throws -> Data {
        var offset = 0
        while offset + 30 <= archive.count {
            let signature = archive.uint32(at: offset)
            guard signature == 0x04034b50 else { break }
            let method = archive.uint16(at: offset + 8)
            let compressedSize = Int(archive.uint32(at: offset + 18))
            let uncompressedSize = Int(archive.uint32(at: offset + 22))
            let nameLength = Int(archive.uint16(at: offset + 26))
            let extraLength = Int(archive.uint16(at: offset + 28))
            let nameStart = offset + 30
            let dataStart = nameStart + nameLength + extraLength
            let dataEnd = dataStart + compressedSize
            guard nameStart + nameLength <= archive.count, dataEnd <= archive.count else { break }
            let nameData = archive[nameStart..<(nameStart + nameLength)]
            let name = String(decoding: nameData, as: UTF8.self)
            if name == requestedName {
                guard method == 0, compressedSize == uncompressedSize else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return Data(archive[dataStart..<dataEnd])
            }
            offset = dataEnd
        }
        throw CocoaError(.fileNoSuchFile)
    }
}

private enum CRC32 {
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffff_ffff
    }

    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 {
            crc = (crc & 1) == 1 ? 0xedb8_8320 ^ (crc >> 1) : crc >> 1
        }
        return crc
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        var little = value.littleEndian
        append(Data(bytes: &little, count: MemoryLayout<UInt16>.size))
    }

    mutating func appendUInt32(_ value: UInt32) {
        var little = value.littleEndian
        append(Data(bytes: &little, count: MemoryLayout<UInt32>.size))
    }

    func uint16(at offset: Int) -> UInt16 {
        let slice = self[offset..<(offset + 2)]
        return slice.enumerated().reduce(UInt16(0)) { partial, pair in
            partial | (UInt16(pair.element) << UInt16(pair.offset * 8))
        }
    }

    func uint32(at offset: Int) -> UInt32 {
        let slice = self[offset..<(offset + 4)]
        return slice.enumerated().reduce(UInt32(0)) { partial, pair in
            partial | (UInt32(pair.element) << UInt32(pair.offset * 8))
        }
    }
}

extension JSONEncoder {
    static var lightbulbV3: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var lightbulbV3: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
