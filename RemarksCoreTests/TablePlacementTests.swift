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
/// The grid drawn for a table must sit over the room the text layout reserves for it, and that room must be as tall as the
/// grid, or the text above or below runs under it.
@MainActor
struct TablePlacementTests {
    func find<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { find(type, in: $0) }
    }

    func editor(showing body: String, height: CGFloat = 700, commands: EditorCommands? = nil)
        async throws -> (window: NSWindow, textView: NSTextView, note: Note, store: ModelContainer) {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: body)
        try store.mainContext.save()
        let host = NSHostingView(rootView: NoteEditor(note: note, commands: commands).modelContainer(store).frame(maxWidth: .infinity, maxHeight: .infinity))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await settleUI(in: window)
        try await waitForUIState { window.contentView.map { !find(NSTextView.self, in: $0).isEmpty } ?? false }
        let content = try #require(window.contentView)
        let textView = try #require(find(NSTextView.self, in: content).first)
        return (window, textView, note, store)
    }

    func tableHost(in textView: NSTextView) -> NSView? {
        textView.subviews.first { String(describing: type(of: $0)).contains("NSHostingView") }
    }

    /// Where the table's view is, read before any layout is forced, and where the text layout puts the table's first row.
    func placement(of textView: NSTextView, tableStart: Int) throws -> (view: CGFloat, reserved: CGFloat)? {
        let hostY = textView.subviews.first { String(describing: type(of: $0)).contains("NSHostingView") }?.frame.minY
        let manager = try #require(textView.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)
        manager.ensureLayout(for: manager.documentRange)
        var top: CGFloat?
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            if storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location) == tableStart {
                top = fragment.layoutFragmentFrame.minY
                return false
            }
            return true
        }
        guard let hostY, let top else { return nil }
        return (hostY, top + textView.textContainerOrigin.y + LivePreviewController.cardMargin)
    }

    @Test func scratchQuoteBar() async throws {
        let body = "Intro\n> hello\n> hello"
        let (window, textView, _, _) = try await editor(showing: body, height: 300)
        defer { window.close() }
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
        func shot(_ name: String) async throws {
            await yieldToUI()
            let view = try #require(window.contentView)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            Attachment.record(data, named: name)
        }
        try await shot("1-start")
        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await shot("2-after-return")
        textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        try await shot("3-after-backspace")
    }

    @Test func tableFollowsTheListAboveItWhileTyping() async throws {
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n"
        let body = "Intro\n\n- [ ] a\n- [ ] b\n\n- one\n- two\n\n1. x\n2. y\n\n" + table + "\nOutro\n"
        let (window, textView, _, _) = try await editor(showing: body)
        defer { window.close() }
        window.makeFirstResponder(textView)
        let two = (body as NSString).range(of: "- two")
        textView.setSelectedRange(NSRange(location: NSMaxRange(two), length: 0))
        func check(_ step: String) async throws {
            await yieldToUI()
            let start = (textView.string as NSString).range(of: "| A").location
            let found = try #require(try placement(of: textView, tableStart: start), "\(step): the table has no view")
            #expect(abs(found.view - found.reserved) < 0.5, "\(step): the table is \(found.view - found.reserved) points off its room")
        }
        try await check("at the start")
        for item in 1...4 {
            textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            textView.insertText("item \(item)", replacementRange: textView.selectedRange())
            try await check("after Return and typing \(item)")
        }
        for step in 1...4 {
            for _ in 0..<7 { textView.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
            try await check("after deleting \(step)")
        }
    }

    @Test func roomReservedForATableIsAsTallAsItsGridWhateverItsRowCount() async throws {
        func table(rows: Int) -> String {
            "| Column 1 | Column 2 |\n| --- | --- |\n" + String(repeating: "| a | b |\n", count: rows)
        }
        let body = "Shopping\n- Hello\n- hello\n\n" + table(rows: 2) + "\n1. hello\n2. Hello\n> quote\n"
        let (window, textView, _, _) = try await editor(showing: body)
        defer { window.close() }
        for rows in [2, 5, 1, 4, 6] {
            if rows != 2 {
                let source = textView.string as NSString
                let start = source.range(of: "| Column 1").location
                var end = start
                while end < source.length, source.substring(with: source.lineRange(for: NSRange(location: end, length: 0))).hasPrefix("|") {
                    end = NSMaxRange(source.lineRange(for: NSRange(location: end, length: 0)))
                }
                // The last row's line break belongs to the line after the table, as `replaceTable` leaves it.
                let range = NSRange(location: start, length: end - start - 1)
                let replacement = String(table(rows: rows).dropLast())
                if textView.shouldChangeText(in: range, replacementString: replacement) {
                    textView.textStorage?.replaceCharacters(in: range, with: replacement)
                    textView.didChangeText()
                }
            }
            try await waitForUIState {
                tableHost(in: textView)?.frame.height == CGFloat(rows + 1) * 34
            }
            // The grid is 34 points a row; the row of its header counts as one.
            let grid = try #require(textView.subviews.first { String(describing: type(of: $0)).contains("NSHostingView") }).frame.height
            #expect(grid == CGFloat(rows + 1) * 34, "\(rows) rows")
            let manager = try #require(textView.textLayoutManager)
            let storage = try #require(manager.textContentManager as? NSTextContentStorage)
            manager.ensureLayout(for: manager.documentRange)
            let tableStart = (textView.string as NSString).range(of: "| Column 1").location
            var room: CGFloat = 0
            var counting = false
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                let offset = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
                let text = (fragment.textElement as? NSTextParagraph)?.attributedString.string ?? ""
                if offset == tableStart { counting = true }
                guard counting else { return true }
                guard offset >= tableStart, !text.isEmpty, text.contains("|") || offset == tableStart else { return false }
                room += fragment.layoutFragmentFrame.height
                return true
            }
            #expect(room >= grid, "\(rows) rows: the room reserved is \(room) points and the grid is \(grid)")
        }
    }

    func png(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// A picture attached above a table pushes the table below what is on screen, where the text view has no layout for it.
    /// Its view must not stay behind over the text that is there now, and must be right once it scrolls into view.
    @Test func attachingAPictureAboveATableDoesNotLeaveItsViewOverTheText() async throws {
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n"
        let body = "Intro\n\n- one\n- two\n\n1. x\n2. y\n\n" + table + "\nOutro\n"
        let commands = EditorCommands()
        // Short enough that the table, once the picture pushes it down, is off the bottom.
        let (window, textView, note, store) = try await editor(showing: body, height: 400, commands: commands)
        defer { window.close() }
        window.makeFirstResponder(textView)
        let one = (body as NSString).range(of: "- one")
        textView.setSelectedRange(NSRange(location: one.location, length: 0))

        // What the picker does: store the picture, then put its Markdown at the caret.
        let attachment = try AttachmentStore(context: store.mainContext).add(
            data: try png(width: 800, height: 1200), fileName: "Parrot.png", typeIdentifier: "public.png", to: note)
        commands.insertBlock(AttachmentStore.markdown(for: attachment))
        await yieldToUI()

        // Read before anything forces a layout, as the app has it.
        let host = try #require(tableHost(in: textView))
        let hidden = host.isHidden, hostY = host.frame.minY
        let start = (textView.string as NSString).range(of: "| A").location
        let reserved = try #require(try placement(of: textView, tableStart: start)).reserved
        #expect(hidden || abs(hostY - reserved) < 0.5, "the table's view is on screen at \(hostY), but its room is at \(reserved)")

        // Scrolled into view, the table is shown and exactly on its room.
        textView.scrollToEndOfDocument(nil)
        // Layout after a scroll finishes when it finishes, so wait for the table to land instead of guessing how long.
        try await waitForUIState {
            guard let host = tableHost(in: textView), !host.isHidden,
                  let room = try placement(of: textView, tableStart: start)?.reserved else { return false }
            return abs(host.frame.minY - room) < 0.5
        }
        let shown = try #require(tableHost(in: textView))
        let viewY = shown.frame.minY
        let roomY = try #require(try placement(of: textView, tableStart: start)).reserved
        #expect(!shown.isHidden, "the table is back in view and must be shown")
        #expect(abs(viewY - roomY) < 0.5, "the table is \(viewY - roomY) points off its room")
    }
}
#endif
