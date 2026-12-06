import SwiftUI
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import os
import RemarksCore

#if canImport(UIKit)
import UIKit

#elseif canImport(AppKit)
import AppKit
#endif

/// The animation for a change in the chrome around the editor (the Done button, the toolbar), or none when the person has asked
/// for reduced motion. The coordinators are not views, so they cannot read the environment value and read the setting instead.
@MainActor
var chromeAnimation: Animation? {
    #if canImport(UIKit)
    UIAccessibility.isReduceMotionEnabled ? nil : .default
    #else
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .default
    #endif
}

/// The note editor: a TextKit 2 text view with live Markdown preview (Spec 03).
/// The stored text is always the real Markdown. Model updates are immediate; disk saves are debounced
/// and flushed when editing ends or the editor goes away.
struct NoteEditor: View {
    let note: Note
    /// Where to put the caret when the note first appears. Used by previews, to show a note while editing.
    var initialSelection: Int?
    /// Set by a toolbar that wants to format the text. Used on the Mac.
    var commands: EditorCommands?
    /// Called when an attachment is tapped or clicked. The screen around the editor shows it.
    var onOpenAttachment: ((RemarksCore.Attachment) -> Void)?

    var onSaveError: ((String) -> Void)?
    /// Source editing disables rendered controls while preserving native editing and saving.
    var rendersMarkdown = true
    @Environment(\.appearanceModel) private var appearance

    var body: some View {
        // Reading the body, deleted state, attachments, and appearance revision here registers SwiftUI observation so
        // external edits (CloudKit sync, Markdown source sheet, Siri, Trash/Restore) and appearance changes reach the native text view.
        let isLive = !note.isDeleted && note.modelContext != nil
        let noteBody = isLive ? note.body : ""
        let isEditable = isLive && note.deletedAt == nil
        let attachmentDigest = note.attachmentDigest
        NoteTextView(
            note: note,
            noteBody: noteBody,
            isEditable: isEditable,
            attachmentDigest: attachmentDigest,
            appearanceRevision: appearance.revision,
            rendersMarkdown: rendersMarkdown,
            onSaveError: onSaveError ?? { _ in },
            initialSelection: initialSelection,
            commands: commands,
            onOpenAttachment: onOpenAttachment
        )
    }
}
