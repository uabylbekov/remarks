import SwiftUI
import RemarksCore

#if canImport(UIKit)
import UIKit
typealias EditorFont = UIFont
typealias EditorColor = UIColor
#elseif canImport(AppKit)
import AppKit
typealias EditorFont = NSFont
typealias EditorColor = NSColor
#endif

/// Fonts and colors used by the editor. Fonts, size, and the code theme come from the user's appearance
/// settings (Spec 11). Colors adapt to light, dark, and Increase Contrast.
@MainActor
enum EditorTheme {
    /// Pre-resolved fonts, paragraph style, and dynamic colors for one appearance revision and base size.
    private struct Cache {
        let revision: Int
        let baseProseSize: CGFloat
        let proseFont: EditorFont
        let codeFont: EditorFont
        let fenceFont: EditorFont
        let bodyParagraphStyle: NSParagraphStyle
        let proseLineSpacing: CGFloat
        let codeLineSpacing: CGFloat
        let lineHeight: CGFloat
        let headingFonts: [EditorFont]
        let codeBackground: EditorColor
        let codeTextColor: EditorColor
        let scopeColors: [SyntaxScope: EditorColor]
        let scopeFonts: [SyntaxScope: EditorFont]
        /// One shared shadow per glowing scope. A shadow per token made coloring a large block slow (see `glow(for:)`).
        let scopeGlows: [SyntaxScope: NSShadow]
    }

    private static var cached: Cache?

    private static var settings: AppearanceSettings { AppearanceModel.shared.settings }

    // MARK: Fonts

    /// The size body text uses before the user's size setting. On iOS it follows Dynamic Type.
    private static var baseProseSize: CGFloat {
        #if canImport(UIKit)
        UIFont.preferredFont(forTextStyle: .body).pointSize
        #else
        NSFont.systemFontSize + 1
        #endif
    }

    private static var current: Cache {
        let revision = AppearanceModel.shared.revision
        let baseSize = baseProseSize
        if let cached, cached.revision == revision, cached.baseProseSize == baseSize {
            return cached
        }
        let settings = AppearanceModel.shared.settings
        let proseSize = baseSize * settings.sizeScale
        let prose = font(for: settings.textFont, size: proseSize)
        let code = codeFont(size: proseSize * 0.92, settings: settings)
        let fence = codeFont(size: code.pointSize * 0.8, settings: settings)
        let style = NSMutableParagraphStyle()
        // Use `lineHeightMultiple` instead of `lineSpacing`: TextKit 2 adds `lineSpacing` only below filled lines
        // and expands/shifts empty-line carets, causing the caret to jump vertically when typing the first character.
        style.lineHeightMultiple = settings.lineHeight
        let proseLineHeight = prose.ascender - prose.descender + prose.leading
        let codeLineHeight = code.ascender - code.descender + code.leading
        let scales: [CGFloat] = [1.7, 1.45, 1.25, 1.1, 1.0, 1.0]
        let headings = scales.map { traited(font(for: settings.textFont, size: proseSize * $0), bold: true) }
        let codeBg = color(settings.codeTheme.background)
        let codeText = color(settings.codeTheme.text)
        var scopes: [SyntaxScope: EditorColor] = [:]
        var scopeFonts: [SyntaxScope: EditorFont] = [:]
        var scopeGlows: [SyntaxScope: NSShadow] = [:]
        for scope in SyntaxScope.allCases {
            if glows(scope, in: settings) {
                scopeGlows[scope] = makeGlow(color: settings.codeTheme.style(for: scope)?.color ?? settings.codeTheme.text)
            }
            if let tokenStyle = settings.codeTheme.style(for: scope) {
                scopes[scope] = color(tokenStyle.color)
                if tokenStyle.bold || tokenStyle.italic {
                    scopeFonts[scope] = traited(code, bold: tokenStyle.bold, italic: tokenStyle.italic)
                }
            } else {
                scopes[scope] = codeText
            }
        }
        let next = Cache(
            revision: revision,
            baseProseSize: baseSize,
            proseFont: prose,
            codeFont: code,
            fenceFont: fence,
            bodyParagraphStyle: style.copy() as? NSParagraphStyle ?? style,
            proseLineSpacing: proseLineHeight * settings.lineSpacing,
            codeLineSpacing: codeLineHeight * settings.lineSpacing,
            lineHeight: settings.lineHeight,
            headingFonts: headings,
            codeBackground: codeBg,
            codeTextColor: codeText,
            scopeColors: scopes,
            scopeFonts: scopeFonts,
            scopeGlows: scopeGlows
        )
        cached = next
        return next
    }

    private static var proseSize: CGFloat { baseProseSize * settings.sizeScale }

    /// Side of the circular Copy button on a code block, scaled like the text beside it: Dynamic Type on iOS, then the
    /// user's size setting.
    static var copyButtonSide: CGFloat {
        #if canImport(UIKit)
        let base = UIFontMetrics(forTextStyle: .body).scaledValue(for: 20)
        #else
        let base: CGFloat = 20
        #endif
        return base * settings.sizeScale
    }

    /// Side of the area that responds to a touch on a Copy button of the given circle size. A finger needs at least 44 pt
    /// (Human Interface Guidelines), which is more than the circle, so the area extends past it; a pointer needs only the
    /// circle.
    static func copyButtonHitSide(circle: CGFloat) -> CGFloat {
        #if os(iOS)
        max(44, circle + 2 * LivePreviewController.copyButtonInset)
        #else
        circle
        #endif
    }

    static var proseFont: EditorFont { current.proseFont }

    static var codeFont: EditorFont { current.codeFont }

    /// The smaller code font used for fenced block delimiters (` ```swift `).
    static var fenceFont: EditorFont { current.fenceFont }

    /// Height of a fence row's line of text.
    static var fenceLineHeight: CGFloat {
        let font = fenceFont
        return ceil(font.ascender - font.descender + font.leading)
    }

    /// Complete base attributes for ordinary prose so newly inserted text never falls back to default 12pt black.
    static var bodyAttributes: [NSAttributedString.Key: Any] {
        [
            .font: proseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: bodyParagraphStyle,
        ]
    }

    /// The code font scaled down, for tables that are wider than the text.
    static func codeFont(scale: CGFloat) -> EditorFont {
        codeFont(size: proseSize * 0.92 * scale, settings: settings)
    }

    /// The code font at a size, with ligatures switched off when the setting says so.
    private static func codeFont(size: CGFloat, settings: AppearanceSettings) -> EditorFont {
        let base = font(for: settings.codeFont, size: size)
        return settings.codeLigatures ? base : withoutLigatures(base)
    }

    /// Whether the font has contextual alternates (how Fira Code and JetBrains Mono build `->` and `!=`) to switch off.
    /// Read from the font itself, so a font that is added or missing on a device needs no list of its own.
    static func supportsLigatures(_ choice: FontChoice) -> Bool {
        let features = CTFontCopyFeatures(font(for: choice, size: 12) as CTFont) as? [[String: Any]] ?? []
        return features.contains { ($0[kCTFontFeatureTypeIdentifierKey as String] as? Int) == kContextualAlternatesType }
    }

    /// What the Ligatures toggle shows: on only when the saved choice is on and the font has ligatures. The saved choice itself is kept.
    static func showsLigaturesOn(_ settings: AppearanceSettings) -> Bool {
        settings.codeLigatures && supportsLigatures(settings.codeFont)
    }

    /// Fira Code and JetBrains Mono build their symbols (`->`, `!=`) from contextual alternates, so both that and the
    /// common ligature feature are turned off.
    private static func withoutLigatures(_ font: EditorFont) -> EditorFont {
        #if canImport(UIKit)
        let (type, selector) = (EditorFontDescriptor.FeatureKey.type, EditorFontDescriptor.FeatureKey.selector)
        #else
        let (type, selector) = (EditorFontDescriptor.FeatureKey.typeIdentifier, EditorFontDescriptor.FeatureKey.selectorIdentifier)
        #endif
        let features: [[EditorFontDescriptor.FeatureKey: Int]] = [
            [type: kContextualAlternatesType, selector: kContextualAlternatesOffSelector],
            [type: kLigaturesType, selector: kCommonLigaturesOffSelector],
        ]
        let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: features])
        #if canImport(UIKit)
        return UIFont(descriptor: descriptor, size: font.pointSize)
        #else
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        #endif
    }

    /// The paragraph style for ordinary text: applies the line height multiplier uniformly to empty and filled lines.
    /// Lines that the live preview styles itself (code, tables, attachments) set their own.
    static var bodyParagraphStyle: NSParagraphStyle { current.bodyParagraphStyle }

    /// Line height multiplier from appearance settings (`1.0` to `2.0`).
    static var lineHeight: CGFloat { current.lineHeight }

    /// Extra vertical spacing between lines for SwiftUI `Text` previews matching `bodyParagraphStyle`.
    static var proseLineSpacing: CGFloat { current.proseLineSpacing }

    /// Extra vertical spacing between code lines for SwiftUI `Text` previews matching `lineHeight`.
    static var codeLineSpacing: CGFloat { current.codeLineSpacing }

    /// Heading level 1 to 6. Levels 5 and 6 stay at body size.
    static func headingFont(level: Int) -> EditorFont {
        current.headingFonts[min(max(level, 1), 6) - 1]
    }

    /// Inline code: the code font, slightly smaller than the surrounding text.
    static func inlineCodeFont(matching font: EditorFont) -> EditorFont {
        codeFont(size: font.pointSize * 0.92, settings: settings)
    }

    /// Builds a font from a saved choice. A font that is missing on this device falls back to the system font (F4).
    static func font(for choice: FontChoice, size: CGFloat) -> EditorFont {
        switch choice {
        case .system:
            return .systemFont(ofSize: size)
        case .design(.monospaced):
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        case .design(let design):
            let base = EditorFont.systemFont(ofSize: size)
            let systemDesign: EditorFontDescriptor.SystemDesign = design == .serif ? .serif : .rounded
            #if canImport(UIKit)
            return base.fontDescriptor.withDesign(systemDesign).map { UIFont(descriptor: $0, size: size) } ?? base
            #else
            return base.fontDescriptor.withDesign(systemDesign).flatMap { NSFont(descriptor: $0, size: size) } ?? base
            #endif
        case .custom(let postScriptName, _):
            return EditorFont(name: postScriptName, size: size) ?? .systemFont(ofSize: size)
        }
    }

    /// Whether a saved choice can be used on this device.
    static func isAvailable(_ choice: FontChoice) -> Bool {
        if case .custom(let postScriptName, _) = choice {
            return EditorFont(name: postScriptName, size: 12) != nil
        }
        return true
    }

    /// The same font with bold and/or italic added. Returns the font unchanged if the face does not exist.
    static func traited(_ font: EditorFont, bold: Bool = false, italic: Bool = false) -> EditorFont {
        #if canImport(UIKit)
        var traits = font.fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
        #else
        var traits = font.fontDescriptor.symbolicTraits
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
        #endif
    }

    // MARK: Colors

    static var baseColor: EditorColor {
        #if canImport(UIKit)
        .label
        #else
        .labelColor
        #endif
    }

    /// Used for the fence lines while they are visible.
    static var dimColor: EditorColor {
        #if canImport(UIKit)
        .secondaryLabel
        #else
        .secondaryLabelColor
        #endif
    }

    static var linkColor: EditorColor {
        #if canImport(UIKit)
        .link
        #else
        .linkColor
        #endif
    }

    /// The editor's background: the system color.
    static var editorBackground: EditorColor {
        #if canImport(UIKit)
        .systemBackground
        #else
        .textBackgroundColor
        #endif
    }

    /// The system accent color, for checkboxes and attachment icons.
    static var accentColor: EditorColor {
        #if canImport(UIKit)
        .tintColor
        #else
        .controlAccentColor
        #endif
    }

    /// Whether the system's Increase Contrast accessibility setting is enabled.
    static var increaseContrast: Bool {
        #if canImport(UIKit)
        UIAccessibility.isDarkerSystemColorsEnabled
        #else
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        #endif
    }

    /// The color of a bullet mark: the accent color when it stands out enough against the editor background, otherwise the
    /// dim color, and the primary text color under Increase Contrast (the rule is `ListMarkerTint`). Dynamic, so it follows
    /// light and dark appearance and a changed system accent without restyling the note.
    static let listMarkerColor: EditorColor = {
        #if canImport(UIKit)
        UIColor { traits in
            let accent = accentColor.resolvedColor(with: traits)
            let background = editorBackground.resolvedColor(with: traits)
            switch ListMarkerTint.bullet(accent: rgb(of: accent), background: rgb(of: background),
                                         increaseContrast: traits.accessibilityContrast == .high) {
            case .accent: return accent
            case .secondary: return dimColor.resolvedColor(with: traits)
            case .primary: return baseColor.resolvedColor(with: traits)
            }
        }
        #else
        NSColor(name: nil) { appearance in
            var result = NSColor.secondaryLabelColor
            appearance.performAsCurrentDrawingAppearance {
                // Concrete colors, resolved for this appearance, so nothing downstream resolves them a second time.
                let accent = accentColor.usingColorSpace(.sRGB) ?? accentColor
                let background = editorBackground.usingColorSpace(.sRGB) ?? editorBackground
                switch ListMarkerTint.bullet(accent: rgb(of: accent), background: rgb(of: background),
                                             increaseContrast: increaseContrast) {
                case .accent: result = accent
                case .secondary: result = dimColor.usingColorSpace(.sRGB) ?? dimColor
                case .primary: result = baseColor.usingColorSpace(.sRGB) ?? baseColor
                }
            }
            return result
        }
        #endif
    }()

    private static func rgb(of color: EditorColor) -> RGB {
        #if canImport(UIKit)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGB(red: Double(r), green: Double(g), blue: Double(b))
        #else
        let srgb = color.usingColorSpace(.sRGB) ?? color
        return RGB(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent))
        #endif
    }

    /// Hairline border and divider color that strengthens under Increase Contrast.
    static var separatorColor: EditorColor {
        if increaseContrast { return baseColor.withAlphaComponent(0.5) }
        #if canImport(UIKit)
        return .separator
        #else
        return .separatorColor
        #endif
    }

    /// White or black foreground guaranteeing high contrast over `background`, preferring white in
    /// light mode and black in dark mode unless contrast requires switching.
    static func contrastingForeground(over background: EditorColor) -> EditorColor {
        #if canImport(UIKit)
        let resolved = background.resolvedColor(with: .current)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        let isDark = UITraitCollection.current.userInterfaceStyle == .dark
        #else
        guard let srgb = background.usingColorSpace(.sRGB) else { return .white }
        let (r, g, b) = (srgb.redComponent, srgb.greenComponent, srgb.blueComponent)
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #endif
        let fg = RGB(red: Double(r), green: Double(g), blue: Double(b)).contrastingForeground(preferringDark: isDark)
        return EditorColor(red: fg.red, green: fg.green, blue: fg.blue, alpha: 1)
    }

    /// The code theme's background, for code blocks and inline code.
    static var codeBackground: EditorColor { current.codeBackground }

    /// The code theme's plain text color, for code that has no token color.
    static var codeTextColor: EditorColor { current.codeTextColor }

    /// Highlight color for inline code spans, drawn over `codeBackground` from the active code theme.
    static var inlineCodeColor: EditorColor { color(for: .keyword) }

    static func color(for scope: SyntaxScope) -> EditorColor {
        current.scopeColors[scope] ?? current.codeTextColor
    }

    /// Whether the active theme glows tokens of this scope. Comments stay quiet so code reads against them.
    static func glows(_ scope: SyntaxScope) -> Bool {
        glows(scope, in: settings)
    }

    private static func glows(_ scope: SyntaxScope, in settings: AppearanceSettings) -> Bool {
        settings.codeTheme.id == CodeTheme.synthwave.id && scope != .comment
    }

    /// The one rule for when glow is drawn, shared by the editor's shadow and the settings preview.
    static func glowVisible(isDark: Bool, increaseContrast: Bool) -> Bool {
        !increaseContrast
    }

    /// Native attributed-text shadows keep the neon effect in display paragraphs, away from stored Markdown.
    ///
    /// The shadow is shared per scope and appearance revision, not built per token. Measured with 3,200 tokens: a shadow per
    /// token took about 3 s to apply (it grew faster than linearly, because every run held a distinct object), and a shared
    /// one 3 ms.
    static func glow(for scope: SyntaxScope, increaseContrast: Bool? = nil) -> NSShadow? {
        guard !(increaseContrast ?? Self.increaseContrast) else { return nil }
        return current.scopeGlows[scope]
    }

    static func glowOpacity(isDark: Bool) -> Double {
        isDark ? 0.7 : 0.25
    }

    private static func makeGlow(color: ThemeColor) -> NSShadow {
        let light = EditorColor(red: color.light.red, green: color.light.green, blue: color.light.blue, alpha: glowOpacity(isDark: false))
        let dark = EditorColor(red: color.dark.red, green: color.dark.green, blue: color.dark.blue, alpha: glowOpacity(isDark: true))
        let shadow = NSShadow()
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = 4
        #if canImport(UIKit)
        shadow.shadowColor = UIColor { traits in
            guard traits.accessibilityContrast != .high else { return .clear }
            return traits.userInterfaceStyle == .dark ? dark : light
        }
        #else
        shadow.shadowColor = NSColor(name: nil) { appearance in
            guard !Self.increaseContrast else { return .clear }
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
        #endif
        return shadow
    }

    /// Bold/italic code font variant for syntax scopes whose theme style sets font traits, or nil for regular code font.
    static func font(for scope: SyntaxScope) -> EditorFont? {
        current.scopeFonts[scope]
    }

    /// A color that switches between the theme's light and dark variants with the appearance.
    static func color(_ themeColor: ThemeColor) -> EditorColor {
        func make(_ rgb: RGB) -> EditorColor {
            EditorColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        }
        #if canImport(UIKit)
        return UIColor { $0.userInterfaceStyle == .dark ? make(themeColor.dark) : make(themeColor.light) }
        #else
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? make(themeColor.dark) : make(themeColor.light)
        }
        #endif
    }
}

#if canImport(UIKit)
typealias EditorFontDescriptor = UIFontDescriptor
#else
typealias EditorFontDescriptor = NSFontDescriptor
#endif
