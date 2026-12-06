import Testing
import Foundation
import SwiftData
import RemarksCore
@testable import Remarks

/// What the editor chrome (the navigation bar) needs to know to offer Undo, Redo and Done.
@MainActor
@Suite("Undo, redo and Done in the editor chrome")
struct EditorUndoTests {
    private final class UndoTarget {}

    /// A session on a note, with a real undo manager standing in for the text view's.
    @MainActor
    private final class Fixture {
        let container: ModelContainer
        let commands = EditorCommands()
        let session: EditorSession
        let undoManager = UndoManager()
        private let target = UndoTarget()
        private(set) var endEditingCount = 0

        init(registersAnEditBeforeLoading: Bool = false) throws {
            container = try NotesStore.makeContainer(inMemory: true)
            let note = Library(context: container.mainContext).createNote(body: "Original")
            try container.mainContext.save()
            session = EditorSession(note: note, commands: commands, rendersMarkdown: false)
            undoManager.groupsByEvent = false
            if registersAnEditBeforeLoading { makeEdit() }
            var text = ""
            session.attach(
                host: .init(
                    text: { text },
                    setText: { text = $0 },
                    selection: { NSRange(location: 0, length: 0) },
                    isComposing: { false },
                    applyEdit: { _ in true },
                    undoManager: { [undoManager] in undoManager },
                    applyFont: {},
                    applyBodyStyle: {},
                    setEditable: { _ in },
                    focus: {},
                    endEditing: { [unowned self] in self.endEditingCount += 1 }
                ),
                textLayoutManager: nil
            )
        }

        /// One undoable edit. Undoing it registers the edit that redoes it, as a text view's undo does.
        func makeEdit() {
            let isReplaying = undoManager.isUndoing || undoManager.isRedoing
            if !isReplaying { undoManager.beginUndoGrouping() }
            undoManager.registerUndo(withTarget: target) { [weak self] _ in self?.makeEdit() }
            if !isReplaying { undoManager.endUndoGrouping() }
        }
    }

    /// The session follows the undo manager from notifications, which arrive a turn of the main actor later.
    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { await Task.yield() }
    }

    /// The session starts listening in tasks of its own, which begin on the next turns of the main actor.
    private func letObserversStart() async {
        for _ in 0..<50 { await Task.yield() }
    }

    @Test("Undo is available after an edit, and redo after the edit is undone")
    func availabilityFollowsTheUndoManager() async throws {
        let fixture = try Fixture()
        #expect(!fixture.commands.canUndo)
        #expect(!fixture.commands.canRedo)
        await letObserversStart()

        fixture.makeEdit()
        await settle { fixture.commands.canUndo }
        #expect(fixture.commands.canUndo)
        #expect(!fixture.commands.canRedo)

        fixture.commands.undo()
        await settle { fixture.commands.canRedo }
        #expect(!fixture.commands.canUndo)
        #expect(fixture.commands.canRedo)

        fixture.commands.redo()
        await settle { fixture.commands.canUndo }
        #expect(fixture.commands.canUndo)
        #expect(!fixture.commands.canRedo)
        fixture.session.detach()
    }

    @Test("A note that has just loaded has nothing to undo, whatever the text view did before")
    func loadingANoteClearsUndo() throws {
        let fixture = try Fixture(registersAnEditBeforeLoading: true)
        #expect(!fixture.undoManager.canUndo)
        #expect(!fixture.commands.canUndo)
        fixture.session.detach()
    }

    @Test("Undo and redo are off while a table cell has the keyboard or the note is read-only, and do nothing")
    func undoIsOffWhereFormattingIsOff() throws {
        let fixture = try Fixture()
        fixture.makeEdit()
        fixture.commands.canUndo = true
        #expect(fixture.commands.isUndoEnabled)

        fixture.commands.isEditingTableCell = true
        #expect(!fixture.commands.isUndoEnabled)
        fixture.commands.undo()
        #expect(fixture.undoManager.canUndo, "The edit is still there: nothing was undone")

        fixture.commands.isEditingTableCell = false
        fixture.commands.isReadOnly = true
        #expect(!fixture.commands.isUndoEnabled)
        #expect(!fixture.commands.isRedoEnabled)
        fixture.session.detach()
    }

    @Test("Done is offered while the editor or a table cell in it has the keyboard, and not otherwise")
    func doneFollowsTheKeyboard() {
        let commands = EditorCommands()
        #expect(!commands.isEditing)
        commands.isEditorFocused = true
        #expect(commands.isEditing)
        commands.isEditorFocused = false
        commands.isEditingTableCell = true
        #expect(commands.isEditing)
    }

    @Test("Done asks the text view to give up the keyboard, and does nothing once the editor is gone")
    func doneEndsEditing() throws {
        let fixture = try Fixture()
        fixture.commands.endEditing()
        #expect(fixture.endEditingCount == 1)

        fixture.session.detach()
        fixture.commands.endEditing()
        #expect(fixture.endEditingCount == 1)
        #expect(!fixture.commands.canUndo)
    }
}
