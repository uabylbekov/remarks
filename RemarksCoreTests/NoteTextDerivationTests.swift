import Foundation
import Testing
@testable import RemarksCore

/// The title and snippet shown in the list come from the top of a note, and are derived on every keystroke.
@Suite("Note title and snippet")
struct NoteTextDerivationTests {
    fileprivate struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let body: String
        let title: String
        let snippet: String
        var testDescription: String { name }
    }

    private static let cases: [Case] = [
        Case(name: "an empty note has no title or snippet", body: "", title: "", snippet: ""),
        Case(name: "a single line is only the title", body: "Just a title", title: "Just a title", snippet: ""),
        Case(name: "heading marks are dropped from the title", body: "# Heading\nBody text here", title: "Heading", snippet: "Body text here"),
        Case(name: "blank lines before the first text are skipped", body: "\n\n  \n# Late title\nafter", title: "Late title", snippet: "after"),
        Case(name: "fence marker lines are skipped and the code is kept as text", body: "```swift\nlet a = 1\n```\nAfter", title: "let a = 1", snippet: "After"),
        Case(name: "a tilde fence works like a backtick fence", body: "~~~\ncode\n~~~\nlast", title: "code", snippet: "last"),
        Case(name: "an unclosed fence keeps everything after it as code", body: "```\nstill code\nmore", title: "still code", snippet: "more"),
        Case(name: "a table reads as its cells and its separator row is skipped", body: "| A | B |\n| --- | --- |\n| 1 | 2 |\ntext after", title: "A B", snippet: "1 2 text after"),
        Case(name: "an attachment line reads as its name", body: "Trip\n![Beach](attachment://6F1B2C3D-0000-4000-8000-000000000001)\nSunny", title: "Trip", snippet: "Beach Sunny"),
        Case(name: "list, task, quote and number marks are dropped", body: "- [ ] task one\n- [x] done\n> quote\n1. first\n2) second", title: "task one", snippet: "done quote first second"),
        Case(name: "inline marks are dropped and a link keeps its label", body: "**bold** _it_ `code` [label](https://x.dev) ~~s~~\nnext **line**", title: "bold it code label s", snippet: "next line"),
        Case(name: "inside a fence inline marks are kept as typed", body: "Title\n```\ncode **not bold**\n```\nafter **bold**", title: "Title", snippet: "code **not bold** after bold"),
        Case(name: "a title is cut at 200 characters", body: String(repeating: "t", count: 300) + "\nbody", title: String(repeating: "t", count: 200), snippet: "body"),
        Case(name: "the snippet stops after the line that reaches 200 characters", body: String(repeating: "a", count: 120) + "\n" + String(repeating: "b", count: 120) + "\n" + String(repeating: "c", count: 120) + "\nlast",
             title: String(repeating: "a", count: 120), snippet: String(repeating: "b", count: 120) + " " + String(repeating: "c", count: 79)),
        Case(name: "many short lines fill the snippet up to the limit", body: (1...60).map { "w\($0)" }.joined(separator: "\n"), title: "w1", snippet: (2...53).map { "w\($0)" }.joined(separator: " ")),
        Case(name: "the snippet is cut at exactly 200 characters", body: "T\n" + String(repeating: "x", count: 198) + "\nnext", title: "T", snippet: String(repeating: "x", count: 198) + " n"),
        Case(name: "accents and emoji are kept", body: "Café ☕️\nNaïve text 🙂\ne\u{301}clair", title: "Café ☕️", snippet: "Naïve text 🙂 éclair"),
        Case(name: "lines with only marks are skipped when they have nothing after the mark", body: "#\n>\n-\n", title: "-", snippet: ""),
        Case(name: "Windows line endings (CRLF) separate lines like newlines do", body: "Title\r\nBody\r\nMore", title: "Title", snippet: "Body More"),
        Case(name: "old Mac line endings (a lone CR) separate lines", body: "Title\rBody\rMore", title: "Title", snippet: "Body More"),
        Case(name: "the Unicode line separator separates lines", body: "Title\u{2028}Body", title: "Title", snippet: "Body"),
        Case(name: "fences and tables work with CRLF line endings", body: "```\r\ncode\r\n```\r\n| A | B |\r\n| - | - |\r\n| 1 | 2 |", title: "code", snippet: "A B 1 2"),
    ]

    @Test("The title and snippet follow the rules for every kind of line", arguments: cases)
    fileprivate func derivesTitleAndSnippet(_ item: Case) {
        let derived = NoteText.derive(from: item.body)
        #expect(derived.title == item.title)
        #expect(derived.snippet == item.snippet)
    }

    @Test("A note that starts with a picture is found with any kind of line ending", arguments: ["\n", "\r\n", "\r"])
    func leadingPictureIgnoresLineEnding(ending: String) {
        let id = UUID()
        let body = "![Beach](attachment://\(id))\(ending)Sunny day"
        #expect(NoteText.leadingImageID(in: body) == id)
    }

    /// 40,000 paragraphs, about 3 MB. Only the top of the note decides the title and snippet.
    private static let hugeBody: String = {
        let paragraph = "A paragraph of ordinary text with **bold**, _italic_, `code`, and a [link](https://example.com) in it.\n"
        return "# Huge note\n" + String(repeating: paragraph, count: 40_000)
    }()

    @Test("Deriving from a huge note does not read the whole note")
    func costDoesNotGrowWithTheNote() {
        let clock = ContinuousClock()
        let start = clock.now
        let derived = NoteText.derive(from: Self.hugeBody)
        let elapsed = clock.now - start
        #expect(derived.title == "Huge note")
        #expect(!derived.snippet.isEmpty)
        // The whole note takes about a second to scan. Reading the top takes microseconds, so this limit is far above noise.
        #expect(elapsed < .milliseconds(50), "took \(elapsed)")
    }

    @Test("A huge note has the same title and snippet as its first lines alone")
    func onlyTheTopMatters() {
        let head = Self.hugeBody.split(separator: "\n", maxSplits: 20, omittingEmptySubsequences: false).prefix(20).joined(separator: "\n")
        let whole = NoteText.derive(from: Self.hugeBody)
        let top = NoteText.derive(from: head)
        #expect(whole.title == top.title)
        #expect(whole.snippet == top.snippet)
    }
}
