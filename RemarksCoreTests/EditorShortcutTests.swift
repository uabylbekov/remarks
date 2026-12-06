import Testing
import RemarksCore
@testable import Remarks

#if canImport(UIKit)
import UIKit

@Suite("Editor keyboard shortcuts")
@MainActor
struct EditorShortcutTests {
    @Test("Each hardware shortcut dispatches its formatting command or outdent")
    func shortcutsDispatchTheirCommands() throws {
        let view = MarkdownUITextView()
        var commands: [MarkdownCommand] = []
        var outdents = 0
        view.onCommand = { commands.append($0) }
        view.onOutdent = { outdents += 1 }
        let expected: [(String, UIKeyModifierFlags, MarkdownCommand?)] = [
            ("b", .command, .bold),
            ("i", .command, .italic),
            ("e", .command, .inlineCode),
            ("k", .command, .link),
            ("c", [.command, .alternate], .codeBlock),
            ("\t", .shift, nil)
        ]
        for (input, flags, expectedCommand) in expected {
            let shortcut = try #require(view.keyCommands?.last { $0.input == input && $0.modifierFlags == flags })
            #expect(shortcut.wantsPriorityOverSystemBehavior)
            _ = view.perform(shortcut.action, with: shortcut)
            if let expectedCommand {
                #expect(commands.last == expectedCommand)
            }
        }
        #expect(commands == [.bold, .italic, .inlineCode, .link, .codeBlock])
        #expect(outdents == 1)
    }

    @Test("A shortcut captured before the editor becomes read-only does not dispatch")
    func readOnlyShortcutsDoNotDispatch() throws {
        let view = MarkdownUITextView()
        let shortcut = try #require(view.keyCommands?.last { $0.input == "b" && $0.modifierFlags == .command })
        var dispatched = false
        view.onCommand = { _ in dispatched = true }
        view.isEditable = false
        _ = view.perform(shortcut.action, with: shortcut)
        #expect(!dispatched)
    }
}
#endif
