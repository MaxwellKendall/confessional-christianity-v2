import Foundation

// A kept sermon's reel ends with its notes (TKL-1231, design TKL-1230): one reel
// page per photographed page, as the model read it (TKL-1229), or one page of
// the notes as typed. Pure values, so the pages render offline and never load.

/// One notes page at the end of a kept sermon's reel.
public struct SermonNotesPage: Equatable, Sendable {
    /// 0-based among the sermon's notes pages.
    public let index: Int
    /// How many notes pages the sermon has.
    public let count: Int
    /// The words as read (or typed), line breaks kept.
    public let text: String
    /// Read from photos, rather than typed.
    public let photographed: Bool

    public var label: String { photographed ? "Your notes, as read" : "Your notes" }

    /// "Page 2 of 2 · Read from your photo, line by line. Nothing added." (the count only with several pages).
    public var subLine: String {
        guard photographed else { return "As you typed them on Sunday." }
        let read = "Read from your photo, line by line. Nothing added."
        return count > 1 ? "Page \(index + 1) of \(count) · \(read)" : read
    }

    /// A word the model marked `[?]`: it couldn't make it out.
    public var hasUnclearWord: Bool { text.contains(SermonNotes.unclearMark) }

    /// The footer's line: the legend for `[?]`, else where the photos are; nothing for typed notes.
    public var footerNote: String? {
        if hasUnclearWord { return "a word that couldn't be read" }
        return photographed ? "The photos stay on this phone." : nil
    }

    /// The page as runs to draw: words as written, `[?]` gaps, and the search hit's words highlighted.
    public func runs(highlighting query: String? = nil) -> [SermonNotesRun] {
        var out: [SermonNotesRun] = []
        let words = query.map { LordsDayJournal.words($0) } ?? []
        let pieces = text.components(separatedBy: SermonNotes.unclearMark)
        for (i, piece) in pieces.enumerated() {
            if i > 0 { out.append(.unclear) }
            out += SermonNotes.highlight(piece, words: words)
        }
        return out
    }
}

public enum SermonNotesRun: Equatable, Sendable {
    case text(String)
    /// A search hit's words.
    case match(String)
    /// `[?]`: a word that couldn't be read.
    case unclear
}

public enum SermonNotes {
    /// Between photographed pages in a note's saved text. A blank line can't mark a page: the
    /// model's transcription keeps the writer's own blank lines.
    public static let pageJoiner = "\n\u{000C}\n"
    public static let unclearMark = "[?]"
    public static let unclearExplanation = "Couldn't make out this word on the photo. The rest of the line is as written."

    /// Pages' transcriptions as one saved text, empty pages left out; nil when nothing was read.
    public static func joined(_ pages: [String]) -> String? {
        let kept = pages.filter { normalizedNoteField($0) != nil }.map { $0.trimmingCharacters(in: .newlines) }
        return kept.isEmpty ? nil : kept.joined(separator: pageJoiner)
    }

    /// Whether saved text came from photographed pages joined together.
    public static func isJoinedPages(_ text: String?) -> Bool { text?.contains("\u{000C}") ?? false }

    /// The notes pages of a note's saved text: photographed text split on the page joiner, typed text as one page.
    public static func pages(from text: String?, photographed: Bool) -> [SermonNotesPage] {
        guard let text, normalizedNoteField(text) != nil else { return [] }
        let edges = CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{000C}"))
        let parts = (photographed ? text.components(separatedBy: "\u{000C}") : [text])
            .map { $0.trimmingCharacters(in: edges) }
            .filter { normalizedNoteField($0) != nil }
        return parts.enumerated().map { SermonNotesPage(index: $0, count: parts.count, text: $1, photographed: photographed) }
    }

    /// The notes page holding a journal search hit: the first word of `query` found, on the first page
    /// that has it (the same word the journal's snippet shows). Nil when no page holds any.
    public static func pageIndex(holding query: String, in pages: [SermonNotesPage]) -> Int? {
        let folded = pages.map { journalFold($0.text) }
        for word in LordsDayJournal.words(query) {
            if let index = folded.firstIndex(where: { $0.contains(word) }) { return index }
        }
        return nil
    }

    /// `text` as plain and matching runs for `words` (case, accents and curly quotes ignored).
    static func highlight(_ text: String, words: [String]) -> [SermonNotesRun] {
        guard !text.isEmpty else { return [] }
        // Curly apostrophes become straight one for one, so offsets in the copy are offsets in `text`.
        let copy = text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        var spans: [Range<Int>] = []
        for word in words {
            var from = copy.startIndex
            while from < copy.endIndex,
                  let range = copy.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<copy.endIndex) {
                spans.append(copy.distance(from: copy.startIndex, to: range.lowerBound)..<copy.distance(from: copy.startIndex, to: range.upperBound))
                from = range.upperBound
            }
        }
        guard !spans.isEmpty else { return [.text(text)] }
        let chars = Array(text)
        // Words of a phrase ("golden chain") read as one highlight: spans only spaces apart are joined.
        func touches(_ last: Range<Int>, _ next: Range<Int>) -> Bool {
            next.lowerBound <= last.upperBound || chars[last.upperBound..<next.lowerBound].allSatisfy { $0 == " " }
        }
        var merged: [Range<Int>] = []
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, touches(last, span) {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                merged.append(span)
            }
        }
        var out: [SermonNotesRun] = []
        var at = 0
        for span in merged {
            if span.lowerBound > at { out.append(.text(String(chars[at..<span.lowerBound]))) }
            out.append(.match(String(chars[span])))
            at = span.upperBound
        }
        if at < chars.count { out.append(.text(String(chars[at...]))) }
        return out
    }
}
