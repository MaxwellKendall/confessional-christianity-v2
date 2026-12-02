// What each widget shows, in every size and state of the approved TKL-1157 design (TKL-1159).
// The widget extension lays these out; the words, and which palette, are decided here so
// they stay testable on the host Mac.
import Foundation

// MARK: - Lord's Day

/// One kept card as the widget draws it: a kind label, the words (a verse opens with a
/// gilt lead-in), and a footer line (a verse's reference, or a quote's speaker).
public struct LordsDayWidgetCardFace: Equatable, Sendable {
    /// "KEY POINT", "VERSE", "QUOTE".
    public let kindCaps: String
    /// A verse's opening words, drawn in Cinzel and the palette's accent.
    public let lead: String?
    public let text: String
    /// A quote opens with a large quote mark.
    public let isQuote: Bool
    /// A verse's reference as written ("Revelation 2:10"); Cinzel draws it in small caps.
    public let reference: String?
    /// A quote's speaker, "— Margaret Wilson".
    public let attribution: String?
    /// The light palette; `palette(dark:)` gives the one on screen.
    public let palette: QuoteCardPalette

    public init(kindCaps: String, lead: String?, text: String, isQuote: Bool, reference: String?, attribution: String?,
                palette: QuoteCardPalette) {
        self.kindCaps = kindCaps; self.lead = lead; self.text = text; self.isQuote = isQuote
        self.reference = reference; self.attribution = attribution; self.palette = palette
    }

    /// `verseText` is the verse's saved or bundled text; without it a verse shows its reference as its words.
    public init(card: LordsDayFeedCard, verseText: String?) {
        palette = card.palette
        isQuote = card.kind == .quote
        switch card.kind {
        case .keyPoint:
            kindCaps = "KEY POINT"; lead = nil; text = card.body; reference = nil; attribution = nil
        case .quote:
            kindCaps = "QUOTE"; lead = nil; text = card.body; reference = nil
            attribution = normalizedNoteField(card.attributionLine).map { "— \($0)" }
        case .verse:
            kindCaps = "VERSE"; attribution = nil
            if let words = normalizedNoteField(verseText) {
                let parts = verseLead(words)
                lead = parts.lead.isEmpty ? nil : parts.lead
                text = parts.rest
                reference = normalizedNoteField(card.reference)
            } else {
                lead = nil; text = card.reference ?? ""; reference = nil
            }
        }
    }

    /// The entry's card with the verse text the timeline carried, else the bundled text (TKL-1184).
    public init?(entry: LordsDayWidgetEntry) {
        guard let card = entry.card else { return nil }
        self.init(card: card, verseText: entry.verseText ?? card.verseOsis.flatMap(bundledEsvText(for:)))
    }

    public func palette(dark: Bool) -> QuoteCardPalette { LordsDayFeed.palette(palette, dark: dark) }
}

/// The pips under a card: `count` dots starting at card `first`, the `current`th of them lit.
public struct WidgetPips: Equatable, Sendable {
    public let first, count, current: Int
}

/// Every card's pip up to `maxPips`; past that, a window that keeps the current card in view.
public func widgetPips(index: Int, count: Int, maxPips: Int = 8) -> WidgetPips {
    guard count > maxPips else { return WidgetPips(first: 0, count: max(0, count), current: max(0, min(index, count - 1))) }
    let first = max(0, min(index - maxPips / 2 + 1, count - maxPips))
    return WidgetPips(first: first, count: maxPips, current: index - first)
}

/// The sermon's lines on the medium and large faces.
public struct LordsDayWidgetSermon: Equatable, Sendable {
    public let title: String
    public let passage: String?
    public let preacher: String?
    /// "Sun · Nov 29".
    public let dateLine: String

    public init(title: String, passage: String?, preacher: String?, dateLine: String) {
        self.title = title; self.passage = passage; self.preacher = preacher; self.dateLine = dateLine
    }

    /// Under the title on the medium face: "Revelation 2:8-11 · Sun · Nov 29".
    /// The passage is left out when it already is the title (a sermon the notes didn't name).
    public var mediumMeta: String {
        [passage == title ? nil : passage, dateLine].compactMap { $0 }.joined(separator: " · ")
    }
    /// Under the title on the large face: "Rev. J. Reid · Sun · Nov 29".
    public var largeMeta: String { [preacher, dateLine].compactMap { $0 }.joined(separator: " · ") }

    static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
}

/// The Lord's Day widget's words for its waiting and empty states and the Lock Screen.
public enum LordsDayWidgetCopy {
    public static let label = "LORD’S DAY"
    public static let waitingHeadline = "Sunday’s cards are ready"
    public static let reviewCards = "Review cards"
    public static let emptySmall = "Photograph Sunday’s sermon notes"
    public static let emptyHeadline = "Carry Sunday’s sermon into the week"
    public static let emptyMedium = "Photograph your notes and a card from them shows here each day."
    public static let emptyLarge = "Photograph your sermon notes after church. The app drafts cards from them, and the ones you keep show here, a new one every few hours."
    public static let photographNotes = "Photograph notes"
    public static let lockEmpty = "Photograph Sunday’s notes"

    private static func cards(_ n: Int) -> String { "\(n) card\(n == 1 ? "" : "s")" }

    /// The small face: "6 to review".
    public static func waitingShort(count: Int?) -> String { count.map { "\($0) to review" } ?? "Ready to review" }

    /// The medium face: "6 cards are waiting for you to keep."
    public static func waitingMedium(count: Int?) -> String {
        guard let count else { return "Your cards are waiting for you to keep." }
        return "\(cards(count)) \(count == 1 ? "is" : "are") waiting for you to keep."
    }

    /// The large face: names the sermon by its title and passage, whichever the notes gave.
    public static func waitingLarge(count: Int?, title: String?, passage: String?) -> String {
        let tail = " Keep the ones worth carrying into the week."
        guard let count else { return "Your cards are waiting for you to keep." + tail }
        let from: String? = switch (title, passage) {
        case let (t?, p?): "\(t) (\(p))"
        case let (t?, nil): t
        case let (nil, p?): p
        case (nil, nil): nil
        }
        let subject = from.map { "\(cards(count)) from \($0)" } ?? cards(count)
        return "\(subject) \(count == 1 ? "is" : "are") waiting for you to keep." + tail
    }

    /// The Lock Screen's rectangular widget: "6 cards to review".
    public static func lockWaiting(count: Int?) -> String { count.map { "\(cards($0)) to review" } ?? "Cards to review" }

    /// The Lock Screen's inline line: the card's reference, else the sermon's passage, else "Lord’s Day".
    public static func inline(card: LordsDayWidgetCardFace?, passage: String?) -> String {
        guard let card else { return "Lord’s Day" }
        return card.reference ?? passage ?? "Lord’s Day"
    }
}

// MARK: - Catechism

/// One child's question as the catechism widget draws it.
public struct CatechismWidgetFace: Equatable, Sendable {
    public let childName: String
    public let catechismName: String
    /// "WSC", "CfYC".
    public let shortName: String
    public let number: Int
    public let total: Int
    public let question: String
    public let answer: String
    /// The first proof text's bundled words and reference, when the bundled ESV set has them.
    public let scripture: String?
    public let scriptureRef: String?

    public init(childName: String, catechismName: String, shortName: String, number: Int, total: Int, question: String,
                answer: String, scripture: String?, scriptureRef: String?) {
        self.childName = childName; self.catechismName = catechismName; self.shortName = shortName
        self.number = number; self.total = total; self.question = question; self.answer = answer
        self.scripture = scripture; self.scriptureRef = scriptureRef
    }

    /// From the bundled catechism, offline.
    public init(childName: String, program: ProgramDefinition, questionNumber: Int) {
        let number = max(1, min(questionNumber, program.totalQuestions))
        let q = getQuestion(program, number)
        let proof = q?.proofTexts.first
        let words = proof.flatMap(bundledEsvText(for:))
        self.init(childName: childName,
                  catechismName: program.title,
                  shortName: Self.shortName(of: program),
                  number: number, total: program.totalQuestions,
                  question: q?.question ?? "", answer: q?.answer ?? "",
                  scripture: words, scriptureRef: words == nil ? nil : proof.map(parseOsisBibleReference))
    }

    /// The catechism's short name from its creedal document ("CfYC"; the content id is "CFYC").
    static func shortName(of program: ProgramDefinition) -> String {
        let id = program.contentId.rawValue
        return CREEDAL_DOCUMENTS.first { $0.key.caseInsensitiveCompare(id) == .orderedSame }?.value.shortName ?? id
    }

    public var initial: String { childName.first.map { String($0).uppercased() } ?? "" }
    /// How far through: questions before this one over the total.
    public var progress: Double { total > 0 ? Double(number - 1) / Double(total) : 0 }
    public var smallCaption: String { "OF \(total) · \(shortName)" }
    public var mediumCaption: String { "Q. \(number) OF \(total)" }
    public var largeHeading: String { "Q. \(number) of \(total)" }
    public var continueLine: String { "Continue with \(childName)" }
    public var lockCaption: String { "\(childName.uppercased()) · Q. \(number)" }

    public static let label = "CATECHISM"
    public static let scriptureLabel = "THE SCRIPTURE BEHIND IT"
    public static let emptySmall = "Add a child to begin the catechism"
    public static let emptyHeadline = "Teach them diligently"
    public static let emptyMedium = "Add a child and their next question shows here, ready for the dinner table."
    public static let emptyLarge = "Add a child and pick a catechism. Their next question, its answer and the Scripture behind it show here."
    public static let addChild = "Add a child"
}
