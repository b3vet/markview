import AppKit

/// Lightweight, regex-based Markdown syntax coloring for the source editor.
/// Re-styles the whole storage; fast enough for typical documents (<1 MB).
final class MarkdownHighlighter {
    var fontSize: CGFloat = 13 {
        didSet { rebuildFonts() }
    }

    private(set) var baseFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private var boldFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
    private var italicFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private var headingFonts: [NSFont] = []

    let paragraphStyle: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.22
        return p
    }()

    private let markerColor = NSColor.tertiaryLabelColor
    private let codeColor = NSColor.systemPink
    private let fenceColor = NSColor.secondaryLabelColor
    private let quoteColor = NSColor.secondaryLabelColor
    private let listColor = NSColor.controlAccentColor
    private let linkColor = NSColor.linkColor

    private static func rx(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [])
    }

    private let fenceRx = rx(#"^ {0,3}(`{3,}|~{3,})"#)
    private let headingRx = rx(#"^ {0,3}(#{1,6})(?=\s|$)"#)
    private let quoteRx = rx(#"^ {0,3}(>+)"#)
    private let listRx = rx(#"^\s*([-*+]|\d+[.)])\s+(\[[ xX]\]\s)?"#)
    private let hrRx = rx(#"^ {0,3}([-*_])(\s*\1){2,}\s*$"#)
    private let setextRx = rx(#"^ {0,3}(=+|-+)\s*$"#)
    private let inlineCodeRx = rx(#"(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    private let boldRx = rx(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private let italicRx = rx(#"(?<![\w*_])([*_])(?![\s*_])(.+?)(?<![\s*_])\1(?![\w*_])"#)
    private let strikeRx = rx(#"~~(?=\S)(.+?)(?<=\S)~~"#)
    private let linkRx = rx(#"(!?\[)([^\]\n]*)(\]\()([^)\n]*)(\))"#)
    private let autoLinkRx = rx(#"<(https?://[^>\s]+)>|(?<![\w(<])(https?://[^\s)>\]]+)"#)
    private let htmlCommentRx = rx(#"<!--.*?-->"#)
    private let tablePipeRx = rx(#"\|"#)

    init() { rebuildFonts() }

    private func rebuildFonts() {
        baseFont = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        boldFont = .monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let italicDescriptor = baseFont.fontDescriptor.withSymbolicTraits(.italic)
        italicFont = NSFont(descriptor: italicDescriptor, size: fontSize) ?? baseFont
        let scales: [CGFloat] = [1.35, 1.2, 1.1, 1.0, 1.0, 1.0]
        headingFonts = scales.map { .monospacedSystemFont(ofSize: (fontSize * $0).rounded(), weight: .bold) }
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraphStyle]
    }

    func highlight(_ storage: NSTextStorage) {
        let ns = storage.string as NSString
        let full = NSRange(location: 0, length: ns.length)
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: full)

        var inFence: (char: unichar, count: Int)?
        var inFrontMatter = false
        var lineNumber = 0
        var previousLine: NSRange?
        var previousWasText = false

        ns.enumerateSubstrings(in: full, options: [.byLines, .substringNotRequired]) { _, r, _, _ in
            defer { lineNumber += 1; previousLine = r }
            let line = ns.substring(with: r)
            let lineNS = line as NSString
            let local = NSRange(location: 0, length: lineNS.length)
            func abs(_ x: NSRange) -> NSRange { NSRange(location: r.location + x.location, length: x.length) }

            // YAML front matter
            if lineNumber == 0 && line.trimmingCharacters(in: .whitespaces) == "---" {
                inFrontMatter = true
                storage.addAttribute(.foregroundColor, value: self.markerColor, range: r)
                return
            }
            if inFrontMatter {
                let t = line.trimmingCharacters(in: .whitespaces)
                storage.addAttribute(.foregroundColor, value: t == "---" || t == "..." ? self.markerColor : self.fenceColor, range: r)
                if t == "---" || t == "..." { inFrontMatter = false }
                previousWasText = false
                return
            }

            // Fenced code
            if let m = self.fenceRx.firstMatch(in: line, range: local) {
                let marker = lineNS.substring(with: m.range(at: 1)) as NSString
                let char = marker.character(at: 0)
                if let open = inFence {
                    if char == open.char && marker.length >= open.count {
                        inFence = nil
                    }
                    storage.addAttribute(.foregroundColor, value: self.markerColor, range: r)
                    previousWasText = false
                    return
                } else {
                    inFence = (char, marker.length)
                    storage.addAttribute(.foregroundColor, value: self.markerColor, range: r)
                    previousWasText = false
                    return
                }
            }
            if inFence != nil {
                storage.addAttribute(.foregroundColor, value: self.fenceColor, range: r)
                return
            }

            let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            defer { previousWasText = !isBlank }

            // Setext underline -> style the line above as a heading
            if previousWasText, let prev = previousLine, self.setextRx.firstMatch(in: line, range: local) != nil,
               self.isParagraphLine(ns.substring(with: prev)) {
                let level = line.contains("=") ? 0 : 1
                storage.addAttribute(.font, value: self.headingFonts[level], range: prev)
                storage.addAttribute(.foregroundColor, value: self.markerColor, range: r)
                return
            }

            if let m = self.headingRx.firstMatch(in: line, range: local) {
                let level = m.range(at: 1).length
                storage.addAttribute(.font, value: self.headingFonts[level - 1], range: r)
                storage.addAttribute(.foregroundColor, value: self.markerColor, range: abs(m.range(at: 1)))
                self.inline(storage, line: lineNS, base: r.location, inHeading: true)
                return
            }
            if self.hrRx.firstMatch(in: line, range: local) != nil {
                storage.addAttribute(.foregroundColor, value: self.markerColor, range: r)
                return
            }
            if let m = self.quoteRx.firstMatch(in: line, range: local) {
                storage.addAttribute(.foregroundColor, value: self.quoteColor, range: r)
                storage.addAttribute(.font, value: self.italicFont, range: r)
                storage.addAttribute(.foregroundColor, value: self.markerColor, range: abs(m.range(at: 1)))
            }
            if let m = self.listRx.firstMatch(in: line, range: local) {
                storage.addAttribute(.foregroundColor, value: self.listColor, range: abs(m.range(at: 1)))
                if m.range(at: 2).location != NSNotFound {
                    storage.addAttribute(.foregroundColor, value: self.listColor, range: abs(m.range(at: 2)))
                }
            }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                for m in self.tablePipeRx.matches(in: line, range: local) {
                    storage.addAttribute(.foregroundColor, value: self.markerColor, range: abs(m.range))
                }
            }
            self.inline(storage, line: lineNS, base: r.location, inHeading: false)
        }
        storage.endEditing()
    }

    private func isParagraphLine(_ line: String) -> Bool {
        let range = NSRange(location: 0, length: (line as NSString).length)
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(">") || t.hasPrefix("|") || t.hasPrefix("#") { return false }
        return listRx.firstMatch(in: line, range: range) == nil
    }

    private func inline(_ storage: NSTextStorage, line: NSString, base: Int, inHeading: Bool) {
        let s = line as String
        let local = NSRange(location: 0, length: line.length)
        func abs(_ x: NSRange) -> NSRange { NSRange(location: base + x.location, length: x.length) }

        if !inHeading {
            for m in boldRx.matches(in: s, range: local) {
                storage.addAttribute(.font, value: boldFont, range: abs(m.range))
            }
            for m in italicRx.matches(in: s, range: local) {
                storage.addAttribute(.font, value: italicFont, range: abs(m.range))
            }
        }
        for m in strikeRx.matches(in: s, range: local) {
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: abs(m.range))
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: abs(m.range))
        }
        for m in linkRx.matches(in: s, range: local) {
            storage.addAttribute(.foregroundColor, value: markerColor, range: abs(m.range(at: 1)))
            storage.addAttribute(.foregroundColor, value: linkColor, range: abs(m.range(at: 2)))
            storage.addAttribute(.foregroundColor, value: markerColor, range: abs(m.range(at: 3)))
            storage.addAttribute(.foregroundColor, value: markerColor, range: abs(m.range(at: 4)))
            storage.addAttribute(.foregroundColor, value: markerColor, range: abs(m.range(at: 5)))
        }
        for m in autoLinkRx.matches(in: s, range: local) {
            storage.addAttribute(.foregroundColor, value: linkColor, range: abs(m.range))
        }
        for m in htmlCommentRx.matches(in: s, range: local) {
            storage.addAttribute(.foregroundColor, value: markerColor, range: abs(m.range))
        }
        // Code last so it wins over emphasis inside backticks.
        for m in inlineCodeRx.matches(in: s, range: local) {
            storage.addAttribute(.foregroundColor, value: codeColor, range: abs(m.range))
            if !inHeading { storage.addAttribute(.font, value: baseFont, range: abs(m.range)) }
        }
    }
}
