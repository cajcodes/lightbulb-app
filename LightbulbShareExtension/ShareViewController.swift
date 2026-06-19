import UniformTypeIdentifiers
import UIKit

final class ShareViewController: UIViewController {
    private let iconView = UIImageView(image: UIImage(systemName: "lightbulb.fill"))
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let countdownLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
        Task {
            await importSharedContent()
        }
    }

    private func configureView() {
        view.backgroundColor = .systemBackground

        iconView.tintColor = .systemOrange
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .preferredFont(forTextStyle: .title2).bold()
        titleLabel.textAlignment = .center
        titleLabel.text = "Saving to Lightbulb"
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 3
        detailLabel.text = "Reading the shared item."
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        countdownLabel.font = .monospacedDigitSystemFont(ofSize: 42, weight: .semibold)
        countdownLabel.textAlignment = .center
        countdownLabel.text = "2"
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, detailLabel, countdownLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(stack)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func importSharedContent() async {
        do {
            var draft = ShareImportDraft()
            let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
            for item in items {
                draft.addText(item.attributedTitle?.string)
                draft.addText(item.attributedContentText?.string)
                for provider in item.attachments ?? [] {
                    await load(provider: provider, into: &draft)
                }
            }

            guard draft.hasContent else {
                showFailure("Nothing shareable was found.")
                return
            }

            detailLabel.text = draft.previewText
            countdownLabel.text = "2"
            try await Task.sleep(nanoseconds: 1_000_000_000)
            countdownLabel.text = "1"
            try await Task.sleep(nanoseconds: 1_000_000_000)

            let savedAttachmentCount = try ShareArchiveWriter().save(draft: draft)
            titleLabel.text = "Saved"
            detailLabel.text = savedAttachmentCount == 0 ? "Captured the shared text or link." : "Captured with \(savedAttachmentCount) attachment\(savedAttachmentCount == 1 ? "" : "s")."
            countdownLabel.text = "✓"
            try await Task.sleep(nanoseconds: 350_000_000)
            extensionContext?.completeRequest(returningItems: nil)
        } catch {
            showFailure(error.localizedDescription)
        }
    }

    private func showFailure(_ message: String) {
        titleLabel.text = "Couldn’t Save"
        detailLabel.text = message
        countdownLabel.text = "!"
    }

    private func load(provider: NSItemProvider, into draft: inout ShareImportDraft) async {
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await Self.loadURL(from: provider) {
            draft.addURL(url)
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
           let string = await Self.loadString(from: provider) {
            draft.addText(string)
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let attachment = await Self.loadImageAttachment(from: provider, preferredName: provider.suggestedName) {
            draft.attachments.append(attachment)
            return
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let attachment = await Self.loadFileAttachment(from: provider, typeIdentifier: UTType.fileURL.identifier, preferredName: provider.suggestedName) {
            draft.attachments.append(attachment)
        }
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: NSURL.self) { object, _ in
                continuation.resume(returning: object as? URL ?? (object as? NSURL).map { $0 as URL })
            }
        }
    }

    private static func loadString(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: NSString.self) { object, _ in
                continuation.resume(returning: object as? String ?? (object as? NSString).map { $0 as String })
            }
        }
    }

    private static func loadImageAttachment(from provider: NSItemProvider, preferredName: String?) async -> SharedDraftAttachment? {
        await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let image = object as? UIImage else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: imageAttachment(from: image, preferredName: preferredName))
            }
        }
    }

    private static func loadFileAttachment(from provider: NSItemProvider, typeIdentifier: String, preferredName: String?) async -> SharedDraftAttachment? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url, let data = try? Data(contentsOf: url) else {
                    continuation.resume(returning: nil)
                    return
                }
                let type = UTType(filenameExtension: url.pathExtension)
                continuation.resume(returning: SharedDraftAttachment(
                    kind: type?.conforms(to: .image) == true ? "image" : "file",
                    originalName: normalizedName(preferredName, fallback: url.lastPathComponent),
                    mimeType: type?.preferredMIMEType ?? "application/octet-stream",
                    data: data
                ))
            }
        }
    }

    nonisolated private static func imageAttachment(from image: UIImage, preferredName: String?) -> SharedDraftAttachment? {
        guard let data = image.jpegData(compressionQuality: 0.92) else { return nil }
        return SharedDraftAttachment(
            kind: "image",
            originalName: normalizedName(preferredName, fallback: "shared-image.jpg"),
            mimeType: "image/jpeg",
            data: data
        )
    }

    nonisolated private static func normalizedName(_ name: String?, fallback: String) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fallback : trimmed
    }
}

private extension UIFont {
    func bold() -> UIFont {
        withTraits(.traitBold)
    }

    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

private struct ShareImportDraft {
    var textParts: [String] = []
    var linkURL: URL?
    var attachments: [SharedDraftAttachment] = []

    var hasContent: Bool {
        !rawText.isEmpty || linkURL != nil || !attachments.isEmpty
    }

    var rawText: String {
        let parts = textParts + [linkURL?.absoluteString].compactMap { $0 }
        return parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var previewText: String {
        if !rawText.isEmpty {
            return rawText.split(separator: "\n").prefix(2).joined(separator: "\n")
        }
        return "\(attachments.count) attachment\(attachments.count == 1 ? "" : "s") ready."
    }

    mutating func addText(_ text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, !textParts.contains(trimmed) else { return }
        textParts.append(trimmed)
    }

    mutating func addURL(_ url: URL?) {
        guard let url else { return }
        if linkURL == nil {
            linkURL = url
        }
    }
}

private struct SharedDraftAttachment {
    var kind: String
    var originalName: String
    var mimeType: String
    var data: Data
}

private struct ShareArchiveWriter {
    private let appGroupIdentifier = "group.com.cajcodes.lightbulb"
    private let fileManager = FileManager.default

    func save(draft: ShareImportDraft) throws -> Int {
        guard let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            throw ShareSaveError.missingSharedContainer
        }

        let appDirectory = groupURL.appending(path: "Lightbulb", directoryHint: .isDirectory)
        let attachmentsDirectory = appDirectory.appending(path: "Attachments", directoryHint: .isDirectory)
        let archiveURL = appDirectory.appending(path: "lightbulbs.json")
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)

        let attachments = try draft.attachments.map { attachment in
            try persist(attachment, in: attachmentsDirectory)
        }

        let now = Date()
        var provenance = [
            SharedProvenanceFact(label: "Captured", value: now.formatted(date: .abbreviated, time: .shortened), inferred: false),
            SharedProvenanceFact(label: "Source", value: "Share Sheet", inferred: false)
        ]
        if let linkURL = draft.linkURL {
            provenance.append(SharedProvenanceFact(label: "Shared Link", value: linkURL.absoluteString, inferred: false))
        }
        if !attachments.isEmpty {
            provenance.append(SharedProvenanceFact(label: "Attachments", value: "\(attachments.count)", inferred: false))
        }

        var archive = try loadArchive(from: archiveURL)
        let item = SharedLightbulbItem(
            rawText: draft.rawText,
            linkURL: draft.linkURL,
            sourceApp: "Share Sheet",
            sourceURL: draft.linkURL,
            attachments: attachments,
            enrichmentState: "pending",
            enrichmentMessage: "Shared capture saved. Open Lightbulb to enrich it.",
            createdAt: now,
            updatedAt: now,
            provenance: provenance
        )
        archive.items.insert(item, at: 0)
        let data = try JSONEncoder.lightbulbShare.encode(archive)
        try data.write(to: archiveURL, options: [.atomic])
        return attachments.count
    }

    private func persist(_ attachment: SharedDraftAttachment, in directory: URL) throws -> SharedLightbulbAttachment {
        let ext = UTType(mimeType: attachment.mimeType)?.preferredFilenameExtension
            ?? URL(fileURLWithPath: attachment.originalName).pathExtension
        let safeExtension = ext.isEmpty ? "dat" : ext
        let filename = "\(UUID().uuidString).\(safeExtension)"
        let url = directory.appending(path: filename)
        try attachment.data.write(to: url, options: [.atomic])
        return SharedLightbulbAttachment(
            kind: attachment.kind,
            filename: filename,
            originalName: attachment.originalName,
            mimeType: attachment.mimeType,
            byteCount: attachment.data.count,
            imageDescription: attachment.kind == "image" ? "Image captured from the Share Sheet. Lightbulb will analyze it when opened." : ""
        )
    }

    private func loadArchive(from url: URL) throws -> SharedLightbulbArchive {
        guard fileManager.fileExists(atPath: url.path(percentEncoded: false)) else {
            return SharedLightbulbArchive(schemaVersion: 2, items: [])
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder.lightbulbShare.decode(SharedLightbulbArchive.self, from: data)
    }
}

private enum ShareSaveError: LocalizedError {
    case missingSharedContainer

    var errorDescription: String? {
        "Lightbulb’s shared app group is not available. Open the main app once, then try again."
    }
}

private struct SharedLightbulbArchive: Codable {
    var schemaVersion: Int
    var items: [SharedLightbulbItem]
    var tags: [SharedLightbulbTag] = []

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case items
        case tags
    }

    init(schemaVersion: Int, items: [SharedLightbulbItem], tags: [SharedLightbulbTag] = []) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.tags = tags
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        items = try container.decodeIfPresent([SharedLightbulbItem].self, forKey: .items) ?? []
        tags = try container.decodeIfPresent([SharedLightbulbTag].self, forKey: .tags) ?? []
    }
}

private struct SharedLightbulbItem: Codable {
    var id = UUID()
    var rawText: String
    var userTitle = ""
    var userNotes = ""
    var isPinned: Bool?
    var linkURL: URL?
    var sourceApp: String
    var sourceURL: URL?
    var attachments: [SharedLightbulbAttachment]
    var generatedTitle = ""
    var generatedSummary = ""
    var generatedTags: [String] = []
    var extractedEntities: [String] = []
    var suggestedTopics: [String] = []
    var entityTagIDs: [UUID]?
    var topicTagIDs: [UUID]?
    var relationships: [SharedRelationshipSuggestion] = []
    var isArchived: Bool?
    var isCompleted: Bool?
    var archivedAt: Date?
    var completedAt: Date?
    var enrichmentState: String
    var enrichmentMessage: String
    var createdAt: Date
    var updatedAt: Date
    var provenance: [SharedProvenanceFact]
}

private struct SharedLightbulbAttachment: Codable {
    var id = UUID()
    var kind: String
    var filename: String
    var originalName: String
    var mimeType: String
    var byteCount: Int
    var ocrText = ""
    var imageDescription: String
    var createdAt = Date()
}

private struct SharedLightbulbTag: Codable {
    var id: UUID
    var name: String
    var normalizedName: String
    var type: String
    var isFavorite: Bool
    var displayMode: String
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date
    var usageCount: Int
    var aliases: [String]
}

private struct SharedRelationshipSuggestion: Codable {
    var id: UUID
    var targetID: UUID
    var targetTitle: String
    var reason: String
    var strength: Double
    var accepted: Bool
    var dismissed: Bool
}

private struct SharedProvenanceFact: Codable {
    var id = UUID()
    var label: String
    var value: String
    var inferred: Bool
}

private extension JSONEncoder {
    static var lightbulbShare: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var lightbulbShare: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
