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
    /// "2 of 5": the sermon pill on the medium and large faces (TKL-1211); nil with one sermon to show.
    public var sermonPill: String? = nil
    /// A sermon from before the newest Sunday: the large face says EARLIER SUNDAY over its title (TKL-1211).
    public var isEarlierSunday: Bool = false

    /// The large face's footer: the passage, plus "card 3 of 6" when the pill has taken the header's count.
    public var largeFooterLine: String {
        guard sermonPill != nil, cardCount > 0 else { return sermon?.passage ?? "" }
        return [sermon?.passage, "card \(positionLine)"].compactMap { $0 }.joined(separator: " · ")
    }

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
    /// The sermon shown, the start of its current week and its card count: what the next-card
    /// tap stores its offset against (TKL-1186). Nil with no kept sermon.
    public let sermonId: UUID?
    public let weekStart: Date?
    public let cardCount: Int

    /// `sermons` newest first, as `LordsDayReel` orders them; `pendingReview` is a note
    /// whose drafts wait for review (the app knows; capture files aren't in the App Group).
    /// `verseText` gives a verse card's words by OSIS: the widget passes the App Group's saved
    /// texts (`StoredVerseTexts.lookup()`), which fall back to the bundle (TKL-1184).
    public init(sermons: [ReelSermon], pendingReview: UUID?, pendingReviewCount: Int? = nil,
                pendingReviewTitle: String? = nil, pendingReviewPassage: String? = nil,
                verseText: (String) -> String? = bundledEsvText(for:),
                cardOffset: LordsDayWidgetCardOffset? = nil,
                sermonChoice: LordsDayWidgetSermonChoice? = nil,
                now: Date, calendar: Calendar = .current) {
        // The newest sermon, or the one the pill picked from the ring (TKL-1211).
        let pool = Self.sermonPool(sermons)
        let ring = Array(pool.prefix(Self.ringSize))
        let ringIndex = Self.ringIndex(of: sermonChoice, in: ring)
        guard ringIndex < ring.count else {
            entries = [.empty(date: now, reviewNoteId: pendingReview, reviewCount: pendingReviewCount,
                              reviewTitle: pendingReviewTitle, reviewPassage: pendingReviewPassage)]
            reloadAfter = nil
            sermonId = nil
            weekStart = nil
            cardCount = 0
            return
        }
        let sermon = ring[ringIndex]
        let serviceDay = calendar.startOfDay(for: sermon.serviceDate)
        let days = calendar.dateComponents([.day], from: serviceDay, to: calendar.startOfDay(for: now)).day ?? 0
        let weeks = max(0, days) / 7
        let weekStart = calendar.date(byAdding: .day, value: weeks * 7, to: serviceDay) ?? serviceDay
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart.addingTimeInterval(7 * 86_400)
        let count = sermon.cards.count
        let slot = weekEnd.timeIntervalSince(weekStart) / Double(count)
        let slotStarts = (0..<count).map { weekStart.addingTimeInterval(Double($0) * slot) }
        let current = slotStarts.lastIndex { $0 <= now } ?? 0
        // The rail's taps (TKL-1186) move every slot on by the same offset, wrapping, while the
        // schedule keeps running; a stored offset from another sermon or week counts as none.
        let offset = cardOffset?.offset(sermonId: sermon.id, weekStart: weekStart) ?? 0
        let weekday = LordsDayWidgetSermon.weekdays[calendar.component(.weekday, from: sermon.serviceDate) - 1]
        // A second service the same day says "Evening" when the note's time puts it there.
        let sharesDay = pool.contains { $0.id != sermon.id && calendar.startOfDay(for: $0.serviceDate) == serviceDay }
        let evening = sharesDay && calendar.component(.hour, from: sermon.serviceDate) >= Self.eveningHour
        let lines = LordsDayWidgetSermon(title: sermon.title, passage: sermon.passage, preacher: sermon.preacher,
                                         dateLine: "\(weekday) · \(sermon.shortDate)" + (evening ? " · Evening" : ""))
        let pill = ring.count > 1 ? "\(ringIndex + 1) of \(ring.count)" : nil
        let earlier = serviceDay < calendar.startOfDay(for: ring[0].serviceDate)
        entries = (current..<count).map { slotIndex in
            let index = (slotIndex + offset) % count
            let card = sermon.cards[index]
            return LordsDayWidgetEntry(
                // The first entry is always now: WidgetKit shows the newest entry whose date has
                // passed, so a rebuilt timeline starting in the future would leave the face stale.
                date: slotIndex == current ? now : slotStarts[slotIndex],
                sermonId: sermon.id, sermonTitle: sermon.title, sermonMeta: sermon.meta, dateCaps: sermon.dateCaps,
                card: card, cardIndex: index, cardCount: count, reviewNoteId: nil,
                link: .lordsDayCard(noteId: sermon.id, card: index),
                isSample: sermon.isSample,
                sermon: lines,
                verseText: card.kind == .verse ? card.verseOsis.flatMap(verseText).flatMap { normalizedNoteField($0) } : nil,
                sermonPill: pill,
                isEarlierSunday: earlier
            )
        }
        reloadAfter = weekEnd
        sermonId = sermon.id
        self.weekStart = weekStart
        cardCount = count
    }

    /// From the store, as the widget extension reads it.
    @MainActor public init(store: LordsDayStore, pendingReview: UUID?, pendingReviewCount: Int? = nil,
                           verseText: (String) -> String? = bundledEsvText(for:),
                           cardOffset: LordsDayWidgetCardOffset? = nil,
                           sermonChoice: LordsDayWidgetSermonChoice? = nil,
                           now: Date = Date(), calendar: Calendar = .current) throws {
        let reel = try LordsDayReel(store: store, today: now, calendar: calendar)
        let note = try pendingReview.flatMap { try store.note(id: $0) }
        self.init(sermons: reel.sermons, pendingReview: pendingReview, pendingReviewCount: pendingReviewCount,
                  pendingReviewTitle: note.flatMap { normalizedNoteField($0.sermonTitle) },
                  pendingReviewPassage: note.flatMap { normalizedNoteField($0.passageRef) },
                  verseText: verseText, cardOffset: cardOffset, sermonChoice: sermonChoice, now: now, calendar: calendar)
    }

    // MARK: The sermon pill (TKL-1211)

    /// How many of the newest kept sermons the pill cycles through.
    public static let ringSize = 5
    /// A same-day service from this hour on is the evening one.
    static let eveningHour = 16

    /// Kept sermons, newest first; once a real one exists the first-Sunday sample drops out (TKL-1167).
    static func sermonPool(_ sermons: [ReelSermon]) -> [ReelSermon] {
        let kept = sermons.filter { !$0.cards.isEmpty }
        let real = kept.filter { !$0.isSample }
        return real.isEmpty ? kept : real
    }

    /// Where the stored choice sits in the ring: 0 (the newest) when there is none, it was made
    /// before a newer sermon was kept, or its sermon is gone or no longer among the newest.
    static func ringIndex(of choice: LordsDayWidgetSermonChoice?, in ring: [ReelSermon]) -> Int {
        guard let choice, let newest = ring.first, choice.newestId == newest.id else { return 0 }
        return ring.firstIndex { $0.id == choice.sermonId } ?? 0
    }

    /// One tap on the pill: the next sermon in the ring (wrapping to the newest) and a card offset
    /// that puts its first card in the current slot. Nil with fewer than two sermons to show.
    public static func nextSermon(sermons: [ReelSermon], choice: LordsDayWidgetSermonChoice?, now: Date,
                                  calendar: Calendar = .current)
        -> (choice: LordsDayWidgetSermonChoice, offset: LordsDayWidgetCardOffset)? {
        let ring = Array(sermonPool(sermons).prefix(ringSize))
        guard ring.count > 1 else { return nil }
        let next = ring[(ringIndex(of: choice, in: ring) + 1) % ring.count]
        let chosen = LordsDayWidgetSermonChoice(sermonId: next.id, newestId: ring[0].id)
        let plain = LordsDayWidgetTimeline(sermons: sermons, pendingReview: nil, sermonChoice: chosen, now: now, calendar: calendar)
        guard let weekStart = plain.weekStart, let current = plain.entries.first?.cardIndex, plain.cardCount > 0 else { return nil }
        let offset = (plain.cardCount - current) % plain.cardCount
        return (chosen, LordsDayWidgetCardOffset(sermonId: next.id, weekStart: weekStart, offset: offset))
    }

    /// From the store, as the widget's intent reads it.
    @MainActor public static func nextSermon(store: LordsDayStore, choice: LordsDayWidgetSermonChoice?, now: Date = Date(),
                                             calendar: Calendar = .current) throws
        -> (choice: LordsDayWidgetSermonChoice, offset: LordsDayWidgetCardOffset)? {
        nextSermon(sermons: try LordsDayReel(store: store, today: now, calendar: calendar).sermons, choice: choice,
                   now: now, calendar: calendar)
    }

    /// The App Group key under which the app records the note waiting on review.
    public static let pendingReviewKey = "WidgetPendingReviewNoteId"
    /// The App Group key under which the app records how many cards that review drafted (TKL-1159).
    public static let pendingReviewCountKey = "WidgetPendingReviewCardCount"
}

/// How many cards the Lord's Day widget's rail has been tapped on past its schedule (TKL-1186),
/// stored in the App Group with the sermon and week it belongs to, so a new sermon kept or the
/// week rolling starts again from the schedule.
public struct LordsDayWidgetCardOffset: Codable, Equatable, Sendable {
    public let sermonId: UUID
    public let weekStart: Date
    /// Cards ahead of the schedule, 0..<count.
    public let offset: Int

    public init(sermonId: UUID, weekStart: Date, offset: Int) {
        self.sermonId = sermonId; self.weekStart = weekStart; self.offset = offset
    }

    /// The offset for that sermon and week: this one's, or 0 if it was stored for another.
    public func offset(sermonId: UUID, weekStart: Date) -> Int {
        sermonId == self.sermonId && weekStart == self.weekStart ? max(0, offset) : 0
    }

    /// One tap: one card further than `stored` (when it is this sermon's and week's), wrapping at `count`.
    public static func advanced(_ stored: LordsDayWidgetCardOffset?, sermonId: UUID, weekStart: Date,
                                count: Int) -> LordsDayWidgetCardOffset {
        let now = stored?.offset(sermonId: sermonId, weekStart: weekStart) ?? 0
        return LordsDayWidgetCardOffset(sermonId: sermonId, weekStart: weekStart, offset: count > 0 ? (now + 1) % count : 0)
    }

    /// The App Group key it is saved under.
    public static let key = "WidgetLordsDayCardOffset"

    public static func load(from defaults: UserDefaults) -> LordsDayWidgetCardOffset? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LordsDayWidgetCardOffset.self, from: $0) }
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// The sermon the Lord's Day widget's pill picked (TKL-1211), stored in the App Group with the newest
/// sermon at the time, so keeping a new sermon resets every face to the newest.
public struct LordsDayWidgetSermonChoice: Codable, Equatable, Sendable {
    public let sermonId: UUID
    /// The newest kept sermon when the choice was made.
    public let newestId: UUID

    public init(sermonId: UUID, newestId: UUID) { self.sermonId = sermonId; self.newestId = newestId }

    /// The App Group key it is saved under.
    public static let key = "WidgetLordsDaySermonChoice"

    public static func load(from defaults: UserDefaults) -> LordsDayWidgetSermonChoice? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LordsDayWidgetSermonChoice.self, from: $0) }
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Catechism widget

/// The child the catechism widget shows: the one picked in its configuration,
/// else the active child, else the first; nil with no children.
public func catechismWidgetChild(_ children: [TodayChild], picked: UUID?, activeChildId: UUID?) -> TodayChild? {
    if let picked, let child = children.first(where: { $0.id == picked }) { return child }
    if let activeChildId, let child = children.first(where: { $0.id == activeChildId }) { return child }
    return children.first
}
