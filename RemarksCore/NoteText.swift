import Foundation

/// Derives the list title and snippet from a note's Markdown body (Spec 01, "Rules the model must enforce itself").
public enum NoteText {
    public static let maxTitleLength = 200
    public static let maxSnippetLength = 200

    /// Leading Markdown marks: headings, block quotes, bullets, task boxes, and ordered-list numbers.
    private static let leadingMarks = try? NSRegularExpression(
        pattern: #"^(?:#{1,6}(?:\s+|$)|>\s*|[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)+"#
    )

    /// - Returns: the first non-empty line without Markdown marks, and the following text joined into one line.
    ///   Fence marker lines (``` or ~~~) are skipped, but the code inside a fence is kept as text.
    public static func derive(from body: String) -> (title: String, snippet: String) {
        var title: String?
        var snippetParts: [String] = []
        var snippetLength = 0

        // Runs on every keystroke, and only the top of the note matters, so the walk stops as soon as the snippet is full.
        forEachPlainLine(in: body) { text in
            if title == nil {
                title = String(text.prefix(maxTitleLength))
                return true
            }
            snippetParts.append(text)
            snippetLength += text.count + 1
            return snippetLength < maxSnippetLength
        }
        return (title ?? "", String(snippetParts.joined(separator: " ").prefix(maxSnippetLength)))
    }

    /// The picture a note starts with: the first line that has anything on it is an image attachment, not a file or text.
    /// Cheap enough for a list row to ask on every redraw, because it reads only the top of the note.
    public static func leadingImageID(in body: String) -> UUID? {
        for line in body.split(maxSplits: 12, omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            guard let attachment = AttachmentLine.parse(trimmed), attachment.isImage else { return nil }
            return attachment.id
        }
        return nil
    }

    /// Plain readable text for a note body with Markdown markers, table pipes, and attachment URLs stripped.
    /// Set `skippingFirstLine` to omit the title line when building a search snippet for the preview row.
    public static func plainText(from body: String, skippingFirstLine: Bool = false) -> String {
        let lines = plainLines(from: body)
        if skippingFirstLine {
            return lines.dropFirst().joined(separator: " ")
        }
        return lines.joined(separator: " ")
    }

    private static func plainLines(from body: String) -> [String] {
        var result: [String] = []
        forEachPlainLine(in: body) { result.append($0); return true }
        return result
    }

    /// Calls `visit` with each readable line of the body, top to bottom, until it returns false. Lines are read one at a
    /// time, so a caller that stops early never touches the rest of the note.
    private static func forEachPlainLine(in body: String, _ visit: (String) -> Bool) {
        var insideFence = false
        var start = body.startIndex

        while start < body.endIndex {
            // `isNewline` is true for CRLF (one Character in Swift), a lone CR and the Unicode separators, as the editor reads them.
            let end = body[start...].firstIndex(where: \.isNewline) ?? body.endIndex
            let line = String(body[start..<end]).trimmingCharacters(in: .whitespaces)
            start = end < body.endIndex ? body.index(after: end) : end

            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                insideFence.toggle()
                continue
            }
            let text: String
            if insideFence {
                text = line
            } else if MarkdownEditing.isTableRow(line) {
                // A table row reads as its cells. The separator row (`|---|---|`) says nothing.
                guard !MarkdownEditing.isTableSeparator(line) else { continue }
                text = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            } else {
                // An attachment line reads as its name, not as a link with an id in it.
                text = AttachmentLine.parse(line)?.label ?? strippingInlineMarks(from: strippingMarks(from: line))
            }
            guard !text.isEmpty else { continue }
            if !visit(text) { return }
        }
    }

    /// The text of a line without the marks of bold, italic, strikethrough, code and links (a link keeps its label).
    private static func strippingInlineMarks(from line: String) -> String {
        let sorted = InlineScanner.spans(in: line).flatMap(\.markers).sorted {
            $0.location == $1.location ? $0.length > $1.length : $0.location < $1.location
        }
        var merged: [NSRange] = []
        for marker in sorted where marker.length > 0 {
            if let last = merged.last, marker.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, marker)
            } else {
                merged.append(marker)
            }
        }
        var result = line as NSString
        for marker in merged.reversed() {
            let clamped = NSIntersectionRange(marker, NSRange(location: 0, length: result.length))
            if clamped.length > 0 { result = result.replacingCharacters(in: clamped, with: "") as NSString }
        }
        return (result as String).trimmingCharacters(in: .whitespaces)
    }

    private static func strippingMarks(from line: String) -> String {
        guard let leadingMarks else { return line }
        let range = NSRange(line.startIndex..., in: line)
        return leadingMarks
            .stringByReplacingMatches(in: line, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
