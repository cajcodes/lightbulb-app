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

            let savedAttachmentCount = try ShareQueueWriter().save(draft: draft)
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

private struct ShareQueueWriter {
    private let appGroupIdentifier = "group.com.cajcodes.lightbulb"
    private let fileManager = FileManager.default

    func save(draft: ShareImportDraft) throws -> Int {
        guard let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            throw ShareSaveError.missingSharedContainer
        }

        let appDirectory = groupURL.appending(path: "Lightbulb", directoryHint: .isDirectory)
        let attachmentsDirectory = appDirectory.appending(path: "Attachments", directoryHint: .isDirectory)
        let incomingDirectory = appDirectory.appending(path: "Incoming", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: incomingDirectory, withIntermediateDirectories: true)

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

        let capture = SharedIncomingCapture(
            rawText: draft.rawText,
            linkURL: draft.linkURL,
            sourceApp: "Share Sheet",
            sourceURL: draft.linkURL,
            attachments: attachments,
            createdAt: now,
            provenance: provenance
        )
        let data = try JSONEncoder.lightbulbShare.encode(capture)
        let finalURL = incomingDirectory.appending(path: "\(capture.id.uuidString).json")
        let temporaryURL = incomingDirectory.appending(path: "\(capture.id.uuidString).tmp")
        try data.write(to: temporaryURL, options: [.atomic])
        if fileManager.fileExists(atPath: finalURL.path(percentEncoded: false)) {
            try fileManager.removeItem(at: finalURL)
        }
        try fileManager.moveItem(at: temporaryURL, to: finalURL)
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

}

private enum ShareSaveError: LocalizedError {
    case missingSharedContainer

    var errorDescription: String? {
        "Lightbulb’s shared app group is not available. Open the main app once, then try again."
    }
}

private struct SharedIncomingCapture: Codable {
    var id = UUID()
    var rawText: String
    var linkURL: URL?
    var sourceApp: String
    var sourceURL: URL?
    var attachments: [SharedLightbulbAttachment]
    var createdAt: Date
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
