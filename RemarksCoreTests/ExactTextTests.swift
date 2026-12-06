import Foundation
import SwiftData
import Testing
@testable import RemarksCore

/// The editor asks "did this text change?" on every keystroke, and Swift's `==` is slow and too forgiving for that.
@Suite("Exact text comparison")
struct ExactTextTests {
    @Test("Identical text is equal", arguments: ["", "a", "Hello, world", "Café ☕️ 🙂", "line one\nline two\r\nline three"])
    func identicalTextIsEqual(text: String) {
        let copy = String(decoding: Array(text.utf8), as: UTF8.self)
        #expect(ExactText.areEqual(text, copy))
    }

    @Test("Text that differs is not equal", arguments: [("a", "b"), ("abc", "abd"), ("abc", "ab"), ("", " "), ("Café", "Cafe"), ("a\n", "a\r\n")])
    func differentTextIsNotEqual(pair: (String, String)) {
        #expect(!ExactText.areEqual(pair.0, pair.1))
    }

    @Test("The same letter written two ways is a different text, though Swift treats the two as equal")
    func canonicallyEquivalentTextIsNotEqual() {
        let precomposed = "caf\u{00E9}"
        let decomposed = "cafe\u{0301}"
        #expect(precomposed == decomposed, "this is what makes `==` the wrong question for a note's stored text")
        #expect(!ExactText.areEqual(precomposed, decomposed))
    }

    @Test("Text bridged from an NSString is compared by its characters")
    func bridgedTextIsEqual() {
        let native = "A note with an accent: caf\u{00E9} and an emoji 🙂"
        let bridged = NSMutableString(string: native) as String
        #expect(ExactText.areEqual(native, bridged))
        #expect(!ExactText.areEqual(native + "!", bridged))
    }

    @MainActor
    @Test("Saving a note whose letters were only respelled still changes the stored text")
    func settingARespelledBodyChangesTheNote() throws {
        let context = ModelContext(try NotesStore.makeContainer(inMemory: true))
        let note = Library(context: context).createNote(body: "caf\u{00E9}")
        let stored = note.body
        note.setBody("cafe\u{0301}")
        #expect(note.body.unicodeScalars.map(\.value) == "cafe\u{0301}".unicodeScalars.map(\.value))
        #expect(note.body.unicodeScalars.map(\.value) != stored.unicodeScalars.map(\.value))
    }

    @Test("Text from an NSString becomes a native string with the same characters", arguments: [
        "", "a", "Hello, world", "caf\u{00E9} and cafe\u{0301}", "emoji 🙂 and ☕️", "line one\nline two\r\nline three", "has a nul \u{0} inside",
    ])
    func bridgedTextBecomesNative(text: String) {
        let bridged = NSMutableString(string: text) as String
        let native = ExactText.native(bridged)
        #expect(native.isContiguousUTF8)
        #expect(Array(native.utf8) == Array(text.utf8))
    }

    @Test("Text that is not valid UTF-8 still comes through, with the broken part replaced")
    func invalidSurrogateDoesNotLoseTheRest() {
        let units: [unichar] = [0x61, 0xD800, 0x62]
        let bridged = NSString(characters: units, length: units.count) as String
        let native = ExactText.native(bridged)
        #expect(native.hasPrefix("a"))
        #expect(native.hasSuffix("b"))
    }

    @Test("Converting a huge bridged text is fast")
    func convertingHugeTextIsFast() {
        let unit = "caf\u{00E9} 🙂 note text\n"
        let bridged = NSMutableString(string: String(repeating: unit, count: 150_000)) as String
        let clock = ContinuousClock()
        let start = clock.now
        let native = ExactText.native(bridged)
        let elapsed = clock.now - start
        #expect(native.utf8.count > 3_000_000)
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
    }

    @Test("Comparing huge texts does not take as long as reading them as characters")
    func costIsALinearByteComparison() {
        // About 2 MB with accents, so Swift's `==` would normalize every character. Two separate copies, so they are not the same storage.
        let unit = "caf\u{00E9} 🙂 "
        let first = String(repeating: unit, count: 200_000)
        let second = String(decoding: Array(first.utf8), as: UTF8.self)
        let clock = ContinuousClock()
        let start = clock.now
        let equal = ExactText.areEqual(first, second)
        let elapsed = clock.now - start
        #expect(equal)
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
    }
}
