import Foundation
import SwiftData
import XCTest
@testable import DomainKit

/// Home Screen and Lock Screen widgets (TKL-1158): the Lord's Day widget's timeline,
/// the catechism widget's child and every widget's link into the app.
@MainActor final class WidgetsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func makeStore() throws -> LordsDayStore {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        return LordsDayStore(context: ModelContext(container))
    }

    @discardableResult
    private func sermon(_ store: LordsDayStore, _ date: Date, title: String, cards: Int) throws -> LordsDayNote {
        let note = LordsDayNote(serviceDate: date, passageRef: "Romans 8:28-30", sermonTitle: title, preacher: "Rev. Smith")
        try store.save(note)
        for i in 0..<cards { try store.appendCard(to: note, kind: .keyPoint, body: "\(title) \(i)") }
        return note
    }

    // MARK: Lord's Day timeline

    func testNoNotesGivesOneEmptyEntryThatOpensTheCamera() throws {
        let store = try makeStore()
        let now = day(2026, 11, 24)
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: now, calendar: calendar)
        XCTAssertEqual(timeline.entries.count, 1)
        let entry = timeline.entries[0]
        XCTAssertEqual(entry.date, now)
        XCTAssertNil(entry.card)
        XCTAssertNil(entry.reviewNoteId)
        XCTAssertEqual(entry.link, .lordsDayCapture)
    }

    func testANoteWithDraftsButNoKeptCardsIsEmptyAndOpensItsReview() throws {
        let store = try makeStore()
        let note = try sermon(store, day(2026, 11, 22), title: "Still drafting", cards: 0)
        let now = day(2026, 11, 24)
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: note.id, now: now, calendar: calendar)
        XCTAssertEqual(timeline.entries.count, 1)
        XCTAssertNil(timeline.entries[0].card)
        XCTAssertEqual(timeline.entries[0].reviewNoteId, note.id)
        XCTAssertEqual(timeline.entries[0].link, .lordsDayReview(noteId: note.id))
    }

    func testOneKeptSermonGivesOneEntryPerCardEachOpeningTheReelOnThatCard() throws {
        let store = try makeStore()
        let note = try sermon(store, day(2026, 11, 22), title: "The Golden Chain", cards: 3)
        // Sunday morning, before any card's slot has passed.
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: day(2026, 11, 22, hour: 0), calendar: calendar)
        XCTAssertEqual(timeline.entries.count, 3)
        XCTAssertEqual(timeline.entries.map { $0.card?.body }, ["The Golden Chain 0", "The Golden Chain 1", "The Golden Chain 2"])
        XCTAssertEqual(timeline.entries.map(\.link), (0..<3).map { .lordsDayCard(noteId: note.id, card: $0) })
        XCTAssertEqual(timeline.entries.map(\.cardIndex), [0, 1, 2])
        XCTAssertTrue(timeline.entries.allSatisfy { $0.cardCount == 3 && $0.sermonTitle == "The Golden Chain" })
    }

    func testTheNewestSermonWinsOverAnOlderOneAndOverAPendingReview() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 15), title: "Older", cards: 2)
        let newest = try sermon(store, day(2026, 11, 22), title: "Newest", cards: 2)
        let drafting = try sermon(store, day(2026, 11, 23), title: "Drafting", cards: 0)
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: drafting.id, now: day(2026, 11, 24), calendar: calendar)
        XCTAssertTrue(timeline.entries.allSatisfy { $0.sermonId == newest.id })
        XCTAssertEqual(timeline.entries.first?.sermonTitle, "Newest")
    }

    /// Cards are spaced evenly through the sermon's week (Sunday to Sunday), in order; the
    /// current slot starts now, past slots are dropped, and the widget reloads at the week's end.
    func testCardsAreSpacedEvenlyThroughTheWeekInOrder() throws {
        let store = try makeStore()
        let sunday = day(2026, 11, 22)
        let note = try sermon(store, sunday, title: "Seven", cards: 7)
        let weekStart = calendar.startOfDay(for: sunday)
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: weekStart)!

        let fromStart = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: weekStart, calendar: calendar)
        XCTAssertEqual(fromStart.entries.map(\.cardIndex), Array(0..<7))
        XCTAssertEqual(fromStart.entries.map(\.date), (0..<7).map { calendar.date(byAdding: .day, value: $0, to: weekStart)! })
        XCTAssertEqual(fromStart.reloadAfter, nextWeek)

        // Wednesday noon: card 3's slot is current, starting now; 4-6 follow at midnight.
        let wednesday = day(2026, 11, 25, hour: 12)
        let midweek = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: wednesday, calendar: calendar)
        XCTAssertEqual(midweek.entries.map(\.cardIndex), [3, 4, 5, 6])
        XCTAssertEqual(midweek.entries.first?.date, wednesday)
        XCTAssertEqual(midweek.entries[1].date, day(2026, 11, 26, hour: 0))

        // Two weeks later the same sermon cycles round again from card 0.
        let later = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: day(2026, 12, 6, hour: 1), calendar: calendar)
        XCTAssertEqual(later.entries.first?.cardIndex, 0)
        XCTAssertEqual(later.reloadAfter, day(2026, 12, 13, hour: 0))
        XCTAssertTrue(later.entries.allSatisfy { $0.sermonId == note.id })

        // Two cards split the week in half.
        let store2 = try makeStore()
        try sermon(store2, sunday, title: "Two", cards: 2)
        let two = try LordsDayWidgetTimeline(store: store2, pendingReview: nil, now: weekStart, calendar: calendar)
        XCTAssertEqual(two.entries.map(\.date), [weekStart, weekStart.addingTimeInterval(3.5 * 86_400)])
    }

    // MARK: Next card (TKL-1186)

    /// The rail's tap moves the widget one card on; the offset persists through the week and wraps.
    func testTheCardOffsetAdvancesOneCardAndWraps() throws {
        let store = try makeStore()
        let note = try sermon(store, day(2026, 11, 22), title: "Seven", cards: 7)
        let wednesday = day(2026, 11, 25, hour: 12)   // card 3's slot
        let plain = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: wednesday, calendar: calendar)
        XCTAssertEqual(plain.sermonId, note.id)
        XCTAssertEqual(plain.weekStart, calendar.startOfDay(for: day(2026, 11, 22)))
        XCTAssertEqual(plain.cardCount, 7)

        let one = LordsDayWidgetCardOffset.advanced(nil, sermonId: note.id, weekStart: plain.weekStart!, count: 7)
        XCTAssertEqual(one.offset, 1)
        let advanced = try LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: one, now: wednesday, calendar: calendar)
        XCTAssertEqual(advanced.entries.map(\.cardIndex), [4, 5, 6, 0])
        XCTAssertEqual(advanced.entries.map(\.link), [4, 5, 6, 0].map { .lordsDayCard(noteId: note.id, card: $0) })
        XCTAssertEqual(advanced.entries.first?.card?.body, "Seven 4")
        // The schedule keeps running: the later cards still hang off the slots that are left.
        XCTAssertEqual(advanced.entries.dropFirst().map(\.date), plain.entries.dropFirst().map(\.date))

        // Three more taps from 4 wraps past the last card to the first.
        var offset = one
        for _ in 0..<3 { offset = .advanced(offset, sermonId: note.id, weekStart: plain.weekStart!, count: 7) }
        XCTAssertEqual(offset.offset, 4)
        let wrapped = try LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: offset, now: wednesday, calendar: calendar)
        XCTAssertEqual(wrapped.entries.first?.cardIndex, 0)
        // Seven taps is the whole deck: back where the schedule is, stored as 0.
        for _ in 0..<3 { offset = .advanced(offset, sermonId: note.id, weekStart: plain.weekStart!, count: 7) }
        XCTAssertEqual(offset.offset, 0)
    }

    func testTheCardOffsetResetsWhenANewSermonIsKept() throws {
        let store = try makeStore()
        let old = try sermon(store, day(2026, 11, 22), title: "Old", cards: 4)
        let weekStart = calendar.startOfDay(for: day(2026, 11, 22))
        let stored = LordsDayWidgetCardOffset(sermonId: old.id, weekStart: weekStart, offset: 2)
        try sermon(store, day(2026, 11, 22, hour: 18), title: "Evening", cards: 4)
        let now = day(2026, 11, 22, hour: 20)
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: stored, now: now, calendar: calendar)
        XCTAssertNotEqual(timeline.sermonId, old.id)
        XCTAssertEqual(timeline.entries.first?.cardIndex, 0)
        // A tap on the new sermon starts counting from it, not from the old offset.
        let next = LordsDayWidgetCardOffset.advanced(stored, sermonId: timeline.sermonId!, weekStart: timeline.weekStart!, count: 4)
        XCTAssertEqual(next.offset, 1)
        XCTAssertEqual(next.sermonId, timeline.sermonId)
    }

    func testTheCardOffsetResetsWhenTheWeekRolls() throws {
        let store = try makeStore()
        let note = try sermon(store, day(2026, 11, 22), title: "Four", cards: 4)
        let lastWeek = calendar.startOfDay(for: day(2026, 11, 22))
        let stored = LordsDayWidgetCardOffset(sermonId: note.id, weekStart: lastWeek, offset: 2)
        let nextSunday = day(2026, 11, 29, hour: 1)
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: stored, now: nextSunday, calendar: calendar)
        XCTAssertEqual(timeline.weekStart, calendar.startOfDay(for: day(2026, 11, 29)))
        XCTAssertEqual(timeline.entries.map(\.cardIndex), [0, 1, 2, 3])
        let next = LordsDayWidgetCardOffset.advanced(stored, sermonId: note.id, weekStart: timeline.weekStart!, count: 4)
        XCTAssertEqual(next.offset, 1)
    }

    /// WidgetKit shows the newest entry whose date has passed, so the rebuilt timeline after a
    /// tap must start now, never at a future slot (or the face stays stale).
    func testTheFirstEntryOfAnOffsetTimelineIsDatedNow() throws {
        let store = try makeStore()
        let note = try sermon(store, day(2026, 11, 22), title: "Seven", cards: 7)
        let weekStart = calendar.startOfDay(for: day(2026, 11, 22))
        let stored = LordsDayWidgetCardOffset(sermonId: note.id, weekStart: weekStart, offset: 3)
        for now in [weekStart, day(2026, 11, 25, hour: 12), day(2026, 11, 28, hour: 23)] {
            let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: stored, now: now, calendar: calendar)
            XCTAssertEqual(timeline.entries.first?.date, now)
            XCTAssertTrue(timeline.entries.dropFirst().allSatisfy { $0.date > now })
        }
    }

    func testTheCardOffsetRoundTripsThroughUserDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WidgetsTests.\(UUID())"))
        XCTAssertNil(LordsDayWidgetCardOffset.load(from: defaults))
        let offset = LordsDayWidgetCardOffset(sermonId: UUID(), weekStart: day(2026, 11, 22, hour: 0), offset: 5)
        offset.save(to: defaults)
        XCTAssertEqual(LordsDayWidgetCardOffset.load(from: defaults), offset)
    }

    // MARK: Catechism widget

    private func child(_ name: String) -> TodayChild {
        TodayChild(id: UUID(), name: name, programSlug: "s", programShortTitle: "WSC", questionNumber: 3,
                   totalQuestions: 107, question: "Q", learned: 2, practisedToday: false, finished: false)
    }

    func testCatechismWidgetShowsThePickedChildElseTheActiveOneElseTheFirst() {
        let samuel = child("Samuel"), thomas = child("Thomas")
        XCTAssertEqual(catechismWidgetChild([samuel, thomas], picked: thomas.id, activeChildId: samuel.id)?.name, "Thomas")
        XCTAssertEqual(catechismWidgetChild([samuel, thomas], picked: nil, activeChildId: thomas.id)?.name, "Thomas")
        // A picked child that was removed falls back to the active child.
        XCTAssertEqual(catechismWidgetChild([samuel, thomas], picked: UUID(), activeChildId: thomas.id)?.name, "Thomas")
        XCTAssertEqual(catechismWidgetChild([samuel, thomas], picked: nil, activeChildId: nil)?.name, "Samuel")
        XCTAssertNil(catechismWidgetChild([], picked: nil, activeChildId: nil))
    }

    // MARK: links

    func testEveryWidgetLinkRoundTripsThroughItsURL() {
        let note = UUID(), kid = UUID()
        let links: [WidgetLink] = [
            .lordsDayCard(noteId: note, card: 4),
            .lordsDayReview(noteId: note),
            .lordsDayCapture,
            .catechismChild(childId: kid),
            .addChild,
        ]
        for link in links {
            XCTAssertEqual(link.url.scheme, WidgetLink.scheme)
            XCTAssertEqual(WidgetLink(url: link.url), link, link.url.absoluteString)
        }
        XCTAssertEqual(WidgetLink.lordsDayCard(noteId: note, card: 4).reelPage, 5)
    }

    func testForeignOrBrokenURLsAreNotWidgetLinks() {
        XCTAssertNil(WidgetLink(url: URL(string: "https://confessionalchristianity.com/widget/capture")!))
        XCTAssertNil(WidgetLink(url: URL(string: "confessionalchristianity://widget/lords-day/card?note=nope&card=1")!))
        XCTAssertNil(WidgetLink(url: URL(string: "confessionalchristianity://widget/lords-day/card?note=\(UUID())")!))
        XCTAssertNil(WidgetLink(url: URL(string: "confessionalchristianity://widget/somewhere")!))
    }
}
