# Device test checklist

Everything here is built and passes automated tests or previews, but has **not been tried on a real device**. Use a Mac and an iPhone signed into the same iCloud account. Mark each line **Pass**, **Fail**, or **Odd**, and write down what you saw for anything that isn't Pass.

Run the app from Xcode on each device first. Do the iPhone checks on the iPhone and the Mac checks on the Mac, unless a line says both.

## 1. Sync (Spec 02)

| # | Do this | Expect |
|---|---|---|
| 1.1 | Create a note on the iPhone | It appears on the Mac within about a minute |
| 1.2 | Edit it on the Mac | The change reaches the iPhone |
| 1.3 | Turn on Airplane Mode on the iPhone and edit a note, then reconnect | The edit reaches the Mac once the iPhone is back online. (The app shows no sync status of its own; iCloud settings do) |
| 1.4 | On the Mac, restore a note that has been in Recently Deleted for over 30 days. Keep the iPad offline (Airplane Mode), then launch the app on it and wait several minutes | The note stays on the iPad. Back online, the restore arrives and the note is still there |
| 1.5 | Sign out of iCloud on a device, trash a note, set its deleted date back over 30 days, relaunch and wait a minute | The note is deleted for good, because this device holds the only copy |

## 2. Editor conflict fix (Spec 06)

This is the riskiest change. It decides what happens when a note changes while it is open.

| # | Do this | Expect |
|---|---|---|
| 2.1 | Open a note on the Mac and don't type. Edit the same note on the iPhone | The Mac editor updates to the new text |
| 2.2 | Open a note on the Mac and type a few words (don't wait). On the iPhone, add a line and an attachment to the same note | Your typed words stay. If both sides changed from the editor's last known text, the incoming version is preserved as a separate note with working attachments |
| 2.3 | Type, then immediately switch to another note | Nothing you typed is lost |

## 3. Siri and Shortcuts (Spec 06)

| # | Do this | Expect |
|---|---|---|
| 3.1 | Open the Shortcuts app and look for the app's actions | Create Note, Add to Note, Find Notes, Get Note Text, Open Note, Move Note to Recently Deleted |
| 3.2 | Run **Create Note** with some text | A note appears in the app and the result shows its title |
| 3.3 | Quit the app fully, then say "Create a note in Notes" to Siri | The note is created without the app opening to a blank screen |
| 3.4 | Run **Add to Note** on a note | The text is added at the end, on a new line |
| 3.5 | Run **Add to Note** while that note is open and focused | The text is not lost (see 2.2) |
| 3.6 | In Shortcuts, add **Find Notes** and filter by title, pinned, or folder | The right notes come back, newest first |
| 3.7 | Run **Get Note Text** | The Markdown text comes back |
| 3.8 | Run **Open Note** | The app opens on that note |
| 3.9 | Run **Move Note to Recently Deleted** | It asks first; the note is in Recently Deleted afterward |
| 3.10 | Run an action on a note that is in Recently Deleted | A clear message, not a generic failure |

## 4. Editor look and feel

- [ ] iPhone, iPad, and Mac: select Synthwave in Appearance settings. Both the preview and an open code block show a subtle glow in Light Mode and the stronger existing glow in Dark Mode; comments do not glow. Increase Contrast suppresses glow in both. Choose Synthwave and the other themes from the system Theme picker. Repeat at the largest accessibility text size and with VoiceOver; the current value and menu checkmark identify the selection.

- [ ] iPhone, iPad, and Mac: in Appearance settings, compare the preview canvas with an open editor in Light and Dark Mode. The canvas (including the row insets) matches the editor; code retains its selected theme background. Try every code theme, Increase Contrast, Reduce Transparency, and the largest accessibility text size. The preview remains readable without clipping, and VoiceOver reads the combined sample.

| # | Do this | Expect |
|---|---|---|
| 4.1 | Type a fenced code block on the iPhone (use the ``` button on the keyboard bar) | A card appears with a language label when you tap outside it |
| 4.2 | Tap into the code block, then out again | The card does not change size and nothing below it moves |
| 4.3 | Put blank lines inside a code block | No thin lines between the code lines |
| 4.4 | Look at the keyboard bar | Native formatting and attachment menus, checklist/table buttons, and keyboard dismissal work; the top toolbar also exposes formatting and attachments with the keyboard hidden |
| 4.5 | Type `- [ ]` and Return | A new checkbox line; tapping a box toggles it |
| 4.6 | Select text and press ⌘B, ⌘I (Mac) | Bold and italic wrap the selection |
| 4.7 | iPad with a hardware keyboard, language set to German (then Japanese): in a note, hold the ⌘ key | The shortcut list shows Fett, Kursiv, Inline-Code, Link, Codeblock and Listeneinzug verkleinern (and the Japanese names), not English |
| 4.8 | Mac toolbar and iPhone keyboard bar: put the caret in bold text, then in a bullet list. On the Mac also open the More menu. Repeat in Dark Mode, with Increase Contrast, and with VoiceOver on | Bold and the bullet list toggles show their native selected appearance while the caret is in them, and the More menu shows a checkmark by an active item. The active ones are easy to tell from the others in Dark Mode with Increase Contrast. VoiceOver reads an active button as selected. Tapping an active button turns that format off |

## 5. Appearance settings (Spec 11)

| # | Do this | Expect |
|---|---|---|
| 5.1 | iPhone: tap the **Aa** button in the sidebar. Mac: press ⌘, | Settings opens with a live preview |
| 5.2 | Change the text font, size, and code theme with a note open behind it | The open note restyles right away |
| 5.3 | Pick **Fira Code**, **JetBrains Mono**, and **IBM Plex Mono** for code | The code font changes; `->` shows as an arrow in Fira Code |
| 5.4 | Change a setting on the Mac, wait a minute, open the app on the iPhone | The same setting is there (this one can take a while) |
| 5.5 | **Reset to Defaults** | Everything returns to the default look |

## 6. Sidebar and navigation

| # | Do this | Expect |
|---|---|---|
| 6.1 | iPhone: open a folder, then go back | The sidebar does not jump while going back |
| 6.2 | Create a folder, a tag, and move notes between them | Counts update; Recently Deleted restores |
| 6.3 | Search "cafe" with a note titled "Café" | It is found; the All Notes / Here switch works |
| 6.4 | Rotate the iPad (or resize the Mac window) | Columns adapt |
| 6.5 | Settings, Accessibility, Display & Text Size, Larger Text: turn on Larger Accessibility Sizes and drag to a large size. Open the note list | Each row shows the title, then the date, then the preview below it, and the preview wraps to up to three lines instead of ending in "…". At normal sizes the date and preview are on one line, as before |
| 6.6 | Mac: select Recently Deleted, then choose File, New Note (⌘N) | A new empty note opens in All Notes and stays. It is not deleted when the window moves to All Notes |
| 6.7 | Create a new note, type nothing, then open another note (or go back on iPhone). Look in Recently Deleted | The empty note is gone and is not in Recently Deleted. A new note that has text stays |

## 7. Attachments (Spec 07)

| # | Do this | Expect |
|---|---|---|
| 7.1 | iPhone: tap the paperclip on the keyboard bar, choose **Photo Library**, pick a photo | The photo appears inline in the note, on its own line |
| 7.2 | Paperclip, **Take Photo** (iPhone) | The camera asks for permission once, then the photo is added |
| 7.3 | Paperclip, **Choose File**, pick a PDF | A chip with the file name and size appears; tapping it opens Quick Look (the same panel on the Mac) |
| 7.4 | Mac: paperclip in the toolbar, **Photo Library…** and **Choose File…** | The same results; clicking a chip opens the Quick Look panel |
| 7.5 | Mac: drag a file from Finder into the note | It is added at the caret |
| 7.6 | Move the caret up and down through the picture and chip lines | Nothing around them shifts; the raw `![…](attachment://…)` text shows only while the caret is on the line |
| 7.7 | Add a very large file (over 25 MB) | A message says it is too large and nothing is added |
| 7.8 | Add a note with a photo on the Mac, open it on the iPhone | The text arrives first, then the picture fills in |
| 7.9 | Delete the picture's line, then undo | The picture comes back |
| 7.10 | Look at the note in the list | The row shows the attachment's name, not a link |
| 7.11 | Copy a picture (screenshot or from another app), tap into a note, paste | It is added as an attachment, on its own line |
| 7.12 | Mac: copy a file in Finder, paste into a note | It is added as an attachment |
| 7.13 | Copy text from a web page that has pictures, paste | Only the text is pasted |
| 7.14 | Note menu, **Export as Markdown…**, pick a place | A folder with the `.md` file and an `attachments` folder; opening the `.md` in another editor shows the pictures |
| 7.15 | Install this build over the released 1.0.1 build on a device that already has notes with attachments (do not delete the app first), with iCloud on | The app opens, every note and attachment is still there, and a new attachment can be added. The CloudKit Console shows `CD_unreferencedSince` on `CD_Attachment` in the development environment before the schema is deployed to production |
| 7.16 | A note that needs a newer version of the app (its `minimumReaderVersion` set to 2; the app cannot make one yet, so set it in a debug build) | The list shows its title, date, and "Needs a newer version of Remarks". Opening it shows "Update Required" with no editor. Its menu has no Export. Siri and Spotlight do not find it, and asking Siri to append to it says the note needs a newer version. It is still there after the next maintenance pass, with its attachments |
| 7.17 | On a Mac that has just been set up with iCloud, open a note with a photo before the photo has downloaded, then export it as Markdown | A dialog says some attachments are not available, with Export Without Them and Cancel. Cancel saves nothing and shows no save panel. After the photo has downloaded, exporting gives no dialog and the folder has the photo |

## 8. Tables and the formatting toolbar

| # | Do this | Expect |
|---|---|---|
| 8.1 | Mac: look at the editor toolbar | Heading, Bold, Italic, Checklist, **Table**, **Attach** (paperclip), the two lists, and a **More** menu. Narrow the window: the last buttons fold into the » menu first |
| 8.2 | iPhone: look at the keyboard bar | Heading, Checklist, **Table**, **paperclip** come first, then the other buttons |
| 8.3 | Tap **Table** | A 3 by 3 table is inserted with "Column 1" selected, drawn as a card with a bold header |
| 8.4 | Add a photo or file, and the caret ends on the line after it | The attachment shows as a picture or chip, not as raw text |
| 8.5 | A wide table on an iPhone | The row is cut at the edge (it does not scroll sideways yet) |

## 9. Spotlight (Spec 06)

| # | Do this | Expect |
|---|---|---|
| 9.1 | Create a note called "Zebra plan", wait a few seconds, search "Zebra" in Spotlight | The note appears; choosing it opens the app on that note |
| 9.2 | Move the note to Recently Deleted and search again | It is gone from Spotlight |
| 9.3 | Settings, turn off **Show Notes in Spotlight**, search again | Nothing from the app appears; turning it back on brings the notes back |
| 9.4 | Search for a word that is only in the middle of a note's text | It is not found (only titles, previews, and tags are indexed) |
| 9.5 | On the Mac, rename a note to "Giraffe plan" while the iPhone has the app open and nothing is edited on the iPhone. Wait for the change to reach the iPhone, then search "Giraffe" in Spotlight on the iPhone | The note is found by its new title within about a minute, without editing anything or relaunching the app on the iPhone |

## 10. Editor polish, spacing, and settings

| # | Do this | Expect |
|---|---|---|
| 10.1 | Type `- ` and some text | A dot appears in place of the dash; the stored text still has the dash |
| 10.2 | Type `> ` and some text, on two lines | A bar at the left of both lines, softer text, and no shifting when the caret enters or leaves |
| 10.3 | Type `---` on its own line, then move away | A horizontal line across the text |
| 10.4 | Tap a link in a line the caret is not on (iPhone), or click it (Mac) | It opens. In the line the caret is on, a tap only places the caret |
| 10.5 | A table with many columns on the iPhone | The font shrinks to fit (down to 60%); rotate the phone and it re-fits |
| 10.6 | Settings, drag **Line Height** | Open notes re-space at once; typing the first letter on a new empty prose or code line does not shift the line or resize the caret |
| 10.7 | Settings, turn **Ligatures** off with Fira Code or JetBrains Mono | `->` and `!=` in code show as separate characters |
| 10.8 | Install over an older build that has notes (schema migration) | The app opens and the notes are all there |
| 10.9 | Mac: at the end of a note, type `## Title` and press Return; then in a note ending with an open code block, press Return at the end | The blinking caret is visible on the new line right away, without pressing another key. Repeat with line spacing at 0 and at the default |

## 11. Accessibility

| # | Do this | Expect |
|---|---|---|
| 11.1 | Turn on VoiceOver (iPhone or Mac) and navigate through a Markdown table in a note | Each cell announces its header/row/column position and text, double-tapping edits it, and the VoiceOver Actions rotor offers Insert/Delete Row/Column and Delete Table |
| 11.2 | With VoiceOver on, open Appearance Settings | On iPhone, the **Size** and **Line Spacing** sliders announce their titles without reading decorative "A" labels; **Theme** switches cleanly via the accessibility picker |
| 11.3 | iPhone: enable Larger Accessibility Sizes and set Dynamic Type to the largest size (AX5), then open Appearance Settings and a note with a table, PDF attachment chip, and active keyboard formatting bar | Theme swatches wrap cleanly in an adaptive grid; formatting bar icons stay unclipped inside 44 pt touch targets; table rows and cell menus remain legible; the attachment chip scales its filename and size without truncation |
| 11.4 | Toggle **Increase Contrast** on and off in System Settings (Mac) or Display & Text Size (iPhone) while a note is open | The open editor updates immediately without relaunch: unchecked checkbox rings thicken with higher contrast, table borders/dividers sharpen, attachment chips gain a clear border, and active keyboard bar and iPad toolbar buttons keep high-contrast fill and symbol colors |
| 11.5 | Set a bright accent color (e.g. Yellow or Amber) and check a `- [x]` task item | The checkmark inside the filled circle uses a dark stroke so it stays clearly legible |

## When something fails

Note the device, the iOS or macOS version, and the exact steps. For 2.x and 3.x also note whether the app was open and which note was focused. Anything marked **Fail** or **Odd** goes to the top of the next session.

## Code block copy buttons

Verified on iPhone 18 Pro simulator (2026-12-02) with in-memory screenshot fixtures: the copy icon aligns with the opening language row; tapping shows a checkmark and the “Copied” accessibility label without changing editor focus or opening the keyboard. VoiceOver navigation itself was not exercised.

Remaining checks on iPhone, iPad, and Mac:

- Copy backtick and tilde blocks, including Unicode, CRLF, blank lines, and an unclosed block. Paste into a disposable note and confirm the body matches without fences or language.
- Scroll, resize, rotate, edit above and inside multiple blocks, and switch notes. Buttons stay with their blocks without covering the language or changing focus, selection, or undo history.
- Empty blocks disable Copy; Recently Deleted permits it; Edit Markdown Source and rendered Mermaid previews hide it.
- With VoiceOver, navigate to each Copy button, activate it, and verify the copied feedback. Check accessibility text sizes, light/dark mode, Increase Contrast, and Reduce Motion across code themes. Icons remain recognizable and reachable without obscuring text.
- Dynamic Type: at the largest accessibility size the Copy circle and its icon grow with the text, the fence row stays clear of it, and the code text does not run underneath. Repeat with the text size setting at its smallest and largest.
- Touch target: on iPhone and iPad the Copy button responds to a touch within a 44 pt square around the circle. Tap just outside the circle on all sides to confirm it copies, and that a tap on the first code line's text still places the caret.
- Inline code that wraps across two lines: each line's pill ends at the last visible character, with no extra space at the wrap. Check in a bullet, a checklist item and plain text.

## Synthwave code theme

- [ ] On Mac, iPhone, and iPad, select Synthwave in Appearance. Open a Swift fenced block with keywords, strings, comments, numbers, and types. In Dark Mode the deep purple code background remains visible against the editor, with glow around every highlighted token except comments (including function names, types, and numbers) in both the settings preview and actual notes. Check at the smallest and largest code sizes for clipping and legibility.
- [ ] Switch to Light Mode and enable Increase Contrast while the note is open. The palette remains readable and glow disappears. Switch back and confirm glow returns. Repeat with Reduce Transparency and Reduce Motion; there is no animation.
- [ ] iPhone and iPad only (the Mac render and copy paths are covered by tests): in Dark Mode the glow draws around keywords, strings, functions, types, and numbers, and it is gone in Light Mode and under Increase Contrast without reopening the note. Select code, copy, and paste as rich text into Notes or Pages: the pasted text has no glow.
- [ ] Open a note with a very large Swift code block (a few thousand lines) in Synthwave and scroll: opening and scrolling feel the same as in the Standard theme.
- [ ] Change to another theme, edit text after a glowing keyword, copy code, undo, and export Markdown. No shadow leaks into prose or other themes, and Markdown remains unchanged.
- [ ] With VoiceOver and accessibility text sizes, select Synthwave, verify the theme name and selected state, and check that the theme choices remain reachable. Compare the settings preview’s glow with an actual note.

## Monokai code theme

- [ ] On Mac, iPhone, and iPad, select Monokai in Dark Mode and open a fenced code block. The darker olive-black card is visible against the editor background (black on iPhone, `#1E1E1E` on Mac) and its text is readable. If the card blends in, raise the surface slightly in `CodeTheme.monokai`.

## Drawn bullets

- [ ] On Mac, iPhone, and iPad, type `- item` (also `* item` and `+ item`): the mark shows as • as soon as the space is typed, and the stored text is still `- item` (check the source or export). Wrap a long bullet and a nested bullet: wrapped lines line up under the text, not under the bullet.
- [ ] Place the caret before and after the bullet, backspace through the marker and the space, and undo: nothing jumps, and Return on an empty bullet ends the list as before.
- [ ] Largest accessibility text size: the bullet scales with the text and stays aligned. VoiceOver reads the line as a list item or reads the bullet naturally (note what it announces).
- [ ] Select and copy a bulleted list, paste into a plain-text field: the pasted text uses `-`, not •.
- [ ] The bullet is the accent color. On Mac, switch the system accent (Settings > Appearance) to Yellow, then Graphite, in Light and Dark: the bullet stays visible (a light accent on a light editor falls back to gray) and changes without reopening the note. Turn on Increase Contrast: the bullet becomes the text color.
- [ ] Numbered lists are unchanged (gray `1.`).

## Subfolders in the note list

- [ ] iPhone and iPad search regression: open a notes list from the sidebar, enter and dismiss search, push a child folder, and repeat. Search appears below the navigation title without pulling to reveal it, appears once per transition, and produces no search navigation-item ownership assertions. The bottom bar keeps New Note. Search scopes, filtering, and New Note still use the visible folder. Check Dynamic Type, VoiceOver, Increase Contrast, Dark Mode, and Reduce Motion.
- [ ] iPhone sidebar toolbar regression: return from a notes list using Back and swipe-back, including after dismissing search. New Folder stays visible throughout the return transition and opens the naming alert once. Repeat with Reduce Motion and the largest accessibility text size.

- [ ] iPhone regression: open a parent folder, then a child folder. The child list opens directly, with no blank detail screen. One Back returns to the parent, including after several nested folders. Opening a note in the child and going Back returns to that child. Complete a swipe-back and cancel another halfway through: neither duplicates a folder or opens a blank editor.

- [ ] iPhone: open a folder that has subfolders. A **Folders** section is listed above its notes with one row per subfolder and its note count. Tap a row: that folder opens with its own subfolders and notes. Back (and swipe-back) returns to the parent folder's list, and the last Back reaches the sidebar.
- [ ] iPhone: open a note from a subfolder's list, then Back: the subfolder's list shows again. Back twice more reaches the parent, then the sidebar. The note you opened is closed once its folder is no longer the one shown.
- [ ] iPhone: a folder with only subfolders shows the Folders section and no "No Notes". A folder without subfolders looks as before. A subfolder moved to Recently Deleted disappears from the section. Searching hides the section.
- [ ] iPad in a narrow window (Split View, Slide Over): same as iPhone. Push a child folder, then widen the window: the Folders section goes away, the child remains visible as the column root, and the sidebar highlights and reveals that child. Compact folder history is cleared; choosing the parent in the sidebar opens its notes. Narrow again: the child remains the root and new subfolder pushes support Back normally.
- [ ] iPad: push a child folder in a narrow window, open one of its notes, then widen and restore the scene. The saved location is the child folder and its selected note remains open. A fresh compact launch still starts at the sidebar.
- [ ] iPad in landscape and portrait with the sidebar and list both showing: the sidebar's bottom bar has only New Folder (on the left), the list has the one New Note button, and a folder with subfolders shows no Folders section in the list. iPhone: the sidebar's bottom bar has both New Folder and New Note.
- [ ] iPad (full width) and Mac: the note list has no Folders section. Selecting a folder in the sidebar also opens it there, with its ancestors, so its subfolders show under it. Collapse it by hand: it stays collapsed until the selection changes.
- [ ] iPhone and iPad: search inside a folder (so the All Notes / folder scopes show). The results card sits clear of the scopes, under a heading with the match count, and rows are as tall as the system cells make them. Check at the largest text size.
- [ ] iPhone and iPad: swipe-delete a note that is the last row of its card, then one in the middle, and delete a note that is alone in its section. The card closes up with rounded corners the whole way: no square-cornered leftover of the row, and no row text drawn over the next heading. Pin and unpin a note, and make a new one: the rows move smoothly.
- [ ] iPhone and iPad: the note list is rounded cards on a grey background in every place (All Notes, a folder, a pushed subfolder, Recently Deleted, search results). Pinned and date headings, thumbnails, swipe actions, and the search field below the navigation title still work.
- [ ] VoiceOver reads each subfolder row as its name with its note count and says it opens a folder. At the largest accessibility text size the rows stay readable.

## iPad formatting toolbar

- [ ] Activate and deactivate Bold, Italic, and lists at the caret: each control stays in the same shared toolbar capsule. Focus still adds Done. Check Light/Dark Mode, Increase Contrast, custom yellow and dark tints, VoiceOver selected state, and keyboard activation.
- [ ] Recently Deleted: cancel a permanent deletion and confirm the note remains. Confirm deletion and check that the row and any empty date section animate away, without a blank row or premature disappearance. Repeat for Empty Recently Deleted and with Reduce Motion enabled.

- [ ] iPad at full width: open a note. The navigation bar shows Heading, Bold, Italic, Checklist, Table, Attach, the two lists and a More menu, then the note's `…` menu. Put the caret in a bulleted line: the bullet button is filled. Each button formats the note as it does on the Mac.
- [ ] iPad in a narrow window (Split View, Slide Over) and iPhone: the navigation bar shows only Back and `…`, and the formatting is in the keyboard bar.
- [ ] A note in Recently Deleted and a table cell being edited: the formatting buttons are dimmed.
- [ ] VoiceOver reads each button by name and says whether it is on. At the largest accessibility text size the bar folds the last buttons into the overflow menu.

## Undo, redo, and Done on iPhone and iPad

- [ ] iPhone: open a note. The navigation bar shows Back, Undo, Redo and `…`, with Undo and Redo dimmed. Tap into the text: a Done button (a checkmark) appears at the right, and the keyboard bar above the keyboard has formatting buttons only, with no Hide Keyboard button.
- [ ] In the keyboard bar, an active command (put the caret in a bulleted line, or bold text) is a solid tint circle like the iPad toolbar's, with the other commands in the primary color. Symbols remain readable in Light and Dark Mode, Increase Contrast, and Reduce Transparency. At the largest accessibility text size the bar grows, and every command remains reachable by scrolling.
- [ ] Type, then tap Undo: the typing goes, Undo dims and Redo lights up. Tap Redo: it comes back. Make several edits (typing, a list, bold): each Undo steps back one, as shaking the device does.
- [ ] Tap into the text and tap Done, a few times: the undo, redo and `…` group slides over and Done grows out of it in one motion, and on the way out Done folds back into the group. Nothing jumps first and fades in afterwards.
- [ ] Tap Done: the keyboard goes away and Done disappears. Open a different note: Undo and Redo start dimmed.
- [ ] Tap into a table cell: Done is shown, Undo and Redo are dimmed, and Done puts the keyboard away.
- [ ] A note in Recently Deleted: Undo and Redo are dimmed and there is no Done. Restore (a tray with an up arrow) looks different from Undo (a curved back arrow), in the navigation bar, the swipe action, and the context menu.
- [ ] iPad full width: Undo, Redo, Done and the formatting buttons share the bar, with the last ones folded into the `»` menu when it is narrow. The keyboard bar is not shown above the on-screen keyboard. Resize into Split View and back: the keyboard bar comes and goes with the width, with the keyboard up.
- [ ] Largest accessibility text size and VoiceOver: Undo, Redo and Done are all reachable and read by name, and the navigation bar is not cut off. The Hide Keyboard string is no longer used.

## Native SwiftUI controls

- [ ] On iPhone and iPad, change between compact and regular widths while editing. Formatting appears in the keyboard accessory or navigation toolbar, respectively. At constrained widths, Undo, Redo, and Done remain available before formatting actions overflow.
- [ ] With VoiceOver, activate a formatting toggle twice: its state and the Markdown update each time. Done dismisses the keyboard; Undo reverses the formatting.
- [ ] In Appearance settings, open the Theme picker, choose every theme, and reopen the menu. The checkmark, current value, preview, and open editor follow the selection. Repeat in German and Japanese, at accessibility text sizes, and with Dark Mode and Increase Contrast.

## Note list scroll position

- [ ] iPhone: open All Notes, scroll to the very bottom, open the last note, and go back (Back button and edge swipe). Known platform limitation (iOS 27.2 simulator): the list may come back about 52 pt higher, because the system briefly drops its bottom inset while the pushed note hides the bottom toolbar. Mid-list positions must be unchanged. Re-check on each new iOS release; if the shift is gone, remove this note.
- [ ] Appearance settings, Code: with SF Mono, Menlo, Courier New, or IBM Plex Mono the Ligatures switch is dimmed and off, and nothing in the list moves. Choose Fira Code or JetBrains Mono: it is enabled again and shows its saved value. Check at the largest accessibility text size and with VoiceOver (a dimmed control is announced as dimmed).

- [ ] Turn on Reduce Motion (iPhone: Settings > Accessibility > Motion; Mac: System Settings > Accessibility > Display). Tap into a note and then tap Done, and focus a table cell: the Done button and the toolbar change appear and disappear without the slide. With Reduce Motion off they animate as before.

- [ ] Add five large photos from the library at once (iPhone and Mac), and paste a large image: the editor stays responsive and typing does not stall while they are added; each photo appears in the order chosen. Close the note while they are being added: nothing is inserted into another note. Not measured yet: no before/after timing of the freeze exists.

- [ ] iPhone with an image or a file copied (not text): open the editor's edit menu (tap the caret) and check that Paste appears, and that iOS does not show an "Allow Paste" alert before you choose Paste. `canPerformAction` in `NoteEditor.swift` reads `UIPasteboard.itemProviders` to decide, and Apple's docs do not say whether that triggers the alert (only `hasImages`, `hasStrings`, `hasURLs` are documented as detection-only). If the alert appears, narrow the check to those properties; that changes which clipboard contents enable Paste, so ask first.
