# Spec 04: Organization and Search

Status: **Approved to build (2026-11-19).** Milestone: M1.
Depends on: Spec 01 (data model), Spec 03 (editor), `00-platform-design.md` (iPhone Duo, Liquid Glass).

## Decisions

| Question | Decision |
|---|---|
| How are tags added to a note? | **Tag picker only.** A menu on the note adds and removes tags. A typed `#hashtag` is ordinary text. Inline hashtag parsing is a possible later feature |
| Where does search look? | **Everywhere by default**, with a scope switch that narrows it to the current folder or tag. Matches title, body, and tag names, ignoring case and accents |

## Structure

A three-column `NavigationSplitView`: **sidebar** (where notes live), **note list**, **editor**.

On iPhone and on the iPhone Duo outer display it collapses to one column at a time. On the Duo inner display and on iPad and Mac it shows two or three columns. It uses standard components only, so it follows Liquid Glass and the Duo layout rules automatically (D1 to D10, G1 to G5).

### Sidebar

| Section | Items |
|---|---|
| (top) | **All Notes**, **Unfiled** |
| Folders | The folder tree (unlimited depth, expandable), in manual order |
| Tags | All tags, alphabetical |
| (bottom) | **Recently Deleted** |

Virtual items (All Notes, Unfiled, Recently Deleted) are queries, not stored data (Spec 01).

### Note list

- Pinned notes first, then the rest, sorted by **date modified**, newest first. Sorting by date created or title is a later option.
- Row: title, a one-line snippet (or the matching text while searching), a pin mark, and the date.
- While searching, results are ranked: title matches first, then body and tag matches, each by date modified. Pinning does not reorder search results.
- Swipe: pin and unpin (leading edge), delete (trailing edge). In Recently Deleted: restore and delete forever.
- Permanent deletion animates the confirmed removal, including Empty Recently Deleted, and disables that motion when Reduce Motion is enabled. Opening or cancelling the confirmation never removes the row. The Mac list retains its existing animation suppression for grouped-row layout stability.
- Context menu (touch and pointer): Pin, Move to a folder (including Unfiled), Tags, Delete.
- Empty states for no notes, no results, and an empty Recently Deleted.
- **New notes are drafts.** A note you have just created and not typed into is a draft. Leaving it while it is still empty (opening another note or place, going back on iPhone, or trashing its folder) deletes it outright, and it never goes to Recently Deleted. Once it has any content it is an ordinary note. A draft is created in the place the window is showing, except that New Note from Recently Deleted opens All Notes, because Recently Deleted cannot show a new note. Moving to the place the draft was created in never counts as leaving it (`DraftNote` in `RemarksCore`).

### Folders

- Create (top level or inside a folder), rename, delete, and move notes into folders.
- Deleting a folder moves it and its subtree and notes to Recently Deleted together, and restoring undoes exactly that (Spec 01).
- **Opening a folder that has subfolders lists them, where the sidebar tree is not beside the list.** At compact width (iPhone, a narrow iPad window; the window's size class, read in `ContentView`, because a column's own size class is not the window's: the iPad's sidebar and list columns report compact) the note list shows a **Folders** section above the notes: one row per subfolder (not in the trash), in manual order, with its note count. Choosing a row pushes that folder onto the content column's `NavigationStack`, so Back returns to the parent folder's list and only the last Back reaches the sidebar; swipe-back does the same. The section is hidden while searching, and a folder with only subfolders shows just that section instead of "No Notes" (`SubfolderListing`). At regular width (Mac, iPad) the note list has no Folders section: the sidebar tree already shows the subfolders. Selecting a folder also opens it in the sidebar, with its ancestors, so its subfolders show under it (`Folder.idsToOpenInSidebar`). The sidebar's bottom bar has New Folder, and New Note only at compact width, where the sidebar is the first screen; wider, the note list beside it has New Note, and a second button would duplicate it. On iOS search results are one section headed with the number of matches ("5 notes"), which also spaces the card below the search scopes, and rows take the list's own cell padding (the Mac rows keep a little of their own). On iOS the note list is an inset grouped list (rounded cards, like the sidebar), so a list pushed onto the stack looks the same as the one that opened the folder. The lists on the stack share the open note, and only the one on top closes it when the note is not in that list.
- Folders can be reordered among their siblings by drag, and moved to another parent (or to the top level) with "Move to". A note can be dragged onto a folder. New folders append after their siblings.

Subfolder rows use a system button to append once to the content column's folder path and are excluded from the list's note selection. A folder UUID must never become the selected note. Note rows continue using selection-driven navigation to the detail column. This separates local folder pushes from split-view selection without changing the adaptive three-column structure.

The window owns the root and pushed folder path together (`FolderNavigation` in `RemarksCore`). Scene storage follows the visible destination, while the sidebar selects the column root: changing split-view selection during a compact push would reset the embedded stack. Compact Push and Back change the visible destination without replacing the root. When an iPad window widens, the visible folder becomes the column root and sidebar selection, and compact folder history is cleared; the sidebar tree supplies folder navigation at regular width. Choosing a place in the sidebar replaces the root and clears the path. At regular width, restoration opens the saved visible folder and keeps a selected note that belongs to it; compact launch continues to start at the sidebar.

### Tags

- A menu on the editor lists all tags with checkmarks for the ones on this note, and **New Tag…**.
- Tag names are matched ignoring case and accents. Creating a duplicate reuses the existing tag.
- Selecting a tag in the sidebar lists the notes that have it.
- Renaming and deleting a tag happen from its sidebar context menu. Deleting a tag removes it from all notes and never deletes a note.

### Search

- Search lives only in the note list and pushed subfolders (never on the sidebar). On iPhone and narrow iPad windows (compact width), pure SwiftUI `DefaultToolbarItem(kind: .search, placement: .bottomBar)` places search in the **bottom toolbar** alongside **New Note**, expanding cleanly above the keyboard; on iPad at regular width, `.searchable(..., placement: .navigationBarDrawer(displayMode: .always))` keeps search visibly above the note list without pulling to reveal it while **New Note** keeps its bottom-bar slot. Known platform limitation: on iOS 27.2 (simulator), returning from a note opened while the list was scrolled to the very bottom leaves the list one bottom-bar height (about 52 pt) higher, because the system briefly drops the list's bottom inset when the pushed note hides the bottom toolbar. This reproduces with a plain `ToolbarItem(placement: .bottomBar)` and no custom code, so the app does not work around it. `returningFromLastNoteInLongListPreservesScrollOffset` records it as a known issue and will report when it stops happening; the device checklist has the manual check. On Mac, a compact Search button in the note-list column's trailing toolbar (and `⌘F`) toggles an inline search bar at the top of the note list column (`safeAreaBar(edge: .top)`), so enabling search never widens the window toolbar or pushes editor formatting controls into overflow.
- The note list and pushed subfolder lists share one search state (`NoteSearchState`), keeping the query intact while drilling into and popping back between folders, and clearing when returning to the sidebar or switching sidebar destinations.
- Every word typed must match somewhere in the note's title, body, or tag names (all words, any order).
- A scope switch under the field: **All Notes** (default) or **Here** (the selected folder or tag).
- Recently Deleted is searched only when it is the selected sidebar item.
- Case and accents are ignored: "cafe" finds "Café".

## Where the logic lives

Pure and tested in `NotesCore`: `NoteScope`, `NoteFilter` (scope, search, sorting, ranking), search snippets, and the folder and tag operations (rename, remove tag, delete tag, delete forever, empty trash). The views only call these, so the Siri and App Intents work (milestone 3) can reuse them.

## Keyboard shortcuts

⌘N new note, ⇧⌘N new folder, ⌘F search. Delete key moves the selected note to Recently Deleted.

## Acceptance criteria

1. Notes can be filed into folders, found by folder, by tag, and by search, and restored from Recently Deleted.
2. Search finds a word in the title, in the body, and in a tag name, ignoring case and accents, and requires all words.
3. Folder deletion, restore, and the tree behave as in Spec 01's tests, now visible in the UI.
4. A note created while a folder is selected goes into that folder. While a tag is selected it gets that tag.
5. Lists stay correct when a note changes on another device (sync) while visible.
6. Works on iPhone, iPhone Duo (outer and inner display, folded and open), iPad, and Mac window resizing.
7. VoiceOver reads each row as title, snippet, and date, and sidebar items with their counts.
8. 5,000 notes: scrolling and search remain responsive.

## Known gaps and later work

- Drag a folder onto another folder to nest it. (Reordering by drag, "Move to", and dropping notes onto folders are built.)
- Sort options (created, title) and list density.
- Smart folders (saved searches), inline hashtags, and search operators such as `tag:` or `in:`.
- A real full-text index. v1 filters in memory, which is fine for thousands of notes. Spotlight indexing in Spec 06 will add system-level search.
- Multi-select actions on the note list.
