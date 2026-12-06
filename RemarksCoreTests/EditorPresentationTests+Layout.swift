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

extension EditorPresentationTests {
    @Test("Fenced code blocks and incomplete tables align with text margins and draw the active code theme card")
    func codeBlockAndIncompleteTableCardsAlignWithTextMarginsAndDrawThemeBackground() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }

        let cases: [(name: String, source: String, expectedFragments: Int)] = [
            ("fenced code", "Before\n```swift\nlet value = 1\n```\nAfter", 3),
            ("incomplete table", "Before\n| A | B |\n| 1 | 2 |\nAfter", 2),
        ]

        for theme in CodeTheme.builtIn {
            var next = original
            next.codeThemeID = theme.id
            AppearanceModel.shared.settings = next

            for item in cases {
                let (storage, preview) = fixture(item.source)
                defer { withExtendedLifetime(preview) {} }
                let manager = try #require(storage.textLayoutManagers.first)
                manager.ensureLayout(for: storage.documentRange)

                var fragments: [CodeBlockFragment] = []
                manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
                    if let code = fragment as? CodeBlockFragment { fragments.append(code) }
                    return true
                }
                #expect(fragments.count == item.expectedFragments, "\(theme.id) \(item.name)")

                let containerWidth = try #require(manager.textContainer?.size.width)
                let padding = try #require(manager.textContainer?.lineFragmentPadding)
                for fragment in fragments {
                    let frame = fragment.layoutFragmentFrame
                    let surface = fragment.renderingSurfaceBounds
                    #expect(surface.minX <= padding - frame.minX + 0.001, "\(theme.id) \(item.name) leading surface")
                    #expect(surface.maxX >= containerWidth - padding - frame.minX - 0.001, "\(theme.id) \(item.name) trailing surface")
                }

                for index in fragments.indices.dropFirst() {
                    #expect(abs(fragments[index - 1].layoutFragmentFrame.maxY - fragments[index].layoutFragmentFrame.minY) < 0.01)
                }

                let first = try #require(fragments.first)
                let last = try #require(fragments.last)
                for dark in [false, true] {
                    let snapshot = try renderFragments(fragments, width: Int(ceil(containerWidth)),
                                                       height: Int(ceil(last.layoutFragmentFrame.maxY)) + 16, dark: dark)
                    let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: dark)
                    let editorColor = resolvedRGB(EditorTheme.editorBackground, dark: dark)
                    #expect(cardColor != editorColor)

                    let topY = Int(floor(first.layoutFragmentFrame.minY + LivePreviewController.cardMargin))
                    let bottomY = Int(ceil(last.layoutFragmentFrame.maxY - LivePreviewController.cardMargin))
                    let midX = Int(containerWidth / 2)

                    // Interior top and bottom card padding must show the active code theme background.
                    expectPixel(snapshot.pixel(x: midX, y: topY + 2), matches: cardColor, "\(theme.id) \(item.name) top padding")
                    expectPixel(snapshot.pixel(x: midX, y: bottomY - 2), matches: cardColor, "\(theme.id) \(item.name) bottom padding")

                    // Interior boundary between consecutive lines must have no gap or hairline seam.
                    let seamY = Int(round(first.layoutFragmentFrame.maxY))
                    expectPixel(snapshot.pixel(x: midX, y: seamY), matches: cardColor, "\(theme.id) \(item.name) seam")

                    // Outer vertical margins, side gutters outside text margins, and rounded corner cutoffs stay at editor background.
                    expectPixel(snapshot.pixel(x: midX, y: max(0, topY - 2)), matches: editorColor, "\(theme.id) \(item.name) above card")
                    expectPixel(snapshot.pixel(x: midX, y: bottomY + 2), matches: editorColor, "\(theme.id) \(item.name) below card")
                    expectPixel(snapshot.pixel(x: 1, y: Int(first.layoutFragmentFrame.midY)), matches: editorColor, "\(theme.id) \(item.name) left gutter")
                    expectPixel(snapshot.pixel(x: Int(containerWidth) - 2, y: Int(first.layoutFragmentFrame.midY)), matches: editorColor, "\(theme.id) \(item.name) right gutter")
                    expectPixel(snapshot.pixel(x: Int(padding), y: topY), matches: editorColor, "\(theme.id) \(item.name) top-left rounded corner")
                    expectPixel(snapshot.pixel(x: Int(containerWidth - padding) - 1, y: topY), matches: editorColor, "\(theme.id) \(item.name) top-right rounded corner")
                }
            }
        }
    }

    @Test("Closed trailing newline leaves the empty EOF line outside the card while unclosed blocks keep it inside")
    func codeBlockCardTrailingNewlineDependsOnWhetherFenceIsClosed() throws {
        // 1. Closed block ending with a newline puts an empty prose line at EOF outside the card.
        do {
            let (storage, preview) = fixture("```swift\nlet value = 1\n```\n")
            defer { withExtendedLifetime(preview) {} }
            let manager = try #require(storage.textLayoutManagers.first)
            manager.ensureLayout(for: storage.documentRange)

            var fragments: [CodeBlockFragment] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let code = fragment as? CodeBlockFragment { fragments.append(code) }
                return true
            }
            #expect(fragments.count == 3)
            let last = try #require(fragments.last)
            let realLine = try #require(last.textLineFragments.last { $0.characterRange.length > 0 })
            let emptyLine = try #require(last.textLineFragments.last)
            #expect(emptyLine.characterRange.length == 0)

            let containerWidth = try #require(manager.textContainer?.size.width)
            let snapshot = try renderFragments(fragments, width: Int(ceil(containerWidth)),
                                               height: Int(ceil(last.layoutFragmentFrame.maxY)) + 16, dark: false)
            let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: false)
            let editorColor = resolvedRGB(EditorTheme.editorBackground, dark: false)
            let midX = Int(containerWidth / 2)

            let inClosingPaddingY = Int(floor(last.layoutFragmentFrame.minY + realLine.typographicBounds.maxY + 2))
            let inEmptyProseLineY = Int(floor(last.layoutFragmentFrame.minY + emptyLine.typographicBounds.maxY - 2))
            expectPixel(snapshot.pixel(x: midX, y: inClosingPaddingY), matches: cardColor, "closing fence bottom padding")
            expectPixel(snapshot.pixel(x: midX, y: inEmptyProseLineY), matches: editorColor, "empty EOF prose line")
        }

        // 2. Unclosed block ending with a newline keeps the empty next code line inside the card.
        do {
            let (storage, preview) = fixture("```swift\nlet value = 1\n")
            defer { withExtendedLifetime(preview) {} }
            let manager = try #require(storage.textLayoutManagers.first)
            manager.ensureLayout(for: storage.documentRange)

            var fragments: [CodeBlockFragment] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let code = fragment as? CodeBlockFragment { fragments.append(code) }
                return true
            }
            #expect(fragments.count == 2)
            let last = try #require(fragments.last)
            let emptyLine = try #require(last.textLineFragments.last)
            #expect(emptyLine.characterRange.length == 0)

            let containerWidth = try #require(manager.textContainer?.size.width)
            let snapshot = try renderFragments(fragments, width: Int(ceil(containerWidth)),
                                               height: Int(ceil(last.layoutFragmentFrame.maxY)) + 16, dark: false)
            let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: false)
            let midX = Int(containerWidth / 2)

            let inOpenCodeLineY = Int(floor(last.layoutFragmentFrame.minY + emptyLine.typographicBounds.maxY - 2))
            expectPixel(snapshot.pixel(x: midX, y: inOpenCodeLineY), matches: cardColor, "unclosed empty code line stays in card")
        }

        // 3. Single-line unclosed block renders a complete rounded card with top and bottom padding.
        do {
            let (storage, preview) = fixture("```swift")
            defer { withExtendedLifetime(preview) {} }
            let manager = try #require(storage.textLayoutManagers.first)
            manager.ensureLayout(for: storage.documentRange)

            var fragments: [CodeBlockFragment] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let code = fragment as? CodeBlockFragment { fragments.append(code) }
                return true
            }
            #expect(fragments.count == 1)
            let only = try #require(fragments.first)
            let containerWidth = try #require(manager.textContainer?.size.width)
            let padding = try #require(manager.textContainer?.lineFragmentPadding)
            let snapshot = try renderFragments(fragments, width: Int(ceil(containerWidth)),
                                               height: Int(ceil(only.layoutFragmentFrame.maxY)) + 16, dark: false)
            let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: false)
            let editorColor = resolvedRGB(EditorTheme.editorBackground, dark: false)
            let midX = Int(containerWidth / 2)
            let topY = Int(floor(only.layoutFragmentFrame.minY + LivePreviewController.cardMargin))
            let bottomY = Int(ceil(only.layoutFragmentFrame.maxY - LivePreviewController.cardMargin))

            expectPixel(snapshot.pixel(x: midX, y: topY + 2), matches: cardColor, "single-line top padding")
            expectPixel(snapshot.pixel(x: midX, y: bottomY - 2), matches: cardColor, "single-line bottom padding")
            expectPixel(snapshot.pixel(x: Int(padding), y: topY), matches: editorColor, "single-line rounded top-left")
            expectPixel(snapshot.pixel(x: Int(padding), y: bottomY - 1), matches: editorColor, "single-line rounded bottom-left")
        }
    }

    @Test("Resizing a note with a code block updates card width in place without tearing down fragments")
    func codeBlockResizesWithoutFragmentInvalidationOrFlicker() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: """
        Intro paragraph.

        ```swift
        let shortLine = 1
        let longerLineThatWrapsWhenWindowShrinks = "hello world from remarks editor resizing check"
        ```

        Trailing paragraph.
        """)
        try store.mainContext.save()

        #if canImport(UIKit)
        let host = UIHostingController(
            rootView: NoteEditor(note: note)
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 420, height: 640)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findTextView(in view: UIView) -> UITextView? {
            if let textView = view as? UITextView { return textView }
            for subview in view.subviews {
                if let found = findTextView(in: subview) { return found }
            }
            return nil
        }

        func resizeWindow(toWidth width: CGFloat) {
            window.frame = CGRect(x: 0, y: 0, width: width, height: 640)
            host.view.setNeedsLayout()
            window.layoutIfNeeded()
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findTextView(in: host.view) != nil
        }
        try await settleUI(in: window)
        let textView = try #require(findTextView(in: host.view))
        #else
        let host = NSHostingView(
            rootView: NoteEditor(note: note)
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        func findTextView(in view: NSView) -> NSTextView? {
            if let textView = view as? NSTextView { return textView }
            for subview in view.subviews {
                if let found = findTextView(in: subview) { return found }
            }
            return nil
        }

        func resizeWindow(toWidth width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 420))
            window.layoutIfNeeded()
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findTextView(in: host) != nil
        }
        let textView = try #require(findTextView(in: host))
        #endif

        let manager = try #require(textView.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)
        manager.ensureLayout(for: storage.documentRange)

        func snapshotCodeFragments() -> [(id: ObjectIdentifier, state: NSTextLayoutFragment.State, cardWidth: CGFloat)] {
            var result: [(ObjectIdentifier, NSTextLayoutFragment.State, CGFloat)] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: []) { fragment in
                if let code = fragment as? CodeBlockFragment {
                    result.append((ObjectIdentifier(code), code.state, code.cardBounds.width))
                }
                return true
            }
            return result
        }

        let initial = snapshotCodeFragments()
        #expect(initial.count == 4)
        #expect(initial.allSatisfy { $0.state == .layoutAvailable })
        let initialIDs = initial.map(\.id)

        let narrowWidth: CGFloat = {
            #if canImport(UIKit)
            return 300
            #else
            return 420
            #endif
        }()
        resizeWindow(toWidth: narrowWidth)

        let narrowContainerWidth = try #require(manager.textContainer?.size.width)
        let padding = try #require(manager.textContainer?.lineFragmentPadding)
        let narrowSync = snapshotCodeFragments()
        #expect(narrowSync.map(\.id) == initialIDs)
        #expect(narrowSync.allSatisfy { $0.state == .layoutAvailable })
        for item in narrowSync {
            #expect(abs(item.cardWidth - (narrowContainerWidth - 2 * padding)) < 0.5)
        }

        await Task.yield()
        let narrowAfterYield = snapshotCodeFragments()
        #expect(narrowAfterYield.map(\.id) == initialIDs)
        #expect(narrowAfterYield.allSatisfy { $0.state == .layoutAvailable })

        await yieldToUI()
        let narrowSettled = snapshotCodeFragments()
        #expect(narrowSettled.map(\.id) == initialIDs)
        #expect(narrowSettled.allSatisfy { $0.state == .layoutAvailable })

        let wideWidth: CGFloat = {
            #if canImport(UIKit)
            return 440
            #else
            return 640
            #endif
        }()
        resizeWindow(toWidth: wideWidth)
        await yieldToUI()

        let wideContainerWidth = try #require(manager.textContainer?.size.width)
        let wideSettled = snapshotCodeFragments()
        #expect(wideSettled.map(\.id) == initialIDs)
        #expect(wideSettled.allSatisfy { $0.state == .layoutAvailable })
        for item in wideSettled {
            #expect(abs(item.cardWidth - (wideContainerWidth - 2 * padding)) < 0.5)
        }
    }

    @Test("Resizing an editor with attachments, table grids, and code blocks updates layout and overlays synchronously without rebuilding fragments")
    func attachmentTableAndCodeResizeSynchronouslyWithoutFragmentInvalidation() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let note = Library(context: context).createNote(body: "")

        let cgContext = try #require(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cgImage = try #require(cgContext.makeImage())
        let pngData = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        #expect(CGImageDestinationFinalize(dest))

        let photo = try AttachmentStore(context: context).add(
            data: pngData as Data,
            fileName: "WideSample.png",
            typeIdentifier: UTType.png.identifier,
            to: note
        )
        note.setBody("""
        Intro paragraph.

        \(AttachmentStore.markdown(for: photo))

        | Feature | State |
        | --- | --- |
        | Layout | Stable |
        | Overlays | Synced |

        ```swift
        let value = 42
        ```

        Trailing paragraph.
        """)
        try context.save()

        #if canImport(UIKit)
        let host = UIHostingController(
            rootView: NoteEditor(note: note)
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 420, height: 860)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findTextView(in view: UIView) -> UITextView? {
            if let textView = view as? UITextView { return textView }
            for subview in view.subviews {
                if let found = findTextView(in: subview) { return found }
            }
            return nil
        }

        func hostingControllers(in controller: UIViewController) -> [UIViewController] {
            [controller] + controller.children.flatMap(hostingControllers(in:))
        }

        func tableHostFrame(in textView: UITextView) -> CGRect? {
            hostingControllers(in: host)
                .compactMap { $0 as? UIHostingController<TableGridView> }
                .first { $0.view.isDescendant(of: textView) && !$0.view.isHidden }?
                .view.frame
        }

        func copyButtonHostFrame(in textView: UITextView) -> CGRect? {
            hostingControllers(in: host)
                .compactMap { $0 as? UIHostingController<CodeCopyButton> }
                .first { $0.view.isDescendant(of: textView) && !$0.view.isHidden }?
                .view.frame
        }

        func resizeWindow(toWidth width: CGFloat) {
            window.frame = CGRect(x: 0, y: 0, width: width, height: 860)
            host.view.setNeedsLayout()
            window.layoutIfNeeded()
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findTextView(in: host.view) != nil
        }
        let textView = try #require(findTextView(in: host.view))
        let resizeWidths: [CGFloat] = [340, 280, 380, 440]
        #else
        let host = NSHostingView(
            rootView: NoteEditor(note: note)
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 820),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        func findTextView(in view: NSView) -> NSTextView? {
            if let textView = view as? NSTextView { return textView }
            for subview in view.subviews {
                if let found = findTextView(in: subview) { return found }
            }
            return nil
        }

        func findViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { findViews(type, in: $0) }
        }

        func tableHostFrame(in textView: NSTextView) -> CGRect? {
            findViews(NSHostingView<TableGridView>.self, in: textView)
                .first { !$0.isHidden }?.frame
        }

        func copyButtonHostFrame(in textView: NSTextView) -> CGRect? {
            findViews(NSHostingView<CodeCopyButton>.self, in: textView)
                .first { !$0.isHidden }?.frame
        }

        func resizeWindow(toWidth width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 820))
            window.layoutIfNeeded()
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findTextView(in: host) != nil
        }
        let textView = try #require(findTextView(in: host))
        let resizeWidths: [CGFloat] = [520, 400, 500, 680]
        #endif

        let manager = try #require(textView.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)

        func snapshotFragments() -> [(id: ObjectIdentifier, state: NSTextLayoutFragment.State, frame: CGRect, attachmentBounds: CGRect?, cardWidth: CGFloat?)] {
            var items: [(ObjectIdentifier, NSTextLayoutFragment.State, CGRect, CGRect?, CGFloat?)] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: []) { fragment in
                let attachmentBounds = (fragment as? AttachmentFragment)?.attachmentBounds
                let cardWidth = (fragment as? CodeBlockFragment)?.cardBounds.width
                items.append((ObjectIdentifier(fragment), fragment.state, fragment.layoutFragmentFrame, attachmentBounds, cardWidth))
                return true
            }
            return items
        }

        // Pixel metadata reserves the image's height before decoding finishes. Wait for the actual image so its
        // initial decode invalidation is complete before pinning fragment identity for the resize assertions.
        let preview = try #require(manager.delegate as? LivePreviewController)
        try await waitForUIState {
            let photoReady = preview.attachmentDisplay(for: photo.id)?.image != nil
            manager.ensureLayout(for: storage.documentRange)
            return photoReady && tableHostFrame(in: textView) != nil && copyButtonHostFrame(in: textView) != nil
        }

        manager.ensureLayout(for: storage.documentRange)
        let initial = snapshotFragments()
        #expect(initial.allSatisfy { $0.state == .layoutAvailable })
        let initialIDs = initial.map(\.id)
        #expect(try #require(tableHostFrame(in: textView)) != .zero)
        #expect(try #require(copyButtonHostFrame(in: textView)) != .zero)

        for targetWidth in resizeWidths {
            resizeWindow(toWidth: targetWidth)

            let containerWidth = try #require(manager.textContainer?.size.width)
            let padding = try #require(manager.textContainer?.lineFragmentPadding)
            let syncFrags = snapshotFragments()
            #expect(syncFrags.map(\.id) == initialIDs)
            #expect(syncFrags.allSatisfy { $0.state == .layoutAvailable })

            let syncAttachmentBounds = syncFrags.compactMap(\.attachmentBounds)
            try #require(syncAttachmentBounds.count == 1)
            #expect(syncAttachmentBounds[0].width <= containerWidth - 2 * padding + 0.5)
            #expect(syncAttachmentBounds[0].height > AttachmentFragment.chipHeight)

            let tableBody = try #require(MarkdownTable(parsing: """
            | Feature | State |
            | --- | --- |
            | Layout | Stable |
            | Overlays | Synced |
            """))
            let expectedTableWidth = TableGridView.width(for: tableBody, in: containerWidth, padding: padding, gutter: LivePreviewController.tableGutter)
            let syncTableFrame = try #require(tableHostFrame(in: textView))
            let syncCopyFrame = try #require(copyButtonHostFrame(in: textView))
            let syncTrailingMinY = try #require(syncFrags.last?.frame.minY)
            // Table overlay width must already track the resized container width synchronously.
            #expect(abs(syncTableFrame.width - expectedTableWidth) < 1.0)

            await Task.yield()
            let yieldFrags = snapshotFragments()
            #expect(yieldFrags.map(\.id) == initialIDs)
            #expect(yieldFrags.allSatisfy { $0.state == .layoutAvailable })

            await yieldToUI()
            let settledFrags = snapshotFragments()
            #expect(settledFrags.map(\.id) == initialIDs)
            #expect(settledFrags.allSatisfy { $0.state == .layoutAvailable })

            let settledTableFrame = try #require(tableHostFrame(in: textView))
            let settledCopyFrame = try #require(copyButtonHostFrame(in: textView))
            let settledTrailingMinY = try #require(settledFrags.last?.frame.minY)
            #expect(abs(settledTrailingMinY - syncTrailingMinY) < 0.5)
            #expect(abs(settledTableFrame.minX - syncTableFrame.minX) < 0.5)
            #expect(abs(settledTableFrame.minY - syncTableFrame.minY) < 0.5)
            #expect(abs(settledTableFrame.width - syncTableFrame.width) < 0.5)
            #expect(abs(settledCopyFrame.minX - syncCopyFrame.minX) < 0.5)
            #expect(abs(settledCopyFrame.minY - syncCopyFrame.minY) < 0.5)
        }
    }

    @Test("Shrinking a note with inline math, display math, and Mermaid diagrams reuses cached renders without fragment rebuilds")
    func richPreviewShrinkReusesCachedSnapshotWithoutRebuild() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: """
        Inline $x^2 + y^2 = z^2$ check.

        $$
        \\sum_{i=1}^{24} a_i x^i + \\int_0^1 f(t)\\,dt = \\frac{n(n+1)}{2}
        $$

        ```mermaid
        flowchart LR
          A[Write Draft] --> B[Review Changes] --> C[Run Tests] --> D[Ship Release]
        ```

        Trailing paragraph.
        """)
        try store.mainContext.save()

        #if canImport(UIKit)
        let host = UIHostingController(
            rootView: NoteEditor(note: note)
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 420, height: 860)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findTextView(in view: UIView) -> UITextView? {
            if let textView = view as? UITextView { return textView }
            for subview in view.subviews {
                if let found = findTextView(in: subview) { return found }
            }
            return nil
        }

        func resizeWindow(toWidth width: CGFloat) {
            window.frame = CGRect(x: 0, y: 0, width: width, height: 860)
            host.view.setNeedsLayout()
            window.layoutIfNeeded()
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findTextView(in: host.view) != nil
        }
        let textView = try #require(findTextView(in: host.view))
        let shrinkWidths: [CGFloat] = [360, 310, 260]
        #else
        let host = NSHostingView(
            rootView: NoteEditor(note: note)
                .modelContainer(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 820),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        func findTextView(in view: NSView) -> NSTextView? {
            if let textView = view as? NSTextView { return textView }
            for subview in view.subviews {
                if let found = findTextView(in: subview) { return found }
            }
            return nil
        }

        func resizeWindow(toWidth width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 820))
            window.layoutIfNeeded()
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findTextView(in: host) != nil
        }
        let textView = try #require(findTextView(in: host))
        let shrinkWidths: [CGFloat] = [520, 420, 340]
        #endif

        let manager = try #require(textView.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)

        func snapshotRichState() -> (ids: [ObjectIdentifier], trailingMinY: CGFloat?, attachmentWidths: [CGFloat]) {
            var ids: [ObjectIdentifier] = []
            var trailingMinY: CGFloat?
            var attachmentWidths: [CGFloat] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: []) { fragment in
                ids.append(ObjectIdentifier(fragment))
                trailingMinY = fragment.layoutFragmentFrame.minY
                if let paragraph = (fragment.textElement as? NSTextParagraph)?.attributedString {
                    paragraph.enumerateAttribute(.attachment, in: NSRange(location: 0, length: paragraph.length)) { value, _, _ in
                        if value is DynamicBoundsAttachment, let lineBounds = fragment.textLineFragments.first?.typographicBounds {
                            attachmentWidths.append(lineBounds.width)
                        }
                    }
                }
                return true
            }
            return (ids, trailingMinY, attachmentWidths)
        }

        try await waitForUIState {
            manager.ensureLayout(for: storage.documentRange)
            return snapshotRichState().attachmentWidths.count >= 3
        }
        window.layoutIfNeeded()
        manager.ensureLayout(for: storage.documentRange)
        let initial = snapshotRichState()
        #expect(initial.attachmentWidths.count >= 3)

        for width in shrinkWidths {
            resizeWindow(toWidth: width)
            let containerWidth = try #require(manager.textContainer?.size.width)
            let padding = try #require(manager.textContainer?.lineFragmentPadding)
            let sync = snapshotRichState()
            #expect(sync.ids == initial.ids)
            for attachmentWidth in sync.attachmentWidths {
                #expect(attachmentWidth <= containerWidth - 2 * padding + 0.5)
            }

            // Observe the actual scheduled refresh, including any async work, rather than guessing its duration.
            await (manager.delegate as? LivePreviewController)?.waitForWidthRefresh()
            await yieldToUI()
            let settled = snapshotRichState()
            #expect(settled.ids == initial.ids)
            #expect(abs((settled.trailingMinY ?? 0) - (sync.trailingMinY ?? 0)) < 0.5)
        }
    }

}
