import Testing
import RemarksCore
@testable import Remarks

/// The Ligatures setting only does something in fonts that have ligatures, so the settings screen asks the font.
@Suite("Code font ligatures")
@MainActor
struct CodeFontLigatureTests {
    @Test("A code font reports ligature support only when the font itself has ligatures to switch off", arguments: [
        ("fira-code", true),
        ("jetbrains-mono", true),
        ("ibm-plex-mono", false),
        ("system", false),
        ("menlo", false),
        ("courier-new", false),
    ])
    func supportFollowsTheFont(id: String, expected: Bool) throws {
        _ = BundledFonts.register()
        let option = try #require(CodeFonts.all.first { $0.id == id })
        #expect(EditorTheme.supportsLigatures(option.choice) == expected)
    }

    @Test("The Ligatures toggle shows off for a font without ligatures, even when the saved setting is on", arguments: [
        ("fira-code", true, true),
        ("fira-code", false, false),
        ("ibm-plex-mono", true, false),
        ("ibm-plex-mono", false, false),
    ])
    func toggleShowsOffWithoutSupport(id: String, saved: Bool, shown: Bool) throws {
        _ = BundledFonts.register()
        let option = try #require(CodeFonts.all.first { $0.id == id })
        var settings = AppearanceSettings()
        settings.codeFont = option.choice
        settings.codeLigatures = saved
        #expect(EditorTheme.showsLigaturesOn(settings) == shown)
    }
}
