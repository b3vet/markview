import Foundation

struct Heading: Identifiable, Hashable {
    /// Zero-based source line, matching markdown-it's `token.map[0]`.
    let line: Int
    let level: Int
    let title: String
    var id: Int { line }
}

struct DocumentStats: Equatable {
    var words = 0
    var minutes: Int { max(1, Int((Double(words) / 230).rounded(.up))) }
}

enum Outline {
    /// Extracts ATX (`## Title`) and setext (`Title\n===`) headings, skipping
    /// YAML front matter and fenced code blocks.
    static func parse(_ text: String) -> [Heading] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
        var headings: [Heading] = []
        var index = frontMatterEnd(lines)
        var fence: (char: Character, count: Int)?

        while index < lines.count {
            let line = lines[index]
            let (indent, body) = splitIndent(line)

            if let open = fence {
                if indent < 4, let close = fenceMarker(body), close.char == open.char,
                   close.count >= open.count, body.drop(while: { $0 == open.char }).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                index += 1
                continue
            }
            if indent < 4, let marker = fenceMarker(body) {
                fence = marker
                index += 1
                continue
            }
            if indent < 4, let heading = atxHeading(body, line: index) {
                headings.append(heading)
                index += 1
                continue
            }
            if indent < 4, index + 1 < lines.count, isParagraphText(body),
               let level = setextLevel(lines[index + 1]) {
                let title = clean(body)
                if !title.isEmpty {
                    headings.append(Heading(line: index, level: level, title: title))
                }
                index += 2
                continue
            }
            index += 1
        }
        return headings
    }

    static func stats(_ text: String) -> DocumentStats {
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            words += 1
        }
        return DocumentStats(words: words)
    }

    // MARK: - Helpers

    static func frontMatterEnd(_ lines: [String]) -> Int {
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else { return 0 }
        for i in 1..<min(lines.count, 400) {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t == "---" || t == "..." { return i + 1 }
        }
        return 0
    }

    private static func splitIndent(_ line: String) -> (Int, Substring) {
        var count = 0
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" {
            count += line[idx] == "\t" ? 4 : 1
            idx = line.index(after: idx)
        }
        return (count, line[idx...])
    }

    private static func fenceMarker(_ body: Substring) -> (char: Character, count: Int)? {
        guard let c = body.first, c == "`" || c == "~" else { return nil }
        let count = body.prefix(while: { $0 == c }).count
        guard count >= 3 else { return nil }
        if c == "`", body.dropFirst(count).contains("`") { return nil }
        return (c, count)
    }

    private static func atxHeading(_ body: Substring, line: Int) -> Heading? {
        let hashes = body.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = body.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        // Optional closing sequence: "## Title ##"
        if let range = title.range(of: #"\s+#+$"#, options: .regularExpression) {
            title.removeSubrange(range)
        } else if title.allSatisfy({ $0 == "#" }) {
            title = ""
        }
        let cleaned = clean(Substring(title))
        return Heading(line: line, level: hashes, title: cleaned.isEmpty ? "Untitled" : cleaned)
    }

    private static func setextLevel(_ next: String) -> Int? {
        let (indent, body) = splitIndent(next)
        guard indent < 4 else { return nil }
        let t = body.trimmingCharacters(in: .whitespaces)
        guard let c = t.first, c == "=" || c == "-", t.allSatisfy({ $0 == c }) else { return nil }
        return c == "=" ? 1 : 2
    }

    private static func isParagraphText(_ body: Substring) -> Bool {
        let t = body.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        if t.hasPrefix(">") || t.hasPrefix("|") || t.hasPrefix("<") { return false }
        if t.range(of: #"^([-*+]|\d+[.)])(\s|$)"#, options: .regularExpression) != nil { return false }
        if t.range(of: #"^([-*_])(\s*\1){2,}$"#, options: .regularExpression) != nil { return false }
        return true
    }

    /// Strips inline markdown so the outline reads like plain text.
    static func clean(_ raw: Substring) -> String {
        var s = String(raw)
        let replacements: [(String, String)] = [
            (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),   // links & images
            (#"\[([^\]]*)\]\[[^\]]*\]"#, "$1"),     // reference links
            (#"<[^>]+>"#, ""),                       // inline html
            (#"(\*\*|__)(.+?)\1"#, "$2"),            // bold
            (#"(?<![\w*])\*(?!\s)(.+?)\*(?!\w)"#, "$1"), // italic *
            (#"~~(.+?)~~"#, "$1"),
            (#"`([^`]*)`"#, "$1"),
        ]
        for (pattern, template) in replacements {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
