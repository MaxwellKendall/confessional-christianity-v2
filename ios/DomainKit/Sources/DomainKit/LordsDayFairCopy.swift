import Foundation

// Parsing the fair copy returned by the cards call (TKL-1058):
// `# ` for a heading, `- ` for a point, `> ` for a quoted line, plain lines for
// paragraphs, and `\u{000C}` (SermonNotes.pageJoiner) between photographed pages.

public enum FairCopyBlock: Equatable, Sendable {
    case heading(String)
    case bullet(String)
    case quote(String)
    case paragraph(String)
    case pageBreak
}

public enum FairCopyParser {
    public static func parse(_ text: String) -> [FairCopyBlock] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var blocks: [FairCopyBlock] = []
        for rawLine in normalized.components(separatedBy: "\n") {
            if rawLine.contains("\u{000C}") {
                let segments = rawLine.components(separatedBy: "\u{000C}")
                for (index, segment) in segments.enumerated() {
                    if index > 0 { blocks.append(.pageBreak) }
                    if let block = parseLine(segment) { blocks.append(block) }
                }
                continue
            }
            if let block = parseLine(rawLine) { blocks.append(block) }
        }
        // Drop leading/trailing or duplicate consecutive page breaks.
        var cleaned: [FairCopyBlock] = []
        for block in blocks {
            if block == .pageBreak {
                if cleaned.isEmpty || cleaned.last == .pageBreak { continue }
            }
            cleaned.append(block)
        }
        if cleaned.last == .pageBreak { cleaned.removeLast() }
        return cleaned
    }

    /// Fair copy with light markdown markers removed, for journal search and snippets.
    public static func plainText(_ text: String) -> String {
        parse(text).compactMap { block -> String? in
            switch block {
            case .heading(let s), .bullet(let s), .quote(let s), .paragraph(let s): return s
            case .pageBreak: return nil
            }
        }.joined(separator: "\n")
    }

    private static func parseLine(_ raw: String) -> FairCopyBlock? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("## ") {
            let body = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : .heading(body)
        }
        if trimmed.hasPrefix("# ") {
            let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : .heading(body)
        }
        if trimmed.hasPrefix("> ") {
            let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : .quote(body)
        }
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : .bullet(body)
        }
        return .paragraph(trimmed)
    }
}
