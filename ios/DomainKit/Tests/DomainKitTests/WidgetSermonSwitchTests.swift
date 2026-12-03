import Foundation
import SwiftData
import XCTest
@testable import DomainKit

/// The Lord's Day widget's sermon pill (TKL-1211, design TKL-1217): a tap shows the next of the
/// five newest kept sermons, newest first, wrapping; the choice resets when a new sermon is kept.
@MainActor final class WidgetSermonSwitchTests: XCTestCase {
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
    private func sermon(_ store: LordsDayStore, _ date: Date, title: String, cards: Int, sample: Bool = false) throws -> LordsDayNote {
        let note = LordsDayNote(serviceDate: date, passageRef: "Romans 8:28-30", sermonTitle: title, preacher: "Rev. Smith")
        note.isSample = sample
        try store.save(note)
        for i in 0..<cards { try store.appendCard(to: note, kind: .keyPoint, body: "\(title) \(i)") }
        return note
    }

    /// Six Sundays of kept sermons, Nov 29 newest, back to Oct 25.
    private func sixSundays(_ store: LordsDayStore) throws -> [LordsDayNote] {
        let dates = [day(2026, 11, 29), day(2026, 11, 22), day(2026, 11, 15), day(2026, 11, 8), day(2026, 11, 1), day(2026, 10, 25)]
        return try dates.enumerated().map { i, date in try sermon(store, date, title: "S\(i)", cards: 3 + i) }
    }

    private func timeline(_ store: LordsDayStore, choice: LordsDayWidgetSermonChoice? = nil,
                          offset: LordsDayWidgetCardOffset? = nil, now: Date) throws -> LordsDayWidgetTimeline {
        try LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: offset, sermonChoice: choice,
                                   now: now, calendar: calendar)
    }

    func testThePillCyclesTheFiveNewestKeptSermonsAndWraps() throws {
        let store = try makeStore()
        let notes = try sixSundays(store)
        let now = day(2026, 12, 1, hour: 12)
        let newest = try timeline(store, now: now)
        XCTAssertEqual(newest.sermonId, notes[0].id)
        XCTAssertEqual(newest.entries.first?.sermonPill, "1 of 5")

        var choice: LordsDayWidgetSermonChoice? = nil
        var offset: LordsDayWidgetCardOffset? = nil
        var seen: [UUID] = []
        for step in 1...5 {
            let next = try XCTUnwrap(LordsDayWidgetTimeline.nextSermon(store: store, choice: choice, now: now, calendar: calendar))
            choice = next.choice
            offset = next.offset
            let shown = try timeline(store, choice: choice, offset: offset, now: now)
            seen.append(try XCTUnwrap(shown.sermonId))
            XCTAssertEqual(shown.entries.first?.sermonPill, "\(step % 5 + 1) of 5")
        }
        // The sixth Sunday is never reached; the fifth tap wraps to the newest.
        XCTAssertEqual(seen, [notes[1].id, notes[2].id, notes[3].id, notes[4].id, notes[0].id])
    }

    func testSwitchingStartsTheNewSermonAtCardOneAndTheRailAdvancesFromThere() throws {
        let store = try makeStore()
        let notes = try sixSundays(store)
        // Wednesday noon: well into each sermon's week, so the schedule alone is past card 1.
        let now = day(2026, 12, 2, hour: 12)
        let next = try XCTUnwrap(LordsDayWidgetTimeline.nextSermon(store: store, choice: nil, now: now, calendar: calendar))
        XCTAssertEqual(next.choice.sermonId, notes[1].id)
        let shown = try timeline(store, choice: next.choice, offset: next.offset, now: now)
        XCTAssertEqual(shown.entries.first?.cardIndex, 0)
        XCTAssertEqual(shown.entries.first?.card?.body, "S1 0")
        XCTAssertEqual(shown.entries.first?.link, .lordsDayCard(noteId: notes[1].id, card: 0))
        // The next-card rail moves on from card 1.
        let tapped = LordsDayWidgetCardOffset.advanced(next.offset, sermonId: shown.sermonId!, weekStart: shown.weekStart!,
                                                       count: shown.cardCount)
        let after = try timeline(store, choice: next.choice, offset: tapped, now: now)
        XCTAssertEqual(after.entries.first?.cardIndex, 1)
        XCTAssertEqual(after.entries.first?.sermonPill, "2 of 5")

        // Round the ring and back to the same sermon: card 1 again, not where it was left.
        var choice = next.choice
        var offset = tapped
        for _ in 0..<5 {
            let step = try XCTUnwrap(LordsDayWidgetTimeline.nextSermon(store: store, choice: choice, now: now, calendar: calendar))
            choice = step.choice; offset = step.offset
        }
        XCTAssertEqual(choice.sermonId, notes[1].id)
        XCTAssertEqual(try timeline(store, choice: choice, offset: offset, now: now).entries.first?.cardIndex, 0)
    }

    func testOneKeptSermonHasNoPillAndNoSwitch() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 29), title: "Only", cards: 3)
        let now = day(2026, 12, 1)
        XCTAssertNil(try timeline(store, now: now).entries.first?.sermonPill)
        XCTAssertNil(try LordsDayWidgetTimeline.nextSermon(store: store, choice: nil, now: now, calendar: calendar))
    }

    func testTheSampleDoesNotCountOnceARealSermonIsKept() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Sample", cards: 3, sample: true)
        try sermon(store, day(2026, 11, 29), title: "Real", cards: 3)
        XCTAssertNil(try timeline(store, now: day(2026, 12, 1)).entries.first?.sermonPill)
    }

    func testKeepingANewSermonResetsTheChoiceToTheNewest() throws {
        let store = try makeStore()
        let notes = try sixSundays(store)
        let now = day(2026, 12, 1, hour: 12)
        let next = try XCTUnwrap(LordsDayWidgetTimeline.nextSermon(store: store, choice: nil, now: now, calendar: calendar))
        XCTAssertEqual(try timeline(store, choice: next.choice, offset: next.offset, now: now).sermonId, notes[1].id)
        let evening = try sermon(store, day(2026, 11, 29, hour: 18), title: "Evening", cards: 2)
        let after = try timeline(store, choice: next.choice, offset: next.offset, now: now)
        XCTAssertEqual(after.sermonId, evening.id)
        XCTAssertEqual(after.entries.first?.sermonPill, "1 of 5")
    }

    func testADeletedChoiceFallsBackToTheNewest() throws {
        let store = try makeStore()
        let notes = try sixSundays(store)
        let now = day(2026, 12, 1, hour: 12)
        let gone = LordsDayWidgetSermonChoice(sermonId: UUID(), newestId: notes[0].id)
        XCTAssertEqual(try timeline(store, choice: gone, now: now).sermonId, notes[0].id)
        // A sermon outside the five newest no longer counts either.
        let tooOld = LordsDayWidgetSermonChoice(sermonId: notes[5].id, newestId: notes[0].id)
        XCTAssertEqual(try timeline(store, choice: tooOld, now: now).sermonId, notes[0].id)
    }

    func testEarlierSundayAndTheEveningServiceAreNamed() throws {
        let store = try makeStore()
        let morning = try sermon(store, day(2026, 11, 29, hour: 10), title: "Morning", cards: 2)
        let evening = try sermon(store, day(2026, 11, 29, hour: 18), title: "Evening", cards: 2)
        let earlier = try sermon(store, day(2026, 11, 22), title: "Earlier", cards: 2)
        let now = day(2026, 12, 1, hour: 12)
        func shown(_ note: LordsDayNote) throws -> LordsDayWidgetEntry {
            let choice = LordsDayWidgetSermonChoice(sermonId: note.id, newestId: evening.id)
            return try XCTUnwrap(try timeline(store, choice: choice, now: now).entries.first)
        }
        let eve = try shown(evening)
        XCTAssertEqual(eve.sermon?.dateLine, "Sun · Nov 29 · Evening")
        XCTAssertFalse(eve.isEarlierSunday)
        let morn = try shown(morning)
        XCTAssertEqual(morn.sermon?.dateLine, "Sun · Nov 29")
        XCTAssertFalse(morn.isEarlierSunday)
        XCTAssertEqual(morn.sermonPill, "2 of 3")
        let old = try shown(earlier)
        XCTAssertTrue(old.isEarlierSunday)
        XCTAssertEqual(old.sermonPill, "3 of 3")
    }

    func testTheLargeFooterCarriesTheCardCountWhenThePillShows() throws {
        let store = try makeStore()
        try sixSundays(store)
        let entry = try XCTUnwrap(try timeline(store, now: day(2026, 11, 29, hour: 10)).entries.first)
        XCTAssertEqual(entry.largeFooterLine, "Romans 8:28-30 · card 1 of 3")

        let single = try makeStore()
        try sermon(single, day(2026, 11, 29), title: "Only", cards: 3)
        let one = try XCTUnwrap(try timeline(single, now: day(2026, 11, 29, hour: 10)).entries.first)
        XCTAssertEqual(one.largeFooterLine, "Romans 8:28-30")
    }

    func testTheChoiceRoundTripsThroughUserDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WidgetSermonSwitchTests.\(UUID())"))
        XCTAssertNil(LordsDayWidgetSermonChoice.load(from: defaults))
        let choice = LordsDayWidgetSermonChoice(sermonId: UUID(), newestId: UUID())
        choice.save(to: defaults)
        XCTAssertEqual(LordsDayWidgetSermonChoice.load(from: defaults), choice)
    }
}
