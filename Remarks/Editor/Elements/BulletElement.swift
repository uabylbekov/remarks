import SwiftUI
import RemarksCore

/// List markers (bullets and ordered numbers) stay editable, with a hanging indent for wrapped content. A bullet mark
/// (`-`, `*` or `+`) is drawn as • in the display paragraph. It is one UTF-16 unit for one, so the stored Markdown and
/// every offset into it are unchanged. The bullet takes the accent color when that is readable (see `ListMarkerTint`); a
/// numbered mark stays dim, because it is text and needs more contrast than the accent gives on a white background.
struct BulletElement: MarkdownElement {
    func style(_ paragraph: NSMutableAttributedString, line: ElementLine, services: ElementServices) -> Bool {
        let marker: NSRange
        var isBullet = false
        switch line.block.kind {
        case .bullet(let range): marker = range; isBullet = true
        case .numbered(let range): marker = range
        default: return false
        }
        let overlap = NSIntersectionRange(marker, line.range)
        if overlap.length > 0 {
            let mark = NSRange(location: overlap.location - line.range.location, length: overlap.length)
            // Before the hanging indent is measured below, so wrapped lines line up under the text after the bullet.
            if isBullet, mark.length == 1 { paragraph.replaceCharacters(in: mark, with: "\u{2022}") }
            InlineStyler.dimMarker(paragraph, range: mark)
            if isBullet { paragraph.addAttribute(.foregroundColor, value: EditorTheme.listMarkerColor, range: mark) }
            let source = paragraph.string as NSString
            var prefixEnd = NSMaxRange(mark)
            while prefixEnd < source.length, [32, 9].contains(source.character(at: prefixEnd)) { prefixEnd += 1 }
            InlineStyler.applyHangingIndent(paragraph, through: prefixEnd)
        }
        _ = InlineStyler.style(paragraph, selection: line.selection)
        return true
    }
}
