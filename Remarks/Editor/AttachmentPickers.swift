import SwiftUI
import PhotosUI
import SwiftData
import RemarksCore
import UniformTypeIdentifiers

extension AttachmentSource {
    /// The places this device can add an attachment from. The camera is offered only where there is one.
    static var available: [AttachmentSource] {
        #if os(iOS)
        let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
        return [.photoLibrary] + (hasCamera ? [.camera] : []) + [.file]
        #else
        return [.photoLibrary, .file]
        #endif
    }
}

/// The ways to add an attachment to the open note: the photo library, the camera, files, and drag and drop.
/// The editor's toolbar (or keyboard bar) asks for a source through `EditorCommands`, and this shows the matching
/// picker, stores the result with `AttachmentStore`, and puts the Markdown at the caret.
struct AttachmentPickers: ViewModifier {
    let note: Note
    let commands: EditorCommands

    @Environment(\.modelContext) private var context
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var errorMessage: String?
    @State private var importTasks: [UUID: Task<Void, Never>] = [:]
    #if os(iOS)
    @State private var showsCamera = false
    #endif

    private var canAcceptAttachments: Bool {
        !note.isDeleted && note.modelContext != nil && note.deletedAt == nil
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: commands.attachmentRequest) { _, source in
                guard let source else { return }
                commands.attachmentRequest = nil
                guard canAcceptAttachments else { return }
                request(source)
            }
            .onChange(of: commands.pastedFiles.count) {
                guard !commands.pastedFiles.isEmpty else { return }
                let files = commands.pastedFiles
                commands.pastedFiles = []
                guard canAcceptAttachments else { return }
                startImport(files.map { ($0.data, $0.fileName, $0.type) })
            }
            .onChange(of: commands.pastedFileURLs.count) {
                guard !commands.pastedFileURLs.isEmpty else { return }
                let urls = commands.pastedFileURLs
                commands.pastedFileURLs = []
                guard canAcceptAttachments else { return }
                addFiles(urls)
            }
            .onChange(of: photoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                photoItems = []
                guard canAcceptAttachments else { return }
                startPhotoImport(newItems)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard canAcceptAttachments else { return false }
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty else { return false }
                addFiles(files)
                return true
            }
            .onChange(of: note.id) { _, _ in
                cancelImports()
            }
            .onDisappear {
                cancelImports()
            }
            // Isolate each presentation modifier on its own sibling host so fileImporter,
            // photosPicker, fullScreenCover, alert, and outer container presentations never shadow each other.
            .background {
                ZStack {
                    Color.clear
                        .photosPicker(isPresented: $showsPhotos, selection: $photoItems, maxSelectionCount: 5, matching: .images)
                    Color.clear
                        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                            switch result {
                            case .success(let urls): addFiles(urls)
                            case .failure(let error): errorMessage = error.localizedDescription
                            }
                        }
                    #if os(iOS)
                    Color.clear
                        .fullScreenCover(isPresented: $showsCamera) {
                            CameraPicker { data in startImport([(data, "Photo.jpg", .jpeg)]) }
                                .ignoresSafeArea()
                        }
                    #endif
                    Color.clear
                        .alert("Couldn’t Add Attachment", item: $errorMessage) { _ in
                            Button("OK", role: .cancel) {}
                        } message: { message in
                            Text(message)
                        }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    private func cancelImports() {
        for task in importTasks.values { task.cancel() }
        importTasks.removeAll()
    }

    private func request(_ source: AttachmentSource) {
        switch source {
        case .photoLibrary:
            showsPhotos = true
        case .file:
            showsFiles = true
        case .camera:
            #if os(iOS)
            showsCamera = true
            #endif
        }
    }

    // MARK: Adding

    /// Several files added together go in the order given, and leaving the note cancels what has not been added yet.
    private func startImport(_ files: [(data: Data, fileName: String, type: UTType?)]) {
        guard canAcceptAttachments, !files.isEmpty else { return }
        let token = UUID()
        importTasks[token] = Task {
            defer { importTasks[token] = nil }
            for file in files {
                guard !Task.isCancelled else { return }
                await add(data: file.data, fileName: file.fileName, type: file.type)
            }
        }
    }

    /// Downscaling a photo takes long enough to freeze typing, so it runs off the main thread; only storing the result and
    /// inserting its link happens here.
    private func add(data: Data, fileName: String, type: UTType?) async {
        guard canAcceptAttachments else { return }
        let targetNoteID = note.id
        let typeIdentifier = (type ?? .data).identifier
        do {
            let prepared = try await Task.detached(priority: .userInitiated) {
                try AttachmentStore.prepare(data: data, fileName: fileName, typeIdentifier: typeIdentifier)
            }.value
            // The note may have been closed, switched, or deleted while the photo was prepared.
            guard !Task.isCancelled, canAcceptAttachments, note.id == targetNoteID else { return }
            let attachment = try AttachmentStore(context: context).insert(prepared, into: note)
            guard commands.insertBlock(AttachmentStore.markdown(for: attachment)) else {
                context.delete(attachment)
                errorMessage = AttachmentError.unreadable.localizedDescription
                return
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startPhotoImport(_ items: [PhotosPickerItem]) {
        guard canAcceptAttachments, !items.isEmpty else { return }
        let targetNoteID = note.id
        let token = UUID()
        importTasks[token] = Task {
            defer { importTasks[token] = nil }
            await addPhotos(items, targetNoteID: targetNoteID)
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem], targetNoteID: UUID) async {
        for item in items {
            do {
                try Task.checkCancellation()
                guard let photo = try await item.loadTransferable(type: PickedPhoto.self) else {
                    if !Task.isCancelled { errorMessage = AttachmentError.unreadable.localizedDescription }
                    continue
                }
                // A transfer may finish after cancellation or switching notes; never insert into a different editor.
                try Task.checkCancellation()
                guard canAcceptAttachments, note.id == targetNoteID else { return }
                let type = photo.contentType ?? item.supportedContentTypes.first(where: { $0.conforms(to: .image) })
                let fileExtension = type?.preferredFilenameExtension ?? "jpg"
                await add(data: photo.data, fileName: "Photo.\(fileExtension)", type: type ?? .jpeg)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    private func addFiles(_ urls: [URL]) {
        guard canAcceptAttachments, !urls.isEmpty else { return }
        let targetNoteID = note.id
        let token = UUID()
        importTasks[token] = Task {
            defer { importTasks[token] = nil }
            for url in urls {
                let outcome = await Task.detached(priority: .userInitiated) { () -> Result<(Data, String, UTType?), AttachmentError> in
                    Self.readFile(at: url)
                }.value
                guard !Task.isCancelled, canAcceptAttachments, note.id == targetNoteID else { return }
                switch outcome {
                case .success(let (data, fileName, type)):
                    await add(data: data, fileName: fileName, type: type)
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private nonisolated static func readFile(at url: URL) -> Result<(Data, String, UTType?), AttachmentError> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var result: Result<(Data, String, UTType?), AttachmentError> = .failure(.unreadable)
        let coordinator = NSFileCoordinator()
        // Coordinate reading so iCloud Drive / File Provider URLs materialize before reading bytes.
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            let values = try? coordinatedURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
            if values?.isDirectory == true {
                result = .failure(.unreadable)
                return
            }
            // Check the size before reading, so a huge file is refused without loading it into memory.
            if let size = values?.fileSize, size > AttachmentLimits.maxSourceBytes {
                result = .failure(.tooLarge)
                return
            }
            guard let data = try? Data(contentsOf: coordinatedURL) else {
                result = .failure(.unreadable)
                return
            }
            let type = values?.contentType ?? UTType(filenameExtension: coordinatedURL.pathExtension)
            result = .success((data, coordinatedURL.lastPathComponent, type))
        }
        if coordinationError != nil {
            return .failure(.unreadable)
        }
        return result
    }
}

private struct PickedPhoto: Transferable {
    let data: Data
    let contentType: UTType?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            Self(data: data, contentType: nil)
        }
        FileRepresentation(importedContentType: .image) { received in
            let data = try Data(contentsOf: received.file)
            let type = UTType(filenameExtension: received.file.pathExtension)
            return Self(data: data, contentType: type)
        }
        DataRepresentation(importedContentType: .data) { data in
            Self(data: data, contentType: nil)
        }
    }
}

extension View {
    func attachmentPickers(for note: Note, commands: EditorCommands) -> some View {
        modifier(AttachmentPickers(note: note, commands: commands))
    }
}

#if os(iOS)
/// The system camera, as a full screen sheet.
/// UIKit bridge kept on purpose: SwiftUI has no view that captures a photo (`PhotosPicker` only picks, and Apple's AVCam
/// sample also hosts its capture preview in a `UIViewRepresentable`), and `UIImagePickerController` is the system camera UI.
private struct CameraPicker: UIViewControllerRepresentable {
    let onPhoto: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: CameraPicker

        init(_ parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                parent.onPhoto(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
#endif
