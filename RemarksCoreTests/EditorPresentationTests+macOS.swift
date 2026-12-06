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
