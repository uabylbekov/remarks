#if os(macOS)
import Testing
import Foundation
import SwiftData
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RemarksCore
@testable import Remarks

/// The list does not read the database itself: SwiftUI's `@Query` does. These tests put a real `@Query` on screen with the
/// descriptors the list builds, to check that what it loads is what a plain fetch returns.
@MainActor
struct NoteListQueryTests {
    private struct Probe: View {
        @Query private var notes: [Note]
        let record: ([String]) -> Void

        init(descriptor: FetchDescriptor<Note>, record: @escaping ([String]) -> Void) {
            _notes = Query(descriptor)
            self.record = record
        }

        var body: some View {
            let titles = notes.map(\.title)
            let _ = record(titles)
            Color.clear.frame(width: 10, height: 10)
        }
    }

    /// Shows a `@Query` for `descriptor` and returns the titles it loaded.
    private func titlesLoaded(by descriptor: FetchDescriptor<Note>, in container: ModelContainer) async throws -> [String] {
        var seen: [String] = []
        let host = NSHostingView(rootView: Probe(descriptor: descriptor) { seen = $0 }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        window.contentView = nil
        return seen
    }

    @Observable
    final class Place {
        var scope: NoteScope
        init(_ scope: NoteScope) { self.scope = scope }
    }

    enum Style: CustomStringConvertible {
        case descriptor(includesBody: Bool), filterAndSort

        var description: String {
            switch self {
            case .descriptor(let includesBody): "descriptor, bodies: \(includesBody)"
            case .filterAndSort: "filter and sort"
            }
        }
    }

    /// Rebuilds its query whenever the place changes, as the list does when another place is chosen.
    private struct Switcher: View {
        let place: Place
        let style: Style
        let record: ([String]) -> Void

        var body: some View {
            switch style {
            case .descriptor(let includesBody):
                Probe(descriptor: place.scope.fetchDescriptor(isPinned: false, includesBody: includesBody), record: record)
            case .filterAndSort:
                OldProbe(scope: place.scope, record: record)
            }
        }
    }

    /// The form the list used before: a filter and a sort, not a descriptor.
    private struct OldProbe: View {
        @Query private var notes: [Note]
        let record: ([String]) -> Void

        init(scope: NoteScope, record: @escaping ([String]) -> Void) {
            _notes = Query(filter: scope.predicate(isPinned: false), sort: scope.sortDescriptors)
            self.record = record
        }

        var body: some View {
            let titles = notes.map(\.title)
            let _ = record(titles)
            Color.clear.frame(width: 10, height: 10)
        }
    }

    @Test(arguments: [Style.descriptor(includesBody: false), .descriptor(includesBody: true), .filterAndSort])
    func aLiveQueryFollowsAChangeOfPlace(style: Style) async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        library.createNote(body: "Kept\ntext")
        let gone = library.createNote(body: "Gone\ntext")
        let alsoGone = library.createNote(body: "Also gone\ntext")
        library.trash(gone)
        library.trash(alsoGone)
        try container.mainContext.save()

        let place = Place(.all)
        var seen: [String] = []
        let host = NSHostingView(rootView: Switcher(place: place, style: style) { seen = $0 }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        #expect(seen == ["Kept"], "\(style)")

        place.scope = .trash
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        #expect(seen.sorted() == ["Also gone", "Gone"], "\(style)")
        window.contentView = nil
    }

    /// The rows the list really draws, counted in its table. Zero while the counter beside Recently Deleted says 2.
    private func tableRows(in view: NSView) -> [Int] {
        var counts: [Int] = []
        func walk(_ view: NSView) {
            if let table = view as? NSTableView { counts.append(table.numberOfRows) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return counts
    }

    @Observable final class RowSelection {
        var id: UUID?
    }

    @Test func insertingANoteMeasuresItsFullRowWithoutResizing() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let selection = RowSelection()
        let host = NSHostingView(rootView: NavigationSplitView {
            Text("Folders")
        } content: {
            NoteListView(scope: .all, selectedNoteID: Binding(get: { selection.id }, set: { selection.id = $0 }))
        } detail: {
            if let id = selection.id {
                NoteDetailView(id: id)
            } else {
                Text("Select a Note")
            }
        }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        let note = library.createNote()
        try container.mainContext.save()
        selection.id = note.id
        try await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()

        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        let pictureID = UUID()
        try attachPicture(id: pictureID, to: note, in: container.mainContext)
        note.setBody("![images](attachment://\(pictureID.uuidString))")
        try container.mainContext.save()
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()

        let list = try #require(table(in: host))
        let noteRow = list.selectedRow >= 0 ? list.selectedRow : list.numberOfRows - 1
        #expect(noteRow >= 1)
        let initialHeight = list.rect(ofRow: noteRow).height
        #expect(initialHeight >= NoteThumbnail.side,
                "The image must fit on the first update")
        window.setContentSize(NSSize(width: 940, height: 400))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        #expect(list.rect(ofRow: noteRow).height == initialHeight,
                "Resizing must not be necessary to correct a newly attached image's row height")
    }

    @Test(arguments: [NoteScope.all, .trash])
    func theListDrawsRowsForItsScope(scope: NoteScope) async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        library.createNote(body: "Kept\ntext")
        let gone = library.createNote(body: "Gone\ntext")
        let alsoGone = library.createNote(body: "Also gone\ntext")
        library.trash(gone)
        library.trash(alsoGone)
        try container.mainContext.save()

        let host = NSHostingView(rootView: NavigationStack { NoteListView(scope: scope, selectedNoteID: .constant(nil)) }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()

        // Recently Deleted has its retention notice, a date heading, and two deleted notes.
        // All Notes has a date heading and one note; there is no synthetic section spacer.
        let expected = scope == .trash ? 4 : 2
        let rows = tableRows(in: host)
        #expect(rows.contains(expected), "\(scope): table rows \(rows), expected \(expected)")

        window.contentView = nil
    }

    // MARK: Subfolders in the note list

    @Test("The note list's subfolders are the active children of the open folder, in manual order, and none anywhere else")
    func subfoldersForTheOpenFolder() throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let parent = try library.createFolder(named: "Parent")
        let second = try library.createFolder(named: "Second", in: parent)
        let first = try library.createFolder(named: "First", in: parent)
        let gone = try library.createFolder(named: "Gone", in: parent)
        let other = try library.createFolder(named: "Other")
        library.trash(gone)
        try container.mainContext.save()
        // Manual order: the order the folders were created in, then moved by sortIndex.
        first.sortIndex = second.sortIndex - 1
        let all = try container.mainContext.fetch(FetchDescriptor<Folder>())

        #expect(Folder.subfolders(for: .folder(parent.id), in: all).map(\.name) == ["First", "Second"])
        #expect(Folder.subfolders(for: .folder(other.id), in: all).isEmpty, "A leaf folder has none")
        #expect(Folder.subfolders(for: .all, in: all).isEmpty)
        #expect(Folder.subfolders(for: .unfiled, in: all).isEmpty)
        #expect(Folder.subfolders(for: .trash, in: all).isEmpty)
        #expect(Folder.subfolders(for: .folder(UUID()), in: all).isEmpty, "A folder that is gone has none")
    }

    @Test("The note list lists subfolders only where the sidebar tree is not beside it, and not while searching")
    func theListShowsSubfoldersOnlyInOneColumnLayouts() {
        // Compact width (iPhone, a narrow iPad window): the sidebar is a screen of its own, so the list leads into subfolders.
        #expect(SubfolderListing.isShown(isCompactWidth: true, isSearching: false, hasSubfolders: true))
        #expect(!SubfolderListing.isShown(isCompactWidth: true, isSearching: false, hasSubfolders: false))
        #expect(!SubfolderListing.isShown(isCompactWidth: true, isSearching: true, hasSubfolders: true), "Search results are notes only")
        // Regular width (Mac, iPad): the sidebar tree beside the list already shows them.
        #expect(!SubfolderListing.isShown(isCompactWidth: false, isSearching: false, hasSubfolders: true))
    }

    @Test("Where the sidebar tree shows them, a folder with subfolders lists only its notes")
    func theListHasNoFoldersSectionBesideTheSidebar() async throws {
        func rows(withSubfolder: Bool) async throws -> [Int] {
            let container = try NotesStore.makeContainer(inMemory: true)
            let library = Library(context: container.mainContext)
            let parent = try library.createFolder(named: "Parent")
            if withSubfolder { _ = try library.createFolder(named: "Child", in: parent) }
            library.createNote(body: "Inside\ntext", in: parent)
            try container.mainContext.save()
            let host = NSHostingView(rootView: NavigationStack { NoteListView(scope: .folder(parent.id), selectedNoteID: .constant(nil)) }.modelContainer(container))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(600))
            host.layoutSubtreeIfNeeded()
            let counts = tableRows(in: host)
            window.contentView = nil
            return counts
        }
        // A date heading and the note, with or without a subfolder.
        #expect(try await rows(withSubfolder: true).contains(2))
        #expect(try await rows(withSubfolder: true) == (try await rows(withSubfolder: false)))
    }

    @Test("Selecting a folder opens its ancestors in the sidebar, and itself when it has subfolders")
    func selectingAFolderOpensItAndItsAncestorsInTheSidebar() throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let top = try library.createFolder(named: "Top")
        let middle = try library.createFolder(named: "Middle", in: top)
        let leaf = try library.createFolder(named: "Leaf", in: middle)
        let loner = try library.createFolder(named: "Loner")
        try container.mainContext.save()

        // A parent opens itself, so its subfolders show under it, and its own ancestors, so it can be seen.
        #expect(Set(top.idsToOpenInSidebar) == [top.id])
        #expect(Set(middle.idsToOpenInSidebar) == [middle.id, top.id])
        // A leaf has no subfolders to show, so only its ancestors open.
        #expect(Set(leaf.idsToOpenInSidebar) == [middle.id, top.id])
        #expect(loner.idsToOpenInSidebar.isEmpty)
        // A subfolder that is in the trash is not shown, so it does not make its parent open.
        library.trash(leaf)
        #expect(Set(middle.idsToOpenInSidebar) == [top.id])
    }

    /// The list as the window uses it: one list view that is told another place when the sidebar selection changes.
    private struct ListFollowingPlace: View {
        let place: Place
        var body: some View {
            NavigationStack { NoteListView(scope: place.scope, selectedNoteID: .constant(nil)) }
        }
    }

    @Test func theListFollowsTheSidebarFromAllNotesToRecentlyDeleted() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        library.createNote(body: "Kept\ntext")
        let gone = library.createNote(body: "Gone\ntext")
        let alsoGone = library.createNote(body: "Also gone\ntext")
        library.trash(gone)
        library.trash(alsoGone)
        try container.mainContext.save()

        let place = Place(.all)
        let host = NSHostingView(rootView: ListFollowingPlace(place: place).modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        #expect(tableRows(in: host).contains(2), "All Notes: \(tableRows(in: host))")

        place.scope = .trash
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        #expect(tableRows(in: host).contains(4), "Recently Deleted after All Notes: \(tableRows(in: host))")
        window.contentView = nil
    }

    /// Updating notes across date groups while scrolled (and under explicit `withAnimation` blocks
    /// as used when settling or creating drafts) must never freeze `NSTableRowView` frames out of
    /// sync with their table row rects or leave rows overlapping.
    @Test func scrolledGroupedRowsStayAlignedThroughConsecutiveUpdates() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let library = Library(context: context)
        let coding = try library.createFolder(named: "Coding")
        let remarks = try library.createFolder(named: "Remarks")

        let now = Date.now
        let calendar = Calendar.current
        var todayNotes: [Note] = []
        for index in 0..<5 {
            let date = try #require(calendar.date(byAdding: .hour, value: -(index + 1), to: now))
            todayNotes.append(library.createNote(body: "# Today \(index)\nBody \(index)", in: coding, now: date))
        }
        let weekNote = library.createNote(
            body: "# Coding Week\nDetail",
            in: coding,
            now: try #require(calendar.date(byAdding: .day, value: -4, to: now))
        )
        let bugNote = library.createNote(
            body: "# Bugs and improvements\nTable has indents",
            in: remarks,
            now: try #require(calendar.date(byAdding: .day, value: -9, to: now))
        )
        for index in 0..<6 {
            let date = try #require(calendar.date(byAdding: .day, value: -(12 + index), to: now))
            library.createNote(body: "# Older \(index)\nMore text", in: remarks, now: date)
        }
        try context.save()

        let open = OpenNote()
        open.id = bugNote.id
        let host = NSHostingView(rootView: ListWithOpenNote(open: open).modelContainer(container))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 340),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        defer { window.contentView = nil }
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 340)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))

        let table = try #require(allTables(in: host).first)
        if let clipView = table.enclosingScrollView?.contentView {
            clipView.scroll(to: NSPoint(x: 0, y: 200))
            table.enclosingScrollView?.reflectScrolledClipView(clipView)
        }
        try await Task.sleep(for: .milliseconds(200))

        // Consecutive saves moving notes into Today and removing the Previous 7 Days heading
        // previously triggered overlapping ListTableRowView frames when List animated on macOS.
        todayNotes[2].setBody("# Today 2\nUpdated", now: .now)
        try context.save()
        try await Task.sleep(for: .milliseconds(10))
        todayNotes[3].setBody("# Today 3\nUpdated", now: .now)
        try context.save()
        try await Task.sleep(for: .milliseconds(10))
        weekNote.setBody("# Coding Week\nUpdated", now: .now)
        try context.save()
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()

        // Explicit `withAnimation` draft insert/delete while scrolled must also keep rows aligned.
        let draft = withAnimation { library.createNote(body: "", in: nil) }
        try context.save()
        try await Task.sleep(for: .milliseconds(20))
        withAnimation {
            context.delete(draft)
            try? context.save()
        }
        try await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()

        for row in 0..<table.numberOfRows {
            let expectedRect = table.rect(ofRow: row)
            if let rowView = table.rowView(atRow: row, makeIfNecessary: false) {
                #expect(
                    abs(rowView.frame.minY - expectedRect.minY) <= 0.5 &&
                    abs(rowView.frame.height - expectedRect.height) <= 0.5,
                    "Row \(row) frame \(rowView.frame) drifted from expected rect \(expectedRect)"
                )
            }
        }

        let visibleRowViews = table.subviews
            .compactMap { $0 as? NSTableRowView }
            .filter { !$0.isHidden }
            .sorted { $0.frame.minY < $1.frame.minY }
        for index in 0..<max(0, visibleRowViews.count - 1) {
            #expect(
                visibleRowViews[index].frame.maxY <= visibleRowViews[index + 1].frame.minY + 0.5,
                "Rows overlapped: \(visibleRowViews[index].frame) vs \(visibleRowViews[index + 1].frame)"
            )
        }
    }

    private func allTables(in view: NSView) -> [NSTableView] {
        var tables: [NSTableView] = []
        func walk(_ view: NSView) {
            if let table = view as? NSTableView { tables.append(table) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return tables
    }

    /// Choosing a row in the sidebar must select the place that row stands for. Recently Deleted once left the selection
    /// alone, so the window stayed where it was.
    @Test func eachSidebarRowSetsItsOwnSelection() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let folder = try library.createFolder(named: "Hello")
        let tagged = library.createNote(body: "Tagged\ntext")
        try library.addTag(named: "Code", to: tagged)
        let tag = try #require(tagged.tags?.first)
        let gone = library.createNote(body: "Gone\ntext")
        library.trash(gone)
        try container.mainContext.save()

        // Starts on Recently Deleted, so that choosing All Notes first is a real change of row.
        var selection: NoteScope? = .trash
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: NavigationStack { SidebarView(selection: binding, asksNewFolder: .constant(false)) }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 600)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(800))

        let sidebar = try #require(allTables(in: host).first)
        // The rows: a hidden header, All Notes, Unfiled, the Folders header, Hello, the Tags header, Code, a hidden header,
        // Recently Deleted.
        let expected: [(row: Int, scope: NoteScope)] = [
            (1, .all), (2, .unfiled), (4, .folder(folder.id)), (6, .tag(tag.id)), (8, .trash),
        ]
        #expect(sidebar.numberOfRows == 9, "rows: \(sidebar.numberOfRows)")
        for (row, scope) in expected {
            selection = nil
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(300))
            #expect(selection == scope, "row \(row) selected \(selection.map(String.init(describing:)) ?? "nothing"), expected \(scope)")
        }
        window.contentView = nil
    }

    /// Recently Deleted is always listed, with or without deleted notes, and stays selected when its last note is restored.
    @Test func recentlyDeletedStaysListedAndSelectedWhenEmpty() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        try container.mainContext.save()

        var selection: NoteScope? = .all
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: NavigationStack {
            SidebarView(selection: binding, asksNewFolder: .constant(false))
        }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let table = try #require(allTables(in: host).first)
        let initialRows = table.numberOfRows

        let note = library.createNote(body: "Deleted note")
        library.trash(note)
        try container.mainContext.save()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        #expect(table.numberOfRows == initialRows)

        selection = .trash
        library.restore(note)
        try container.mainContext.save()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        #expect(table.numberOfRows == initialRows)
        #expect(selection == .trash)
    }

    /// A folder with subfolders sits in a disclosure group; choosing it must still select it.
    @Test func aFolderWithSubfoldersSelectsItself() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let parent = try library.createFolder(named: "Parent")
        try library.createFolder(named: "Child", in: parent)
        try container.mainContext.save()

        var selection: NoteScope? = .trash
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: NavigationStack { SidebarView(selection: binding, asksNewFolder: .constant(false)) }.modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 600)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(800))

        let sidebar = try #require(allTables(in: host).first)
        // The hidden header, All Notes, Unfiled, Folders, Parent, a hidden header, and Recently Deleted.
        #expect(sidebar.numberOfRows == 7, "rows: \(sidebar.numberOfRows)")
        selection = nil
        sidebar.selectRowIndexes(IndexSet(integer: 4), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(selection == .folder(parent.id), "Parent selected \(selection.map(String.init(describing:)) ?? "nothing")")
        window.contentView = nil
    }

    @Observable
    final class OpenNote {
        var id: UUID?
    }

    private struct ListWithOpenNote: View {
        let open: OpenNote
        var body: some View {
            NavigationStack {
                NoteListView(scope: .all, selectedNoteID: Binding(get: { open.id }, set: { open.id = $0 }))
            }
        }
    }

    /// Shows All Notes and returns the height of its one note's row. The note exists when the list is first drawn, or is
    /// created while the list is showing; it can be opened (selected, as when it is being edited); and it can be changed
    /// afterwards.
    /// A tall picture, as PNG data, so a thumbnail has something real to load.
    private func tallPicture() throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemOrange.setFill()
        NSRect(x: 0, y: 0, width: 200, height: 400).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// Links a real picture to `note` under `id`, the one its Markdown names.
    private func attachPicture(id: UUID, to note: Note, in context: ModelContext) throws {
        let attachment = Attachment(id: id, fileName: "images.png", typeIdentifier: "public.png", data: try tallPicture())
        attachment.pixelWidth = 200
        attachment.pixelHeight = 400
        attachment.note = note
        context.insert(attachment)
    }

    private func noteRowHeight(
        start: String,
        thenChangeTo changed: String? = nil,
        createdWhileShown: Bool = false,
        opened: Bool = false,
        pictureID: UUID? = nil
    ) async throws -> CGFloat {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let open = OpenNote()
        var note: Note?
        if !createdWhileShown {
            note = library.createNote(body: start)
            if let pictureID, start.contains(pictureID.uuidString), let note { try attachPicture(id: pictureID, to: note, in: container.mainContext) }
            try container.mainContext.save()
            if opened { open.id = note?.id }
        }

        let host = NSHostingView(rootView: ListWithOpenNote(open: open).modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 600)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(700))

        if createdWhileShown {
            note = library.createNote(body: start)
            try container.mainContext.save()
            if opened { open.id = note?.id }
            try await Task.sleep(for: .milliseconds(700))
        }
        if let changed, let note {
            if let pictureID, changed.contains(pictureID.uuidString) { try attachPicture(id: pictureID, to: note, in: container.mainContext) }
            note.setBody(changed)
            try container.mainContext.save()
            try await Task.sleep(for: .milliseconds(1200))
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let table = try #require(allTables(in: host).first)
        let height = table.rect(ofRow: table.numberOfRows - 1).height
        window.contentView = nil
        return height
    }

    /// Adding a picture must grow an existing row to the same intrinsic height as a row
    /// first displayed with that picture. Plain text rows can remain shorter.
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func rowHeightFollowsContentWhenAPictureIsAttached(createdWhileShown: Bool, opened: Bool) async throws {
        let pictureID = UUID()
        let picture = "![images](attachment://\(pictureID.uuidString))"
        let drawnWithPicture = try await noteRowHeight(start: picture, pictureID: pictureID)
        let withoutPicture = try await noteRowHeight(start: "images")
        let changedToPicture = try await noteRowHeight(
            start: "images", thenChangeTo: picture, createdWhileShown: createdWhileShown, opened: opened, pictureID: pictureID
        )

        #expect(drawnWithPicture >= NoteThumbnail.side)
        #expect(drawnWithPicture > withoutPicture, "Image rows should grow beyond the text-only row height")
        #expect(
            changedToPicture == drawnWithPicture,
            "created while shown: \(createdWhileShown), opened: \(opened): attached later \(changedToPicture), present initially \(drawnWithPicture)"
        )
    }

    @Test(arguments: [true, false])
    func aLiveQueryLoadsRecentlyDeletedNotes(includesBody: Bool) async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        library.createNote(body: "Kept\ntext")
        let gone = library.createNote(body: "Gone\ntext")
        let alsoGone = library.createNote(body: "Also gone\ntext")
        library.trash(gone)
        library.trash(alsoGone)
        try container.mainContext.save()

        let descriptor = NoteScope.trash.fetchDescriptor(isPinned: false, includesBody: includesBody)
        let titles = try await titlesLoaded(by: descriptor, in: container)
        #expect(titles.sorted() == ["Also gone", "Gone"], "includesBody: \(includesBody)")
    }
}

@MainActor
@Suite("Sidebar drag and drop")
struct SidebarDragAndDropTests {
    @MainActor
    private final class NoteDragInfo: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingLocation: NSPoint
        let draggingDestinationWindow: NSWindow?

        @MainActor
        init(pasteboard: NSPasteboard, location: NSPoint, window: NSWindow) {
            self.draggingPasteboard = pasteboard
            self.draggingLocation = location
            self.draggingDestinationWindow = window
        }

        var draggingSourceOperationMask: NSDragOperation { .copy }
        var draggedImage: NSImage? { nil }
        var draggedImageLocation: NSPoint { .zero }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
        var animatesToDestination: Bool {
            get { false }
            set {}
        }
        var numberOfValidItemsForDrop: Int {
            get { 1 }
            set {}
        }
        var draggingFormation: NSDraggingFormation {
            get { .default }
            set {}
        }
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
        func enumerateDraggingItems(
            options enumOpts: NSDraggingItemEnumerationOptions,
            for view: NSView?,
            classes classArray: [AnyClass],
            searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {
            let items = draggingPasteboard.pasteboardItems ?? []
            var stop = ObjCBool(false)
            for (index, item) in items.enumerated() {
                if classArray.isEmpty || classArray.contains(where: { item.isKind(of: $0) }) {
                    let draggingItem = NSDraggingItem(pasteboardWriter: item)
                    draggingItem.draggingFrame = NSRect(origin: draggingLocation, size: NSSize(width: 40, height: 24))
                    block(draggingItem, index, &stop)
                    if stop.boolValue { break }
                }
            }
        }
    }

    private func allTables(in view: NSView) -> [NSTableView] {
        var tables: [NSTableView] = []
        func walk(_ view: NSView) {
            if let table = view as? NSTableView { tables.append(table) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return tables
    }

    private func draggingDestinationViews(in view: NSView) -> [NSView] {
        var found: [NSView] = []
        func walk(_ current: NSView) {
            if String(describing: type(of: current)) == "_PlatformDraggingDestinationView" {
                found.append(current)
            }
            current.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    private func makeNotePasteboard(for noteID: UUID) throws -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        let data = try JSONEncoder().encode(NoteReference(id: noteID))
        let item = NSPasteboardItem()
        item.setData(data, forType: NSPasteboard.PasteboardType(UTType.noteReference.identifier))
        pasteboard.writeObjects([item])
        return pasteboard
    }

    private func performDrop(
        of noteID: UUID,
        on rowView: NSTableRowView,
        atLocalY y: CGFloat,
        in window: NSWindow
    ) throws -> Bool {
        let localPoint = NSPoint(x: rowView.bounds.midX, y: y)
        let destinations = draggingDestinationViews(in: rowView).filter {
            let rectInRow = $0.convert($0.bounds, to: rowView)
            return rectInRow.contains(localPoint)
        }
        let target = try #require(destinations.first, "No dragging destination at y=\(y) in \(rowView.bounds)")

        let windowPoint = rowView.convert(localPoint, to: nil)
        let pasteboard = try makeNotePasteboard(for: noteID)
        defer { pasteboard.releaseGlobally() }
        let info = NoteDragInfo(pasteboard: pasteboard, location: windowPoint, window: window)

        let operation = target.draggingEntered(info)
        guard !operation.isEmpty else {
            Issue.record("draggingEntered returned empty for note reference at y=\(y)")
            return false
        }
        _ = target.draggingUpdated(info)
        guard target.prepareForDragOperation(info) else {
            Issue.record("prepareForDragOperation returned false")
            return false
        }
        let accepted = target.performDragOperation(info)
        target.concludeDragOperation(info)
        return accepted
    }

    @Test("Sidebar note drop targets reject non-note drags such as text or folder reorder drags")
    func dropTargetsRejectNonNoteDrags() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let library = Library(context: context)
        _ = try library.createFolder(named: "Work")
        try context.save()

        var selection: NoteScope? = .all
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: NavigationSplitView {
            SidebarView(selection: binding, asksNewFolder: .constant(false))
        } detail: {
            EmptyView()
        }.modelContainer(container))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let sidebar = try #require(allTables(in: host).first)
        // Row 4 is "Work".
        let workRowView = try #require(sidebar.rowView(atRow: 4, makeIfNecessary: false))
        let destination = try #require(draggingDestinationViews(in: workRowView).first)
        let windowPoint = workRowView.convert(NSPoint(x: workRowView.bounds.midX, y: workRowView.bounds.midY), to: nil)

        for uti in [UTType.utf8PlainText.identifier, "com.apple.SwiftUI.listReorder"] {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let item = NSPasteboardItem()
            item.setData(Data("not-a-note".utf8), forType: NSPasteboard.PasteboardType(uti))
            pasteboard.writeObjects([item])
            let info = NoteDragInfo(pasteboard: pasteboard, location: windowPoint, window: window)
            #expect(destination.draggingEntered(info).isEmpty, "Unexpectedly accepted \(uti)")
        }
    }

    @Test("Every drop-capable sidebar row fills its full row height without vertical dead zones")
    func dropTargetsFillFullSidebarRowHeight() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let library = Library(context: context)
        let parent = try library.createFolder(named: "Coding")
        _ = try library.createFolder(named: "Leetcode tips", in: parent)
        _ = try library.createFolder(named: "Remarks")
        let unfiledNote = library.createNote(body: "Tagged note")
        try library.addTag(named: "Swift", to: unfiledNote)
        let trashedNote = library.createNote(body: "Old note")
        library.trash(trashedNote)
        try context.save()

        var selection: NoteScope? = .all
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: NavigationSplitView {
            SidebarView(selection: binding, asksNewFolder: .constant(false), initiallyExpandedFolders: [parent.id])
        } detail: {
            EmptyView()
        }.modelContainer(container))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let sidebar = try #require(allTables(in: host).first)

        // Rows: 0 header, 1 All Notes, 2 Unfiled, 3 Folders header, 4 Coding, 5 Leetcode tips, 6 Remarks,
        // 7 Tags header, 8 Swift, 9 header, 10 Recently Deleted.
        #expect(sidebar.numberOfRows == 11)
        let allNotesHeight = sidebar.rect(ofRow: 1).height

        let expectedTargets: [(row: Int, name: String)] = [
            (2, "Unfiled"),
            (4, "Coding"),
            (5, "Leetcode tips"),
            (6, "Remarks"),
            (8, "Swift"),
            (10, "Recently Deleted")
        ]
        for (row, name) in expectedTargets {
            let rowRect = sidebar.rect(ofRow: row)
            let rowView = try #require(sidebar.rowView(atRow: row, makeIfNecessary: false))
            let destinations = draggingDestinationViews(in: rowView)
            let destRect = try #require(
                destinations.first.map { $0.convert($0.bounds, to: rowView) },
                "Missing drop destination for \(name)"
            )

            #expect(
                abs(rowRect.height - allNotesHeight) <= 1.0,
                "\(name) row height \(rowRect.height) drifted from All Notes \(allNotesHeight)"
            )
            #expect(
                abs(destRect.height - rowRect.height) <= 1.0 && destRect.minY <= 0.5,
                "\(name) drop destination \(destRect) leaves vertical dead zones inside \(rowRect.height)pt row"
            )
        }
    }

    @Test("Dropping a note near the top or bottom edge of any sidebar row files it to that target")
    func droppingNearRowEdgesFilesNoteToTargetedRow() async throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let library = Library(context: context)
        let coding = try library.createFolder(named: "Coding")
        let leetcode = try library.createFolder(named: "Leetcode tips", in: coding)
        let remarks = try library.createFolder(named: "Remarks")
        let taggedAnchor = library.createNote(body: "Tagged anchor")
        try library.addTag(named: "Swift", to: taggedAnchor)
        let note = library.createNote(body: "# Moving Note\nBody", in: remarks)
        try context.save()

        var selection: NoteScope? = .all
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: NavigationSplitView {
            SidebarView(selection: binding, asksNewFolder: .constant(false), initiallyExpandedFolders: [coding.id])
        } detail: {
            EmptyView()
        }.modelContainer(container))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let sidebar = try #require(allTables(in: host).first)
        #expect(sidebar.numberOfRows == 11)

        // Drop near the top edge (y = 2) of the parent folder row (4: "Coding").
        let codingRowView = try #require(sidebar.rowView(atRow: 4, makeIfNecessary: false))
        #expect(try performDrop(of: note.id, on: codingRowView, atLocalY: 2, in: window))
        try await Task.sleep(for: .milliseconds(150))
        #expect(note.folder?.id == coding.id)

        // Drop near the bottom edge (height - 2) of the nested child folder row (5: "Leetcode tips").
        let leetcodeRowView = try #require(sidebar.rowView(atRow: 5, makeIfNecessary: false))
        #expect(try performDrop(of: note.id, on: leetcodeRowView, atLocalY: leetcodeRowView.bounds.height - 2, in: window))
        try await Task.sleep(for: .milliseconds(150))
        #expect(note.folder?.id == leetcode.id)

        // Drop near the top edge of "Unfiled" (row 2).
        let unfiledRowView = try #require(sidebar.rowView(atRow: 2, makeIfNecessary: false))
        #expect(try performDrop(of: note.id, on: unfiledRowView, atLocalY: 2, in: window))
        try await Task.sleep(for: .milliseconds(150))
        #expect(note.folder == nil)

        // Drop near the bottom edge of "Swift" tag row (row 8).
        let tagRowView = try #require(sidebar.rowView(atRow: 8, makeIfNecessary: false))
        #expect(try performDrop(of: note.id, on: tagRowView, atLocalY: tagRowView.bounds.height - 2, in: window))
        try await Task.sleep(for: .milliseconds(150))
        #expect(note.tags?.contains(where: { $0.name == "Swift" }) == true)

        // Drop near the top edge of "Recently Deleted" (row 10).
        let trashRowView = try #require(sidebar.rowView(atRow: 10, makeIfNecessary: false))
        #expect(try performDrop(of: note.id, on: trashRowView, atLocalY: 2, in: window))
        try await Task.sleep(for: .milliseconds(150))
        #expect(note.deletedAt != nil)
    }

    @Test("Note drag preview renders a compact single-line badge narrower than the sidebar")
    func noteDragPreviewIsCompactAndNarrow() {
        let longTitleHost = NSHostingView(rootView: NoteDragPreview(
            title: "A very long note title that should stay compact inside the sidebar while dragging"
        ))
        let longSize = longTitleHost.fittingSize
        #expect(longSize.width > 40 && longSize.width <= 185, "Preview width \(longSize.width) is too wide for sidebar")
        #expect(longSize.height > 16 && longSize.height <= 36, "Preview height \(longSize.height) obscures multiple sidebar rows")

        let untitledHost = NSHostingView(rootView: NoteDragPreview(title: ""))
        let untitledSize = untitledHost.fittingSize
        #expect(untitledSize.width > 40 && untitledSize.width <= 185)
        #expect(untitledSize.height > 16 && untitledSize.height <= 36)
    }

    @Test("Sidebar All Notes, Unfiled, and Recently Deleted queries update live across note moves, trash, restore, and delete")
    func sidebarScopeCountsUpdateLiveOnModelChanges() async throws {
        struct CountProbe: View {
            @Query(SidebarView.allNotesDescriptor) private var allNotes: [Note]
            @Query(SidebarView.unfiledNotesDescriptor) private var unfiledNotes: [Note]
            @Query(SidebarView.deletedNotesDescriptor) private var deletedNotes: [Note]
            let record: (Int, Int, Int) -> Void

            var body: some View {
                let allCount = allNotes.filter { !$0.isDeleted && $0.modelContext != nil }.count
                let unfiledCount = unfiledNotes.filter { !$0.isDeleted && $0.modelContext != nil }.count
                let deletedCount = deletedNotes.filter { !$0.isDeleted && $0.modelContext != nil }.count
                let _ = record(allCount, unfiledCount, deletedCount)
                Color.clear.frame(width: 10, height: 10)
            }
        }

        let container = try NotesStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let library = Library(context: context)
        let folder = try library.createFolder(named: "Work")
        let note = library.createNote(body: "Live count note")
        try context.save()

        var counts = (all: -1, unfiled: -1, deleted: -1)
        var selection: NoteScope? = .all
        let binding = Binding<NoteScope?>(get: { selection }, set: { selection = $0 })
        let host = NSHostingView(rootView: VStack {
            CountProbe { counts = ($0, $1, $2) }
            NavigationSplitView {
                SidebarView(selection: binding, asksNewFolder: .constant(false))
            } detail: {
                EmptyView()
            }
        }.modelContainer(container))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(500))

        #expect(counts == (1, 1, 0))

        // Filing into Work clears Unfiled while keeping All Notes at 1.
        note.move(to: folder)
        try context.save()
        try await Task.sleep(for: .milliseconds(300))
        #expect(counts == (1, 0, 0))

        // Trashing clears All Notes and sets Recently Deleted to 1.
        library.trash(note)
        try context.save()
        try await Task.sleep(for: .milliseconds(300))
        #expect(counts == (0, 0, 1))

        // Restoring returns All Notes to 1 and clears Recently Deleted.
        library.restore(note)
        try context.save()
        try await Task.sleep(for: .milliseconds(300))
        #expect(counts == (1, 0, 0))

        // Deleting forever clears All Notes back to 0.
        library.deleteForever(note)
        try context.save()
        try await Task.sleep(for: .milliseconds(300))
        #expect(counts == (0, 0, 0))
    }
}
#endif
