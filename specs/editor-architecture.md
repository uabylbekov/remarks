# Editor implementation baseline

Decision: retain TextKit 2 for native text input and live Markdown presentation. SwiftUI owns navigation, system
menus, settings, and presentations. Do not replace this engine or change viewport ownership as part of styling fixes.

## Responsibilities

| Component | Owns | Must not own |
|---|---|---|
| RemarksCore | Source parsing, syntax tokens, validated TextEdit transactions | View geometry, keyboard insets, persistence timing |
| EditorSession | Note identity, composition protection, undo/save integration, external edits | Keyboard layout, toolbar appearance |
| RichPreviewRenderer / RichPreviewWebRenderer / RichPreviewCache | Per-editor render requests, serial WebKit lifecycle, generation-safe cancellation, and byte-bounded reusable snapshots | Native input, persistence, or modifying Markdown |
| LivePreviewController and elements | Display-only paragraphs, syntax colors, element metrics | Rewriting source, view safe areas |
| EditorContainer and EditorViewport | Which safe areas the editor reaches under, navigation toolbar, screen presentations, bounded editor allocation | Parsing, native selection, content-height measurement |
| NativeEditorViewController (iOS) | Pinning native input to the allocated viewport, turning the safe area and the keyboard overlap into content insets, native child-controller containment | Parsing, saving |
| Native text view | Selection, marked text, native input, scrolling and caret reveal | SwiftUI navigation |
| TableViewRegistry | Stable SwiftUI table hosts, placement from TextKit geometry, cell bounds conversion, revealing focused cells through native scrolling | Keyboard height estimates or document mutation outside TextEdit |
| CodeCopyButtonRegistry | Hosted SwiftUI `CodeCopyButton` controls positioned from TextKit opening-row geometry, stable block identity, and transient copied feedback | Source mutation, selection, undo, or persistence |
| HostedViewRegistry | Shared native host creation, root updates, frames, visibility, and containment for table and copy controls | Table identity, cell focus, copy feedback, or TextKit geometry |
| EditorCommandCatalog | The one ordered list of formatting controls (first group, then More, Attach included) that the Mac toolbar, the iPad navigation bar and the iPhone keyboard bar all draw from | Executing commands or saving notes |
| SwiftUI detail view | Querying the selected note and giving EditorContainer its note identity | Editor chrome, text view content insets, keyboard frame calculations |

## Stable contracts

1. Stored Markdown is the only document source. Presentation never changes copy, undo, or sync content.
2. Block syntax stays visible and editable, with muted markers and styled content. Inline wrappers and link
   destinations are hidden while reading and revealed when the caret or selection touches their span. Fenced code shows both
   fences and its editable language on a rounded card in the active code theme background, and inline code spans draw a
   rounded padded pill in the active code theme background with keyword-colored text. Headings retain their hierarchy, quotes their
   indentation, and inline content its styles. Tables and checkboxes remain rendered controls; the Note menu’s
   Edit Markdown Source sheet exposes the entire note, including their syntax, using the same native editor and
   save path. Done returns to the styled presentation. Fenced code is colored by its language. Unknown languages and code bodies over the existing 60,000 UTF-16-unit highlighting limit remain plain code deliberately.
3. A paragraph style is fully configured before an immutable copy enters an attributed string.
4. The editor is a scroll view, so it fills the whole area under the bars and the keyboard, and whatever overlaps it
   is its content inset, as with List, ScrollView and a UITextView in a navigation controller. SwiftUI owns the
   allocation: EditorViewport ignores every safe area on iOS (navigation bar, home indicator, keyboard). The native
   controller pins the text view to that allocation and sets `contentInsetAdjustmentBehavior = .always`, because
   `.automatic` ignores content shorter than the view. UIKit supplies the bars' safe area itself. The keyboard overlap,
   which UIKit's `keyboardLayoutGuide` reports, contributes additional scrollable space through the native text view's content inset. Text then
   starts below the bars, scrolls under them and under the keyboard bar, and stays clear of the keyboard at rest. There
   is no outer ScrollView or toolbar-height constant. `NativeEditorViewController` does observe the keyboard's show and hide
   notifications, only to animate that bottom inset with the keyboard's own curve, because `keyboardLayoutGuide` can keep
   reporting the accessory bar's height after dismissal begins.
5. Formatting is implemented by RemarksCore TextEdit transactions and applied through the platform coordinator and
   EditorSession. Toolbar surfaces do not edit the model directly.
6. On iOS one column wide, every formatting command and the attachment menu are in the bar above the keyboard: a
   scrolling glass capsule built from EditorCommandCatalog, floating with a gap above the keyboard. It is SwiftUI
   (`KeyboardFormattingBar`) hosted as the text view's input accessory, because a UIKit text view has no SwiftUI focus
   for `.keyboard`. The accessory reports its own fitting height and uses a flexible-height autoresizing mask, so a zero
   frame cannot pin it flat. At regular width (iPad, wide windows) there is no keyboard bar: `MarkdownUITextView` drops
   the accessory and picks it up again as the horizontal size class changes, and the navigation bar has the formatting
   buttons (`FormattingToolbarContent`, in the middle of the bar through `.toolbarRole(.editor)`). On iOS at every width
   the navigation bar also has Undo, Redo and the note's menu, and a Done button while the keyboard is up. They reach
   the text view through `EditorCommands` (`undo()`, `redo()`, `endEditing()`, and `canUndo`, `canRedo`, `isEditing`),
   which `EditorSession` keeps current from the text view's undo manager. The Mac keeps its window toolbar and has no
   Undo, Redo or Done: the Edit menu covers them.
7. Document toolbar commands are disabled while a table cell owns input. Cell editing
   must never accidentally apply a command to the document’s previous selection.
8. A note switch replaces the editor identity. Composition is not interrupted by appearance or model updates.
9. Block and inline math are parsed in RemarksCore alongside other Markdown constructs; render requests never implement a second grammar. New block behavior belongs in a MarkdownElement; changing a block must not change safe areas, toolbar layout, or
   persistence. New formatting commands must be added to the shared catalog and covered by a transaction test.
10. Code cards use NSTextLayoutFragment top/bottom margins and actual text-line bounds. Hidden code fences retain
    normal font metrics through a same-length display projection. Never move the caret independently of its line.

## Rendering integration

The native editor remains TextKit 2, embedded through Apple's representable APIs. SwiftUI TextEditor does not supply
this application's custom block-fragment and interactive Markdown table behavior. The keyboard accessory uses
UIKit's supported inputAccessoryView because the responder is a UITextView. These are explicit platform adapters.

Tables retain a hosted SwiftUI grid positioned from the native layout's reserved attachment geometry. An attachment
view-provider experiment produced a generic file icon in the running app despite passing provider metadata checks;
it was removed. Do not adopt it based on metadata or compilation alone. Any future replacement must demonstrate
visible cells, editing, focus preservation, source integrity, and resizing on both platforms before replacing this path.

The source sheet and isolated viewport fixtures disable Markdown rendering. This uses the same native input and
session path, so container regressions can be tested independently from element rendering.

## Checks required for editor changes

NoteEditor keeps its SwiftUI entry point separate from the iOS and macOS native adapters and preview fixtures.
Hardware shortcuts dispatch typed MarkdownCommand values; Shift-Tab remains a separate outdent action.
Debouncer shares cancellation and scheduling for saves, search, preview width refreshes, and Spotlight while preserving each caller's delay.

EditorPresentationTests imports the app in the existing hosted test target. Its layout, snapshot, control, and
platform checks live in separate files under the same serialized suite. TablePlacementTests and DesktopBehaviorTests
remain macOS suites. UI checks wait for observable state, queued UI transactions, keyboard notifications, or actual
pending refresh completion instead of fixed sleeps. Keyboard dismissal checks wait for layout transaction completion
and for remaining native layer animations to finish. Debouncer cancellation tests await both replaced and current requests
individually before asserting which work ran. It verifies syntax colors,
UTF-16 offsets after edits, unchanged source, formatting command coverage, native code-line/caret containment, and
SwiftUI container allocation during portrait/landscape resizing. RemarksCore tests cover parsing and transactions.
These are complementary to device checks.

For viewport or toolbar changes, check iPhone and iPad in portrait and landscape, narrow and wide columns, empty and
long notes, code, tables, attachments, software keyboard, hardware keyboard, and keyboard dismissal.
Confirm first/last lines and caret visibility. For rendering changes, also check macOS and light/dark appearance.
Use disposable/in-memory fixtures; do not type into an existing user note during validation.

This decision freezes ownership boundaries, not a claim of production readiness. A software-keyboard check blocked by
simulator configuration remains an open release check. Do not report it as passed from hardware-keyboard evidence.

The detailed 2026-11-23 engine review, corrected lifecycle contracts, test results, and remaining device checks are recorded in [editor-engine-review.md](editor-engine-review.md).
