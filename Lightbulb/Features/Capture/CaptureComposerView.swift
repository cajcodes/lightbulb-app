import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CaptureComposerView: View {
    @Environment(LightbulbStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var preselectedCircuit: LightbulbCircuit? = nil
    @State private var text = ""
    @State private var linkText = ""
    @State private var attachments: [DraftAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isShowingPhotosPicker = false
    @State private var presentedAttachmentPicker: AttachmentPicker?
    @State private var isLoadingPhotos = false
    @State private var isImportingFiles = false
    @State private var voiceRecorder: VoiceCaptureRecorder?
    @State private var isRecordingVoice = false
    @State private var isSaving = false
    @State private var errorText: String?
    @FocusState private var isCaptureFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    captureFields
                    attachmentList
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 34)
            }
            .scrollDismissesKeyboard(.interactively)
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

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isCaptureFocused = false
                    }
                }
            }
            .photosPicker(isPresented: $isShowingPhotosPicker, selection: $photoItems, maxSelectionCount: 10, matching: .images)
            .sheet(item: $presentedAttachmentPicker) { picker in
                switch picker {
                case .camera:
                    CameraCaptureView { data in
                        addCameraCapture(data)
                    }
                    .ignoresSafeArea()
                case .file:
                    DocumentPickerView { result in
                        Task { await handleFileImport(result) }
                    }
                }
            }
            .onChange(of: photoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task { await loadPhotos(newItems) }
            }
            .task {
                try? await Task.sleep(nanoseconds: 250_000_000)
                isCaptureFocused = true
            }
        }
        .presentationDetents([.large])
    }

    private var captureFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $text)
                .frame(minHeight: 230)
                .padding(12)
                .scrollContentBackground(.hidden)
                .lightbulbTextInputSafety()
                .focused($isCaptureFocused)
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

            if let preselectedCircuit {
                Label(preselectedCircuit.name, systemImage: preselectedCircuit.symbolName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .foregroundStyle(Color(lightbulbCircuitColorName: preselectedCircuit.colorName))
                    .background(Color(lightbulbCircuitColorName: preselectedCircuit.colorName).opacity(0.14), in: Capsule())
                    .accessibilityLabel("Capturing into \(preselectedCircuit.name)")
            }

            HStack(spacing: 10) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                TextField("Optional link", text: $linkText)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .lightbulbTextInputSafety()
                    .accessibilityIdentifier("capture-link-field")
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
    }

    private var attachmentList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Attachments")
                    .font(.headline)
                Spacer()
                attachmentActions
            }

            if attachments.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "paperclip")
                    Text(isRecordingVoice ? "Recording voice note" : "No attachments yet")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(isRecordingVoice ? .orange : .secondary)
                .padding(.vertical, 4)
            } else {
                ForEach(attachments) { attachment in
                    HStack(spacing: 12) {
                        Image(systemName: attachmentSymbol(for: attachment.kind))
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

    private var attachmentActions: some View {
        HStack(spacing: 8) {
            attachmentAction(symbol: "photo.on.rectangle", label: "Add Photos", identifier: "photo-attachment-button", isDisabled: isLoadingPhotos) {
                isShowingPhotosPicker = true
            }

            attachmentAction(symbol: "camera", label: "Take Photo", identifier: "camera-attachment-button") {
                openCamera()
            }

            attachmentAction(symbol: "doc.badge.plus", label: "Add File", identifier: "file-attachment-button", isDisabled: isImportingFiles) {
                presentedAttachmentPicker = .file
            }

            attachmentAction(
                symbol: isRecordingVoice ? "stop.circle.fill" : "mic",
                label: isRecordingVoice ? "Stop Voice Note" : "Record Voice Note",
                identifier: "voice-attachment-button"
            ) {
                Task { await toggleVoiceRecording() }
            }

            if isLoadingPhotos || isImportingFiles {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Adding attachment")
            } else {
                attachmentCountView
            }
        }
    }

    private var attachmentCountView: some View {
        Label("\(attachments.count)", systemImage: attachments.isEmpty ? "paperclip" : "paperclip.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(attachments.count) attachments")
    }

    private func attachmentAction(
        symbol: String,
        label: String,
        identifier: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            AttachmentIcon(symbol: symbol)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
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
        do {
            try await store.capture(
                text: text,
                link: link,
                draftAttachments: attachments,
                preselectedCircuitID: preselectedCircuit?.id
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch {
            errorText = "Could not save. \(error.localizedDescription)"
        }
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
                        kind: imageAttachmentKind(for: data),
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

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            errorText = "Camera is unavailable in the simulator. It will open on your iPhone and iPad."
            return
        }
        errorText = nil
        presentedAttachmentPicker = .camera
    }

    private func addCameraCapture(_ data: Data) {
        attachments.append(
            DraftAttachment(
                kind: imageAttachmentKind(for: data),
                originalName: "camera-\(attachments.count + 1).jpg",
                mimeType: "image/jpeg",
                data: data
            )
        )
    }

    private func toggleVoiceRecording() async {
        if isRecordingVoice {
            stopVoiceRecording()
            return
        }

        let granted = await requestMicrophonePermission()
        guard granted else {
            errorText = "Microphone access is needed to record a voice note."
            return
        }

        do {
            let recorder = try VoiceCaptureRecorder()
            try recorder.start()
            voiceRecorder = recorder
            isRecordingVoice = true
            errorText = nil
        } catch {
            errorText = "Could not start voice recording. \(error.localizedDescription)"
        }
    }

    private func stopVoiceRecording() {
        guard let recorder = voiceRecorder else { return }
        do {
            let recording = try recorder.stop()
            voiceRecorder = nil
            isRecordingVoice = false
            attachments.append(
                DraftAttachment(
                    kind: .voice,
                    originalName: "voice-note-\(attachments.count + 1).m4a",
                    mimeType: "audio/m4a",
                    data: recording.data
                )
            )
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = "Voice note recorded \(Date.now.formatted(date: .abbreviated, time: .shortened))."
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            voiceRecorder = nil
            isRecordingVoice = false
            errorText = "Could not finish voice recording. \(error.localizedDescription)"
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            if #available(iOS 17.0, *) {
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            } else {
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) async {
        isImportingFiles = true
        errorText = nil
        defer {
            isImportingFiles = false
        }

        do {
            var imported: [DraftAttachment] = []
            for url in try result.get() {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    let isScoped = url.startAccessingSecurityScopedResource()
                    defer {
                        if isScoped {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    let data = try Data(contentsOf: url)
                    let type = UTType(filenameExtension: url.pathExtension)
                    return (data, type, url.lastPathComponent)
                }.value
                let isImage = loaded.1?.conforms(to: .image) == true
                let attachment = DraftAttachment(
                    kind: isImage ? imageAttachmentKind(for: loaded.0) : .file,
                    originalName: loaded.2,
                    mimeType: loaded.1?.preferredMIMEType ?? "application/octet-stream",
                    data: loaded.0
                )
                imported.append(attachment)
            }
            attachments.append(contentsOf: imported)
        } catch {
            if (error as NSError).code != NSUserCancelledError {
                errorText = error.localizedDescription
            }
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

    private func imageAttachmentKind(for data: Data) -> AttachmentKind {
        guard let image = UIImage(data: data) else { return .image }
        let size = image.size
        let imageRatio = max(size.width, size.height) / max(1, min(size.width, size.height))
        let knownScreenRatios: [CGFloat] = [19.5 / 9.0, 16.0 / 9.0, 4.0 / 3.0]
        let ratioLooksScreenLike = knownScreenRatios.contains { abs(imageRatio - $0) < 0.18 }
        let dimensionLooksScreenLike = max(size.width, size.height) >= 1_000 && min(size.width, size.height) >= 450
        return ratioLooksScreenLike && dimensionLooksScreenLike ? .screenshot : .image
    }

    private func attachmentSymbol(for kind: AttachmentKind) -> String {
        switch kind {
        case .file: "doc"
        case .voice: "waveform"
        default: "photo"
        }
    }
}

private enum AttachmentPicker: Identifiable {
    case camera
    case file

    var id: String {
        switch self {
        case .camera: "camera"
        case .file: "file"
        }
    }
}

private struct AttachmentIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(.orange)
            .frame(width: 38, height: 38)
            .background(.thinMaterial, in: Circle())
            .overlay {
                Circle()
                    .stroke(.white.opacity(0.18), lineWidth: 1)
            }
            .contentShape(Circle())
    }
}

private final class VoiceCaptureRecorder {
    private let url: URL
    private let recorder: AVAudioRecorder

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "lightbulb-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        recorder = try AVAudioRecorder(url: url, settings: settings)
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
        try session.setActive(true)
        recorder.record()
    }

    func stop() throws -> (url: URL, data: Data) {
        recorder.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let data = try Data(contentsOf: url)
        return (url, data)
    }
}

private struct CameraCaptureView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onCapture: (Data) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onCapture: (Data) -> Void
        let dismiss: DismissAction

        init(onCapture: @escaping (Data) -> Void, dismiss: DismissAction) {
            self.onCapture = onCapture
            self.dismiss = dismiss
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 0.88) {
                onCapture(data)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

private struct DocumentPickerView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onPick: (Result<[URL], Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (Result<[URL], Error>) -> Void
        let dismiss: DismissAction

        init(onPick: @escaping (Result<[URL], Error>) -> Void, dismiss: DismissAction) {
            self.onPick = onPick
            self.dismiss = dismiss
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(.success(urls))
            dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            dismiss()
        }
    }
}
