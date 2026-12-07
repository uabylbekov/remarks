import Testing
import Foundation
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import SwiftData
import RemarksCore
@testable import Remarks
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

#if os(macOS)
@MainActor
@Suite(.serialized)
struct DesktopBehaviorTests {
    func find<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { find(type, in: $0) }
    }

    @Test("Clicking empty space below notes on macOS keeps the selected note and row highlight")
    func clickingEmptySpaceBelowNoteListKeepsSelectionAndHighlight() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let first = library.createNote(body: "# First note\nAlpha")
        _ = library.createNote(body: "# Second note\nBeta")
        try store.mainContext.save()

        var selectedRead: UUID? = first.id
        struct BoundHarness: View {
            @Binding var selection: UUID?
            var body: some View {
                NoteListView(scope: .all, selectedNoteID: $selection)
                    .frame(width: 320, height: 600)
            }
        }
        let host = NSHostingView(rootView: BoundHarness(selection: Binding(get: { selectedRead }, set: { selectedRead = $0 })).modelContainer(store))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await settleUI(in: window)

        let table = try #require(find(NSTableView.self, in: host).first { $0.effectiveStyle != .sourceList })
        #expect(table.selectedRowIndexes.count == 1)
        let initialSelectedRow = table.selectedRow

        // Click well below the last row in empty space.
        let lastRowRect = table.rect(ofRow: table.numberOfRows - 1)
        let emptyPointInTable = NSPoint(x: table.bounds.midX, y: lastRowRect.maxY + 60)
        let emptyPointInWindow = table.convert(emptyPointInTable, to: nil)
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: emptyPointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: emptyPointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 0
        ))
        table.mouseDown(with: down)
        table.mouseUp(with: up)
        await yieldToUI()

        #expect(selectedRead == first.id)
        #expect(table.selectedRow == initialSelectedRow)
        #expect(table.selectedRowIndexes.count == 1)
    }

    @Test("Clicking an attachment on macOS opens it immediately without selecting it")
    func clickingAttachmentOpensImmediatelyWithoutSelection() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "")
        let attachment = try AttachmentStore(context: store.mainContext).add(
            data: Data("hello".utf8),
            fileName: "Spec.pdf",
            typeIdentifier: "com.adobe.pdf",
            to: note
        )
        note.setBody("Before\n" + AttachmentStore.markdown(for: attachment) + "\nAfter")
        try store.mainContext.save()

        var openedIDs: [UUID] = []
        let host = NSHostingView(
            rootView: NoteEditor(note: note, onOpenAttachment: { openedIDs.append($0.id) })
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await settleUI(in: window)

        let textView = try #require(find(NSTextView.self, in: host).first)
        let manager = try #require(textView.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        var attachmentBounds: CGRect?
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let af = fragment as? AttachmentFragment {
                attachmentBounds = af.attachmentBounds
                return false
            }
            return true
        }
        let rect = try #require(attachmentBounds)
        let origin = textView.textContainerOrigin
        let clickPointInTextView = NSPoint(x: rect.midX + origin.x, y: rect.midY + origin.y)
        let clickPointInWindow = textView.convert(clickPointInTextView, to: nil)

        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: clickPointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: clickPointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 0
        ))
        #expect(window.contentView?.hitTest(clickPointInWindow) === textView)
        textView.mouseDown(with: down)
        textView.mouseUp(with: up)
        await yieldToUI()

        #expect(openedIDs == [attachment.id])
        #expect(textView.selectedRange().length == 0)
    }

    @Test("Draft new note on macOS is deleted forever when left empty and kept when navigated away with content")
    func draftNewNoteLifecycleOnMacOS() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let library = Library(context: context)
        let work = try library.createFolder(named: "Work")
        let personal = try library.createFolder(named: "Personal")
        let existing = library.createNote(body: "# Existing\nBody", in: work)
        try context.save()

        let hostController = NSHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let window = NSWindow(contentViewController: hostController)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1000, height: 650))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let host = hostController.view

        func settle() async throws {
            try await settleUI(in: window)
        }

        try await settle()
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let outline = try #require(find(NSOutlineView.self, in: host).first { $0.effectiveStyle == .sourceList })
        let notesTable = try #require(find(NSTableView.self, in: host).first { $0.effectiveStyle != .sourceList })

        // Select "Work" folder in the sidebar (row 4: section 0 header, All Notes, Unfiled, Folders header, Work, Personal, ...).
        #expect(outline.numberOfRows >= 6)
        outline.selectRowIndexes(IndexSet(integer: 4), byExtendingSelection: false)
        try await settle()
        // Work contains 1 note ("Existing") under 1 date heading -> 2 rows.
        #expect(notesTable.numberOfRows == 2)

        func triggerNewNote() throws {
            let toolbarItems = (window.toolbar?.items ?? []).flatMap { item -> [NSToolbarItem] in
                if let group = item as? NSToolbarItemGroup { return [item] + group.subitems }
                return [item]
            }
            let item = try #require(toolbarItems.first { $0.label == "New Note" || $0.toolTip == "New Note" })
            let itemView = try #require(item.view)
            itemView.window?.contentView?.superview?.layoutSubtreeIfNeeded()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            let mid = NSPoint(x: itemView.bounds.midX, y: itemView.bounds.midY)
            let pointInWindow = itemView.convert(mid, to: nil)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: pointInWindow,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1
            ))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: pointInWindow,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 0
            ))
            window.sendEvent(down)
            window.sendEvent(up)
        }
        try triggerNewNote()
        try await settle()
        #expect(try context.fetch(FetchDescriptor<Note>()).count == 2)
        #expect(notesTable.numberOfRows == 3)

        // 2. Type and clear back to empty, then click the existing note row (row 2) -> empty draft is permanently deleted.
        let editorTextView = try #require(find(NSTextView.self, in: host).first)
        editorTextView.insertText("Temporary", replacementRange: editorTextView.selectedRange())
        try await settle()
        editorTextView.setSelectedRange(NSRange(location: 0, length: (editorTextView.string as NSString).length))
        editorTextView.deleteBackward(nil)
        try await settle()

        notesTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        try await settle()

        let afterClearing = try context.fetch(FetchDescriptor<Note>())
        #expect(afterClearing.count == 1)
        #expect(afterClearing.first?.id == existing.id)
        #expect(afterClearing.allSatisfy { $0.deletedAt == nil })

        // 3. Create another draft, type content, and switch away -> note is kept.
        try triggerNewNote()
        try await settle()
        let editor2 = try #require(find(NSTextView.self, in: host).first)
        editor2.insertText("Kept draft", replacementRange: editor2.selectedRange())
        try await settle()

        notesTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        try await settle()
        #expect(try context.fetch(FetchDescriptor<Note>()).filter { $0.deletedAt == nil }.count == 2)

        // 4. Create an empty draft in Work, switch to Personal folder (row 5) -> empty draft in Work is permanently deleted.
        try triggerNewNote()
        try await settle()
        #expect(try context.fetch(FetchDescriptor<Note>()).count == 3)

        outline.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
        try await settle()
        #expect(notesTable.numberOfRows == 0)
        let afterFolderSwitch = try context.fetch(FetchDescriptor<Note>())
        #expect(afterFolderSwitch.count == 2)
        #expect(afterFolderSwitch.allSatisfy { $0.deletedAt == nil })
        _ = personal
    }

    @Test("New Folder stays out of the macOS top window toolbar (lives in sidebar bottom safe-area bar)")
    func newFolderSitsInSidebarBottomBarOnMacOS() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let hostController = NSHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let window = NSWindow(contentViewController: hostController)
        window.styleMask.insert(.fullSizeContentView)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1000, height: 650))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await settleUI(in: window)
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await settleUI(in: window)

        // New Folder lives in the sidebar's bottom safe-area bar rather than the top window toolbar.
        let toolbarItems = (window.toolbar?.items ?? []).flatMap { item -> [NSToolbarItem] in
            if let group = item as? NSToolbarItemGroup { return [item] + group.subitems }
            return [item]
        }
        #expect(!toolbarItems.contains { $0.label == "New Folder" || $0.toolTip == "New Folder" })
        #expect(toolbarItems.contains { $0.label == "New Note" || $0.toolTip == "New Note" })
    }

    @Test("Enabling search on macOS keeps the window toolbar compact without widening the window or overflowing formatting buttons")
    func enablingSearchOnMacOSDoesNotWidenToolbarOrOverflowControls() async throws {
        func findSplitVC(in view: NSView) -> NSSplitViewController? {
            if let vc = view.nextResponder as? NSSplitViewController { return vc }
            for sub in view.subviews {
                if let found = findSplitVC(in: sub) { return found }
            }
            return nil
        }

        func clickToolbarItem(_ item: NSToolbarItem, in window: NSWindow) throws {
            let itemView = try #require(item.view)
            itemView.window?.contentView?.superview?.layoutSubtreeIfNeeded()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            let mid = NSPoint(x: itemView.bounds.midX, y: itemView.bounds.midY)
            let pointInWindow = itemView.convert(mid, to: nil)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: pointInWindow,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1
            ))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: pointInWindow,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 0
            ))
            window.sendEvent(down)
            window.sendEvent(up)
        }

        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let library = Library(context: context)
        let folder = try library.createFolder(named: "Very Long Folder Name For Testing")
        let alpha = library.createNote(body: "# Alpha Note\nOne", in: folder)
        _ = library.createNote(body: "# Beta Note\nTwo", in: folder)
        try context.save()

        let hostController = NSHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let window = NSWindow(contentViewController: hostController)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 900, height: 650))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await settleUI(in: window)
        let host = hostController.view
        let outline = try #require(find(NSOutlineView.self, in: host).first { $0.effectiveStyle == .sourceList })
        let notesTable = try #require(find(NSTableView.self, in: host).first { $0.effectiveStyle != .sourceList })
        #expect(outline.numberOfRows >= 5)
        outline.selectRowIndexes(IndexSet(integer: 4), byExtendingSelection: false)
        try await settleUI(in: window)
        #expect(notesTable.numberOfRows == 3)

        let toolbar = try #require(window.toolbar)
        let searchItem = try #require(toolbar.items.first { $0.label == "Search Notes" })
        let searchItemView = try #require(searchItem.view)
        #expect(searchItemView.frame.width <= 44)
        #expect(toolbar.items.allSatisfy { !($0 is NSSearchToolbarItem) })

        let initialFrame = window.frame
        let initialMinWidth = window.minSize.width
        let initialVisibleLabels = (toolbar.visibleItems ?? []).map(\.label)

        try clickToolbarItem(searchItem, in: window)
        try await waitForUIState {
            find(NSTextField.self, in: host).contains { $0.isEditable && $0.placeholderString == "Search notes" }
        }
        try await settleUI(in: window)

        #expect(window.frame.width == initialFrame.width)
        #expect(window.minSize.width == initialMinWidth)
        #expect((toolbar.visibleItems ?? []).map(\.label) == initialVisibleLabels)

        let searchField = try #require(find(NSTextField.self, in: host).first { $0.isEditable && $0.placeholderString == "Search notes" })
        let fieldFrame = searchField.convert(searchField.bounds, to: nil)
        let tableFrame = notesTable.convert(notesTable.bounds, to: nil)
        #expect(fieldFrame.minX >= tableFrame.minX - 2)
        #expect(fieldFrame.maxX <= tableFrame.maxX + 2)

        if let fieldEditor = window.firstResponder as? NSTextView {
            fieldEditor.insertText("Alpha", replacementRange: fieldEditor.selectedRange())
        } else {
            searchField.stringValue = "Alpha"
            searchField.sendAction(searchField.action, to: searchField.target)
        }
        try await waitForUIState { notesTable.numberOfRows == 1 }
        notesTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try await settleUI(in: window)
        #expect(alpha.id != UUID())

        // Close search and verify narrow 2-column window (collapsed sidebar) keeps toolbar items stable too.
        try clickToolbarItem(searchItem, in: window)
        try await waitForUIState {
            !find(NSTextField.self, in: host).contains { $0.isEditable && $0.placeholderString == "Search notes" } &&
            notesTable.numberOfRows == 3
        }

        let splitVC = try #require(findSplitVC(in: host))
        splitVC.splitViewItems.first?.isCollapsed = true
        window.setContentSize(NSSize(width: 720, height: 650))
        try await settleUI(in: window)

        let narrowInitialWidth = window.frame.width
        let narrowInitialMinWidth = window.minSize.width
        let narrowVisibleBefore = (toolbar.visibleItems ?? []).map(\.label)

        try clickToolbarItem(searchItem, in: window)
        try await waitForUIState {
            find(NSTextField.self, in: host).contains { $0.isEditable && $0.placeholderString == "Search notes" }
        }
        try await settleUI(in: window)

        #expect(window.frame.width == narrowInitialWidth)
        #expect(window.minSize.width == narrowInitialMinWidth)
        #expect((toolbar.visibleItems ?? []).map(\.label) == narrowVisibleBefore)
    }

    @Test("Dragging a file URL or image onto macOS NoteEditor attaches it even when isRichText is false")
    func draggingFileAndImageIntoMacEditorAttachesEvenWhenPlainText() async throws {
        @MainActor
        final class TestDraggingInfo: NSObject, NSDraggingInfo {
            let draggingPasteboard: NSPasteboard
            let draggingDestinationWindow: NSWindow?
            let draggingLocation: NSPoint

            init(pasteboard: NSPasteboard, window: NSWindow, location: NSPoint) {
                self.draggingPasteboard = pasteboard
                self.draggingDestinationWindow = window
                self.draggingLocation = location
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
            ) {}
        }

        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "Start\n")
        try store.mainContext.save()

        struct Harness: View {
            let note: Note
            @State private var commands = EditorCommands()
            var body: some View {
                EditorViewport {
                    NoteEditor(note: note, commands: commands)
                }
                .attachmentPickers(for: note, commands: commands)
                .frame(width: 520, height: 420)
            }
        }

        let host = NSHostingView(rootView: Harness(note: note).modelContainer(store))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try await settleUI(in: window)

        let textView = try #require(find(MarkdownNSTextView.self, in: host).first)
        #expect(textView.isRichText == false)

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemarksDrag-\(UUID().uuidString).txt")
        try Data("dropped payload".utf8).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let fileBoard = NSPasteboard.withUniqueName()
        defer { fileBoard.releaseGlobally() }
        fileBoard.writeObjects([tempFile as NSURL])

        let dropPoint = textView.convert(NSPoint(x: 40, y: 20), to: nil)
        let fileDrag = TestDraggingInfo(pasteboard: fileBoard, window: window, location: dropPoint)
        #expect(textView.draggingEntered(fileDrag) == .copy)
        #expect(textView.prepareForDragOperation(fileDrag) == true)
        #expect(textView.performDragOperation(fileDrag) == true)

        try await waitForUIState { note.attachments?.isEmpty == false }

        let fileAttachment = try #require(note.attachments?.first { $0.fileName == tempFile.lastPathComponent })
        let expectedFileMarkdown = AttachmentStore.markdown(for: fileAttachment)
        #expect(textView.string.contains(expectedFileMarkdown))
        #expect(note.body.contains(expectedFileMarkdown))

        // Also verify dragging raw PNG data without a file URL works when isRichText is false.
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let imageData = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(imageData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(context.makeImage()), nil)
        CGImageDestinationFinalize(dest)

        let imageBoard = NSPasteboard.withUniqueName()
        defer { imageBoard.releaseGlobally() }
        imageBoard.declareTypes([.png], owner: nil)
        imageBoard.setData(imageData as Data, forType: .png)

        let imageDrag = TestDraggingInfo(pasteboard: imageBoard, window: window, location: dropPoint)
        #expect(textView.draggingEntered(imageDrag) == .copy)
        #expect(textView.prepareForDragOperation(imageDrag) == true)
        #expect(textView.performDragOperation(imageDrag) == true)

        try await waitForUIState { (note.attachments ?? []).count == 2 }

        let imageAttachment = try #require(note.attachments?.first { $0.id != fileAttachment.id })
        let expectedImageMarkdown = AttachmentStore.markdown(for: imageAttachment)
        #expect(textView.string.contains(expectedImageMarkdown))
        #expect(note.body.contains(expectedImageMarkdown))
    }

    @Test("Deleted or detached parent folders never fault in liveParent, isTopLevel, path, or idsToOpenInSidebar")
    func deletedFolderParentDoesNotFaultInFolderHelpers() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let library = Library(context: context)
        let parent = try library.createFolder(named: "Parent")
        let child = try library.createFolder(named: "Child", in: parent)
        try context.save()

        #expect(child.liveParent?.id == parent.id)
        #expect(!child.isTopLevel)
        #expect(child.idsToOpenInSidebar == [parent.id])
        #expect(child.path == "Parent / Child")

        // Trashing the parent keeps the child visible at top level with liveParent intact.
        library.trash(parent)
        #expect(child.liveParent?.id == parent.id)
        #expect(child.isTopLevel)
        #expect(child.path == "Parent / Child")

        // Deleting the child marks only the child deleted while the parent stays safe.
        context.delete(child)
        #expect(child.liveParent == nil)
        #expect(!child.isTopLevel)
        #expect(child.idsToOpenInSidebar.isEmpty)
        #expect(child.path == "")
        #expect(parent.childNodes == nil)
        #expect(!parent.hasActiveSubfolders)

        // Cascade-deleting a parent leaves no faulting accesses on either model.
        let parent2 = try library.createFolder(named: "Parent2")
        let child2 = try library.createFolder(named: "Child2", in: parent2)
        try context.save()
        context.delete(parent2)
        #expect(child2.liveParent == nil)
        #expect(!child2.isTopLevel)
        #expect(child2.idsToOpenInSidebar.isEmpty)
        #expect(child2.path == "")
    }

    @Test("NoteSearchState manages presentation and focus requests without mutating search text on present")
    func noteSearchStateControlsPresentationAndFocus() async throws {
        let state = NoteSearchState()
        #expect(!state.isPresented)
        #expect(state.focusRequestID == 0)
        #expect(state.text.isEmpty)

        state.present()
        #expect(state.isPresented)
        #expect(state.focusRequestID == 1)

        state.text = "swift"
        state.present()
        #expect(state.isPresented)
        #expect(state.focusRequestID == 2)
        #expect(state.text == "swift")

        state.dismiss()
        #expect(!state.isPresented)
        #expect(state.text.isEmpty)

        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        _ = library.createNote(body: "# Searchable Note")
        try store.mainContext.save()

        var selectedID: UUID?
        let hostController = NSHostingController(
            rootView: NavigationStack {
                NoteListView(
                    scope: .all,
                    selectedNoteID: Binding(get: { selectedID }, set: { selectedID = $0 }),
                    search: state
                )
            }
            .modelContainer(store)
        )
        let window = NSWindow(contentViewController: hostController)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 340, height: 500))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let host = hostController.view

        try await settleUI(in: window)
        state.present()
        try await waitForUIState {
            guard let field = find(NSTextField.self, in: host).first(where: {
                $0.isEditable && $0.placeholderString == "Search notes"
            }) else { return false }
            return window.firstResponder === field || (window.firstResponder as? NSTextView)?.delegate === field
        }

        let field = try #require(find(NSTextField.self, in: host).first { $0.isEditable && $0.placeholderString == "Search notes" })
        #expect(window.firstResponder === field || (window.firstResponder as? NSTextView)?.delegate === field)

        // Calling present() again when focus moved away refocuses the search field without clearing text.
        state.text = "Searchable"
        window.makeFirstResponder(nil)
        try await settleUI(in: window)
        state.present()
        try await waitForUIState {
            window.firstResponder === field || (window.firstResponder as? NSTextView)?.delegate === field
        }
        #expect(state.text == "Searchable")
    }
}
#endif
