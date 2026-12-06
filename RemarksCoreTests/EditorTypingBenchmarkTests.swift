import Testing
import Foundation
import SwiftUI
import SwiftData
import RemarksCore
@testable import Remarks
#if canImport(UIKit)
import UIKit

/// Baseline for the cost of one keystroke in a hosted editor, by note size. It prints numbers and checks none: it exists to
/// measure before and after a performance change (`AGENTS.md`), together with an Instruments trace of the same run.
/// Read the `BENCH` lines in the test log.
///
/// Off in normal runs: it takes about 35 s, and with it in the same process the WebKit renderer tests that run after it
/// report `.unavailable`. Run it on its own with `TEST_RUNNER_REMARKS_BENCHMARKS=1 xcodebuild test -only-testing:RemarksCoreTests/EditorTypingBenchmarkTests ...`,
/// or create the empty file `/tmp/remarks-benchmarks` (a simulator can read it) and run this suite from Xcode. Delete the file afterwards.
@Suite("Editor typing benchmark", .serialized, .enabled(if: ProcessInfo.processInfo.environment["REMARKS_BENCHMARKS"] != nil
    || FileManager.default.fileExists(atPath: "/tmp/remarks-benchmarks")))
@MainActor
struct EditorTypingBenchmarkTests {
    private static let keystrokes = 80

    private static func prose(characters: Int) -> String {
        let paragraph = "A paragraph of ordinary note text with **bold**, _italic_, and a [link](https://example.com) in it, long enough to wrap "
            + "across a couple of lines on a phone, so layout has real work to do for each one.\n\n"
        var body = "# Benchmark note\n\n"
        var index = 0
        while body.utf16.count < characters {
            body += index.isMultiple(of: 5) ? "- a list item \(index)\n- another item\n\n" : paragraph
            index += 1
        }
        return body
    }

    private static func codeBlocks(count: Int) -> String {
        var body = "# Code benchmark\n\n"
        for index in 0..<count {
            body += "Block \(index) explained.\n\n```swift\n"
            for line in 0..<10 { body += "let value\(index)_\(line) = compute(\(line)) // line \(line)\n" }
            body += "```\n\n"
        }
        return body
    }

    @Test("Typing at the end of a note: per-keystroke cost by note size (benchmark, prints only)", arguments: [
        ("small, 2k characters", 2_000, false),
        ("medium, 50k characters", 50_000, false),
        ("large, 200k characters", 200_000, false),
        ("60 code blocks", 0, true),
    ])
    func typingCost(label: String, characters: Int, codeHeavy: Bool) async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let body = codeHeavy ? Self.codeBlocks(count: 60) : Self.prose(characters: characters)
        let note = library.createNote(body: body)
        try store.mainContext.save()

        let host = UIHostingController(rootView: NoteEditor(note: note).modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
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
        func settle() {
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            window.layoutIfNeeded()
        }

        let clock = ContinuousClock()
        let loadStart = clock.now
        for _ in 0..<10 { settle() }
        let textView = try #require(findTextView(in: host.view))
        let loadMilliseconds = Self.milliseconds(clock.now - loadStart)

        textView.selectedRange = NSRange(location: textView.textStorage.length, length: 0)
        var samples: [Double] = []
        for _ in 0..<Self.keystrokes {
            let start = clock.now
            textView.insertText("a")
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
            samples.append(Self.milliseconds(clock.now - start))
        }
        let sorted = samples.sorted()
        let median = sorted[sorted.count / 2]
        let p95 = sorted[Int(Double(sorted.count) * 0.95)]
        let total = samples.reduce(0, +)
        print(String(format: "BENCH %@ | chars=%d | load+settle=%.0f ms | keystroke median=%.2f ms p95=%.2f ms max=%.2f ms | total=%.0f ms",
                     label, textView.textStorage.length, loadMilliseconds, median, p95, sorted.last ?? 0, total))
        #expect(textView.textStorage.length > 0)
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }
}
#endif
