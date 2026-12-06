import SwiftUI
import RemarksCore

/// Lets a toolbar outside the editor run formatting commands in it, and lets the editor ask the screen around it for
/// things only SwiftUI can show (a picker for an attachment). The Mac editor connects itself when it appears.
@MainActor
@Observable
final class EditorCommands {
    // Plain hooks the editor sets for itself. Nothing watches them.
    @ObservationIgnored var handler: ((MarkdownCommand) -> Void)?
    /// Puts Markdown on its own line at the caret. Used to insert an attachment.
    @ObservationIgnored var insert: ((String) -> Bool)?

    // State the screen around the editor watches (`AttachmentPickers`), instead of closures it has to install.
    /// Set when the user asks to add an attachment from a source. The screen shows the picker and clears it.
    var attachmentRequest: AttachmentSource?
    /// Pictures and files pasted into the editor. The screen turns them into attachments and clears the list.
    var pastedFiles: [PastedFile] = []
    /// Local file URLs pasted from Finder. Read asynchronously off the main thread before inserting.
    var pastedFileURLs: [URL] = []

    /// Document-level commands must not target an old source selection while a nested table field owns input.
    var isEditingTableCell = false
    /// Notes in Recently Deleted are read-only until restored.
    var isReadOnly = false
    /// Formatting commands currently active at the caret or selection, used to highlight toolbar / keyboard bar buttons.
    var activeCommands: Set<MarkdownCommand> = []

    /// Whether the editor's text view has the keyboard. Set by the iOS editor.
    var isEditorFocused = false
    /// Whether the keyboard is up for this note: in the text, or in a table cell inside it. Done is offered while it is.
    var isEditing: Bool { isEditorFocused || isEditingTableCell }

    /// What the text view's undo manager can do now. The session keeps these up to date.
    var canUndo = false
    var canRedo = false
    /// Undo and redo follow formatting: off while a table cell owns input (its own text field undoes its own typing) and
    /// while the note is read-only.
    var isUndoEnabled: Bool { canUndo && !isEditingTableCell && !isReadOnly }
    var isRedoEnabled: Bool { canRedo && !isEditingTableCell && !isReadOnly }
    @ObservationIgnored var undoHandler: (() -> Void)?
    @ObservationIgnored var redoHandler: (() -> Void)?
    @ObservationIgnored var endEditingHandler: (() -> Void)?

    func perform(_ command: MarkdownCommand) {
        guard !isEditingTableCell, !isReadOnly else { return }
        handler?(command)
    }
    func undo() {
        guard isUndoEnabled else { return }
        undoHandler?()
    }
    func redo() {
        guard isRedoEnabled else { return }
        redoHandler?()
    }
    /// Gives up the keyboard.
    func endEditing() {
        endEditingHandler?()
    }
    func pasted(_ files: [PastedFile]) {
        guard !isReadOnly else { return }
        pastedFiles += files
    }
    func pasted(fileURLs: [URL]) {
        guard !isReadOnly else { return }
        pastedFileURLs += fileURLs
    }
    @discardableResult
    func insertBlock(_ markdown: String) -> Bool {
        guard !isEditingTableCell, !isReadOnly else { return false }
        return insert?(markdown) ?? false
    }
    func attach(from source: AttachmentSource) {
        guard !isEditingTableCell, !isReadOnly else { return }
        attachmentRequest = source
    }
}

extension FocusedValues {
    /// The formatting commands of the editor that has focus, for the menu bar.
    @Entry var editorCommands: EditorCommands?
}
