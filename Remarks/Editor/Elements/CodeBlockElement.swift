import SwiftUI
import RemarksCore

/// A fenced block: three backticks, a language, lines of code, three backticks. It uses monospace text and syntax
/// colors on a rounded card in the active code theme's background. Its lines are never read as Markdown.
struct CodeBlockElement: MarkdownElement {
    /// Blocks longer than this are shown without syntax colors, so typing in a huge block stays smooth.
    static let highlightLimit = 60_000

    /// Layout depends only on what a line is (an opening fence, a closing fence, or code), never on where the caret is,
    /// what the neighboring lines hold, or whether it is the last line. Those change while typing, and anything that
    /// depended on them would move the text under the caret. Visible syntax remains stable during selection changes.
    func style(_ paragraph: NSMutableAttributedString, line: ElementLine, services: ElementServices) -> Bool {
        guard case .code(let block) = line.block.kind else { return false }
        let full = NSRange(location: 0, length: paragraph.length)
        let isOpen = line.range.location == block.open.location
        let isClose = block.close.map { line.range.location == $0.location } ?? false
        let isFence = isOpen || isClose

        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = LivePreviewController.codeInset
        style.headIndent = LivePreviewController.codeInset
        style.tailIndent = isOpen ? -LivePreviewController.copyButtonReserve : -LivePreviewController.codeInset
        // Native fragment margins separate code from the surrounding prose.
        style.paragraphSpacing = isOpen ? LivePreviewController.fenceGap : 0

        paragraph.addAttribute(.font, value: EditorTheme.codeFont, range: full)
        paragraph.addAttribute(LivePreviewController.blockMarkerKey, value: 1, range: full)

        if isFence {
            style.minimumLineHeight = EditorTheme.fenceLineHeight
            paragraph.addAttributes([.font: EditorTheme.fenceFont, .foregroundColor: EditorTheme.dimColor], range: full)
            if isOpen, !block.language.isEmpty {
                let text = paragraph.string as NSString
                let language = text.range(of: block.language, options: .caseInsensitive)
                if language.location != NSNotFound {
                    paragraph.addAttribute(.foregroundColor, value: EditorTheme.codeTextColor, range: language)
                }
            }
        } else {
            // Keep the language row compact while applying the code line height multiplier uniformly to empty and filled lines.
            style.lineHeightMultiple = EditorTheme.lineHeight
            paragraph.addAttribute(.foregroundColor, value: EditorTheme.codeTextColor, range: full)
            Self.applySyntaxColors(to: paragraph, range: line.range, tokens: services.syntaxTokens(for: block))
        }
        // Attributed strings retain paragraph styles; finish configuring it before publishing an immutable copy.
        paragraph.addAttribute(.paragraphStyle, value: style.copy(), range: full)
        return true
    }

    /// Colors and font traits come from the display layer, so the stored text is never touched and typing never triggers a rewrite.
    static func applySyntaxColors(to paragraph: NSMutableAttributedString, range: NSRange, tokens: [SyntaxToken]) {
        // Tokens are sorted by position, so find the first one that can reach this line and stop at the first past it.
        var low = 0, high = tokens.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(tokens[middle].range) > range.location { high = middle } else { low = middle + 1 }
        }
        for token in tokens[low...] {
            if token.range.location >= NSMaxRange(range) { break }
            let overlap = NSIntersectionRange(token.range, range)
            guard overlap.length > 0 else { continue }
            let local = NSRange(location: overlap.location - range.location, length: overlap.length)
            paragraph.addAttribute(.foregroundColor, value: EditorTheme.color(for: token.scope), range: local)
            if let glow = EditorTheme.glow(for: token.scope) {
                paragraph.addAttribute(.shadow, value: glow, range: local)
            }
            if let font = EditorTheme.font(for: token.scope) {
                paragraph.addAttribute(.font, value: font, range: local)
            }
        }
    }
}

// MARK: - Layout

/// Draws the rounded background card behind code blocks and incomplete text-mode tables, aligned with text margins.
final class CodeBlockFragment: NSTextLayoutFragment {
    static let cornerRadius: CGFloat = 10
    /// Interior edges overlap slightly so adjacent lines show no hairline seam at fractional line heights.
    private static let seamOverlap: CGFloat = 0.5
    weak var controller: LivePreviewController?

    private var row: LivePreviewController.BlockRow {
        controller?.blockRow(for: textElement) ?? .init(isFirst: true, isLast: true, isUnclosed: false, isCode: false)
    }

    private var padding: CGFloat {
        textLayoutManager?.textContainer?.lineFragmentPadding ?? 5
    }

    private var containerWidth: CGFloat {
        let width = textLayoutManager?.textContainer?.size.width ?? 0
        return (width.isFinite && width > 2 * padding) ? width : layoutFragmentFrame.width
    }

    /// TextKit reserves these margins before computing line and caret geometry.
    /// Paragraph spacing alone is insufficient: the first paragraph can omit spacing before it.
    override var topMargin: CGFloat {
        guard row.isFirst else { return 0 }
        return LivePreviewController.cardMargin
            + (row.isCode ? LivePreviewController.openingRowTopPadding : LivePreviewController.cardPadding)
    }

    override var bottomMargin: CGFloat {
        row.isLast ? LivePreviewController.cardMargin + LivePreviewController.cardPadding : 0
    }

    /// Card geometry in fragment-local coordinates, aligned with the leading and trailing text margins.
    var cardBounds: CGRect {
        let frame = layoutFragmentFrame
        let top = row.isFirst ? LivePreviewController.cardMargin : 0
        // A closed final paragraph at EOF can include an extra empty line fragment for the prose line below.
        // Keep that empty line outside the card while retaining the card's bottom padding below the closing row.
        let bottom: CGFloat
        if row.isLast, !row.isUnclosed,
           textLineFragments.last?.characterRange.length == 0,
           let last = textLineFragments.last(where: { $0.characterRange.length > 0 }) {
            bottom = last.typographicBounds.maxY + LivePreviewController.cardPadding
        } else {
            bottom = frame.height - (row.isLast ? LivePreviewController.cardMargin : 0)
        }
        return CGRect(
            x: padding - frame.minX,
            y: top,
            width: max(0, containerWidth - 2 * padding),
            height: max(0, bottom - top)
        )
    }

    private var drawBounds: CGRect {
        let bounds = cardBounds
        let extendUp = row.isFirst ? 0 : Self.seamOverlap
        let extendDown = row.isLast ? 0 : Self.seamOverlap
        return CGRect(
            x: bounds.minX,
            y: bounds.minY - extendUp,
            width: bounds.width,
            height: bounds.height + extendUp + extendDown
        )
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(drawBounds)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        let bounds = drawBounds.offsetBy(dx: point.x, dy: point.y)
        if !bounds.isEmpty {
            let top = row.isFirst ? Self.cornerRadius : 0
            let bottom = row.isLast ? Self.cornerRadius : 0
            context.saveGState()
            context.setFillColor(EditorTheme.codeBackground.cgColor)
            context.addPath(Self.path(for: bounds, topRadius: top, bottomRadius: bottom))
            context.fillPath()
            context.restoreGState()
        }
        super.draw(at: point, in: context)
    }

    /// A rectangle with independent top and bottom corner radii. Y grows downward in both UIKit and AppKit text views.
    static func path(for rect: CGRect, topRadius top: CGFloat, bottomRadius bottom: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let maxR = min(rect.width / 2, rect.height / 2)
        let top = min(max(0, top), maxR)
        let bottom = min(max(0, bottom), maxR)
        path.move(to: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY))
        if top > 0 {
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.maxX, y: rect.minY + top), radius: top)
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottom))
        if bottom > 0 {
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                        tangent2End: CGPoint(x: rect.maxX - bottom, y: rect.maxY), radius: bottom)
        }
        path.addLine(to: CGPoint(x: rect.minX + bottom, y: rect.maxY))
        if bottom > 0 {
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                        tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bottom), radius: bottom)
        }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + top))
        if top > 0 {
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.minX + top, y: rect.minY), radius: top)
        }
        path.closeSubpath()
        return path
    }
}
