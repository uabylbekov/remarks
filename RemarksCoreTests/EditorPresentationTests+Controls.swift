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

    @Test("Checklist checkmark uses white ink in light mode, black ink in dark mode, and switches when contrast requires it")
    func checklistCheckmarkContrastsWithAccentFill() throws {
        #if canImport(UIKit)
        let navy = UIColor(red: 10.0 / 255.0, green: 48.0 / 255.0, blue: 105.0 / 255.0, alpha: 1)

        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            let blueFg = EditorTheme.contrastingForeground(over: .systemBlue)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            #expect(blueFg.getRed(&r, green: &g, blue: &b, alpha: &a))
            #expect(r == 1 && g == 1 && b == 1)

            let yellowFg = EditorTheme.contrastingForeground(over: .systemYellow)
            #expect(yellowFg.getRed(&r, green: &g, blue: &b, alpha: &a))
            #expect(r == 0 && g == 0 && b == 0)
        }

        UITraitCollection(userInterfaceStyle: .dark).performAsCurrent {
            let blueFg = EditorTheme.contrastingForeground(over: .systemBlue)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            #expect(blueFg.getRed(&r, green: &g, blue: &b, alpha: &a))
            #expect(r == 0 && g == 0 && b == 0)

            let navyFg = EditorTheme.contrastingForeground(over: navy)
            #expect(navyFg.getRed(&r, green: &g, blue: &b, alpha: &a))
            #expect(r == 1 && g == 1 && b == 1)
        }

        let (storage, preview) = fixture("- [x] Done")
        defer { withExtendedLifetime(preview) {} }
        let manager = try #require(storage.textLayoutManagers.first)
        manager.ensureLayout(for: storage.documentRange)
        var checklistFragment: ChecklistFragment?
        manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let checklist = fragment as? ChecklistFragment {
                checklistFragment = checklist
                return false
            }
            return true
        }
        let fragment = try #require(checklistFragment)
        let box = fragment.checkboxBounds
        let width = Int(ceil(max(box.maxX, fragment.layoutFragmentFrame.maxX))) + 16
        let height = Int(ceil(max(box.maxY, fragment.layoutFragmentFrame.maxY))) + 16
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)

        func checkmarkStrokePixel(in style: UIUserInterfaceStyle) throws -> (UInt8, UInt8, UInt8) {
            let image = renderer.image { rendererContext in
                UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                    (style == .dark ? UIColor.black : UIColor.white).setFill()
                    rendererContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
                    fragment.draw(at: fragment.layoutFragmentFrame.origin, in: rendererContext.cgContext)
                }
            }
            let cgImage = try #require(image.cgImage)
            let bytesPerRow = width * 4
            var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
            let bitmap = try #require(CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            bitmap.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            let px = Int(round(box.minX + box.width * 0.43))
            let py = Int(round(box.minY + box.width * 0.71))
            let offset = (py * width + px) * 4
            return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
        }

        let lightPixel = try checkmarkStrokePixel(in: .light)
        #expect(lightPixel.0 > 200 && lightPixel.1 > 200 && lightPixel.2 > 200)

        let darkPixel = try checkmarkStrokePixel(in: .dark)
        #expect(darkPixel.0 < 55 && darkPixel.1 < 55 && darkPixel.2 < 55)
        #else
        let navy = NSColor(srgbRed: 10.0 / 255.0, green: 48.0 / 255.0, blue: 105.0 / 255.0, alpha: 1)
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            let blueFg = EditorTheme.contrastingForeground(over: .systemBlue).usingColorSpace(.sRGB)
            #expect(blueFg?.redComponent == 1 && blueFg?.greenComponent == 1 && blueFg?.blueComponent == 1)
            let yellowFg = EditorTheme.contrastingForeground(over: .systemYellow).usingColorSpace(.sRGB)
            #expect(yellowFg?.redComponent == 0 && yellowFg?.greenComponent == 0 && yellowFg?.blueComponent == 0)
        }
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            let blueFg = EditorTheme.contrastingForeground(over: .systemBlue).usingColorSpace(.sRGB)
            #expect(blueFg?.redComponent == 0 && blueFg?.greenComponent == 0 && blueFg?.blueComponent == 0)
            let navyFg = EditorTheme.contrastingForeground(over: navy).usingColorSpace(.sRGB)
            #expect(navyFg?.redComponent == 1 && navyFg?.greenComponent == 1 && navyFg?.blueComponent == 1)
        }
        #endif
    }

    @Test("LivePreviewController computes code block copy placements, extracts body without fences, and excludes incomplete tables")
    func codeBlockCopyPlacementsAndBodyExtraction() throws {
        // 1. Closed block: placement lies in top-right of card above the first code line, body drops fence-separator newline.
        do {
            let source = "Before\n```swift\nlet answer = 42\nprint(answer)\n```\nAfter"
            let (storage, preview) = fixture(source)
            defer { withExtendedLifetime(preview) {} }
            let manager = try #require(storage.textLayoutManagers.first)
            manager.ensureLayout(for: storage.documentRange)

            let placements = preview.copyButtonPlacements(forcingLayout: true)
            #expect(placements.count == 1)
            let placement = try #require(placements.first)
            #expect(placement.isEmpty == false)
            #expect(preview.codeBody(forBlockID: placement.id) == "let answer = 42\nprint(answer)")

            var codeFragments: [CodeBlockFragment] = []
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let code = fragment as? CodeBlockFragment { codeFragments.append(code) }
                return true
            }
            let openFragment = try #require(codeFragments.first)
            let firstCodeFragment = try #require(codeFragments.dropFirst().first)
            let cardInContainer = openFragment.cardBounds.offsetBy(
                dx: openFragment.layoutFragmentFrame.minX,
                dy: openFragment.layoutFragmentFrame.minY
            )
            #expect(cardInContainer.contains(placement.frame))
            #expect(placement.frame.maxY <= firstCodeFragment.layoutFragmentFrame.minY + 1)
        }

        // 2. Intentional blank line before closing fence preserves one trailing newline; CRLF strips CRLF cleanly.
        do {
            let (blankStorage, blankPreview) = fixture("```python\nx = 1\n\n```")
            defer { withExtendedLifetime((blankStorage, blankPreview)) {} }
            let id = try #require(blankPreview.copyButtonPlacements(forcingLayout: true).first?.id)
            #expect(blankPreview.codeBody(forBlockID: id) == "x = 1\n")

            let (crlfStorage, crlfPreview) = fixture("```sh\r\necho hi\r\n```")
            defer { withExtendedLifetime((crlfStorage, crlfPreview)) {} }
            let crlfID = try #require(crlfPreview.copyButtonPlacements(forcingLayout: true).first?.id)
            #expect(crlfPreview.codeBody(forBlockID: crlfID) == "echo hi")
        }

        // 3. Tilde fences and unclosed blocks still expose code bodies cleanly.
        do {
            let (tildeStorage, tildePreview) = fixture("~~~js\nconst x = 1\n~~~")
            defer { withExtendedLifetime((tildeStorage, tildePreview)) {} }
            let tildeID = try #require(tildePreview.copyButtonPlacements(forcingLayout: true).first?.id)
            #expect(tildePreview.codeBody(forBlockID: tildeID) == "const x = 1")

            let (unclosedStorage, unclosedPreview) = fixture("```swift\nlet x = 1")
            defer { withExtendedLifetime((unclosedStorage, unclosedPreview)) {} }
            let unclosedID = try #require(unclosedPreview.copyButtonPlacements(forcingLayout: true).first?.id)
            #expect(unclosedPreview.codeBody(forBlockID: unclosedID) == "let x = 1")
        }

        // 4. Empty code block reports isEmpty == true and "" body; incomplete table produces zero placements.
        do {
            let (emptyStorage, emptyPreview) = fixture("```swift\n```")
            defer { withExtendedLifetime((emptyStorage, emptyPreview)) {} }
            let emptyPlacement = try #require(emptyPreview.copyButtonPlacements(forcingLayout: true).first)
            #expect(emptyPlacement.isEmpty)
            #expect(emptyPreview.codeBody(forBlockID: emptyPlacement.id) == "")

            let (tableStorage, tablePreview) = fixture("Intro\n| A | B |\n| 1 | 2 |\nOutro")
            defer { withExtendedLifetime((tableStorage, tablePreview)) {} }
            #expect(tablePreview.copyButtonPlacements(forcingLayout: true).isEmpty)
        }

        // 5. Editing above or inside a code block preserves its block ID across edits.
        do {
            let (content, preview) = fixture("Head\n\n```swift\nlet a = 1\n```\n\n```python\nx = 2\n```")
            defer { withExtendedLifetime(preview) {} }
            let backing = try #require(content.textStorage)
            let initial = preview.copyButtonPlacements(forcingLayout: true)
            #expect(initial.count == 2)
            let firstID = initial[0].id
            let secondID = initial[1].id
            #expect(firstID != secondID)

            backing.replaceCharacters(in: NSRange(location: 0, length: 0), with: "Prefix\n")
            let afterPrefix = preview.copyButtonPlacements(forcingLayout: true)
            #expect(afterPrefix.map(\.id) == [firstID, secondID])

            let target = (backing.string as NSString).range(of: "let a = 1")
            backing.replaceCharacters(in: target, with: "let a = 99")
            let afterInsideEdit = preview.copyButtonPlacements(forcingLayout: true)
            #expect(afterInsideEdit.map(\.id) == [firstID, secondID])
            #expect(preview.codeBody(forBlockID: firstID) == "let a = 99")
        }
    }

    @Test("The code copy button is 8 pt from both the top and the trailing edge of the card and centered on the first fence row")
    func codeCopyButtonAlignsWithOpeningRow() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        for scale in [0.8, 1.0, 1.6] {
            var settings = original
            settings.sizeScale = scale
            AppearanceModel.shared.settings = settings
            // Long fence metadata wraps, so the circle must stay on the first row rather than the middle of the card.
            let info = String(repeating: " extra", count: 15)
            let (storage, preview) = fixture("Before\n```swift\(info)\nlet value = 1\n```")
            defer { withExtendedLifetime((storage, preview)) {} }
            let manager = try #require(storage.textLayoutManagers.first)
            let placement = try #require(preview.copyButtonPlacements(forcingLayout: true).first)
            var opening: CodeBlockFragment?
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: []) { fragment in
                if let code = fragment as? CodeBlockFragment {
                    opening = code
                    return false
                }
                return true
            }
            let fragment = try #require(opening)
            let line = try #require(fragment.textLineFragments.first)
            let rowCenter = fragment.layoutFragmentFrame.minY + line.typographicBounds.midY
            let cardTop = fragment.layoutFragmentFrame.minY + fragment.cardBounds.minY
            let cardRight = fragment.layoutFragmentFrame.minX + fragment.cardBounds.maxX
            #expect(abs(placement.frame.minY - cardTop - 8) < 0.5, "Text size \(scale): top gap")
            #expect(abs(cardRight - placement.frame.maxX - 8) < 0.5, "Text size \(scale): trailing gap")
            #expect(abs(placement.frame.midY - rowCenter) < 0.5, "Text size \(scale): centered on the row")
        }
    }

    @Test("A code block keeps its copy button identity when typing extends its closing fence")
    func codeBlockKeepsIdentityWhenTypingAtTheEndOfItsClosingFence() throws {
        let (content, preview) = fixture("```\nx\n```")
        defer { withExtendedLifetime(preview) {} }
        let backing = try #require(content.textStorage)
        let id = try #require(preview.copyButtonPlacements(forcingLayout: true).first?.id)
        backing.replaceCharacters(in: NSRange(location: backing.length, length: 0), with: "`")
        #expect(preview.copyButtonPlacements(forcingLayout: true).map(\.id) == [id])
    }

    @Test("An inline code pill that wraps onto a second line ends at the last visible character, not the trailing space")
    func wrappedInlineCodePillEndsAtTheLastVisibleCharacter() throws {
        let words = Array(repeating: "alpha", count: 40).joined(separator: " ")
        let (storage, preview) = fixture("`\(words)`")
        defer { withExtendedLifetime(preview) {} }
        let manager = try #require(storage.textLayoutManagers.first)
        manager.ensureLayout(for: storage.documentRange)
        let fragment = try #require(manager.textLayoutFragment(for: storage.documentRange.location))
        let lines = fragment.textLineFragments
        let pills = InlineCodeFragment.pillBounds(in: fragment)
        try #require(lines.count > 1)
        #expect(pills.count == lines.count)
        let text = try #require((fragment.textElement as? NSTextParagraph)?.attributedString.string as NSString?)
        let first = lines[0]
        let lineRange = first.characterRange
        var lastVisible = NSMaxRange(lineRange)
        while lastVisible > lineRange.location,
              text.substring(with: NSRange(location: lastVisible - 1, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lastVisible -= 1
        }
        let expectedRight = first.typographicBounds.minX + first.locationForCharacter(at: lastVisible).x
        let pillRight = try #require(pills.first).maxX - InlineCodeFragment.horizontalPadding
        #expect(abs(pillRight - expectedRight) < 0.5)
    }

    @Test("The code copy button grows in proportion to the text size setting")
    func codeCopyButtonScalesWithTextSize() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        func buttonFrame(scale: Double) throws -> CGRect {
            var settings = original
            settings.sizeScale = scale
            AppearanceModel.shared.settings = settings
            let (storage, preview) = fixture("```swift\nlet value = 1\n```")
            defer { withExtendedLifetime((storage, preview)) {} }
            return try #require(preview.copyButtonPlacements(forcingLayout: true).first).frame
        }
        let small = try buttonFrame(scale: 1.0)
        let large = try buttonFrame(scale: 1.6)
        #expect(small.width == small.height)
        #expect(large.width == large.height)
        #expect(abs(large.width / small.width - 1.6) < 0.1)
    }

    @Test("The code copy button's touch area is at least 44 pt on touch platforms and the circle itself elsewhere")
    func codeCopyButtonTouchAreaMeetsThePlatformMinimum() {
        for scale in [0.8, 1.0, 1.6] {
            let original = AppearanceModel.shared.settings
            defer { AppearanceModel.shared.settings = original }
            var settings = original
            settings.sizeScale = scale
            AppearanceModel.shared.settings = settings
            let circle = EditorTheme.copyButtonSide
            let touch = EditorTheme.copyButtonHitSide(circle: circle)
            #if os(iOS)
            #expect(touch >= 44, "Text size \(scale)")
            #expect(touch >= circle + 2 * LivePreviewController.copyButtonInset, "Text size \(scale)")
            #else
            #expect(touch == circle, "Text size \(scale)")
            #endif
        }
    }

    @Test("Text on the opening fence row stops before the copy button at every text size")
    func openingFenceTextStaysClearOfTheCopyButton() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        for scale in [0.8, 1.0, 1.6] {
            var settings = original
            settings.sizeScale = scale
            AppearanceModel.shared.settings = settings
            let info = String(repeating: " extra", count: 15)
            let (storage, preview) = fixture("```swift\(info)\nlet value = 1\n```")
            defer { withExtendedLifetime((storage, preview)) {} }
            let manager = try #require(storage.textLayoutManagers.first)
            let placement = try #require(preview.copyButtonPlacements(forcingLayout: true).first)
            var opening: CodeBlockFragment?
            manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: []) { fragment in
                opening = fragment as? CodeBlockFragment
                return false
            }
            let fragment = try #require(opening)
            let touchSide = EditorTheme.copyButtonHitSide(circle: placement.frame.width)
            let touchLeft = placement.frame.midX - touchSide / 2
            for line in fragment.textLineFragments {
                let textRight = fragment.layoutFragmentFrame.minX + line.typographicBounds.maxX
                #expect(textRight <= touchLeft, "Text size \(scale) leaves no room for the button's touch area")
            }
        }
    }

    @Test("Copying an unclosed code block preserves its final newline")
    func copyingUnclosedCodePreservesFinalNewline() throws {
        let (storage, preview) = fixture("```swift\nlet x = 1\n")
        defer { withExtendedLifetime((storage, preview)) {} }
        let placement = try #require(preview.copyButtonPlacements(forcingLayout: true).first)
        #expect(preview.codeBody(forBlockID: placement.id) == "let x = 1\n")
    }

    @Test("NoteEditor attaches copy buttons only to fenced code blocks, copies body, disables empty blocks, and hides in source mode")
    func noteEditorCodeCopyButtonBehavior() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let body = """
        # Notes

        ```swift
        let x = 1
        print(x)
        ```

        | Col A | Col B |
        | 1 | 2 |

        ```python
        ```
        """
        let note = library.createNote(body: body)
        try store.mainContext.save()

        struct Harness: View {
            let note: Note
            let rendersMarkdown: Bool
            var body: some View {
                EditorViewport {
                    NoteEditor(note: note, rendersMarkdown: rendersMarkdown)
                }
            }
        }

        #if canImport(UIKit)
        func findViews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { findViews(type, in: $0) }
        }
        func copyButtonHosts(in textView: UITextView) -> [UIHostingController<CodeCopyButton>] {
            var responder: UIResponder? = textView
            while let current = responder, !(current is UIViewController) {
                responder = current.next
            }
            guard let owner = responder as? UIViewController else { return [] }
            return owner.children
                .compactMap { $0 as? UIHostingController<CodeCopyButton> }
                .filter { $0.view.isDescendant(of: textView) && !$0.view.isHidden }
                .sorted { $0.view.frame.minY < $1.view.frame.minY }
        }

        let host = UIHostingController(rootView: Harness(note: note, rendersMarkdown: true).modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settle() async throws {
            try await settleUI(in: window)
        }
        func waitForCopyButtonHosts(count: Int, in textView: UITextView) async throws -> [UIHostingController<CodeCopyButton>] {
            try await waitForUIState {
                window.layoutIfNeeded()
                return copyButtonHosts(in: textView).count == count
            }
            return copyButtonHosts(in: textView)
        }
        try await settle()

        let textView = try #require(findViews(UITextView.self, in: host.view).first)
        let buttons = try await waitForCopyButtonHosts(count: 2, in: textView)
        try #require(buttons.count == 2)
        let nonEmptyHost = buttons[0]
        let emptyHost = buttons[1]
        #expect(nonEmptyHost.rootView.isEnabled)
        #expect(!emptyHost.rootView.isEnabled)

        let previousPasteboard = UIPasteboard.general.string
        defer {
            if let previousPasteboard { UIPasteboard.general.string = previousPasteboard }
        }
        nonEmptyHost.rootView.onCopy()
        await yieldToUI()
        #expect(UIPasteboard.general.string == "let x = 1\nprint(x)")
        #expect(nonEmptyHost.rootView.isCopied)

        // Read-only (Recently Deleted) keeps the copy button enabled.
        note.deletedAt = Date()
        host.rootView = Harness(note: note, rendersMarkdown: true).modelContainer(store)
        try await settle()
        #expect(try await waitForCopyButtonHosts(count: 2, in: textView).first?.rootView.isEnabled == true)
        note.deletedAt = nil

        // Source mode removes all copy buttons; returning restores them.
        host.rootView = Harness(note: note, rendersMarkdown: false).modelContainer(store)
        try await settle()
        #expect(try await waitForCopyButtonHosts(count: 0, in: textView).isEmpty)

        host.rootView = Harness(note: note, rendersMarkdown: true).modelContainer(store)
        try await settle()
        #expect(try await waitForCopyButtonHosts(count: 2, in: textView).count == 2)
        #else
        func findViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { findViews(type, in: $0) }
        }
        func copyButtonHosts(in textView: NSTextView) -> [NSHostingView<CodeCopyButton>] {
            findViews(NSHostingView<CodeCopyButton>.self, in: textView)
                .filter { !$0.isHidden }
                .sorted { $0.frame.minY < $1.frame.minY }
        }

        let host = NSHostingView(rootView: Harness(note: note, rendersMarkdown: true).modelContainer(store).frame(width: 520, height: 600))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func settle() async throws {
            try await settleUI(in: window)
        }
        try await settle()

        let textView = try #require(findViews(NSTextView.self, in: host).first)
        let buttons = copyButtonHosts(in: textView)
        #expect(buttons.count == 2)
        let nonEmptyHost = buttons[0]
        let emptyHost = buttons[1]
        #expect(nonEmptyHost.rootView.isEnabled)
        #expect(!emptyHost.rootView.isEnabled)

        let pasteboard = NSPasteboard.general
        let previousPasteboard = pasteboard.string(forType: .string)
        defer {
            if let previousPasteboard {
                pasteboard.clearContents()
                pasteboard.setString(previousPasteboard, forType: .string)
            }
        }
        nonEmptyHost.rootView.onCopy()
        await yieldToUI()
        #expect(pasteboard.string(forType: .string) == "let x = 1\nprint(x)")
        #expect(nonEmptyHost.rootView.isCopied)

        note.deletedAt = Date()
        host.rootView = Harness(note: note, rendersMarkdown: true).modelContainer(store).frame(width: 520, height: 600)
        try await settle()
        #expect(copyButtonHosts(in: textView).first?.rootView.isEnabled == true)
        note.deletedAt = nil

        host.rootView = Harness(note: note, rendersMarkdown: false).modelContainer(store).frame(width: 520, height: 600)
        try await settle()
        #expect(copyButtonHosts(in: textView).isEmpty)

        host.rootView = Harness(note: note, rendersMarkdown: true).modelContainer(store).frame(width: 520, height: 600)
        try await settle()
        #expect(copyButtonHosts(in: textView).count == 2)
        #endif
    }

}
