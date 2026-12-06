# Spec 03: Markdown Editor

Status: **Implemented in part (2026-11-19), written after the first build.** Milestone: M1 (core), M2 (code).
Depends on: Spec 01, `spikes/01-editor-spike.md`, `spikes/02-highlighter-spike.md`, `00-platform-design.md`.

Current ownership and regression requirements: [Editor implementation baseline](editor-architecture.md). This
supersedes the historical keyboard-bar and source-mode presentation descriptions below.

## Decisions (already made)

- TextKit 2 text view (`UITextView` / `NSTextView`) wrapped for SwiftUI.
- Live styling: visible, editable Markdown markers in a muted color; code in a monospace font with syntax colors on a rounded card in the active code theme background. Tables and checkboxes remain rendered controls, with whole-note source editing available from the Note menu.
- Markdown text is the only source of truth. All styling is display-only (content storage delegate and a layout fragment), so selection, copy, undo, and sync always see the real characters.
- Syntax highlighting uses the native regex grammar engine (`NotesCore`).
- Apple frameworks only.

## Where things live

| Piece | Location | Notes |
|---|---|---|
| Fence scanner (`CodeBlockScanner`) | `NotesCore` | Pure, tested |
| Highlighter (`SyntaxEngine`, `SyntaxGrammars`) | `NotesCore` | 9 languages, pure, tested |
| Formatting logic (`MarkdownEditing`, `MarkdownCommand`) | `NotesCore` | Pure, tested. Returns a `TextEdit` and never touches UI |
| Live preview (`LivePreviewController`, `CodeBlockFragment`, `InlineCodeFragment`) | App, `Editor/` | UI only |
| Text view wrappers (`NoteEditor`) | App, `Editor/` | iOS and macOS |
| Keyboard bar (`MarkdownAccessoryView`) | App, `Editor/` | iOS only |
| Colors and fonts (`EditorTheme`) | App, `Editor/` | Placeholder for Spec 11 |

## Behavior implemented

| ID | Behavior | Status |
|---|---|---|
| E1 | Edits are written to the note with `Note.setBody` after 400 ms of no typing, and immediately when editing ends or the editor goes away | Done |
| E2 | Switching notes rebuilds the editor, so text and undo history never leak between notes | Done |
| E3 | Outside editing, the editor follows the stored note (so changes that arrive by sync appear). While the user is editing, incoming text never replaces the text under the cursor | Done |
| E4 | A new empty note takes focus | Done |
| E5 | Smart quotes, smart dashes, and text replacement are off, because they would corrupt Markdown and code | Done |
| E6 | Fenced code blocks: fences hidden unless the caret is inside the block, text-margin-aligned card background in the active code theme, code font, syntax colors by fence language | Done |
| E7 | `#` headings: sized and bold, marks hidden unless the caret is on the line | Done |
| E8 | **iPhone keyboard bar** (one column wide only): the same controls in the same order as the Mac and iPad toolbars (heading, bold, italic, checklist, table, attach, bullets, numbered list, then strikethrough, quote, inline code, code block, equation, diagram, link; all from `EditorCommandCatalog`). Scrolls sideways. It has no Hide Keyboard button: Done (E8b) ends editing | Done, needs device testing |
| E8b | **Undo, redo, and Done on iPhone and iPad**: the navigation bar has Undo and Redo beside the note's `…` menu (dimmed when there is nothing to undo or redo, and while a table cell has the keyboard or the note is read-only). While the keyboard is up, a Done button (the system confirm button) ends editing, the same at every width. The Mac has none of these: ⌘Z and the Edit menu cover undo and redo, and there is no software keyboard. At regular width the keyboard bar is not shown, because the navigation bar has the formatting buttons | Done (checked on the iPhone and iPad simulators), needs device testing |
| E8a | **iPad formatting toolbar**: at regular width the editor's navigation bar carries the same formatting buttons as the Mac (heading, bold, italic, checklist, table, attach, lists, and a More menu), in the middle of the bar (`.toolbarRole(.editor)`) beside the note's `…` menu. Native button-style toggles show the formatting at the caret without replacing a control or adding a separate glass background. The system owns selected appearance and toolbar tint. Formatting actions have low visibility priority; Undo, Redo, and Done have high priority. One column wide (iPhone, a narrow iPad window) the keyboard bar has them instead, and the navigation bar is unchanged. The keyboard bar is not shown at this width (E8b) | Done (checked on the iPad simulator), needs device testing |
| E9 | Shortcuts (hardware keyboard on iPad, Mac): ⌘B bold, ⌘I italic, ⌘E inline code, ⌘K link, ⌥⌘C code block | Done, needs device testing |
| E10 | Formatting commands go through the text input system, so undo and redo work | Done, needs device testing |

| E11 | **Inline styles**: bold, italic, strikethrough, inline code (code font, keyword color, and a rounded padded pill in the active code theme background), and links are styled, and their marks hide unless the caret is on that line. Nested styles work (bold containing italic). Code spans keep their contents literal | Done (render-verified on Mac and iPhone) |
| E12 | **Return continues lists**: bullets, numbered lists (counting up), checklists (new item unchecked), and quotes, keeping indentation. Return on an empty item ends the list. Return in the middle of an item splits it. Code blocks and text being composed keep default behavior | Done, logic unit-tested, needs device testing |
| E13 | **Tappable checkboxes**: `- [ ]` and `- [x]` show a drawn box when the line is not being edited. Tapping or clicking the box toggles it without moving the caret. Checked items are struck through and dimmed | Drawing verified. Tap handling needs device testing |
| E14 | Code blocks and incomplete text-mode tables have rounded outer corners, inner padding, and inset text, with the card background aligned to the leading and trailing text margins in the active code theme background | Done (render-verified) |

### Code block copying

Each visible fenced code card has a native Copy button, sized from `EditorTheme.copyButtonSide` so it scales with Dynamic Type (iOS) and the text size setting, centered on the first opening-fence text line and 8 pt in from both the card's top and trailing edges, even when fence metadata wraps. The opening row is taller than a plain fence row by whatever the circle needs to leave that top gap. Copy writes only the code body, excluding fences and the language; it removes the single newline separating the body from a closing fence while preserving intentional blank lines and CRLF. Unclosed blocks preserve their entire body, including a final newline. Empty blocks disable Copy. A checkmark and localized “Copied” label confirm success for 1.5 seconds. Copy does not edit Markdown, move the selection, or add undo history. It remains available in Recently Deleted and disappears in Edit Markdown Source. Text-mode tables and rendered Mermaid previews do not show this button. On iOS the touch area is at least 44 pt square, centered on the circle, and the opening fence row's trailing indent grows to keep text out from under it.

### Keyboard bar behavior

- **Code block** inserts a fenced block and leaves the caret right after the opening ``` so a language can be typed. On a blank line it becomes the block, on a line with text it goes after that line, and on a selection it wraps the selected lines.
- **Inline marks** (bold, italic, strikethrough, inline code) wrap the selection. With no selection they insert a pair with the caret between. Pressing again inside an empty pair, or with markers around the selection, removes them.
- **Heading** cycles `#`, `##`, `###`, plain.
- **Lists and quote** toggle on every non-empty selected line. Switching between bullet, checklist, and numbered replaces the old mark.
- **Link** inserts `[selection]()` with the caret in the parentheses, or `[]()` with the caret between the brackets.

## Known gaps (to build)

1. Bullets are drawn as • (see below). Numbered lists still show raw `1.`. Block quotes (a bar instead of `>`), tables, and horizontal rules are still to style.
2. Tapping a link does not open it yet. Image syntax is not rendered.
3. A checked item's text starts slightly further right than an unchecked one (the `x` is a different width than a space).
4. `~~~` fences, fences inside lists or quotes (the scanner handles ``` only).
5. A language label on code blocks, and auto-indent inside code on Return.
6. Tab and Shift-Tab to indent and outdent list items.
6. Dynamic Type changes are not re-applied to code fonts while the editor is open.
7. Fonts and themes from Spec 11 (settings).
8. Attachment and image syntax (Spec 07).
9. Find in note, spell check options for code, and an editor toolbar for the Mac.
10. ~~Local snapshots before an incoming sync overwrites a body (Spec 02, S2).~~ Dropped with Version History (2026-11-21).

## Acceptance tests

Automated (done, in `NotesCoreTests`): formatting commands (including out-of-range selections, emoji, and empty notes), fence scanning, and all grammar cases.

To run on devices (not yet verified):

1. On an iPhone, create a note and tap the ``` button: a block appears and the caret is after the fence. Type `swift`, press Return, type code: it is colored.
2. Move the caret out of the block: the fences disappear. Move it back in: they reappear.
3. Undo and redo after using each keyboard button.
4. Select text across a hidden fence and copy: the pasted text contains the real ``` lines.
5. **Japanese or Chinese input** keeps working while the highlight pass runs.
6. Resize the Mac window and the iPad Split View while typing.
7. Edit on one device, wait, and see the change on another without the cursor jumping on the device being edited.
8. Type 20,000 characters of mixed prose and code: no visible lag.
9. Rotate and use Dynamic Type at accessibility sizes: text and the keyboard bar stay usable.
10. On iPhone Duo (inner and outer display): the keyboard bar and editor adapt, and nothing sits under the camera region.

## Bullets

A bullet mark (`-`, `*` or `+`) is drawn as • in the system accent color when that has at least 3:1 contrast against the editor background (a bullet is a graphic mark), otherwise in the dim marker color (the secondary label color), and in the primary text color under Increase Contrast. The rule is `ListMarkerTint` in `RemarksCore`. The color is dynamic, so it follows light and dark appearance and a changed system accent. Numbered marks stay dim: they are text, which needs 4.5:1, and the default blue is only about 4.0:1 on white, so a tint would show in Dark Mode but not in Light Mode. This is display-only: the display paragraph swaps the one mark character for one • character, so the stored Markdown, copy, undo, sync, export, and every selection offset are unchanged. The hanging indent is measured after the swap, so wrapped lines continue under the text after the bullet, and nested bullets keep their indentation. Numbered lists, checklists, and quotes are unchanged. There is no per-level marker yet (• at every level).

### Native formatting controls

The navigation toolbar and keyboard accessory use the same SwiftUI button-style `Toggle` for formatting commands. The editor supplies the active state and handles commands; SwiftUI supplies selected, pressed, and disabled appearance. The keyboard accessory looks the same as the navigation toolbar: an active command is a circle filled with the tint, the others are primary. It does this with `.borderedProminent` on the active toggle and a semantic `Color(.systemBackground)` symbol, which is dark on the lighter Dark Mode tint and white on the Light Mode tint (the contrast test checks Light, Dark, and Increase Contrast). It has minimum 44 pt targets. There are no UIKit tint probes or calculated symbol colors.

The toolbar keeps the existing command order and More menu. Native visibility priorities allow formatting actions to overflow before Undo, Redo, and Done.
