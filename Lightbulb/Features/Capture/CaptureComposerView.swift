import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct CaptureComposerView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var linkText = ""
    @State private var attachments: [DraftAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isShowingFileImporter = false
    @State private var isLoadingPhotos = false
    @State private var isSaving = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    captureFields
                    attachmentSection
                    aiNote
                }
                .padding(20)
            }
            .background(background)
            .navigationTitle("New Lightbulb")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text("Save")
                        }
                    }
                    .disabled(!canSave || isSaving)
                    .accessibilityIdentifier("save-capture-button")
                }
            }
            .fileImporter(isPresented: $isShowingFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                handleFileImport(result)
            }
            .onChange(of: photoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task { await loadPhotos(newItems) }
            }
        }
        .presentationDetents([.large])
    }

    private var hero: some View {
        HStack(spacing: 16) {
            Image("HeroGlow")
                .resizable()
                .scaledToFill()
                .frame(width: 86, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Throw it in.")
                    .font(.title2.weight(.bold))
                Text("Lightbulb saves the raw capture first, then quietly makes it easier to find.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var captureFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Capture")
                .font(.headline)
            TextEditor(text: $text)
                .frame(minHeight: 150)
                .padding(12)
                .scrollContentBackground(.hidden)
                .lightbulbTextInputSafety()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Paste the half-formed thing here.")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 20)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityIdentifier("capture-text-editor")

            TextField("Optional link", text: $linkText)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .lightbulbTextInputSafety()
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("capture-link-field")
        }
    }

    private var attachmentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Attachments")
                    .font(.headline)
                Spacer()
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
                        Label("Photos", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoadingPhotos)
                    .accessibilityIdentifier("photo-attachment-button")

                    Button {
                        isShowingFileImporter = true
                    } label: {
                        Label("File", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("file-attachment-button")
                }
            }

            if attachments.isEmpty {
                ContentUnavailableView("No Attachments Yet", systemImage: "paperclip", description: Text("Add a photo or file."))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                ForEach(attachments) { attachment in
                    HStack(spacing: 12) {
                        Image(systemName: attachment.kind == .file ? "doc" : "photo")
                            .frame(width: 32, height: 32)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(attachment.originalName)
                                .font(.subheadline.weight(.semibold))
                            Text(attachment.kind.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            attachments.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(attachment.originalName)")
                    }
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var aiNote: some View {
        Label("AI never blocks saving. If Foundation Models is unavailable in this beta run, Lightbulb uses a visible local fallback.", systemImage: "lock.shield")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var background: some View {
        LinearGradient(
            colors: [Color(.systemBackground), Color.orange.opacity(0.09), Color.teal.opacity(0.08)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !attachments.isEmpty
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let link = normalizedURL(from: linkText)
        await store.capture(text: text, link: link, draftAttachments: attachments)
        dismiss()
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        isLoadingPhotos = true
        errorText = nil
        defer {
            isLoadingPhotos = false
            photoItems = []
        }

        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    errorText = "Photo could not be loaded."
                    continue
                }
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                let ext = type.preferredFilenameExtension ?? "jpg"
                attachments.append(
                    DraftAttachment(
                        kind: .image,
                        originalName: "photo-\(attachments.count + 1).\(ext)",
                        mimeType: type.preferredMIMEType ?? "image/jpeg",
                        data: data
                    )
                )
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        do {
            for url in try result.get() {
                let isScoped = url.startAccessingSecurityScopedResource()
                defer {
                    if isScoped {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                let data = try Data(contentsOf: url)
                let type = UTType(filenameExtension: url.pathExtension)
                attachments.append(
                    DraftAttachment(
                        kind: type?.conforms(to: .image) == true ? .image : .file,
                        originalName: url.lastPathComponent,
                        mimeType: type?.preferredMIMEType ?? "application/octet-stream",
                        data: data
                    )
                )
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func normalizedURL(from string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        return URL(string: "https://\(trimmed)")
    }
}
