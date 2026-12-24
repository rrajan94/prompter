import AppKit

/// Turns plain script text into styled text, plus the places the hotkeys jump to.
struct RenderedScript {
    var text: NSAttributedString
    /// Character index of each paragraph or header, in order.
    var blockStarts: [Int]
    /// Character index of each `---` header.
    var sectionStarts: [Int]
    /// Words meant to be read aloud (no cues, no headers).
    var spokenWords: Int
}

struct TextStyle: Equatable {
    var fontSize: CGFloat = 22
    var lineSpacing: CGFloat = 1.2
    var colorHex = "#FFFFFF"

    var bodyFont: NSFont { .systemFont(ofSize: fontSize, weight: .medium) }
    var bodyLineHeight: CGFloat { ceil(bodyFont.ascender - bodyFont.descender + bodyFont.leading) }
}

enum ScriptRenderer {
    enum Block: Equatable {
        case paragraph(String)
        case header(String)
    }

    static let cueColor = NSColor(hex: "#E0A33A")
    static let headerColor = NSColor(hex: "#6FB7FF")
    private static let cueRegex = try! NSRegularExpression(pattern: #"\[[^\[\]]+\]"#)

    static func parse(_ raw: String) -> [Block] {
        let text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
        var blocks: [Block] = []
        var lines: [String] = []
        func flush() {
            if !lines.isEmpty { blocks.append(.paragraph(lines.joined(separator: "\n"))) }
            lines = []
        }
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                flush()
            } else if t.hasPrefix("---") {
                flush()
                blocks.append(.header(t))
            } else {
                lines.append(t)
            }
        }
        flush()
        return blocks
    }

    static func render(_ raw: String, style: TextStyle) -> RenderedScript {
        let blocks = parse(raw)
        let out = NSMutableAttributedString()
        var starts: [Int] = [], sections: [Int] = []
        var words = 0
        let size = style.fontSize

        for (i, block) in blocks.enumerated() {
            var nextIsHeader = false
            if i + 1 < blocks.count, case .header = blocks[i + 1] { nextIsHeader = true }

            let para = NSMutableParagraphStyle()
            para.lineSpacing = max(0, style.lineSpacing - 1) * size
            // Extra space above a header is the space after the block before it, so that
            // every block's first line starts exactly at the top of its line fragment.
            para.paragraphSpacing = nextIsHeader ? size * 1.7 : size * 0.8

            starts.append(out.length)
            let piece: NSMutableAttributedString
            switch block {
            case .header(let s):
                sections.append(out.length)
                piece = NSMutableAttributedString(string: s, attributes: [
                    .font: NSFont.systemFont(ofSize: size * 0.8, weight: .bold),
                    .foregroundColor: headerColor,
                ])
            case .paragraph(let s):
                // U+2028 breaks the line without ending the paragraph.
                let display = s.replacingOccurrences(of: "\n", with: "\u{2028}")
                piece = NSMutableAttributedString(string: display, attributes: [
                    .font: style.bodyFont,
                    .foregroundColor: NSColor(hex: style.colorHex),
                ])
                let full = NSRange(location: 0, length: piece.length)
                for m in cueRegex.matches(in: display, range: full) {
                    piece.addAttributes([
                        .font: NSFont.systemFont(ofSize: size * 0.7, weight: .semibold),
                        .foregroundColor: cueColor,
                    ], range: m.range)
                }
                words += cueRegex.stringByReplacingMatches(in: display, range: full, withTemplate: " ")
                    .split(whereSeparator: \.isWhitespace).count
            }
            if i + 1 < blocks.count {
                piece.append(NSAttributedString(string: "\n", attributes: [.font: style.bodyFont]))
            }
            piece.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: piece.length))
            out.append(piece)
        }
        return RenderedScript(text: out, blockStarts: starts, sectionStarts: sections, spokenWords: words)
    }
}
