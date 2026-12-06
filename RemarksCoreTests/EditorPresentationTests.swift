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
    func haloPixelCount(in snapshot: BitmapSnapshot, rows: ClosedRange<Int>, columns: ClosedRange<Int>,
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
    func compositedRGB(_ color: EditorColor, over background: (UInt8, UInt8, UInt8), dark: Bool) -> (UInt8, UInt8, UInt8) {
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

    func fixture(_ source: String) -> (NSTextContentStorage, LivePreviewController) {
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

    func components(_ color: EditorColor) -> [CGFloat] {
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
        try await waitForUIState {
            window.layoutIfNeeded()
            return box.commands?.insert != nil
        }
        #else
        let host = NSHostingView(rootView: Harness(note: note, box: box).modelContainer(store).frame(width: 520, height: 420))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await waitForUIState {
            window.layoutIfNeeded()
            return box.commands?.insert != nil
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

        try await waitForUIState { (note.attachments ?? []).count == 3 && commands.pastedFiles.isEmpty }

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

}
