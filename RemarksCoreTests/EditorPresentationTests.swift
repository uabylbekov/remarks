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

/// Integration contracts between Markdown source, display-only styling, and native viewport layout.
@Suite(.serialized)
@MainActor
struct EditorPresentationTests {
    @Test("Synthwave keeps a visible code surface in light and dark appearance")
    func synthwaveUsesDistinctBackground() {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.codeThemeID = "synthwave"
        AppearanceModel.shared.settings = settings
        for dark in [false, true] {
            #expect(resolvedRGB(EditorTheme.codeBackground, dark: dark) != resolvedRGB(EditorTheme.editorBackground, dark: dark))
        }
    }

    @Test("Synthwave glow never reaches the backing store, so copied text carries no shadow")
    func synthwaveGlowStaysOutOfTheBackingStore() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.codeThemeID = "synthwave"
        AppearanceModel.shared.settings = settings

        let source = "```swift\nlet name = \"Neon\"\n```\n"
        let (storage, preview) = fixture(source)
        defer { withExtendedLifetime((storage, preview)) {} }
        let text = source as NSString
        let keyword = text.range(of: "let")
        let line = text.lineRange(for: keyword)

        // The display paragraph glows (guards against this test passing only because glow stopped working)...
        let display = try #require(preview.textContentStorage(storage, textParagraphWith: line)?.attributedString)
        #expect(display.attribute(.shadow, at: keyword.location - line.location, effectiveRange: nil) != nil)

        // ...while the stored text, which copy, drag, and export read from, has no shadow anywhere.
        let backing = try #require(storage.textStorage)
        var shadows = 0
        backing.enumerateAttribute(.shadow, in: NSRange(location: 0, length: backing.length)) { value, _, _ in
            if value != nil { shadows += 1 }
        }
        #expect(shadows == 0)
        #expect(backing.string == source)
    }

    @Test("Synthwave glow is drawn around code in both light and dark appearance when TextKit renders the block")
    func synthwaveGlowIsDrawnInBothAppearances() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.codeThemeID = "synthwave"
        AppearanceModel.shared.settings = settings

        // Blank lines on both sides keep other text out of the keyword's halo.
        let (storage, preview) = fixture("```swift\n\n\nlet\n\n\n```")
        defer { withExtendedLifetime((storage, preview)) {} }
        let manager = try #require(storage.textLayoutManagers.first)
        manager.ensureLayout(for: storage.documentRange)
        var fragments: [CodeBlockFragment] = []
        manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let code = fragment as? CodeBlockFragment { fragments.append(code) }
            return true
        }
        let last = try #require(fragments.last)
        let keywordFragment = try #require(fragments.first { fragment in
            fragment.textLineFragments.contains { $0.attributedString.string.hasPrefix("let") }
        })
        let width = Int(ceil(try #require(manager.textContainer?.size.width)))
        let height = Int(ceil(last.layoutFragmentFrame.maxY)) + 16
        let rows = Int(floor(keywordFragment.layoutFragmentFrame.minY)) - 6 ... Int(ceil(keywordFragment.layoutFragmentFrame.maxY)) + 6
        // Stay inside the card so its edge against the editor background is not mistaken for a glow.
        let cardMinX = keywordFragment.layoutFragmentFrame.minX + keywordFragment.cardBounds.minX
        let cardMaxX = keywordFragment.layoutFragmentFrame.minX + keywordFragment.cardBounds.maxX
        let columns = Int(ceil(cardMinX)) + 8 ... Int(floor(cardMaxX)) - 8

        for dark in [false, true] {
            let snapshot = try renderFragments(fragments, width: width, height: height, dark: dark)
            let card = resolvedRGB(EditorTheme.codeBackground, dark: dark)
            let halo = haloPixelCount(in: snapshot, rows: rows, columns: columns, background: card)
            #expect(halo > 0, "Code should glow in both appearances, dark=\(dark)")
        }
    }

    /// Pixels at least 3 px from any strong text pixel that still differ from the background: a blurred shadow, not antialiasing.
    private func haloPixelCount(in snapshot: BitmapSnapshot, rows: ClosedRange<Int>, columns: ClosedRange<Int>,
                                background: (UInt8, UInt8, UInt8)) -> Int {
        func difference(_ pixel: (UInt8, UInt8, UInt8)) -> Int {
            max(abs(Int(pixel.0) - Int(background.0)), max(abs(Int(pixel.1) - Int(background.1)), abs(Int(pixel.2) - Int(background.2))))
        }
        let ys = max(rows.lowerBound, 0) ... min(rows.upperBound, snapshot.height - 1)
        let xs = max(columns.lowerBound, 0) ... min(columns.upperBound, snapshot.width - 1)
        var ink: [(Int, Int)] = []
        for y in ys {
            for x in xs where difference(snapshot.pixel(x: x, y: y)) > 40 { ink.append((x, y)) }
        }
        guard !ink.isEmpty else { return 0 }
        var count = 0
        for y in ys {
            for x in xs where difference(snapshot.pixel(x: x, y: y)) > 4 {
                let farFromInk = !ink.contains { abs($0.0 - x) < 3 && abs($0.1 - y) < 3 }
                if farFromInk { count += 1 }
            }
        }
        return count
    }

    @Test("Synthwave shares one glow shadow per scope, so coloring a large code block stays fast")
    func synthwaveGlowShadowsAreSharedAndFast() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.codeThemeID = "synthwave"
        AppearanceModel.shared.settings = settings

        // One instance per scope lets the attributed string merge neighboring runs instead of comparing thousands of objects.
        let keyword = try #require(EditorTheme.glow(for: .keyword))
        #expect(keyword === EditorTheme.glow(for: .keyword))

        // Measured before the fix: 3,200 tokens took about 3 s with a shadow per token, and 3 ms with a shared one.
        let line = "let value = compute(name: \"Neon\", count: 42) // note\n"
        let source = String(repeating: line, count: 400)
        let tokens = try #require(SyntaxGrammars.engine(forLanguage: "swift")).tokens(in: source)
        let paragraph = NSMutableAttributedString(string: source)
        let elapsed = ContinuousClock().measure {
            CodeBlockElement.applySyntaxColors(to: paragraph, range: NSRange(location: 0, length: paragraph.length), tokens: tokens)
        }
        #expect(elapsed < .milliseconds(500), "Coloring \(tokens.count) tokens took \(elapsed)")
    }

    @Test("A bullet mark is drawn as • in the display paragraph while the stored text stays as typed", arguments: ["-", "*", "+"])
    func bulletMarksAreDrawnAsBullets(marker: String) throws {
        let source = "\(marker) item"
        let (storage, preview) = fixture(source)
        defer { withExtendedLifetime((storage, preview)) {} }
        let line = NSRange(location: 0, length: (source as NSString).length)
        let display = try #require(preview.textContentStorage(storage, textParagraphWith: line)?.attributedString)
        #expect(display.string == "\u{2022} item")
        // Same length, so every selection and edit offset still lines up with the stored Markdown.
        #expect(display.length == line.length)
        let color = try #require(display.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? EditorColor)
        for dark in [false, true] {
            #expect(resolvedRGB(color, dark: dark) == resolvedRGB(EditorTheme.listMarkerColor, dark: dark))
        }
        #expect(storage.textStorage?.string == source)
    }

    @Test("A nested bullet keeps its indentation, and a wrapped line continues under the text after the drawn bullet")
    func nestedBulletKeepsIndentAndHangingIndentFollowsTheDrawnBullet() throws {
        let source = "  - item"
        let (storage, preview) = fixture(source)
        defer { withExtendedLifetime((storage, preview)) {} }
        let line = NSRange(location: 0, length: (source as NSString).length)
        let display = try #require(preview.textContentStorage(storage, textParagraphWith: line)?.attributedString)
        #expect(display.string == "  \u{2022} item")
        let style = try #require(display.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        let prefix = display.attributedSubstring(from: NSRange(location: 0, length: 4))
        #expect(abs((style.headIndent - style.firstLineHeadIndent) - prefix.size().width) < 0.5)
    }

    @Test("The drawn bullet has at least 3:1 contrast against the editor background in light and dark appearance, whatever the accent")
    func drawnBulletHasSufficientContrast() throws {
        for dark in [false, true] {
            let background = resolvedRGB(EditorTheme.editorBackground, dark: dark)
            let bullet = compositedRGB(EditorTheme.listMarkerColor, over: background, dark: dark)
            let ratio = RGB(red: Double(bullet.0) / 255, green: Double(bullet.1) / 255, blue: Double(bullet.2) / 255)
                .contrast(with: RGB(red: Double(background.0) / 255, green: Double(background.1) / 255, blue: Double(background.2) / 255))
            #expect(ratio >= 3, "\(dark ? "Dark" : "Light") appearance: \(ratio)")
        }
    }

    /// The color as it appears over an opaque background, because label colors are partly transparent.
    private func compositedRGB(_ color: EditorColor, over background: (UInt8, UInt8, UInt8), dark: Bool) -> (UInt8, UInt8, UInt8) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var components: [CGFloat] = [0, 0, 0, 1]
        #if canImport(UIKit)
        let cgColor = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).cgColor
        if let converted = cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil), let values = converted.components, values.count >= 4 {
            components = values
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            if let converted = color.cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
               let values = converted.components, values.count >= 4 {
                components = values
            }
        }
        #endif
        let alpha = components[3]
        func mix(_ foreground: CGFloat, _ behind: UInt8) -> UInt8 {
            UInt8(max(0, min(255, (foreground * alpha + CGFloat(behind) / 255 * (1 - alpha)) * 255)).rounded())
        }
        return (mix(components[0], background.0), mix(components[1], background.1), mix(components[2], background.2))
    }

    @Test("The bullet color is the accent color when the shared rule picks it, and otherwise the dim color")
    func bulletColorFollowsTheSharedRule() throws {
        for dark in [false, true] {
            let background = resolvedRGB(EditorTheme.editorBackground, dark: dark)
            let accent = resolvedRGB(EditorTheme.accentColor, dark: dark)
            let tint = ListMarkerTint.bullet(
                accent: RGB(red: Double(accent.0) / 255, green: Double(accent.1) / 255, blue: Double(accent.2) / 255),
                background: RGB(red: Double(background.0) / 255, green: Double(background.1) / 255, blue: Double(background.2) / 255),
                increaseContrast: EditorTheme.increaseContrast
            )
            let expected: EditorColor
            switch tint {
            case .accent: expected = EditorTheme.accentColor
            case .secondary: expected = EditorTheme.dimColor
            case .primary: expected = EditorTheme.baseColor
            }
            #expect(resolvedRGB(EditorTheme.listMarkerColor, dark: dark) == resolvedRGB(expected, dark: dark), "\(dark ? "Dark" : "Light") appearance, \(tint)")
        }
    }

    @Test("A numbered list mark keeps the dim color: it is text, which needs more contrast than the accent gives on white")
    func numberedMarkKeepsTheDimColor() throws {
        let source = "1. item"
        let (storage, preview) = fixture(source)
        defer { withExtendedLifetime((storage, preview)) {} }
        let line = NSRange(location: 0, length: (source as NSString).length)
        let display = try #require(preview.textContentStorage(storage, textParagraphWith: line)?.attributedString)
        let color = try #require(display.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? EditorColor)
        #expect(components(color) == components(EditorTheme.dimColor))
    }

    @Test("Numbered lists, checklists, and quotes keep drawing as they did", arguments: ["1. item", "> quote", "- [ ] task"])
    func otherBlocksAreNotDrawnAsBullets(source: String) throws {
        let (storage, preview) = fixture(source)
        defer { withExtendedLifetime((storage, preview)) {} }
        let line = NSRange(location: 0, length: (source as NSString).length)
        let display = try #require(preview.textContentStorage(storage, textParagraphWith: line)?.attributedString)
        #expect(!display.string.contains("\u{2022}"))
    }

    @Test("Glow is visible in both appearances and never with Increase Contrast, for the editor and the settings preview alike")
    func glowVisibilityRule() {
        #expect(EditorTheme.glowVisible(isDark: true, increaseContrast: false))
        #expect(EditorTheme.glowVisible(isDark: false, increaseContrast: false))
        #expect(!EditorTheme.glowVisible(isDark: true, increaseContrast: true))
        #expect(!EditorTheme.glowVisible(isDark: false, increaseContrast: true))
    }

    @Test("Synthwave glows every highlighted token except comments without changing source text")
    func synthwaveGlowIsDisplayOnly() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        for themeID in ["synthwave", "standard"] {
            var settings = original
            settings.codeThemeID = themeID
            AppearanceModel.shared.settings = settings
            #expect(EditorTheme.glow(for: .keyword, increaseContrast: true) == nil)
            #expect(EditorTheme.glow(for: .string, increaseContrast: true) == nil)
            let paragraph = NSMutableAttributedString(string: "let name = \"Neon\" // Comment\nrender(Color, 42)")
            let originalText = paragraph.string
            let source = originalText as NSString
            let tokens = [
                SyntaxToken(scope: .keyword, range: source.range(of: "let")),
                SyntaxToken(scope: .string, range: source.range(of: "\"Neon\"")),
                SyntaxToken(scope: .comment, range: source.range(of: "// Comment")),
                SyntaxToken(scope: .function, range: source.range(of: "render")),
                SyntaxToken(scope: .type, range: source.range(of: "Color")),
                SyntaxToken(scope: .number, range: source.range(of: "42")),
            ]
            CodeBlockElement.applySyntaxColors(to: paragraph,
                                              range: NSRange(location: 0, length: paragraph.length),
                                              tokens: tokens)
            #expect(paragraph.string == originalText)
            for token in tokens {
                let shadow = paragraph.attribute(.shadow, at: token.range.location, effectiveRange: nil) as? NSShadow
                if themeID == "synthwave" && token.scope != .comment {
                    let glow = try #require(shadow)
                    #expect(glow.shadowOffset == .zero)
                    #expect(glow.shadowBlurRadius > 0 && glow.shadowBlurRadius <= 4)
                    #if canImport(UIKit)
                    let color = try #require(glow.shadowColor as? EditorColor)
                    #expect(color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor.alpha == 0.25)
                    #expect(color.resolvedColor(with: UITraitCollection { traits in
                        traits.userInterfaceStyle = .dark
                        traits.accessibilityContrast = .high
                    }).cgColor.alpha == 0)
                    #else
                    let color = try #require(glow.shadowColor)
                    NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                        #expect(color.alphaComponent == 0.25)
                    }
                    NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
                        #expect(color.alphaComponent > 0)
                    }
                    #endif
                } else {
                    #expect(shadow == nil)
                }
            }
        }
    }

    @Test(arguments: ["# Heading", "> quote", "**bold** and `code`", "[link](https://example.com)", "- item", "---", "Title\n=====", "```python\nprint(1)\n```", "~~~swift\nlet x = 1\n~~~", "```\n", "> first\n> "])
    func visibleSyntaxUsesNativeEditing(source: String) throws {
        let (content, preview) = fixture(source)
        defer { withExtendedLifetime(preview) {} }
        let text = source as NSString
        var location = 0
        while location < text.length {
            let range = text.lineRange(for: NSRange(location: location, length: 0))
            let styled = preview.textContentStorage(content, textParagraphWith: range)?.attributedString
            // The display paragraph matches the source except that a bullet mark is drawn as a bullet (same length).
            let shown = (styled?.string ?? text.substring(with: range)).replacingOccurrences(of: "\u{2022}", with: "-")
            #expect(shown == text.substring(with: range))
            location = NSMaxRange(range)
        }
        for offset in 0...text.length {
            let caret = NSRange(location: offset, length: 0)
            #expect(preview.selectionForPreview(caret) == caret)
            #expect(preview.adjustedSelection(to: caret) == nil)
            #expect(preview.redirectedInsert("x", at: caret) == nil)
            #expect(preview.redirectedInsert("\n", at: caret) == nil)
            if case .normal = preview.backspace(at: offset) {} else { Issue.record("Backspace should use native editing") }
            if case .normal = preview.deleteForward(at: offset) {} else { Issue.record("Delete should use native editing") }
            preview.selectionChanged(to: caret)
        }
    }

    @Test(arguments: [MarkdownCommand.bold, .italic, .strikethrough, .inlineCode])
    func typingStaysInsideInlineFormatting(command: MarkdownCommand) throws {
        let edit = MarkdownEditing.edit(command, in: "", selection: NSRange(location: 0, length: 0))
        let (content, preview) = fixture(edit.replacement)
        let storage = try #require(content.textStorage)
        var caret = edit.selection
        preview.selectionChanged(to: caret)
        for character in "Hello 😀 world" {
            let inserted = String(character)
            storage.replaceCharacters(in: caret, with: inserted)
            caret.location += inserted.utf16.count
            caret = preview.adjustedSelection(to: caret) ?? caret
            preview.selectionChanged(to: caret)
            // Layout can report the same selection again without a new edit.
            #expect(preview.adjustedSelection(to: caret) == nil)
        }
        let span = try #require(InlineScanner.spans(in: storage.string).first)
        #expect((storage.string as NSString).substring(with: span.content) == "Hello 😀 world")
        #expect(caret.location == NSMaxRange(span.content))
        let right = preview.adjustedSelection(to: NSRange(location: caret.location + 1, length: 0))
        #expect(right == nil)
    }

    @Test(arguments: ["**bold**", "*italic*", "~~removed~~", "`code`", "[label](https://example.com)", "**bold *nested***"])
    func inlineSyntaxAppearsOnlyWhileEditing(value: String) throws {
        let source = "Before " + value + " after"
        let (content, preview) = fixture(source)
        let spans = InlineScanner.spans(in: source)
        let span = try #require(spans.first)
        let marker = try #require(span.markers.first)
        func markerFont() throws -> EditorFont {
            let paragraph = try #require(preview.textContentStorage(content, textParagraphWith: NSRange(location: 0, length: source.utf16.count))?.attributedString)
            #expect(paragraph.string == source)
            return try #require(paragraph.attribute(.font, at: marker.location, effectiveRange: nil) as? EditorFont)
        }
        #expect(try markerFont().pointSize < 1)
        preview.selectionChanged(to: NSRange(location: span.content.location + 1, length: 0))
        #expect(try markerFont().pointSize > 1)
        preview.selectionChanged(to: NSRange(location: source.utf16.count, length: 0))
        #expect(try markerFont().pointSize < 1)
        preview.selectionChanged(to: NSRange(location: 0, length: source.utf16.count))
        #expect(try markerFont().pointSize > 1)
        #expect(content.textStorage?.string == source)
    }

    @Test func editingOneInlineSpanKeepsItsNeighborQuiet() throws {
        let source = "**first** and **second**"
        let (content, preview) = fixture(source)
        preview.selectionChanged(to: NSRange(location: 4, length: 0))
        let paragraph = try #require(preview.textContentStorage(content, textParagraphWith: NSRange(location: 0, length: source.utf16.count))?.attributedString)
        let spans = InlineScanner.spans(in: source)
        let first = try #require(paragraph.attribute(.font, at: spans[0].markers[0].location, effectiveRange: nil) as? EditorFont)
        let second = try #require(paragraph.attribute(.font, at: spans[1].markers[0].location, effectiveRange: nil) as? EditorFont)
        #expect(first.pointSize > 1)
        #expect(second.pointSize < 1)
    }

    private func fixture(_ source: String) -> (NSTextContentStorage, LivePreviewController) {
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        storage.addTextLayoutManager(manager)
        manager.textContainer = NSTextContainer(size: CGSize(width: 400, height: 1000))
        storage.textStorage?.setAttributedString(NSAttributedString(string: source))
        let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
        preview.reload()
        // The storage owns its layout manager, and the controller intentionally holds both weakly.
        return (storage, preview)
    }

    /// Backspace at the start of an attachment or a table never joins the line above into it. It is not a dead key either.
    @Test func backspaceAtTheStartOfAnAttachmentOrTableMovesOrRemovesTheLineAbove() throws {
        let image = "![Beach](attachment://\(UUID().uuidString))"
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        func edit(_ source: String, at caret: Int) throws -> TextEdit {
            let (_, preview) = fixture(source)
            defer { withExtendedLifetime(preview) {} }
            guard case .edit(let edit) = preview.backspace(at: caret) else {
                Issue.record("Backspace at \(caret) in \(source.debugDescription) must act"); return TextEdit(range: NSRange(location: 0, length: 0), replacement: "?", selection: NSRange(location: 0, length: 0))
            }
            return edit
        }
        for (name, block) in [("attachment", image), ("table", table)] {
            // Text above: the caret steps to its end and nothing is joined.
            let text = "Intro\n" + block + "\n"
            let step = try edit(text, at: 6)
            #expect(step.range.length == 0 && step.replacement.isEmpty, "\(name): text above is not joined")
            #expect(step.selection == NSRange(location: 5, length: 0), "\(name): caret moves to the end of the text")
            // An empty line above is removed.
            let blank = "Intro\n\n" + block + "\n"
            let removal = try edit(blank, at: 7)
            #expect(removal.range == NSRange(location: 6, length: 1) && removal.replacement.isEmpty, "\(name): empty line is removed")
            #expect(removal.selection == NSRange(location: 6, length: 0))
        }
        // At the very start of the note there is nothing to delete.
        for block in [image, table] {
            let (_, preview) = fixture(block + "\n")
            defer { withExtendedLifetime(preview) {} }
            guard case .ignore = preview.backspace(at: 0) else { Issue.record("Backspace at the start of the note does nothing"); continue }
        }
        // The empty line between two tables is kept, or they would merge into one.
        let two = table + "\n\n" + table
        let secondStart = (table as NSString).length + 2
        let keep = try edit(two, at: secondStart)
        #expect(keep.range.length == 0 && keep.replacement.isEmpty)
        #expect(keep.selection == NSRange(location: (table as NSString).length + 1, length: 0))
    }

    private func components(_ color: EditorColor) -> [CGFloat] {
        #if canImport(UIKit)
        return color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor.components ?? []
        #else
        var result: [CGFloat] = []
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            result = color.usingColorSpace(.deviceRGB)?.cgColor.components ?? []
        }
        return result
        #endif
    }

    @Test func editingTheFenceLanguageRefreshesHighlighting() throws {
        let (content, preview) = fixture("```unknown\nlet answer = 42\n```")
        let storage = try #require(content.textStorage)
        storage.replaceCharacters(in: NSRange(location: 3, length: 7), with: "swift")
        let block = try #require(preview.blocks.first)
        #expect(block.language == "swift")
        let fence = try #require(preview.textContentStorage(content, textParagraphWith: block.open)?.attributedString)
        #expect(fence.string == "```swift\n")
        let markerColor = try #require(fence.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? EditorColor)
        let languageColor = try #require(fence.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? EditorColor)
        #expect(components(markerColor) == components(EditorTheme.dimColor))
        #expect(components(languageColor) == components(EditorTheme.codeTextColor))
        #expect(preview.syntaxTokens(for: block).contains { $0.scope == .keyword })
    }

    @Test func checkboxesRemainControlsWithEditableInlineSyntax() throws {
        let source = "- [ ] **Task**"
        let (content, preview) = fixture(source)
        let paragraph = try #require(preview.textContentStorage(content, textParagraphWith: NSRange(location: 0, length: source.utf16.count))?.attributedString)
        #expect(paragraph.attribute(LivePreviewController.checklistKey, at: 0, effectiveRange: nil) != nil)
        #expect(paragraph.string.hasSuffix("**Task**"))
        let caret = NSRange(location: 7, length: 0)
        #expect(preview.adjustedSelection(to: caret) == nil)
        #expect(content.textStorage?.string == source)
    }

    @Test func codeKeepsItsSyntaxColorsInTheDisplayParagraph() throws {
        let source = "😀 title\n\n```swift\nimport Foundation\nlet answer = 42\n```\n"
        let (storage, preview) = fixture(source)
        let text = source as NSString
        for (word, scope) in [("import", SyntaxScope.keyword), ("Foundation", .type), ("42", .number)] {
            let token = text.range(of: word)
            let line = text.lineRange(for: token)
            let paragraph = try #require(preview.textContentStorage(storage, textParagraphWith: line)?.attributedString)
            let color = try #require(paragraph.attribute(.foregroundColor, at: token.location - line.location, effectiveRange: nil) as? EditorColor)
            #expect(components(color) == components(EditorTheme.color(for: scope)))
        }
        #expect(storage.textStorage?.string == source)
    }

    @Test func editingBeforeAndInsideCodeRefreshesHighlighting() throws {
        let source = "Title\n```swift\nlet answer = 42\n```\n"
        let (storage, preview) = fixture(source)
        let backing = try #require(storage.textStorage)
        let original = try #require(preview.blocks.first)
        #expect(!preview.syntaxTokens(for: original).isEmpty)
        backing.replaceCharacters(in: NSRange(location: 0, length: 0), with: "😀\n")
        let shifted = try #require(preview.blocks.first)
        let tokens = preview.syntaxTokens(for: shifted)
        #expect(tokens.contains { $0.scope == .keyword && (backing.string as NSString).substring(with: $0.range) == "let" })
        let number = (backing.string as NSString).range(of: "42")
        backing.replaceCharacters(in: number, with: "true")
        let updated = try #require(preview.blocks.first)
        #expect(preview.syntaxTokens(for: updated).contains { $0.scope == .constant && (backing.string as NSString).substring(with: $0.range) == "true" })
    }

    @Test func everyFormattingCommandIsDiscoverable() {
        let commands = EditorCommandCatalog.all.compactMap { item -> MarkdownCommand? in
            if case .command(let command) = item { command } else { nil }
        }
        #expect(Set(commands) == Set(MarkdownCommand.allCases))
        #expect(commands.count == Set(commands).count, "A command is offered once, not twice")
    }

    @Test("The toolbar and the keyboard bar offer the same controls in the same order: the catalog's, with the rest behind More")
    func formattingSurfacesShareOneList() {
        #expect(EditorCommandCatalog.all == EditorCommandCatalog.primary + EditorCommandCatalog.more.map(EditorCommandCatalog.Item.command))
        #expect(EditorCommandCatalog.all.filter { $0 == .attach }.count == 1, "Attach is one control, in the first group")
        #expect(EditorCommandCatalog.primary.contains(.attach))
        #expect(EditorCommandCatalog.primary.prefix(3) == [.command(.heading), .command(.bold), .command(.italic)],
                "The most used come first, because the last are folded away or scrolled out of sight")
        let primaryCommands = Set(EditorCommandCatalog.primary)
        #expect(EditorCommandCatalog.more.allSatisfy { !primaryCommands.contains(.command($0)) }, "More holds only what the first group does not")
    }

    @Test func tableFocusCannotEditAnOldDocumentSelection() {
        let commands = EditorCommands()
        var performed = false
        var inserted = false
        commands.handler = { _ in performed = true }
        commands.insert = { _ in
            inserted = true
            return true
        }
        commands.isEditingTableCell = true
        commands.perform(.bold)
        commands.insertBlock("wrong target")
        commands.attach(from: .file)
        #expect(!performed && !inserted)
        #expect(commands.attachmentRequest == nil)
        commands.isEditingTableCell = false
        commands.perform(.bold)
        #expect(performed)
    }

    @Test(arguments: ["```\n\n```\n", "```swift\nlet value = 1\n```\n", "```swift\n", "Before\n```\n\n```\nAfter"])
    func codeUsesNativeLineGeometry(source: String) throws {
        let (storage, preview) = fixture(source)
        let manager = try #require(storage.textLayoutManagers.first)
        manager.ensureLayout(for: storage.documentRange)
        var count = 0
        manager.enumerateTextLayoutFragments(from: storage.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard let code = fragment as? CodeBlockFragment else { return true }
            count += 1
            for line in fragment.textLineFragments where line.characterRange.length > 0 {
                #expect(line.typographicBounds.minY >= 0)
                #expect(line.typographicBounds.maxY <= code.layoutFragmentFrame.height)
            }
            return true
        }
        #expect(count > 0)
        #expect(storage.textStorage?.string == source)
        // Retain the display delegate until layout has finished.
        #expect(!preview.blocks.isEmpty)
    }

    @Test func visibleCodeFencePreservesFontMetricsAndSourceOffsets() throws {
        let source = "```swift\nlet value = 1\n```"
        let (storage, preview) = fixture(source)
        let block = try #require(preview.blocks.first)
        let paragraph = try #require(preview.textContentStorage(storage, textParagraphWith: block.open)?.attributedString)
        #expect(paragraph.length == block.open.length)
        #expect((paragraph.string as NSString).substring(with: NSRange(location: 0, length: 3)) == "```")
        let font = try #require(paragraph.attribute(.font, at: 0, effectiveRange: nil) as? EditorFont)
        #expect(font.pointSize > 1)
        #expect(storage.textStorage?.string == source)
    }

    @Test(arguments: [
        ("- [ ] task continuation", "continuation"),
        ("- [x] done continuation", "continuation"),
        ("- item continuation", "continuation"),
        ("> quote continuation", "continuation"),
    ])
    func continuationParagraphPastBlockMarkerStylesSafely(source: String, tail: String) throws {
        let (storage, preview) = fixture(source)
        defer { withExtendedLifetime(preview) {} }
        let tailRange = (source as NSString).range(of: tail)
        let styled = preview.textContentStorage(storage, textParagraphWith: tailRange)?.attributedString
        #expect(styled?.string == tail)
    }

    @Test func attachmentTempURLSanitizesPathTraversal() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "")
        let attachment = try AttachmentStore(context: store.mainContext).add(
            data: Data("hello".utf8),
            fileName: "../../outside.txt",
            typeIdentifier: "public.plain-text",
            to: note
        )
        let url = try #require(AttachmentFiles.temporaryURL(for: attachment))
        let expectedDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(attachment.id.uuidString, isDirectory: true)
            .standardizedFileURL
        #expect(url.standardizedFileURL.deletingLastPathComponent() == expectedDirectory)
        #expect(url.lastPathComponent == "outside.txt")
    }

    @Test func conflictingIncomingEditPreservesConflictCopy() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let library = Library(context: context)
        let folder = try library.createFolder(named: "Work")
        let note = library.createNote(body: "Original", in: folder)
        try context.save()

        var editorText = ""
        let session = EditorSession(note: note, commands: nil, rendersMarkdown: false)
        session.attach(
            host: .init(
                text: { editorText },
                setText: { editorText = $0 },
                selection: { NSRange(location: 0, length: 0) },
                isComposing: { false },
                applyEdit: { _ in true },
                undoManager: { nil },
                applyFont: {},
                applyBodyStyle: {},
                setEditable: { _ in },
                focus: {}
            ),
            textLayoutManager: nil
        )
        // Simulate unsaved local typing + simultaneous external change (iCloud / Siri).
        editorText = "Local typing"
        let incomingAttachment = try AttachmentStore(context: context).add(
            data: Data([1, 2, 3]), fileName: "Incoming.pdf", typeIdentifier: "com.adobe.pdf", to: note
        )
        note.setBody("Incoming from iCloud\n" + AttachmentStore.markdown(for: incomingAttachment))
        session.update(note: note)
        session.detach()

        let notes = try context.fetch(FetchDescriptor<Note>())
        #expect(notes.count == 2)
        #expect(notes.contains { $0.id == note.id && $0.body == "Local typing" })
        let recovery = try #require(notes.first { $0.id != note.id })
        #expect(recovery.body.hasPrefix("Incoming from iCloud\n"))
        #expect(recovery.folder?.id == folder.id)
        let recoveredAttachment = try #require(recovery.attachments?.first)
        #expect(recoveredAttachment.id != incomingAttachment.id)
        #expect(recoveredAttachment.data == Data([1, 2, 3]))
        #expect(AttachmentLine.references(in: recovery.body) == [recoveredAttachment.id])
    }

    /// Regression test for empty-note Header and Bold inserting unstyled 12pt black `#` or `**`.
    @Test func emptyNoteHeaderAndBoldRenderWithThemeFontAndDimColor() throws {
        // Heading on an empty note (`# `) with unattributed raw storage must style at heading font + dimColor.
        let headingEdit = MarkdownEditing.edit(.heading, in: "", selection: NSRange(location: 0, length: 0))
        let (headingStorage, headingPreview) = fixture(headingEdit.replacement)
        defer { withExtendedLifetime(headingPreview) {} }
        headingPreview.didProgrammaticallyChangeSelection(to: headingEdit.selection)
        let headingParagraph = try #require(
            headingPreview.textContentStorage(headingStorage, textParagraphWith: NSRange(location: 0, length: headingEdit.replacement.utf16.count))?.attributedString
        )
        let headingFont = try #require(headingParagraph.attribute(.font, at: 0, effectiveRange: nil) as? EditorFont)
        let headingColor = try #require(headingParagraph.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? EditorColor)
        #expect(headingFont.pointSize == EditorTheme.headingFont(level: 1).pointSize)
        #expect(components(headingColor) == components(EditorTheme.dimColor))
        #expect(headingPreview.activeFormattingCommands().contains(.heading))

        // Bold on an empty note (`****`, caret at 2) with unattributed raw storage must style at prose font + dimColor.
        let boldEdit = MarkdownEditing.edit(.bold, in: "", selection: NSRange(location: 0, length: 0))
        let (boldStorage, boldPreview) = fixture(boldEdit.replacement)
        defer { withExtendedLifetime(boldPreview) {} }
        boldPreview.didProgrammaticallyChangeSelection(to: boldEdit.selection)
        let boldParagraph = try #require(
            boldPreview.textContentStorage(boldStorage, textParagraphWith: NSRange(location: 0, length: boldEdit.replacement.utf16.count))?.attributedString
        )
        let boldFont = try #require(boldParagraph.attribute(.font, at: 0, effectiveRange: nil) as? EditorFont)
        let boldColor = try #require(boldParagraph.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? EditorColor)
        #expect(boldFont.pointSize == EditorTheme.proseFont.pointSize)
        #expect(components(boldColor) == components(EditorTheme.dimColor))
        #expect(boldPreview.activeFormattingCommands().contains(.bold))

        // Moving caret outside `****` returns it to base prose color (never raw default black).
        boldPreview.selectionChanged(to: NSRange(location: boldEdit.replacement.utf16.count, length: 0))
        let plainParagraph = try #require(
            boldPreview.textContentStorage(boldStorage, textParagraphWith: NSRange(location: 0, length: boldEdit.replacement.utf16.count))?.attributedString
        )
        let plainFont = try #require(plainParagraph.attribute(.font, at: 0, effectiveRange: nil) as? EditorFont)
        let plainColor = try #require(plainParagraph.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? EditorColor)
        #expect(plainFont.pointSize == EditorTheme.proseFont.pointSize)
        #expect(components(plainColor) == components(EditorTheme.baseColor))
        #expect(!boldPreview.activeFormattingCommands().contains(.bold))
    }

    @Test func trashedNoteSessionIsReadOnlyUntilRestored() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let library = Library(context: context)
        let note = library.createNote(body: "Original")
        library.trash(note)
        try context.save()

        var editorText = ""
        var editableStates: [Bool] = []
        let commands = EditorCommands()
        let session = EditorSession(note: note, commands: commands, rendersMarkdown: false)
        session.attach(
            host: .init(
                text: { editorText },
                setText: { editorText = $0 },
                selection: { NSRange(location: 0, length: 0) },
                isComposing: { false },
                applyEdit: { edit in
                    editorText = (editorText as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
                    return true
                },
                undoManager: { nil },
                applyFont: {},
                applyBodyStyle: {},
                setEditable: { editableStates.append($0) },
                focus: {}
            ),
            textLayoutManager: nil
        )
        #expect(!session.isEditable)
        #expect(commands.isReadOnly)
        #expect(editableStates.last == false)
        #expect(!session.perform(.bold))
        #expect(editorText == "Original")

        library.restore(note)
        session.update(note: note)
        #expect(session.isEditable)
        #expect(!commands.isReadOnly)
        #expect(editableStates.last == true)
        #expect(session.perform(.heading))
        #expect(editorText == "# Original")
        session.detach()
    }

    @Test func unreadableNoteSessionCannotOverwriteUpgradedBodyOnDetach() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let context = store.mainContext
        let library = Library(context: context)
        let note = library.createNote(body: "Original")
        try context.save()

        var editorText = ""
        var editableStates: [Bool] = []
        let commands = EditorCommands()
        let session = EditorSession(note: note, commands: commands, rendersMarkdown: false)
        session.attach(
            host: .init(
                text: { editorText },
                setText: { editorText = $0 },
                selection: { NSRange(location: 0, length: 0) },
                isComposing: { false },
                applyEdit: { edit in
                    editorText = (editorText as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
                    return true
                },
                undoManager: { nil },
                applyFont: {},
                applyBodyStyle: {},
                setEditable: { editableStates.append($0) },
                focus: {}
            ),
            textLayoutManager: nil
        )

        // Simulate unsaved local text followed by a synced update from a newer app version.
        editorText = "Local stale edit"
        note.setBody("Upgraded format")
        note.minimumReaderVersion = NoteFormat.supportedReaderVersion + 1
        session.update(note: note)

        #expect(!session.isEditable)
        #expect(commands.isReadOnly)
        #expect(editableStates.last == false)
        #expect(!session.perform(.bold))
        #expect(editorText == "Local stale edit")

        session.detach()
        #expect(note.body == "Upgraded format")
        let allNotes = try context.fetch(FetchDescriptor<Note>())
        #expect(allNotes.count == 1)
    }

    @Test func deleteForwardAboveTableStepsToTableBoundaryInsteadOfDeleting() throws {
        let source = "Intro\n| A | B |\n| --- | --- |\n| 1 | 2 |"
        let (_, preview) = fixture(source)
        defer { withExtendedLifetime(preview) {} }
        guard case .edit(let edit) = preview.deleteForward(at: 5) else {
            Issue.record("Forward delete at end of line above table should step to table start")
            return
        }
        #expect(edit.range.length == 0)
        #expect(edit.replacement.isEmpty)
        #expect(edit.selection == NSRange(location: 6, length: 0))
    }

    @Test func replaceTableClampsOverlappingSelectionSafely() throws {
        let source = "| Long Header A | Long Header B |\n| --- | --- |\n| Value 1 | Value 2 |\nAfter"
        let (_, preview) = fixture(source)
        defer { withExtendedLifetime(preview) {} }
        var applied: TextEdit?
        preview.applyTableEdit = { applied = $0 }
        // Place caret inside the table range before shrinking the table.
        preview.didProgrammaticallyChangeSelection(to: NSRange(location: 40, length: 0))
        let smaller = MarkdownTable(header: ["A"], alignments: [.none], rows: [["1"]])
        preview.replaceTable(at: 0, with: smaller)
        let edit = try #require(applied)
        let resultLength = (source as NSString).length - edit.range.length + (edit.replacement as NSString).length
        #expect(NSMaxRange(edit.selection) <= resultLength)
        #expect(edit.selection.length == 0)
    }

    @Test("Tables align with the leading text margin and expose leading and trailing boundary hits")
    func tablesAlignWithTheLeadingTextMarginAndExposeBothBoundaryHitZones() throws {
        let source = "Before\n| A | B |\n| --- | --- |\n| 1 | 2 |\nAfter"
        let (content, preview) = fixture(source)
        defer { withExtendedLifetime(preview) {} }
        let manager = try #require(content.textLayoutManagers.first)
        manager.ensureLayout(for: content.documentRange)
        let padding = try #require(manager.textContainer?.lineFragmentPadding)
        let proseFragment = try #require(manager.textLayoutFragment(for: content.documentRange.location))
        let proseLineMinX = proseFragment.layoutFragmentFrame.minX + (proseFragment.textLineFragments.first?.typographicBounds.minX ?? padding)
        let grid = try #require(preview.gridTables(forcingLayout: true).first)
        #expect(grid.frame.minX == padding)
        #expect(grid.frame.minX == proseLineMinX)

        let tableStart = (source as NSString).range(of: "| A | B |").location
        let firstLineEnd = (source as NSString).range(of: "\n", range: NSRange(location: tableStart, length: source.utf16.count - tableStart)).location
        let midY = grid.frame.midY
        let leadingHit = preview.tableBoundary(at: CGPoint(x: grid.frame.minX - 4, y: midY))
        #expect(leadingHit == NSRange(location: tableStart, length: 0))

        let trailingHit = preview.tableBoundary(at: CGPoint(x: grid.frame.maxX + 4, y: midY))
        #expect(trailingHit == NSRange(location: firstLineEnd, length: 0))
    }

    @Test("Inline code uses the active code font, code theme keyword color, and inline-code marker")
    func inlineCodeUsesCodeFontAndCodeThemeColorAndMarker() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }

        let source = "Before `let x = 1` after"
        let codeRange = (source as NSString).range(of: "let x = 1")
        for theme in CodeTheme.builtIn {
            var next = original
            next.codeThemeID = theme.id
            AppearanceModel.shared.settings = next

            let (content, preview) = fixture(source)
            defer { withExtendedLifetime(preview) {} }
            let paragraph = try #require(
                preview.textContentStorage(content, textParagraphWith: NSRange(location: 0, length: source.utf16.count))?.attributedString
            )
            let font = try #require(paragraph.attribute(.font, at: codeRange.location, effectiveRange: nil) as? EditorFont)
            let foreground = try #require(paragraph.attribute(.foregroundColor, at: codeRange.location, effectiveRange: nil) as? EditorColor)
            let background = paragraph.attribute(.backgroundColor, at: codeRange.location, effectiveRange: nil)
            let marker = paragraph.attribute(LivePreviewController.inlineCodeKey, at: codeRange.location, effectiveRange: nil)

            #expect(font.fontName == EditorTheme.inlineCodeFont(matching: EditorTheme.proseFont).fontName)
            #expect(abs(font.pointSize - EditorTheme.inlineCodeFont(matching: EditorTheme.proseFont).pointSize) < 0.01)
            #expect(components(foreground) == components(EditorTheme.inlineCodeColor))
            #expect(components(foreground) == components(EditorTheme.color(for: .keyword)))
            #expect(background == nil)
            #expect(marker != nil)
        }
    }

    @Test("Inline code draws a rounded padded pill in the active code theme background in prose, headings, and checklists")
    func inlineCodeDrawsRoundedCodeThemePillBehindText() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }

        for theme in CodeTheme.builtIn {
            var next = original
            next.codeThemeID = theme.id
            next.lineHeight = 2.0
            AppearanceModel.shared.settings = next

            let cases: [(name: String, source: String, expectChecklist: Bool)] = [
                ("prose", "First `code`\nSecond line", false),
                ("inline", "Before `code` after", false),
                ("heading", "# Heading `code`", false),
                ("checklist", "- [ ] Task `code`", true),
            ]

            for item in cases {
                let (storage, preview) = fixture(item.source)
                defer { withExtendedLifetime(preview) {} }
                let manager = try #require(storage.textLayoutManagers.first)
                manager.ensureLayout(for: storage.documentRange)

                let firstFragment = try #require(manager.textLayoutFragment(for: storage.documentRange.location))
                if item.expectChecklist {
                    #expect(firstFragment is ChecklistFragment, "\(theme.id) \(item.name)")
                } else {
                    #expect(firstFragment is InlineCodeFragment, "\(theme.id) \(item.name)")
                }

                let pills = InlineCodeFragment.pillBounds(in: firstFragment)
                let pill = try #require(pills.first, "\(theme.id) \(item.name) missing pill")
                #expect(pill.width > 0 && pill.height > 0)

                let containerWidth = try #require(manager.textContainer?.size.width)
                let surface = firstFragment.renderingSurfaceBounds
                #expect(surface.minX <= pill.minX + 0.001, "\(theme.id) \(item.name) surface leading")
                #expect(surface.maxX >= pill.maxX - 0.001, "\(theme.id) \(item.name) surface trailing")

                let localPill = pill.offsetBy(dx: firstFragment.layoutFragmentFrame.minX,
                                              dy: firstFragment.layoutFragmentFrame.minY)
                for dark in [false, true] {
                    let snapshot = try renderFragments(
                        [firstFragment],
                        width: Int(ceil(containerWidth)),
                        height: Int(ceil(firstFragment.layoutFragmentFrame.maxY)) + 16,
                        dark: dark
                    )
                    let pillColor = resolvedRGB(EditorTheme.codeBackground, dark: dark)
                    let editorColor = resolvedRGB(EditorTheme.editorBackground, dark: dark)
                    #expect(pillColor != editorColor)

                    let midY = Int(round(localPill.midY))
                    let leadingPadX = Int(floor(localPill.minX)) + 1
                    let trailingPadX = Int(ceil(localPill.maxX)) - 2
                    expectPixel(snapshot.pixel(x: leadingPadX, y: midY), matches: pillColor, "\(theme.id) \(item.name) leading pill padding")
                    expectPixel(snapshot.pixel(x: trailingPadX, y: midY), matches: pillColor, "\(theme.id) \(item.name) trailing pill padding")

                    // Rounded top-left corner outside the 5pt radius stays editor background.
                    expectPixel(snapshot.pixel(x: Int(floor(localPill.minX)), y: Int(floor(localPill.minY))), matches: editorColor, "\(theme.id) \(item.name) rounded corner")
                    // Outside trailing edge stays editor background when no trailing word sits immediately adjacent.
                    if item.name != "inline" {
                        expectPixel(snapshot.pixel(x: Int(ceil(localPill.maxX)) + 2, y: midY), matches: editorColor, "\(theme.id) \(item.name) outside trailing")
                    }
                    // Extra lineHeight spacing below the pill stays editor background.
                    if item.name == "prose" {
                        expectPixel(snapshot.pixel(x: leadingPadX + 4, y: Int(ceil(localPill.maxY)) + 4), matches: editorColor, "\(theme.id) \(item.name) lineSpacing gap")
                    }
                }
            }
        }
    }

    @Test("Attachment trailing boundary places the caret after the chip while tapping the chip hits attachmentID")
    func attachmentBoundaryStillPlacesTrailingCaretWithoutSelection() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "")
        let attachment = try AttachmentStore(context: store.mainContext).add(
            data: Data("hello".utf8),
            fileName: "doc.txt",
            typeIdentifier: "public.plain-text",
            to: note
        )
        let markdown = AttachmentStore.markdown(for: attachment)
        let source = markdown + "\nAfter"
        let (content, preview) = fixture(source)
        preview.attachmentProvider = { id in
            guard id == attachment.id else { return nil }
            return AttachmentDisplay(id: id, isImage: false, fileName: "doc.txt", byteCount: 5, pixelSize: .zero, image: nil, hasData: true)
        }
        defer { withExtendedLifetime(preview) {} }

        let manager = try #require(content.textLayoutManagers.first)
        manager.ensureLayout(for: content.documentRange)
        let fragment = try #require(manager.textLayoutFragment(for: content.documentRange.location) as? AttachmentFragment)
        let rect = fragment.attachmentBounds
        #expect(rect.width > 0 && rect.height > 0)

        #expect(preview.attachmentID(at: CGPoint(x: rect.midX, y: rect.midY)) == attachment.id)
        let trailingCaret = preview.elementBoundary(at: CGPoint(x: rect.maxX + 4, y: rect.midY))
        #expect(trailingCaret == NSRange(location: (markdown as NSString).length, length: 0))
    }

    @Test("Inserting an attachment block unmarks active composition and honors read-only or table cell focus")
    func insertBlockUnmarksCompositionAndHonorsGuards() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "Hello")
        try store.mainContext.save()

        let commands = EditorCommands()
        let session = EditorSession(note: note, commands: commands, rendersMarkdown: false)
        var editorText = "Hello"
        var selection = NSRange(location: 5, length: 0)
        var composing = true
        var unmarked = false

        session.attach(
            host: .init(
                text: { editorText },
                setText: { editorText = $0 },
                selection: { selection },
                isComposing: { composing },
                unmarkText: {
                    unmarked = true
                    composing = false
                },
                applyEdit: { edit in
                    editorText = (editorText as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
                    selection = edit.selection
                    return true
                },
                undoManager: { nil },
                applyFont: {},
                applyBodyStyle: {},
                setEditable: { _ in },
                focus: {}
            ),
            textLayoutManager: nil
        )
        commands.insert = { session.insertBlock($0) }

        let block = "[Doc.pdf](attachment://11111111-1111-1111-1111-111111111111)"
        #expect(commands.insertBlock(block) == true)
        #expect(unmarked == true)
        #expect(editorText.contains(block))

        commands.isEditingTableCell = true
        #expect(commands.insertBlock("[Blocked.pdf](attachment://22222222-2222-2222-2222-222222222222)") == false)
        commands.isEditingTableCell = false

        commands.isReadOnly = true
        #expect(commands.insertBlock("[ReadOnly.pdf](attachment://33333333-3333-3333-3333-333333333333)") == false)
    }

    @Test("Adding multiple image attachments sequentially while unfocused attaches all of them in order")
    func addingMultipleImagesSequentiallyAttachesAllInOrder() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "Intro\n")
        try store.mainContext.save()

        @MainActor
        final class Box {
            var commands: EditorCommands?
        }
        let box = Box()

        struct Harness: View {
            let note: Note
            let box: Box
            @State private var commands = EditorCommands()

            var body: some View {
                EditorViewport {
                    NoteEditor(note: note, commands: commands)
                }
                .attachmentPickers(for: note, commands: commands)
                .onAppear { box.commands = commands }
            }
        }

        #if canImport(UIKit)
        let host = UIHostingController(rootView: Harness(note: note, box: box).modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        for _ in 0..<8 where box.commands?.insert == nil {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        #else
        let host = NSHostingView(rootView: Harness(note: note, box: box).modelContainer(store).frame(width: 520, height: 420))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<8 where box.commands?.insert == nil {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        #endif

        let commands = try #require(box.commands)
        #expect(commands.insert != nil)

        let cgContext = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let pngData = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(pngData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(cgContext.makeImage()), nil)
        CGImageDestinationFinalize(dest)
        let imageData = pngData as Data

        let files = [
            PastedFile(data: imageData, fileName: "Photo1.png", type: .png),
            PastedFile(data: imageData, fileName: "Photo2.png", type: .png),
            PastedFile(data: imageData, fileName: "Photo3.png", type: .png),
        ]
        commands.pasted(files)

        for _ in 0..<25 where (note.attachments ?? []).count < 3 {
            try await Task.sleep(for: .milliseconds(50))
        }

        let attachments = note.attachments ?? []
        #expect(attachments.count == 3)
        let first = try #require(attachments.first { $0.fileName == "Photo1.png" })
        let second = try #require(attachments.first { $0.fileName == "Photo2.png" })
        let third = try #require(attachments.first { $0.fileName == "Photo3.png" })
        let m1 = AttachmentStore.markdown(for: first)
        let m2 = AttachmentStore.markdown(for: second)
        let m3 = AttachmentStore.markdown(for: third)
        #expect(note.body.contains(m1))
        #expect(note.body.contains(m2))
        #expect(note.body.contains(m3))
        let r1 = try #require(note.body.range(of: m1))
        let r2 = try #require(note.body.range(of: m2))
        let r3 = try #require(note.body.range(of: m3))
        #expect(r1.lowerBound < r2.lowerBound)
        #expect(r2.lowerBound < r3.lowerBound)
    }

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

        for _ in 0..<8 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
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

        for _ in 0..<8 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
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

        try await Task.sleep(for: .milliseconds(80))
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
        try await Task.sleep(for: .milliseconds(80))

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

        for _ in 0..<12 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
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

        for _ in 0..<12 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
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

        // Wait for photo decode + initial overlays to settle.
        for _ in 0..<40 {
            manager.ensureLayout(for: storage.documentRange)
            let frags = snapshotFragments()
            let photoReady = frags.contains { ($0.attachmentBounds?.height ?? 0) > AttachmentFragment.chipHeight + 10 }
            if photoReady, tableHostFrame(in: textView) != nil, copyButtonHostFrame(in: textView) != nil {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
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

            try await Task.sleep(for: .milliseconds(80))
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

        for _ in 0..<10 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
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

        for _ in 0..<10 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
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

        for _ in 0..<120 {
            manager.ensureLayout(for: storage.documentRange)
            if snapshotRichState().attachmentWidths.count >= 3 { break }
            try await Task.sleep(for: .milliseconds(50))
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

            // Wait past the 150ms rich-width debounce to verify no async re-render invalidation or shift occurs.
            try await Task.sleep(for: .milliseconds(220))
            let settled = snapshotRichState()
            #expect(settled.ids == initial.ids)
            #expect(abs((settled.trailingMinY ?? 0) - (sync.trailingMinY ?? 0)) < 0.5)
        }
    }

    @Test("Appearance settings preview draws the active code theme card behind its code block")
    func appearancePreviewDrawsCodeThemeCardBackground() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }

        for theme in CodeTheme.builtIn {
            var next = original
            next.codeThemeID = theme.id
            AppearanceModel.shared.settings = next

            for dark in [false, true] {
                let snapshot = try renderAppearancePreview(revision: AppearanceModel.shared.revision, width: 340, dark: dark)
                let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: dark)
                let canvasColor = resolvedRGB(EditorTheme.editorBackground, dark: dark)
                #expect(cardColor != canvasColor)

                // At x = width - 14 (inside the flat top/bottom edges of the 10pt-rounded card and clear of short sample lines),
                // every row from topCardRow to bottomCardRow must have the active code theme card background.
                let edgeInsetX = snapshot.width - 14
                let cardRows = (0..<snapshot.height).filter { y in
                    let p = snapshot.pixel(x: edgeInsetX, y: y)
                    return max(abs(Int(p.0) - Int(cardColor.0)),
                               max(abs(Int(p.1) - Int(cardColor.1)),
                                   abs(Int(p.2) - Int(cardColor.2)))) <= 4
                }
                let topCardRow = try #require(cardRows.first, "\(theme.id) dark=\(dark) missing code theme card background in preview")
                let bottomCardRow = try #require(cardRows.last)
                let midCardRow = (topCardRow + bottomCardRow) / 2

                expectPixel(snapshot.pixel(x: 6, y: midCardRow), matches: cardColor, "\(theme.id) dark=\(dark) preview leading inset")
                expectPixel(snapshot.pixel(x: snapshot.width - 7, y: midCardRow), matches: cardColor, "\(theme.id) dark=\(dark) preview trailing inset")
                expectPixel(snapshot.pixel(x: edgeInsetX, y: max(0, topCardRow - 2)), matches: canvasColor, "\(theme.id) dark=\(dark) prose above card")
                expectPixel(snapshot.pixel(x: 0, y: topCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview top-left corner")
                expectPixel(snapshot.pixel(x: snapshot.width - 1, y: topCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview top-right corner")
                expectPixel(snapshot.pixel(x: 0, y: bottomCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview bottom-left corner")
                expectPixel(snapshot.pixel(x: snapshot.width - 1, y: bottomCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview bottom-right corner")
            }
        }
    }

    @Test("Selecting a code theme keeps the theme row dimensions unchanged")
    func themeSelectionKeepsRowDimensions() throws {
        for width: CGFloat in [280, 340, 400, 600] {
            var baseline: CGSize?
            for theme in CodeTheme.builtIn {
                let renderer = ImageRenderer(content: ThemePicker(selection: .constant(theme.id)).frame(width: width))
                renderer.proposedSize = ProposedViewSize(width: width, height: nil)
                let image = try #require(renderer.cgImage)
                let size = CGSize(width: image.width, height: image.height)
                if let baseline {
                    #expect(size == baseline, "Selecting \(theme.id) changes the row size at width \(String(describing: width))")
                } else {
                    baseline = size
                }
            }
        }
    }

    @Test("The Synthwave settings preview renders visible glow in both appearances")
    func synthwavePreviewShowsGlow() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.codeThemeID = "synthwave"
        AppearanceModel.shared.settings = settings
        for dark in [false, true] {
            let normal = try renderAppearancePreview(revision: AppearanceModel.shared.revision, width: 400, dark: dark)
            let increased = try renderAppearancePreview(revision: AppearanceModel.shared.revision, width: 400, dark: dark, glowEnabled: false)
            #expect(normal.width == increased.width && normal.height == increased.height)
            let changed = zip(normal.pixels, increased.pixels).filter { abs(Int($0) - Int($1)) > 4 }.count
            #expect(changed > 30)
        }
    }

    private func renderAppearancePreview(revision: Int, width: CGFloat, dark: Bool, glowEnabled: Bool = true) throws -> BitmapSnapshot {
        let view = AppearancePreview(revision: revision, glowEnabled: glowEnabled)
            .frame(width: width)
            .background(Color(EditorTheme.editorBackground))
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1

        var rendered: CGImage?
        #if canImport(UIKit)
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            rendered = renderer.cgImage
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            rendered = renderer.cgImage
        }
        #endif

        let cgImage = try #require(rendered)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        let context = try #require(CGContext(
            data: &pixels,
            width: cgImage.width,
            height: cgImage.height,
            bitsPerComponent: 8,
            bytesPerRow: cgImage.width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)
    }

    private struct BitmapSnapshot {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        func pixel(x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
            let cx = min(max(x, 0), width - 1)
            let cy = min(max(y, 0), height - 1)
            let offset = (cy * width + cx) * 4
            return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
        }
    }

    private func renderFragments(_ fragments: [NSTextLayoutFragment], width: Int, height: Int, dark: Bool) throws -> BitmapSnapshot {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        func drawAll() {
            context.setFillColor(EditorTheme.editorBackground.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for fragment in fragments {
                fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
            }
        }

        #if canImport(UIKit)
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            UIGraphicsPushContext(context)
            drawAll()
            UIGraphicsPopContext()
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            drawAll()
            NSGraphicsContext.restoreGraphicsState()
        }
        #endif
        return BitmapSnapshot(width: width, height: height, pixels: pixels)
    }

    private func resolvedRGB(_ color: EditorColor, dark: Bool) -> (UInt8, UInt8, UInt8) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var components: [CGFloat] = [0, 0, 0, 1]
        #if canImport(UIKit)
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        if let converted = resolved.cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
           let values = converted.components, values.count >= 3 {
            components = values
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            if let converted = color.cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
               let values = converted.components, values.count >= 3 {
                components = values
            }
        }
        #endif
        return (
            UInt8((min(max(components[0], 0), 1) * 255).rounded()),
            UInt8((min(max(components[1], 0), 1) * 255).rounded()),
            UInt8((min(max(components[2], 0), 1) * 255).rounded())
        )
    }

    private func expectPixel(_ actual: (UInt8, UInt8, UInt8), matches expected: (UInt8, UInt8, UInt8),
                             _ context: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let diff = max(abs(Int(actual.0) - Int(expected.0)),
                       max(abs(Int(actual.1) - Int(expected.1)),
                           abs(Int(actual.2) - Int(expected.2))))
        #expect(diff <= 4, "\(context): expected \(expected), got \(actual)", sourceLocation: sourceLocation)
    }

    #if canImport(UIKit)
    @Test("Appearance settings preview sits on the editor's background, and the Standard dark code card stands out from it")
    func appearanceSettingsPreviewSitsOnTheEditorBackgroundAndContrastsWithStandardDarkCard() async throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var next = original
        next.codeThemeID = CodeTheme.standard.id
        AppearanceModel.shared.settings = next

        for dark in [false, true] {
            let host = UIHostingController(rootView: NavigationStack {
                AppearanceSettingsView()
            })
            host.overrideUserInterfaceStyle = dark ? .dark : .light
            let presenter = UIViewController()
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = presenter
            window.isHidden = false
            defer {
                presenter.dismiss(animated: false)
                window.isHidden = true
                window.rootViewController = nil
            }

            presenter.present(host, animated: false)
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
            host.view.layoutIfNeeded()

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
            let context = try #require(CGContext(
                data: &pixels,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            let snapshot = BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)

            let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: dark)
            let cardX = snapshot.width - 50
            // The first unbroken run of card-colored rows is the Standard code card (in Dark Mode the cells of the sections
            // below have the same color, so only the first run counts; in Light Mode it starts at the top, as the card
            // matches the Form backdrop there, and still ends where the card ends).
            let matching = (0..<snapshot.height).filter { y in
                let p = snapshot.pixel(x: cardX, y: y)
                return max(abs(Int(p.0) - Int(cardColor.0)),
                           max(abs(Int(p.1) - Int(cardColor.1)),
                               abs(Int(p.2) - Int(cardColor.2)))) <= 4
            }
            var lastCardRow = try #require(matching.first, "dark=\(dark) Preview card row not found")
            for y in matching.dropFirst() {
                guard y == lastCardRow + 1 else { break }
                lastCardRow = y
            }

            // Below the code card, inside the row's own padding, the row shows the editor's background as it resolves in
            // the sheet (white in Light Mode; the sheet's own level in Dark Mode), not the grouped cell color.
            let editorBackground = host.traitCollection.resolvedRGB(EditorTheme.editorBackground)
            let rowBottomPadding = snapshot.pixel(x: snapshot.width / 2, y: lastCardRow + 6)
            expectPixel(rowBottomPadding, matches: editorBackground, "dark=\(dark) Preview row shows the editor background")

            if dark {
                let diff = max(abs(Int(editorBackground.0) - Int(cardColor.0)),
                               max(abs(Int(editorBackground.1) - Int(cardColor.1)),
                                   abs(Int(editorBackground.2) - Int(cardColor.2))))
                #expect(diff >= 12, "Preview background \(editorBackground) blends with Standard dark code card \(cardColor)")
            }
        }
    }

    @Test("A code theme is chosen through one system menu")
    func themeSelectionUsesSystemMenu() throws {
        let host = UIHostingController(rootView: Form {
            ThemePicker(selection: .constant(CodeTheme.standard.id))
        })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func menuButtons(in view: UIView) -> [UIButton] {
            let own = (view as? UIButton).map { $0.showsMenuAsPrimaryAction ? [$0] : [] } ?? []
            return own + view.subviews.flatMap { menuButtons(in: $0) }
        }
        #expect(menuButtons(in: host.view).count == 1)
    }

    @Test("Keyboard formatting controls remain legible in light, dark, and increased contrast")
    func keyboardFormattingBarActiveButtonContrastsAcrossAppearances() async throws {
        let commands = EditorCommands()
        commands.activeCommands = [.bold]

        struct Variant {
            let name: String
            let dark: Bool
            let highContrast: Bool
            let tint: UIColor?
        }

        let variants: [Variant] = [
            Variant(name: "light-default", dark: false, highContrast: false, tint: nil),
            Variant(name: "dark-default", dark: true, highContrast: false, tint: nil),
            Variant(name: "light-contrast", dark: false, highContrast: true, tint: nil),
            Variant(name: "dark-contrast", dark: true, highContrast: true, tint: nil),
        ]

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        for variant in variants {
            let bar = KeyboardFormattingBar(commands: commands, perform: { _ in }, attach: { _ in })
                .frame(width: 390, alignment: .leading)
                .background(variant.dark ? Color.black : Color.white)
                .tint(variant.tint.map(Color.init(uiColor:)))
            let host = UIHostingController(rootView: bar)
            host.safeAreaRegions = []
            host.sizingOptions = .intrinsicContentSize
            host.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            host.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal

            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 200, width: 390, height: 52)
            window.backgroundColor = variant.dark ? .black : .white
            window.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            window.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }

            for _ in 0..<5 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
            host.view.layoutIfNeeded()

            let size = window.bounds.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = scene.screen.scale
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let scale = cgImage.width / Int(size.width)
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
            let context = try #require(CGContext(
                data: &pixels,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            let snapshot = BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)

            // Layout horizontally: 8 (outer pad) + 6 (scroll pad) + 44 (heading) + 44 (bold) => bold center at x = 80pt.
            // Vertically centered in the 44pt bar above the 8pt bottom padding.
            // Sample fill in the lower ring of the 34pt button circle (y = 33pt), below the glass top highlight and glyph.
            let boldCenterX = 80 * scale
            let headingCenterX = 36 * scale
            let barMidY = 22 * scale
            let fillSampleY = barMidY + 11 * scale

            func rgb(_ p: (UInt8, UInt8, UInt8)) -> RGB {
                RGB(red: Double(p.0) / 255, green: Double(p.1) / 255, blue: Double(p.2) / 255)
            }

            let fillSample = snapshot.pixel(x: boldCenterX, y: fillSampleY)
            let capsuleSample = snapshot.pixel(x: headingCenterX, y: fillSampleY)
            var bestSymbolPixel = fillSample
            var bestContrast = 1.0
            for y in (barMidY - 8 * scale)...(barMidY + 8 * scale) {
                for x in (boldCenterX - 8 * scale)...(boldCenterX + 8 * scale) {
                    let p = snapshot.pixel(x: x, y: y)
                    let c = rgb(p).contrast(with: rgb(fillSample))
                    if c > bestContrast {
                        bestContrast = c
                        bestSymbolPixel = p
                    }
                }
            }
            #expect(bestContrast >= 3.0, "\(variant.name): active symbol \(bestSymbolPixel) lacks 3:1 contrast over fill \(fillSample) (ratio=\(bestContrast))")
            // Inactive heading button symbol contrasts against the capsule background and stays neutral primary ink.
            var bestInactivePixel = capsuleSample
            var bestInactiveContrast = 1.0
            for y in (barMidY - 8 * scale)...(barMidY + 8 * scale) {
                for x in (headingCenterX - 11 * scale)...(headingCenterX + 11 * scale) {
                    let p = snapshot.pixel(x: x, y: y)
                    let c = rgb(p).contrast(with: rgb(capsuleSample))
                    if c > bestInactiveContrast {
                        bestInactiveContrast = c
                        bestInactivePixel = p
                    }
                }
            }
            #expect(bestInactiveContrast >= 3.0, "\(variant.name): inactive symbol \(bestInactivePixel) lacks 3:1 contrast over capsule \(capsuleSample) (ratio=\(bestInactiveContrast))")
        }
    }

    @Test("A formatting control keeps native selection and its shared toolbar background", arguments: [false, true])
    func formattingSelectionKeepsSharedToolbarBackground(active: Bool) throws {
        let commands = EditorCommands()
        commands.activeCommands = active ? [.bold] : []
        let host = UIHostingController(rootView: NavigationStack {
            Color.white
                .toolbar { FormattingToolbarContent(commands: commands) }
                .toolbarRole(.editor)
        })
        host.traitOverrides.horizontalSizeClass = .regular
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1100, height: 300)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func controllers(in controller: UIViewController) -> [UIViewController] {
            [controller] + controller.children.flatMap { controllers(in: $0) }
        }
        let items = controllers(in: host).flatMap { controller in
            let item = controller.navigationItem
            return item.centerItemGroups.flatMap(\.barButtonItems)
                + (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? [])
        }
        let bold = try #require(items.first { $0.title == "Bold" || $0.accessibilityLabel == "Bold" })
        #expect(bold.isSelected == active)
        #expect(bold.sharesBackground)
        #expect(!bold.hidesSharedBackground)
    }

    @Test("Formatting controls inherit the same tint as a system toolbar toggle", arguments: [false, true])
    func formattingToolbarInheritsSystemTint(active: Bool) throws {
        let commands = EditorCommands()
        commands.activeCommands = active ? [.bold] : []
        let host = UIHostingController(rootView: NavigationStack {
            Color.clear
                .toolbar {
                    FormattingToolbarContent(commands: commands)
                    ToolbarItemGroup(placement: .secondaryAction) {
                        Toggle(isOn: .constant(active)) {
                            Label("Reference", systemImage: "bold")
                        }
                        .toggleStyle(.button)
                    }
                }
                .toolbarRole(.editor)
        }
        .tint(.yellow))
        host.traitOverrides.horizontalSizeClass = .regular
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1100, height: 300)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func items(in controller: UIViewController) -> [UIBarButtonItem] {
            let item = controller.navigationItem
            return item.centerItemGroups.flatMap(\.barButtonItems)
                + (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? [])
                + controller.children.flatMap { items(in: $0) }
        }
        let toolbarItems = items(in: host)
        let bold = try #require(toolbarItems.first { $0.title == "Bold" || $0.accessibilityLabel == "Bold" })
        let reference = try #require(toolbarItems.first { $0.title == "Reference" || $0.accessibilityLabel == "Reference" })
        #expect(bold.isSelected == reference.isSelected)
        #expect(bold.tintColor == reference.tintColor)
    }

    @Test("iPad formatting controls remain legible with the system tint in light, dark, and increased contrast")
    func ipadFormattingToolbarContrastsAcrossAppearances() async throws {
        let commands = EditorCommands()
        commands.activeCommands = [.bold]

        struct Variant {
            let name: String
            let dark: Bool
            let highContrast: Bool
            let tint: UIColor?
        }

        let variants: [Variant] = [
            Variant(name: "light-default", dark: false, highContrast: false, tint: nil),
            Variant(name: "dark-default", dark: true, highContrast: false, tint: nil),
            Variant(name: "light-contrast", dark: false, highContrast: true, tint: nil),
            Variant(name: "dark-contrast", dark: true, highContrast: true, tint: nil),
        ]

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        for variant in variants {
            let root = NavigationStack {
                Color(variant.dark ? .black : .white)
                    .toolbar {
                        FormattingToolbarContent(commands: commands, isEnabled: true)
                    }
                    .toolbarRole(.editor)
            }
            .tint(variant.tint.map(Color.init(uiColor:)))

            let host = UIHostingController(rootView: root)
            host.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            host.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal
            host.traitOverrides.horizontalSizeClass = .regular
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 900, height: 140)
            window.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            window.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            for _ in 0..<5 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let scale = cgImage.width / Int(window.bounds.width)
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
            let context = try #require(CGContext(
                data: &pixels,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            let snapshot = BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)

            func rgb(_ p: (UInt8, UInt8, UInt8)) -> RGB {
                RGB(red: Double(p.0) / 255, green: Double(p.1) / 255, blue: Double(p.2) / 255)
            }

            @MainActor func barButtonFrames(in view: UIView) -> [CGRect] {
                let name = String(describing: type(of: view))
                let own = name.contains("_UIButtonBarButton") ? [view.convert(view.bounds, to: window)] : []
                return own + view.subviews.flatMap(barButtonFrames(in:))
            }
            let buttons = barButtonFrames(in: window).sorted { $0.minX < $1.minX }
            try #require(buttons.count >= 3, "\(variant.name): expected >= 3 toolbar buttons, got \(buttons.count)")
            let headingFrame = buttons[0]
            let boldFrame = buttons[1]
            let moreFrame = buttons[buttons.count - 1]
            let boldCenterX = Int(boldFrame.midX.rounded()) * scale
            let headingCenterX = Int(headingFrame.midX.rounded()) * scale
            let moreCenterX = Int(moreFrame.midX.rounded()) * scale
            let barCenterY = Int(boldFrame.midY.rounded()) * scale

            let fillSample = snapshot.pixel(x: boldCenterX, y: barCenterY + 11 * scale)
            let capsuleSample = snapshot.pixel(x: headingCenterX, y: barCenterY + 14 * scale)
            #expect(rgb(fillSample).contrast(with: rgb(capsuleSample)) > 1.2,
                    "\(variant.name): active fill \(fillSample) should stand out from toolbar capsule \(capsuleSample)")

            var bestSymbol = fillSample
            var bestContrast = 1.0
            for y in (barCenterY - 8 * scale)...(barCenterY + 8 * scale) {
                for x in (boldCenterX - 12 * scale)...(boldCenterX + 12 * scale) {
                    let p = snapshot.pixel(x: x, y: y)
                    let c = rgb(p).contrast(with: rgb(fillSample))
                    if c > bestContrast {
                        bestContrast = c
                        bestSymbol = p
                    }
                }
            }
            #expect(bestContrast >= 3.0, "\(variant.name): active symbol \(bestSymbol) lacks 3:1 contrast over fill \(fillSample) (ratio=\(bestContrast))")
            // The native toggle chooses symbol ink; contrast remains the contract.

            // Inactive Heading and More buttons keep neutral .primary ink >= 3:1 over toolbar background.
            for (label, cx) in [("Heading", headingCenterX), ("More", moreCenterX)] {
                var bestInactive = capsuleSample
                var inactiveContrast = 1.0
                for y in (barCenterY - 8 * scale)...(barCenterY + 8 * scale) {
                    for x in (cx - 16 * scale)...(cx + 16 * scale) {
                        let p = snapshot.pixel(x: x, y: y)
                        let c = rgb(p).contrast(with: rgb(capsuleSample))
                        if c > inactiveContrast {
                            inactiveContrast = c
                            bestInactive = p
                        }
                    }
                }
                    #expect(inactiveContrast >= 3.0, "\(variant.name) \(label): inactive icon \(bestInactive) lacks 3:1 contrast over \(capsuleSample)")
            }
        }
    }

    @Test(arguments: ["```", "```\n", "```\n\n```\n", "```swift\nlet value = 1\n```"])
    func firstCodeCaretIsInsideNativeFragment(source: String) throws {
        let view = UITextView(usingTextLayoutManager: true)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        view.font = EditorTheme.proseFont
        view.text = source
        view.textContainerInset = .zero
        let manager = try #require(view.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)
        let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
        preview.reload()
        manager.ensureLayout(for: storage.documentRange)
        let fragment = try #require(manager.textLayoutFragment(for: storage.documentRange.location) as? CodeBlockFragment)
        let bounds = fragment.layoutFragmentFrame
        let caret = view.caretRect(for: view.beginningOfDocument)
        #expect(caret.minY >= bounds.minY)
        #expect(caret.maxY <= bounds.maxY)
        #expect(view.text == source)
    }

    @Test func keyboardInsetLetsTheLastLineScrollAboveTheKeyboard() throws {
        let textView = UITextView(usingTextLayoutManager: true)
        let controller = NativeEditorViewController(textView: textView)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let source = String(repeating: "A line of text\n", count: 70) + "Last line"
        textView.text = source
        controller.view.layoutIfNeeded()
        let manager = try #require(textView.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        textView.layoutIfNeeded()
        controller.updateKeyboardScrollSpace(overlap: 350)
        #expect(textView.adjustedContentInset.bottom >= 374)
        let lastLine = textView.caretRect(for: textView.endOfDocument)
        textView.scrollRectToVisible(lastLine.insetBy(dx: 0, dy: -12), animated: false)
        #expect(lastLine.maxY <= textView.bounds.maxY - textView.adjustedContentInset.bottom)
        #expect(textView.text == source)
        controller.updateKeyboardScrollSpace(overlap: 0)
        #expect(textView.contentInset.bottom == NativeEditorViewController.endOfNoteSpace)
    }

    @Test func surfaceReachesUnderNavigationAndKeepsTextBelowIt() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "Plain container fixture\n" + String(repeating: "line\n", count: 80))
        let host = UIHostingController(rootView: NavigationStack {
            EditorContainer(note: note, rendersMarkdown: false)
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func editor(in controller: UIViewController) -> NativeEditorViewController? {
            if let controller = controller as? NativeEditorViewController { return controller }
            return controller.children.lazy.compactMap { editor(in: $0) }.first
        }
        func navigationBar(in view: UIView) -> UINavigationBar? {
            if let bar = view as? UINavigationBar { return bar }
            return view.subviews.lazy.compactMap { navigationBar(in: $0) }.first
        }
        for size in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 390, height: 844)] {
            window.frame = CGRect(origin: .zero, size: size)
            window.layoutIfNeeded()
            await Task.yield()
            host.view.layoutIfNeeded()
            let native = try #require(editor(in: host))
            let bar = try #require(navigationBar(in: host.view))
            let textView = native.textView
            let editorFrame = textView.convert(textView.bounds, to: host.view)
            let barFrame = bar.convert(bar.bounds, to: host.view)
            // The scroll view fills the screen, so text can scroll under the bars...
            #expect(editorFrame.minY <= barFrame.minY)
            #expect(editorFrame.maxY == host.view.bounds.maxY)
            // ...and its inset keeps the first line clear of them, at rest.
            #expect(textView.adjustedContentInset.top >= barFrame.maxY)
            #expect(textView.contentOffset.y == -textView.adjustedContentInset.top)
        }
    }
    @Test func bridgeRespectsContainerWhenResized() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "# Layout fixture\n" + String(repeating: "line\n", count: 80))
        let host = UIHostingController(rootView: EditorViewport { NoteEditor(note: note, rendersMarkdown: false) }.padding(.top, 64))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func editor(in controller: UIViewController) -> NativeEditorViewController? {
            if let controller = controller as? NativeEditorViewController { return controller }
            return controller.children.lazy.compactMap { editor(in: $0) }.first
        }
        for size in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 390, height: 844)] {
            window.frame = CGRect(origin: .zero, size: size)
            window.layoutIfNeeded()
            await Task.yield()
            host.view.layoutIfNeeded()
            let native = try #require(editor(in: host))
            let frame = native.textView.convert(native.textView.bounds, to: host.view)
            #expect(frame.minY >= 64)
            #expect(frame.maxY <= host.view.bounds.maxY)
            #expect(frame.height > 0)
        }
    }

    nonisolated static let longBlock = "```swift\n" + (0..<80).map { "    let value\($0) = \($0)\n" }.joined() + "```\nAfter"
    nonisolated static let longBlockCaret = (longBlock as NSString).range(of: "let value40 = 40").upperBound

    /// Frames of every layout fragment, in order. Equal frames mean equal layout, so nothing can jump or go missing.
    private func fragmentFrames(of view: UITextView) throws -> [CGRect] {
        let manager = try #require(view.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        var frames: [CGRect] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            frames.append(fragment.layoutFragmentFrame)
            return true
        }
        return frames
    }

    private func previewedView(_ text: String) throws -> (UITextView, LivePreviewController) {
        let view = UITextView(usingTextLayoutManager: true)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        view.font = EditorTheme.proseFont
        view.textContainerInset = .zero
        view.text = text
        let manager = try #require(view.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)
        let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
        preview.reload()
        return (view, preview)
    }

    /// Typing in a code block lays out the same straight away as it does once everything has settled and as the
    /// final text does fresh. A difference is text that jumps or a card that is cut off.
    @Test(arguments: [
        ("```swift\nlet a = 1\n```\nAfter", 18, ["\n"]),
        ("```swift\nlet a = 1\n```\nAfter", 18, ["\n", "x", "\n", "y"]),
        ("Before\n\n```\nx\n```\n\nAfter", 13, ["\n", "\n"]),
        ("```\n\n```", 4, ["a", "\n", "b"]),
        // A long block: the edit restyles a few lines, and the rest of the block must still lay out as before.
        (EditorPresentationTests.longBlock, EditorPresentationTests.longBlockCaret, ["\n", "x", "\n", "y", "\n"]),
    ])
    func editingCodeLaysOutLikeFreshText(source: String, caret: Int, typed: [String]) async throws {
        let (view, preview) = try previewedView(source)
        defer { withExtendedLifetime(preview) {} }
        _ = try fragmentFrames(of: view)
        view.selectedRange = NSRange(location: caret, length: 0)
        for piece in typed {
            view.insertText(piece)
            let immediate = try fragmentFrames(of: view)
            try await Task.sleep(for: .milliseconds(60))
            let settled = try fragmentFrames(of: view)
            let (fresh, freshPreview) = try previewedView(view.text)
            defer { withExtendedLifetime(freshPreview) {} }
            let expected = try fragmentFrames(of: fresh)
            #expect(settled == expected, "settled layout differs from fresh after typing \(piece.debugDescription) in \(source.debugDescription)")
            #expect(immediate == settled, "layout straight after typing \(piece.debugDescription) was stale in \(source.debugDescription)")
        }
    }

    /// Deleting the open note forever must not touch the deleted model while the editor is still on screen.
    @Test func deletingTheOpenNoteForeverTearsDownTheEditor() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let note = library.createNote(body: "Doomed note")
        library.trash(note)
        try store.mainContext.save()
        let host = UIHostingController(rootView: NavigationStack { NoteDetailView(id: note.id) }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        // Typing leaves an unsaved edit that the editor flushes while it is dismantled.
        func textView(in view: UIView) -> UITextView? {
            if let view = view as? UITextView { return view }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
        let typing = try #require(textView(in: host.view))
        typing.insertText(" typed")
        library.deleteForever(note)
        try store.mainContext.save()
        for _ in 0..<5 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(try store.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    /// The Recently Deleted list stays on screen while its notes are deleted forever, one at a time and all at once.
    @Test func deletingForeverFromTheTrashListKeepsTheListAlive() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let notes = (1...4).map { library.createNote(body: "Trashed \($0)") }
        notes.forEach { library.trash($0) }
        try store.mainContext.save()
        let selected = notes[0].id
        let host = UIHostingController(rootView: NavigationStack {
            NoteListView(scope: .trash, selectedNoteID: .constant(selected))
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settle() async throws {
            for _ in 0..<5 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await settle()
        library.deleteForever(notes[0])
        try store.mainContext.save()
        try await settle()
        _ = try library.emptyTrash()
        try store.mainContext.save()
        try await settle()
        #expect(try store.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    /// Deleting trashed notes with folders and tags inside a live Sidebar + NoteList keeps both columns stable.
    @Test func deletingTrashedNotesWithFoldersAndTagsKeepsSidebarAndListAlive() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let folder = try library.createFolder(named: "Work")
        let note = library.createNote(body: "# Trashed Note\nSome content", in: folder)
        try library.addTag(named: "urgent", to: note)
        library.trash(note)
        try store.mainContext.save()
        let host = UIHostingController(rootView: NavigationStack {
            VStack {
                SidebarView(selection: .constant(.trash), asksNewFolder: .constant(false))
                NoteListView(scope: .trash, selectedNoteID: .constant(note.id))
            }
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settle() async throws {
            for _ in 0..<5 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await settle()
        library.deleteForever(note)
        try store.mainContext.save()
        try await settle()
        #expect(try store.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    @Test(arguments: [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 820, height: 1180)])
    func nativeSurfaceFillsItsAllocatedViewport(size: CGSize) throws {
        let controller = NativeEditorViewController(textView: UITextView(usingTextLayoutManager: true))
        // A parent stands in for the navigation bar and home indicator, whose safe area the controller must turn into insets.
        let parent = UIViewController()
        parent.addChild(controller)
        controller.view.frame = parent.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.view.addSubview(controller.view)
        controller.didMove(toParent: parent)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = parent
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        parent.additionalSafeAreaInsets = UIEdgeInsets(top: 88, left: 0, bottom: 34, right: 0)
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        #expect(controller.textView.frame == controller.view.bounds)
        #expect(controller.textView.frame.height > 0)
        // The safe area becomes the scroll view's inset, even when the content is shorter than the view.
        #expect(controller.textView.contentInsetAdjustmentBehavior == .always)
        #expect(controller.textView.adjustedContentInset.top >= 88)
        #expect(controller.textView.adjustedContentInset.bottom >= 34)
    }

    @Test("The notes search field appears below the navigation title")
    func notesSearchAppearsBelowNavigationTitle() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let host = UIHostingController(rootView: NavigationSplitView(preferredCompactColumn: .constant(.content)) {
            SidebarView(selection: .constant(.all), asksNewFolder: .constant(false))
        } content: {
            NavigationStack {
                NoteListView(scope: .all, selectedNoteID: .constant(nil))
            }
        } detail: {
            Color.clear
        }.modelContainer(store).environment(SyncMonitor()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func controllers(in controller: UIViewController) -> [UIViewController] {
            [controller] + controller.children.flatMap { controllers(in: $0) }
        }
        let owner = try #require(controllers(in: host).first { $0.navigationItem.searchController != nil })
        #expect(owner.navigationItem.searchBarPlacement == .stacked)
        #expect(!owner.navigationItem.hidesSearchBarWhenScrolling)
    }

    @Test("Choosing a subfolder never selects its identifier as a note")
    func choosingSubfolderDoesNotSelectANote() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let parent = try library.createFolder(named: "Parent")
        _ = try library.createFolder(named: "Child", in: parent)
        try store.mainContext.save()
        let host = UIHostingController(rootView: NavigationSplitView(preferredCompactColumn: .constant(.content)) {
            Text("Sidebar")
        } content: {
            NavigationStack {
                NoteListView(
                    scope: .folder(parent.id),
                    selectedNoteID: .constant(nil),
                    listsSubfolders: true,
                    folderPath: .constant([])
                )
                .navigationDestination(for: FolderLink.self) { _ in
                    Text("Child")
                }
            }
        } detail: {
            Color.clear
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func collectionView(in view: UIView) -> UICollectionView? {
            if let collection = view as? UICollectionView { return collection }
            return view.subviews.lazy.compactMap { collectionView(in: $0) }.first
        }
        let list = try #require(collectionView(in: host.view))
        #expect(list.numberOfSections > 0)
        #expect(list.numberOfItems(inSection: 0) == 1)
        let row = IndexPath(item: 0, section: 0)
        let canSelect = list.delegate?.collectionView?(list, shouldSelectItemAt: row) ?? true
        #expect(!canSelect, "Folder rows must not participate in the split view's note selection")
    }

    @Test("Returning from a note in a long list on iPhone keeps the scroll position, except from the very bottom, where the system bottom toolbar moves it")
    func returningFromLastNoteInLongListPreservesScrollOffset() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let folder = try library.createFolder(named: "Work")
        var notes: [Note] = []
        let now = Date.now
        for index in 0..<50 {
            let date = now.addingTimeInterval(Double(-index) * 86_400 * 0.6)
            let note = library.createNote(
                body: "# Note \(index)\nPreview line for note \(index) with some extra text.",
                in: index.isMultiple(of: 3) ? folder : nil,
                now: date
            )
            notes.append(note)
        }
        try store.mainContext.save()

        let host = UIHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findViews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for subview in view.subviews {
                found.append(contentsOf: findViews(type, in: subview))
            }
            return found
        }
        func findNavControllers(in vc: UIViewController) -> [UINavigationController] {
            var found: [UINavigationController] = []
            if let nav = vc as? UINavigationController { found.append(nav) }
            for child in vc.children {
                found.append(contentsOf: findNavControllers(in: child))
            }
            return found
        }

        func settle(_ ms: Int = 350) async throws {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(ms))
            window.layoutIfNeeded()
        }

        try await settle(500)
        // Enter "All Notes" from sidebar.
        let sidebarCollection = try #require(findViews(UICollectionView.self, in: host.view).first)
        sidebarCollection.delegate?.collectionView?(sidebarCollection, didSelectItemAt: IndexPath(item: 0, section: 0))
        for _ in 0..<20 {
            try await settle(100)
            if findViews(UICollectionView.self, in: host.view).contains(where: { $0.contentSize.height > 1500 }) {
                break
            }
        }

        let collections = findViews(UICollectionView.self, in: host.view)
        let listCollection = try #require(collections.max(by: { $0.contentSize.height < $1.contentSize.height }))
        #expect(listCollection.contentSize.height > 1500)

        // Scroll to the very bottom of the long notes list.
        let lastSection = listCollection.numberOfSections - 1
        let lastItem = listCollection.numberOfItems(inSection: lastSection) - 1
        let lastIndexPath = IndexPath(item: lastItem, section: lastSection)
        listCollection.scrollToItem(at: lastIndexPath, at: .bottom, animated: false)
        try await settle(300)
        let maxOffsetY = max(
            -listCollection.adjustedContentInset.top,
            listCollection.contentSize.height - listCollection.bounds.height + listCollection.adjustedContentInset.bottom
        )
        listCollection.setContentOffset(CGPoint(x: 0, y: maxOffsetY), animated: false)
        try await settle(400)
        let beforeOffsetY = listCollection.contentOffset.y

        // Select the last note, verify push, then pop back.
        listCollection.selectItem(at: lastIndexPath, animated: false, scrollPosition: [])
        listCollection.delegate?.collectionView?(listCollection, didSelectItemAt: lastIndexPath)
        try await settle(600)
        let nav = try #require(findNavControllers(in: host).first { $0.viewControllers.count >= 3 })
        #expect(nav.viewControllers.count == 3)
        nav.popViewController(animated: true)
        try await settle(700)

        // Known iOS 27.2 issue: the pushed note hides the bottom toolbar, the list briefly loses that inset, and UIKit clamps
        // the offset by the bar's height. It reproduces with a plain `ToolbarItem(placement: .bottomBar)`. When Apple fixes
        // it, this reports that the issue no longer occurs: remove the `withKnownIssue` then (specs/04-organization.md).
        withKnownIssue("The system bottom toolbar moves a list left at the very bottom") {
            #expect(abs(listCollection.contentOffset.y - beforeOffsetY) < 0.5)
        }

        // Returning from a note in the middle of the list also keeps its scroll offset.
        let midSection = listCollection.numberOfSections / 2
        let midPath = IndexPath(item: 0, section: midSection)
        listCollection.setContentOffset(CGPoint(x: 0, y: 1200), animated: false)
        try await settle(300)
        let midBefore = listCollection.contentOffset.y
        listCollection.selectItem(at: midPath, animated: false, scrollPosition: [])
        listCollection.delegate?.collectionView?(listCollection, didSelectItemAt: midPath)
        try await settle(600)
        nav.popViewController(animated: true)
        try await settle(700)
        #expect(abs(listCollection.contentOffset.y - midBefore) < 0.5)
    }

    @Test("Navigating back from an empty new draft on iPhone deletes it permanently without sending it to Recently Deleted")
    func emptyNewDraftIsDeletedForeverOnCompactBack() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        _ = library.createNote(body: "# Existing Note\nKeep me.")
        try store.mainContext.save()

        let host = UIHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func findViews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for subview in view.subviews {
                found.append(contentsOf: findViews(type, in: subview))
            }
            return found
        }
        func findNavControllers(in vc: UIViewController) -> [UINavigationController] {
            var found: [UINavigationController] = []
            if let nav = vc as? UINavigationController { found.append(nav) }
            for child in vc.children {
                found.append(contentsOf: findNavControllers(in: child))
            }
            return found
        }
        func settle(_ ms: Int = 350) async throws {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(ms))
            window.layoutIfNeeded()
        }

        try await settle(500)
        // Enter "All Notes" first, then trigger New Note via Sidebar or NoteList.
        let sidebarCollection = try #require(findViews(UICollectionView.self, in: host.view).first)
        sidebarCollection.delegate?.collectionView?(sidebarCollection, didSelectItemAt: IndexPath(item: 0, section: 0))
        try await settle(500)

        // Trigger the New Note UIBarButtonItem from the navigation controller's toolbar.
        let nav = try #require(findNavControllers(in: host).first { $0.viewControllers.count >= 2 })
        let newNoteItem = try #require(nav.viewControllers[1].toolbarItems?.last { $0.action != nil })
        if let target = newNoteItem.target, let action = newNoteItem.action {
            _ = (target as AnyObject).perform(action, with: newNoteItem)
        }
        try await settle(500)
        #expect(nav.viewControllers.count == 3)
        let notesWhileDraftOpen = try store.mainContext.fetch(FetchDescriptor<Note>())
        #expect(notesWhileDraftOpen.count == 2)

        // Type into the draft and clear back to empty, then tap Back (<).
        let textView = try #require(findViews(UITextView.self, in: host.view).first)
        textView.insertText("Transient text")
        try await settle(150)
        textView.selectedRange = NSRange(location: 0, length: (textView.text as NSString).length)
        textView.deleteBackward()
        try await settle(150)

        nav.popViewController(animated: true)
        try await settle(600)

        let remaining = try store.mainContext.fetch(FetchDescriptor<Note>())
        #expect(remaining.count == 1)
        #expect(remaining.first?.body == "# Existing Note\nKeep me.")
        #expect(remaining.allSatisfy { $0.deletedAt == nil })
    }

    @Test("Typing the first character on an empty prose line keeps the caret position and height unchanged")
    func emptyProseLineCaretDoesNotJumpWhenTypingFirstCharacter() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.lineHeight = 1.5
        AppearanceModel.shared.settings = settings

        func makeView(_ text: String) throws -> (UITextView, NSTextLayoutManager, NSTextContentStorage, LivePreviewController) {
            let view = UITextView(usingTextLayoutManager: true)
            view.frame = CGRect(x: 0, y: 0, width: 360, height: 500)
            view.textContainerInset = .zero
            view.typingAttributes = EditorTheme.bodyAttributes
            view.attributedText = NSAttributedString(string: text, attributes: EditorTheme.bodyAttributes)
            let manager = try #require(view.textLayoutManager)
            let storage = try #require(manager.textContentManager as? NSTextContentStorage)
            let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
            preview.reload()
            manager.ensureLayout(for: storage.documentRange)
            view.layoutIfNeeded()
            return (view, manager, storage, preview)
        }

        // Middle empty line: `"Line one\n\nLine three"` -> type `'a'` at offset 9.
        let (emptyMidView, _, _, emptyMidPreview) = try makeView("Line one\n\nLine three")
        let (typedMidView, _, _, typedMidPreview) = try makeView("Line one\na\nLine three")
        defer { withExtendedLifetime((emptyMidPreview, typedMidPreview)) {} }

        let emptyPos = try #require(emptyMidView.position(from: emptyMidView.beginningOfDocument, offset: 9))
        let typedPos = try #require(typedMidView.position(from: typedMidView.beginningOfDocument, offset: 9))
        let emptyCaret = emptyMidView.caretRect(for: emptyPos)
        let typedCaret = typedMidView.caretRect(for: typedPos)
        #expect(abs(emptyCaret.minY - typedCaret.minY) < 0.5)
        #expect(abs(emptyCaret.height - typedCaret.height) < 0.5)

        let line3Before = emptyMidView.caretRect(for: try #require(emptyMidView.position(from: emptyMidView.beginningOfDocument, offset: 10)))
        let line3After = typedMidView.caretRect(for: try #require(typedMidView.position(from: typedMidView.beginningOfDocument, offset: 11)))
        #expect(abs(line3Before.minY - line3After.minY) < 0.5)

        // Trailing empty line at EOF: `"Line one\n"` -> `"Line one\na"`.
        let (emptyEOFView, _, _, emptyEOFPreview) = try makeView("Line one\n")
        let (typedEOFView, _, _, typedEOFPreview) = try makeView("Line one\na")
        defer { withExtendedLifetime((emptyEOFPreview, typedEOFPreview)) {} }

        let eofEmptyCaret = emptyEOFView.caretRect(for: emptyEOFView.endOfDocument)
        let eofTypedPos = try #require(typedEOFView.position(from: typedEOFView.beginningOfDocument, offset: 9))
        let eofTypedCaret = typedEOFView.caretRect(for: eofTypedPos)
        #expect(abs(eofEmptyCaret.minY - eofTypedCaret.minY) < 0.5)
        #expect(abs(eofEmptyCaret.height - eofTypedCaret.height) < 0.5)
    }

    @Test("Typing the first character on an empty line inside a code block keeps the caret height and line frame unchanged")
    func emptyCodeLineCaretDoesNotJumpWhenTypingFirstCharacter() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.lineHeight = 1.5
        AppearanceModel.shared.settings = settings

        func makeView(_ text: String) throws -> (UITextView, NSTextLayoutManager, NSTextContentStorage, LivePreviewController) {
            let view = UITextView(usingTextLayoutManager: true)
            view.frame = CGRect(x: 0, y: 0, width: 360, height: 500)
            view.textContainerInset = .zero
            view.typingAttributes = EditorTheme.bodyAttributes
            view.attributedText = NSAttributedString(string: text, attributes: EditorTheme.bodyAttributes)
            let manager = try #require(view.textLayoutManager)
            let storage = try #require(manager.textContentManager as? NSTextContentStorage)
            let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
            preview.reload()
            manager.ensureLayout(for: storage.documentRange)
            view.layoutIfNeeded()
            return (view, manager, storage, preview)
        }

        let (emptyView, _, _, emptyPreview) = try makeView("```swift\n\nlet x = 1\n```")
        let (typedView, _, _, typedPreview) = try makeView("```swift\na\nlet x = 1\n```")
        defer { withExtendedLifetime((emptyPreview, typedPreview)) {} }

        let emptyPos = try #require(emptyView.position(from: emptyView.beginningOfDocument, offset: 9))
        let typedPos = try #require(typedView.position(from: typedView.beginningOfDocument, offset: 9))
        let emptyCaret = emptyView.caretRect(for: emptyPos)
        let typedCaret = typedView.caretRect(for: typedPos)
        #expect(abs(emptyCaret.minY - typedCaret.minY) < 0.5)
        #expect(abs(emptyCaret.height - typedCaret.height) < 0.5)
    }

    @Test("Pressing Done at the end of a long note clears the accessory inset before the keyboard finishes hiding")
    func pressingDoneAtEndOfLongNoteSettlesWithoutPostKeyboardShift() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let longBody = (0..<70).map { "Line \($0): some text in the note" }.joined(separator: "\n")
        let longNote = Library(context: store.mainContext).createNote(body: longBody)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })

        func findNative(_ vc: UIViewController) -> NativeEditorViewController? {
            if let c = vc as? NativeEditorViewController { return c }
            return vc.children.lazy.compactMap { findNative($0) }.first
        }

        // Test both software-sized keyboard + accessory bar and accessory-only dismissal.
        for useSoftwareKeyboardHeight in [true, false] {
            var didShow = false
            var didHide = false
            let showObs = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { _ in
                didShow = true
            }
            let hideObs = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
                didHide = true
            }
            defer {
                NotificationCenter.default.removeObserver(showObs)
                NotificationCenter.default.removeObserver(hideObs)
            }

            let host = UIHostingController(rootView: NavigationStack {
                NoteDetailView(id: longNote.id)
            }.modelContainer(store).environment(SyncMonitor()))
            let window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }

            for _ in 0..<15 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
                if findNative(host) != nil { break }
            }
            let native = try #require(findNative(host))
            let tv = native.textView
            if useSoftwareKeyboardHeight {
                tv.inputView = UIInputView(frame: CGRect(x: 0, y: 0, width: window.bounds.width, height: 300), inputViewStyle: .keyboard)
            }

            try await Task.sleep(for: .milliseconds(150))
            let end = tv.endOfDocument
            tv.selectedTextRange = tv.textRange(from: end, to: end)
            _ = tv.becomeFirstResponder()
            for _ in 0..<40 where !didShow {
                try await Task.sleep(for: .milliseconds(50))
            }
            try await Task.sleep(for: .milliseconds(150))

            #expect(tv.contentInset.bottom > NativeEditorViewController.endOfNoteSpace)

            _ = tv.endEditing(true)
            for _ in 0..<40 where !didHide {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(didHide)

            let offsetAtDidHide = tv.contentOffset.y
            let insetAtDidHide = tv.contentInset.bottom
            let presAtDidHide = tv.layer.presentation()?.bounds.origin.y ?? offsetAtDidHide

            // Wait well past dismissal; no post-hide inset drop or scroll shift may occur.
            try await Task.sleep(for: .milliseconds(300))
            native.view.setNeedsLayout()
            native.view.layoutIfNeeded()

            #expect(insetAtDidHide == NativeEditorViewController.endOfNoteSpace)
            #expect(tv.contentInset.bottom == NativeEditorViewController.endOfNoteSpace)
            #expect(abs(presAtDidHide - offsetAtDidHide) < 1.0)
            #expect(abs(tv.contentOffset.y - offsetAtDidHide) < 0.5)
        }
    }
    #endif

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
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
            window.layoutIfNeeded()
        }
        func waitForCopyButtonHosts(count: Int, in textView: UITextView) async throws -> [UIHostingController<CodeCopyButton>] {
            var found = copyButtonHosts(in: textView)
            for _ in 0..<15 where found.count != count {
                try await Task.sleep(for: .milliseconds(100))
                window.layoutIfNeeded()
                found = copyButtonHosts(in: textView)
            }
            return found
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
        try await Task.sleep(for: .milliseconds(50))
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
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func settle() async throws {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            window.layoutIfNeeded()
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
        try await Task.sleep(for: .milliseconds(50))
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

    #if os(macOS)
    @Test("Typing the first character on an empty prose line keeps macOS line fragment bounds and caret height unchanged")
    func macEmptyProseLineCaretDoesNotJumpWhenTypingFirstCharacter() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.lineHeight = 1.5
        AppearanceModel.shared.settings = settings

        func makeView(_ text: String) throws -> (NSTextView, NSTextLayoutManager, NSTextContentStorage, LivePreviewController) {
            let storage = NSTextContentStorage()
            let manager = NSTextLayoutManager()
            storage.addTextLayoutManager(manager)
            let container = NSTextContainer(size: CGSize(width: 360, height: 1000))
            manager.textContainer = container
            let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 500), textContainer: container)
            view.defaultParagraphStyle = EditorTheme.bodyParagraphStyle
            view.typingAttributes = EditorTheme.bodyAttributes
            view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: EditorTheme.bodyAttributes))
            let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
            preview.reload()
            manager.ensureLayout(for: manager.documentRange)
            return (view, manager, storage, preview)
        }

        let (emptyMidView, emptyMidMgr, emptyMidSt, emptyMidPreview) = try makeView("Line one\n\nLine three")
        let (typedMidView, typedMidMgr, typedMidSt, typedMidPreview) = try makeView("Line one\na\nLine three")
        defer { withExtendedLifetime((emptyMidPreview, typedMidPreview)) {} }

        let emptyLoc = try #require(emptyMidSt.location(emptyMidSt.documentRange.location, offsetBy: 9))
        let typedLoc = try #require(typedMidSt.location(typedMidSt.documentRange.location, offsetBy: 9))
        let emptyFrag = try #require(emptyMidMgr.textLayoutFragment(for: emptyLoc))
        let typedFrag = try #require(typedMidMgr.textLayoutFragment(for: typedLoc))
        let emptyLineBounds = try #require(emptyFrag.textLineFragments.first?.typographicBounds)
        let typedLineBounds = try #require(typedFrag.textLineFragments.first?.typographicBounds)

        #expect(abs(emptyLineBounds.minY - typedLineBounds.minY) < 0.5)
        #expect(abs(emptyLineBounds.height - typedLineBounds.height) < 0.5)

        var emptyActual = NSRange()
        var typedActual = NSRange()
        let emptyCaret = emptyMidView.firstRect(forCharacterRange: NSRange(location: 9, length: 0), actualRange: &emptyActual)
        let typedCaret = typedMidView.firstRect(forCharacterRange: NSRange(location: 9, length: 0), actualRange: &typedActual)
        #expect(abs(emptyCaret.height - typedCaret.height) < 0.5)

        let (_, _, _, emptyEOFPreview) = try makeView("Line one\n")
        let (_, typedEOFMgr, typedEOFSt, typedEOFPreview) = try makeView("Line one\na")
        defer { withExtendedLifetime((emptyEOFPreview, typedEOFPreview)) {} }
        let eofTypedLoc = try #require(typedEOFSt.location(typedEOFSt.documentRange.location, offsetBy: 9))
        let eofTypedFrag = try #require(typedEOFMgr.textLayoutFragment(for: eofTypedLoc))
        let eofTypedLineBounds = try #require(eofTypedFrag.textLineFragments.first?.typographicBounds)
        #expect(abs(eofTypedLineBounds.minY) < 0.5)
        #expect(abs(eofTypedLineBounds.height - emptyLineBounds.height) < 0.5)
    }

    @Test("Typing the first character on an empty line inside a code block keeps macOS line fragment bounds unchanged")
    func macEmptyCodeLineCaretDoesNotJumpWhenTypingFirstCharacter() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.lineHeight = 1.5
        AppearanceModel.shared.settings = settings

        func makeView(_ text: String) throws -> (NSTextView, NSTextLayoutManager, NSTextContentStorage, LivePreviewController) {
            let storage = NSTextContentStorage()
            let manager = NSTextLayoutManager()
            storage.addTextLayoutManager(manager)
            let container = NSTextContainer(size: CGSize(width: 360, height: 1000))
            manager.textContainer = container
            let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 500), textContainer: container)
            view.defaultParagraphStyle = EditorTheme.bodyParagraphStyle
            view.typingAttributes = EditorTheme.bodyAttributes
            view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: EditorTheme.bodyAttributes))
            let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
            preview.reload()
            manager.ensureLayout(for: manager.documentRange)
            return (view, manager, storage, preview)
        }

        let (emptyView, emptyMgr, emptySt, emptyPreview) = try makeView("```swift\n\nlet x = 1\n```")
        let (typedView, typedMgr, typedSt, typedPreview) = try makeView("```swift\na\nlet x = 1\n```")
        defer { withExtendedLifetime((emptyPreview, typedPreview)) {} }

        let emptyLoc = try #require(emptySt.location(emptySt.documentRange.location, offsetBy: 9))
        let typedLoc = try #require(typedSt.location(typedSt.documentRange.location, offsetBy: 9))
        let emptyFrag = try #require(emptyMgr.textLayoutFragment(for: emptyLoc))
        let typedFrag = try #require(typedMgr.textLayoutFragment(for: typedLoc))
        let emptyLineBounds = try #require(emptyFrag.textLineFragments.first?.typographicBounds)
        let typedLineBounds = try #require(typedFrag.textLineFragments.first?.typographicBounds)

        #expect(abs(emptyLineBounds.minY - typedLineBounds.minY) < 0.5)
        #expect(abs(emptyLineBounds.height - typedLineBounds.height) < 0.5)

        var emptyActual = NSRange()
        var typedActual = NSRange()
        let emptyCaret = emptyView.firstRect(forCharacterRange: NSRange(location: 9, length: 0), actualRange: &emptyActual)
        let typedCaret = typedView.firstRect(forCharacterRange: NSRange(location: 9, length: 0), actualRange: &typedActual)
        #expect(abs(emptyCaret.height - typedCaret.height) < 0.5)
    }
    #endif
}

#if os(macOS)
/// The grid drawn for a table must sit over the room the text layout reserves for it, and that room must be as tall as the
/// grid, or the text above or below runs under it.
@MainActor
struct TablePlacementTests {
    private func find<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { find(type, in: $0) }
    }

    private func editor(showing body: String, height: CGFloat = 700, commands: EditorCommands? = nil)
        async throws -> (window: NSWindow, textView: NSTextView, note: Note, store: ModelContainer) {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: body)
        try store.mainContext.save()
        let host = NSHostingView(rootView: NoteEditor(note: note, commands: commands).modelContainer(store).frame(maxWidth: .infinity, maxHeight: .infinity))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(900))
        let content = try #require(window.contentView)
        let textView = try #require(find(NSTextView.self, in: content).first)
        return (window, textView, note, store)
    }

    /// Checks `condition` every 20 ms until it holds or the timeout passes, so a slow machine makes a test take longer
    /// instead of fail. Returns whether the condition held; the caller asserts on the real state afterwards.
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () throws -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if try condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return try condition()
    }

    private func tableHost(in textView: NSTextView) -> NSView? {
        textView.subviews.first { String(describing: type(of: $0)).contains("NSHostingView") }
    }

    /// Where the table's view is, read before any layout is forced, and where the text layout puts the table's first row.
    private func placement(of textView: NSTextView, tableStart: Int) throws -> (view: CGFloat, reserved: CGFloat)? {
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
            try await Task.sleep(for: .milliseconds(500))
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
            try await Task.sleep(for: .milliseconds(400))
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
            try await Task.sleep(for: .milliseconds(500))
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

    private func png(width: Int, height: Int) throws -> Data {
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
        try await Task.sleep(for: .milliseconds(400))

        // Read before anything forces a layout, as the app has it.
        let host = try #require(tableHost(in: textView))
        let hidden = host.isHidden, hostY = host.frame.minY
        let start = (textView.string as NSString).range(of: "| A").location
        let reserved = try #require(try placement(of: textView, tableStart: start)).reserved
        #expect(hidden || abs(hostY - reserved) < 0.5, "the table's view is on screen at \(hostY), but its room is at \(reserved)")

        // Scrolled into view, the table is shown and exactly on its room.
        textView.scrollToEndOfDocument(nil)
        // Layout after a scroll finishes when it finishes, so wait for the table to land instead of guessing how long.
        _ = try await waitUntil {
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

@MainActor
struct DesktopBehaviorTests {
    private func find<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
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
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        for _ in 0..<8 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }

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
        try await Task.sleep(for: .milliseconds(150))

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
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        for _ in 0..<8 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }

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
        try await Task.sleep(for: .milliseconds(150))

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
        window.setContentSize(NSSize(width: 1000, height: 650))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let host = hostController.view

        func settle(_ ms: Int = 200) async throws {
            for _ in 0..<4 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(ms / 4))
            }
        }

        try await settle(400)
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let outline = try #require(find(NSOutlineView.self, in: host).first { $0.effectiveStyle == .sourceList })
        let notesTable = try #require(find(NSTableView.self, in: host).first { $0.effectiveStyle != .sourceList })

        // Select "Work" folder in the sidebar (row 4: section 0 header, All Notes, Unfiled, Folders header, Work, Personal, ...).
        #expect(outline.numberOfRows >= 6)
        outline.selectRowIndexes(IndexSet(integer: 4), byExtendingSelection: false)
        try await settle(300)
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
        try await settle(300)
        #expect(try context.fetch(FetchDescriptor<Note>()).count == 2)
        #expect(notesTable.numberOfRows == 3)

        // 2. Type and clear back to empty, then click the existing note row (row 2) -> empty draft is permanently deleted.
        let editorTextView = try #require(find(NSTextView.self, in: host).first)
        editorTextView.insertText("Temporary", replacementRange: editorTextView.selectedRange())
        try await settle(100)
        editorTextView.setSelectedRange(NSRange(location: 0, length: (editorTextView.string as NSString).length))
        editorTextView.deleteBackward(nil)
        try await settle(100)

        notesTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        try await settle(300)

        let afterClearing = try context.fetch(FetchDescriptor<Note>())
        #expect(afterClearing.count == 1)
        #expect(afterClearing.first?.id == existing.id)
        #expect(afterClearing.allSatisfy { $0.deletedAt == nil })

        // 3. Create another draft, type content, and switch away -> note is kept.
        try triggerNewNote()
        try await settle(300)
        let editor2 = try #require(find(NSTextView.self, in: host).first)
        editor2.insertText("Kept draft", replacementRange: editor2.selectedRange())
        try await settle(150)

        notesTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        try await settle(300)
        #expect(try context.fetch(FetchDescriptor<Note>()).filter { $0.deletedAt == nil }.count == 2)

        // 4. Create an empty draft in Work, switch to Personal folder (row 5) -> empty draft in Work is permanently deleted.
        try triggerNewNote()
        try await settle(300)
        #expect(try context.fetch(FetchDescriptor<Note>()).count == 3)

        outline.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
        try await settle(300)
        #expect(notesTable.numberOfRows == 0)
        let afterFolderSwitch = try context.fetch(FetchDescriptor<Note>())
        #expect(afterFolderSwitch.count == 2)
        #expect(afterFolderSwitch.allSatisfy { $0.deletedAt == nil })
        _ = personal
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
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        for _ in 0..<8 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }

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

        for _ in 0..<25 where (note.attachments ?? []).isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }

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

        for _ in 0..<25 where (note.attachments ?? []).count < 2 {
            try await Task.sleep(for: .milliseconds(50))
        }

        let imageAttachment = try #require(note.attachments?.first { $0.id != fileAttachment.id })
        let expectedImageMarkdown = AttachmentStore.markdown(for: imageAttachment)
        #expect(textView.string.contains(expectedImageMarkdown))
        #expect(note.body.contains(expectedImageMarkdown))
    }
}
#endif

#if canImport(UIKit)
private extension UITraitCollection {
    /// A color as 8-bit sRGB for these traits, which carry the level a sheet gives (elevated), unlike a bare style.
    func resolvedRGB(_ color: UIColor) -> (UInt8, UInt8, UInt8) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var components: [CGFloat] = [0, 0, 0, 1]
        if let converted = color.resolvedColor(with: self).cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
           let values = converted.components, values.count >= 3 {
            components = values
        }
        func byte(_ value: CGFloat) -> UInt8 { UInt8((max(0, min(1, value)) * 255).rounded()) }
        return (byte(components[0]), byte(components[1]), byte(components[2]))
    }
}
#endif
