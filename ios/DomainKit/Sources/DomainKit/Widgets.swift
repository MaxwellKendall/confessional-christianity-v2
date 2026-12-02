// Home Screen and Lock Screen widgets (TKL-1158, design TKL-1157): the pure parts.
// The widget extension only renders what these build, and the app only follows
// the links they make, so both stay testable on the host Mac.
import Foundation

// MARK: - Links

/// Where a widget tap opens the app. Each widget sets one through `widgetURL`;
/// the app's `onOpenURL` turns the URL back into this and goes there.
public enum WidgetLink: Equatable, Hashable, Sendable {
    /// The Lord's Day reel at that sermon, on its `card`th kept card (0-based).
    case lordsDayCard(noteId: UUID, card: Int)
    /// That note's review, while its drafts wait to be kept.
    case lordsDayReview(noteId: UUID)
    /// The notes camera, when there is no sermon yet.
    case lordsDayCapture
    /// The Catechism tab on that child's card.
    case catechismChild(childId: UUID)
    /// Add a child, when there is none.
    case addChild

    public static let scheme = "confessionalchristianity"
    private static let host = "widget"

    /// The reel page the card sits on (page 0 is the sermon's cover).
    public var reelPage: Int? {
        if case .lordsDayCard(_, let card) = self { return card + 1 }
        return nil
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = Self.host
        switch self {
        case .lordsDayCard(let note, let card):
            parts.path = "/lords-day/card"
            parts.queryItems = [.init(name: "note", value: note.uuidString), .init(name: "card", value: String(card))]
        case .lordsDayReview(let note):
            parts.path = "/lords-day/review"
            parts.queryItems = [.init(name: "note", value: note.uuidString)]
        case .lordsDayCapture:
            parts.path = "/lords-day/capture"
        case .catechismChild(let child):
            parts.path = "/catechism/child"
            parts.queryItems = [.init(name: "id", value: child.uuidString)]
        case .addChild:
            parts.path = "/catechism/add-child"
        }
        return parts.url!
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, url.host == Self.host,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        func uuid(_ name: String) -> UUID? { query(name).flatMap(UUID.init(uuidString:)) }
        switch parts.path {
        case "/lords-day/card":
            guard let note = uuid("note"), let card = query("card").flatMap(Int.init), card >= 0 else { return nil }
            self = .lordsDayCard(noteId: note, card: card)
        case "/lords-day/review":
            guard let note = uuid("note") else { return nil }
            self = .lordsDayReview(noteId: note)
        case "/lords-day/capture":
            self = .lordsDayCapture
        case "/catechism/child":
            guard let child = uuid("id") else { return nil }
            self = .catechismChild(childId: child)
        case "/catechism/add-child":
            self = .addChild
        default:
            return nil
        }
    }
}

// MARK: - Lord's Day widget

/// One moment of the Lord's Day widget: a kept card of the newest sermon, or the
/// empty state (notes waiting on review, or nothing yet).
public struct LordsDayWidgetEntry: Equatable, Sendable {
    public let date: Date
    public let sermonId: UUID?
    public let sermonTitle: String?
    /// "passage · preacher", when the notes gave them.
    public let sermonMeta: String?
    /// "NOV 22".
    public let dateCaps: String?
    public let card: LordsDayFeedCard?
    public let cardIndex: Int
    public let cardCount: Int
    /// With no kept sermon: the note whose drafts wait for review, if any.
    public let reviewNoteId: UUID?
    public let link: WidgetLink
    /// The first-Sunday sample sermon, shown labelled SAMPLE (TKL-1167).
    public var isSample: Bool = false
    /// The sermon's lines for the medium and large faces (TKL-1159); nil with no kept sermon.
    public var sermon: LordsDayWidgetSermon? = nil
    /// While notes wait on review: how many cards were drafted, if the app said.
    public var reviewCount: Int? = nil
    /// While notes wait on review: that note's title and passage, when the notes gave them.
    public var reviewTitle: String? = nil
    public var reviewPassage: String? = nil
    /// A verse card's text, saved by the app or bundled (TKL-1184); nil for other cards, or a verse with no text anywhere.
    public var verseText: String? = nil

    /// Which face of the design this entry is.
    public enum State: Equatable, Sendable { case card, waiting, empty }
    public var state: State { card != nil ? .card : reviewNoteId != nil ? .waiting : .empty }

    /// "3 of 6", the large face's place in the deck.
    public var positionLine: String { "\(cardIndex + 1) of \(cardCount)" }

    /// A kept card's entry, for fixtures (the app's DEBUG widget gallery).
    public static func fixture(card: LordsDayFeedCard, index: Int, count: Int, sermon: LordsDayWidgetSermon,
                               verseText: String? = nil) -> LordsDayWidgetEntry {
        let id = UUID()
        return LordsDayWidgetEntry(
            date: Date(), sermonId: id, sermonTitle: sermon.title, sermonMeta: nil, dateCaps: nil, card: card,
            cardIndex: index, cardCount: count, reviewNoteId: nil, link: .lordsDayCard(noteId: id, card: index), sermon: sermon,
            verseText: verseText
        )
    }

    public static func empty(date: Date, reviewNoteId: UUID?, reviewCount: Int? = nil,
                             reviewTitle: String? = nil, reviewPassage: String? = nil) -> LordsDayWidgetEntry {
        LordsDayWidgetEntry(
            date: date, sermonId: nil, sermonTitle: nil, sermonMeta: nil, dateCaps: nil, card: nil,
            cardIndex: 0, cardCount: 0, reviewNoteId: reviewNoteId,
            link: reviewNoteId.map { .lordsDayReview(noteId: $0) } ?? .lordsDayCapture,
            reviewCount: reviewNoteId == nil ? nil : reviewCount,
            reviewTitle: reviewNoteId == nil ? nil : reviewTitle,
            reviewPassage: reviewNoteId == nil ? nil : reviewPassage
        )
    }
}

/// The Lord's Day widget's timeline: the newest kept sermon's cards in order, one
/// entry per card, spaced evenly through the sermon's week (Sunday to Sunday,
/// repeating each week after). With no kept sermon, one empty-state entry.
public struct LordsDayWidgetTimeline: Equatable, Sendable {
    public let entries: [LordsDayWidgetEntry]
    /// When WidgetKit should ask again: the end of the current week, or nil to wait for the app.
    public let reloadAfter: Date?

    /// `sermons` newest first, as `LordsDayReel` orders them; `pendingReview` is a note
    /// whose drafts wait for review (the app knows; capture files aren't in the App Group).
    /// `verseText` gives a verse card's words by OSIS: the widget passes the App Group's saved
    /// texts (`StoredVerseTexts.lookup()`), which fall back to the bundle (TKL-1184).
    public init(sermons: [ReelSermon], pendingReview: UUID?, pendingReviewCount: Int? = nil,
                pendingReviewTitle: String? = nil, pendingReviewPassage: String? = nil,
                verseText: (String) -> String? = bundledEsvText(for:),
                now: Date, calendar: Calendar = .current) {
        // A real sermon always wins over the first-Sunday sample (TKL-1167).
        let kept = sermons.filter { !$0.cards.isEmpty }
        guard let sermon = kept.first(where: { !$0.isSample }) ?? kept.first else {
            entries = [.empty(date: now, reviewNoteId: pendingReview, reviewCount: pendingReviewCount,
                              reviewTitle: pendingReviewTitle, reviewPassage: pendingReviewPassage)]
            reloadAfter = nil
            return
        }
        let serviceDay = calendar.startOfDay(for: sermon.serviceDate)
        let days = calendar.dateComponents([.day], from: serviceDay, to: calendar.startOfDay(for: now)).day ?? 0
        let weeks = max(0, days) / 7
        let weekStart = calendar.date(byAdding: .day, value: weeks * 7, to: serviceDay) ?? serviceDay
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart.addingTimeInterval(7 * 86_400)
        let count = sermon.cards.count
        let slot = weekEnd.timeIntervalSince(weekStart) / Double(count)
        let slotStarts = (0..<count).map { weekStart.addingTimeInterval(Double($0) * slot) }
        let current = slotStarts.lastIndex { $0 <= now } ?? 0
        let weekday = LordsDayWidgetSermon.weekdays[calendar.component(.weekday, from: sermon.serviceDate) - 1]
        let lines = LordsDayWidgetSermon(title: sermon.title, passage: sermon.passage, preacher: sermon.preacher,
                                         dateLine: "\(weekday) · \(sermon.shortDate)")
        entries = (current..<count).map { index in
            let card = sermon.cards[index]
            return LordsDayWidgetEntry(
                date: index == current ? max(now, slotStarts[index]) : slotStarts[index],
                sermonId: sermon.id, sermonTitle: sermon.title, sermonMeta: sermon.meta, dateCaps: sermon.dateCaps,
                card: card, cardIndex: index, cardCount: count, reviewNoteId: nil,
                link: .lordsDayCard(noteId: sermon.id, card: index),
                isSample: sermon.isSample,
                sermon: lines,
                verseText: card.kind == .verse ? card.verseOsis.flatMap(verseText).flatMap { normalizedNoteField($0) } : nil
            )
        }
        reloadAfter = weekEnd
    }

    /// From the store, as the widget extension reads it.
    @MainActor public init(store: LordsDayStore, pendingReview: UUID?, pendingReviewCount: Int? = nil,
                           verseText: (String) -> String? = bundledEsvText(for:),
                           now: Date = Date(), calendar: Calendar = .current) throws {
        let reel = try LordsDayReel(store: store, today: now, calendar: calendar)
        let note = try pendingReview.flatMap { try store.note(id: $0) }
        self.init(sermons: reel.sermons, pendingReview: pendingReview, pendingReviewCount: pendingReviewCount,
                  pendingReviewTitle: note.flatMap { normalizedNoteField($0.sermonTitle) },
                  pendingReviewPassage: note.flatMap { normalizedNoteField($0.passageRef) },
                  verseText: verseText, now: now, calendar: calendar)
    }

    /// The App Group key under which the app records the note waiting on review.
    public static let pendingReviewKey = "WidgetPendingReviewNoteId"
    /// The App Group key under which the app records how many cards that review drafted (TKL-1159).
    public static let pendingReviewCountKey = "WidgetPendingReviewCardCount"
}

// MARK: - Catechism widget

/// The child the catechism widget shows: the one picked in its configuration,
/// else the active child, else the first; nil with no children.
public func catechismWidgetChild(_ children: [TodayChild], picked: UUID?, activeChildId: UUID?) -> TodayChild? {
    if let picked, let child = children.first(where: { $0.id == picked }) { return child }
    if let activeChildId, let child = children.first(where: { $0.id == activeChildId }) { return child }
    return children.first
}
