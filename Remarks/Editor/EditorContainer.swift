import SwiftUI
import SwiftData
import QuickLook
import RemarksCore

/// Owns screen chrome and presentations for exactly one note. The editor surface owns native text input only.
struct EditorContainer: View {
    let note: Note
    var rendersMarkdown = true
    var onDelete: () -> Void = {}
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var tagTargetNoteID: UUID?
    @State private var exportRequest: NoteExportRequest?
    @State private var deleteForeverNoteID: UUID?
    @State private var previewURL: URL?
    @State private var previewTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var commands = EditorCommands()

    private var isLiveNote: Bool {
        !note.isDeleted && note.modelContext != nil
    }

    var body: some View {
        let isTrashed = isLiveNote && note.deletedAt != nil
        EditorViewport {
            NoteEditor(note: note, commands: commands, onOpenAttachment: openAttachment, onSaveError: reportSaveError, rendersMarkdown: rendersMarkdown)
        }
        // A note in Recently Deleted says so in the navigation bar, which the editor already reaches under.
        .navigationSubtitle(isTrashed ? Text("In Recently Deleted") : Text(verbatim: ""))
        .toolbar {
            #if os(macOS)
            // Just left of the note's `…` menu, inside the editor's own toolbar area, with the search field after it.
            FormattingToolbarContent(commands: commands, isEnabled: !isTrashed)
            #else
            // Where the window is wide enough for a navigation bar of buttons. One column wide, the keyboard bar has them.
            if horizontalSizeClass == .regular {
                FormattingToolbarContent(commands: commands, isEnabled: !isTrashed)
            }
            #endif
            #if os(iOS)
            // The Mac has ⌘Z and the Edit menu. Undo and redo sit by the note's menu, and Done, while the keyboard is up, ends
            // the editing the same way at every width.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Undo", systemImage: "arrow.uturn.backward") { commands.undo() }
                    .disabled(!commands.isUndoEnabled)
                Button("Redo", systemImage: "arrow.uturn.forward") { commands.redo() }
                    .disabled(!commands.isRedoEnabled)
            }
            .visibilityPriority(.high)
            if commands.isEditing {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { commands.endEditing() }
                }
                .visibilityPriority(.high)
            }
            #endif
            if isTrashed {
                ToolbarItem(placement: .primaryAction) {
                    Button("Restore", systemImage: "arrow.up.bin", action: restore)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                // Circled, to tell it from the formatting toolbar's own "More" menu beside it on the Mac.
                Menu("Note", systemImage: "ellipsis.circle") {
                    NoteActionsMenu(
                        note: note,
                        onNewTag: {
                            guard isLiveNote else { return }
                            tagTargetNoteID = note.id
                        },
                        onExport: {
                            guard isLiveNote else { return }
                            exportRequest = NoteExportRequest(noteID: note.id, format: $0)
                        },
                        onDeleteForever: {
                            guard isLiveNote else { return }
                            deleteForeverNoteID = note.id
                        },
                        onError: { errorMessage = $0 }
                    )
                }
                // On the menu that asks, so the system anchors the dialog to it.
                .deleteForeverConfirmation(for: $deleteForeverNoteID) { _ in onDelete() }
            }
        }
        #if os(iOS)
        // On the iPad this gives the formatting buttons the middle of the navigation bar. It changes nothing one column wide.
        .toolbarRole(.editor)
        #endif
        .focusedSceneValue(\.editorCommands, commands)
        .attachmentPickers(for: note, commands: commands)
        .newTagPrompt(for: $tagTargetNoteID)
        .noteExport(for: $exportRequest)
        .onDisappear {
            previewTask?.cancel()
            previewTask = nil
        }
        .background {
            ZStack {
                Color.clear
                    .quickLookPreview($previewURL)
                Color.clear
                    .alert("Unable to Complete Action", item: $errorMessage) { _ in
                        Button("OK", role: .cancel) {}
                    } message: { Text(verbatim: $0) }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func openAttachment(_ attachment: RemarksCore.Attachment) {
        guard let data = attachment.data else { return }
        let id = attachment.id
        let fileName = attachment.fileName
        previewTask?.cancel()
        previewTask = Task {
            let url = await AttachmentFiles.temporaryURLAsync(id: id, fileName: fileName, data: data)
            guard !Task.isCancelled else { return }
            previewURL = url
        }
    }

    private func reportSaveError(_ message: String) {
        // A final save can be reported while SwiftUI dismantles the native editor.
        Task { @MainActor in errorMessage = message }
    }

    private func restore() {
        guard isLiveNote else { return }
        do {
            Library(context: context).restore(note)
            try context.save()
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
        }
    }
}
