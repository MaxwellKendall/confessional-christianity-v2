import Foundation
import SwiftData
import XCTest
@testable import DomainKit

/// The Lord's Day landing page and its reel (TKL-1063, design TKL-1062).
@MainActor final class LordsDayReelTests: XCTestCase {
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
    private func sermon(_ store: LordsDayStore, _ date: Date, title: String?, passage: String? = "Revelation 2:8-11",
                        preacher: String? = "Rev. Smith", cards: Int) throws -> LordsDayNote {
        let note = LordsDayNote(serviceDate: date, passageRef: passage, sermonTitle: title, preacher: preacher)
        try store.save(note)
        for i in 0..<cards { try store.appendCard(to: note, kind: .keyPoint, body: "\(title ?? "untitled") \(i)") }
        return note
    }

    // MARK: building

    func testSermonsAreNewestFirstAndSkipNotesWithoutKeptCards() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 8), title: "The Golden Chain", cards: 4)
        try sermon(store, day(2026, 11, 22), title: "To the Church at Smyrna", cards: 6)
        try sermon(store, day(2026, 11, 15), title: "Not kept yet", cards: 0)
        try sermon(store, day(2026, 11, 1), title: "Kept by His Power", cards: 3)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        XCTAssertEqual(reel.sermons.map(\.title), ["To the Church at Smyrna", "The Golden Chain", "Kept by His Power"])
        // A cover, then its cards.
        XCTAssertEqual(reel.sermons.map(\.pageCount), [7, 5, 4])
        XCTAssertEqual(reel.pageCount, 16)
        // The cover has its own colour and each card keeps its own.
        let smyrna = reel.sermons[0]
        XCTAssertEqual(smyrna.palette(atPage: 0), smyrna.coverPalette)
        XCTAssertEqual(smyrna.palette(atPage: 3), smyrna.cards[2].palette)
        XCTAssertNotEqual(smyrna.palette(atPage: 1), smyrna.coverPalette)
    }

    /// TKL-1085: a kept sermon whose date is corrected leaves "This week" and takes its place among earlier ones.
    func testChangingAKeptSermonsDateMovesItOffThisWeekAndIntoPlace() throws {
        let store = try makeStore()
        let today = day(2026, 11, 26)
        let uploaded = try sermon(store, day(2026, 11, 22), title: "Photographed weeks later", cards: 2)
        try sermon(store, day(2026, 11, 15), title: "Fifteenth", cards: 1)
        try sermon(store, day(2026, 11, 1), title: "First", cards: 1)
        XCTAssertEqual(try LordsDayReel(store: store, calendar: calendar).thisWeek(today: today, calendar: calendar)?.title, "Photographed weeks later")

        var edit = SermonDetailsEdit(note: uploaded)
        edit.serviceDate = day(2026, 11, 8)
        try store.updateDetails(edit, for: uploaded)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        XCTAssertNil(reel.thisWeek(today: today, calendar: calendar))
        XCTAssertEqual(reel.sermons.map(\.title), ["Fifteenth", "Photographed weeks later", "First"])
        XCTAssertEqual(reel.earlier(today: today, calendar: calendar).map(\.title), ["Fifteenth", "Photographed weeks later", "First"])
    }

    /// TKL-1115: editing one of two sermons on the same Sunday doesn't swap their order.
    func testSameDaySermonsKeepTheirOrderWhenOneIsEdited() throws {
        let store = try makeStore()
        let older = LordsDayNote(serviceDate: day(2026, 11, 22), sermonTitle: "Morning", createdAt: day(2026, 11, 22, hour: 12))
        try store.save(older)
        try store.appendCard(to: older, kind: .keyPoint, body: "m")
        let newer = LordsDayNote(serviceDate: day(2026, 11, 22), sermonTitle: "Evening", createdAt: day(2026, 11, 22, hour: 20))
        try store.save(newer)
        try store.appendCard(to: newer, kind: .keyPoint, body: "e")
        XCTAssertEqual(try LordsDayReel(store: store, calendar: calendar).sermons.map(\.title), ["Evening", "Morning"])

        var edit = SermonDetailsEdit(note: older)
        edit.title = "Morning, retitled"
        try store.updateDetails(edit, for: older)
        XCTAssertEqual(try LordsDayReel(store: store, calendar: calendar).sermons.map(\.title), ["Evening", "Morning, retitled"])
    }

    /// TKL-1115: after a rebuild the reel stays on the same sermon and page, wherever it moved to.
    func testReanchoringFollowsTheSermonAfterAReorder() throws {
        let store = try makeStore()
        let moved = try sermon(store, day(2026, 11, 22), title: "Moved", cards: 2)
        try sermon(store, day(2026, 11, 15), title: "Fifteenth", cards: 3)
        try sermon(store, day(2026, 11, 1), title: "First", cards: 1)
        let before = try LordsDayReel(store: store, calendar: calendar)
        let cover = ReelPosition(sermon: 0, page: 0)

        var edit = SermonDetailsEdit(note: moved)
        edit.title = "Moved and retitled"
        edit.serviceDate = day(2026, 11, 8)
        try store.updateDetails(edit, for: moved)
        let after = try LordsDayReel(store: store, calendar: calendar)
        XCTAssertEqual(after.sermons.map(\.title), ["Fifteenth", "Moved and retitled", "First"])

        let anchored = after.reanchor(cover, from: before)
        XCTAssertEqual(anchored, ReelPosition(sermon: 1, page: 0))
        XCTAssertEqual(after.sermons[anchored.sermon].title, "Moved and retitled")
        // A card page keeps its page, clamped to the sermon's pages.
        XCTAssertEqual(after.reanchor(ReelPosition(sermon: 0, page: 2), from: before), ReelPosition(sermon: 1, page: 2))
        // A sermon that didn't move stays where it is.
        XCTAssertEqual(after.reanchor(ReelPosition(sermon: 2, page: 1), from: before), ReelPosition(sermon: 2, page: 1))
        // A sermon that's gone falls back to the same slot, clamped.
        let empty = LordsDayReel(testSermonPageCounts: [])
        XCTAssertEqual(empty.reanchor(cover, from: before), ReelPosition(sermon: 0, page: 0))
    }

    func testDeletingTheCurrentSermonAnchorsToTheNeighboringCover() throws {
        let store = try makeStore()
        let current = try sermon(store, day(2026, 11, 22), title: "This week", cards: 2)
        let previous = try sermon(store, day(2026, 11, 15), title: "Last week", cards: 2)
        let today = day(2026, 11, 24)
        let before = try LordsDayReel(store: store, today: today, calendar: calendar)
        XCTAssertEqual(store.todaySermon(on: today, calendar: calendar).day?.sermonTitle, "This week")
        var memory = LordsDayStackMemory()
        memory.remember(page: 2, for: current.id)
        memory.remember(page: 1, for: previous.id)

        try store.removeNote(current)
        memory.forget(current.id)
        XCTAssertEqual(memory.stored, [previous.id.uuidString: 1])
        let after = try LordsDayReel(store: store, today: today, calendar: calendar)
        let anchored = after.reanchor(ReelPosition(sermon: 0, page: 1), from: before)
        XCTAssertEqual(anchored, ReelPosition(sermon: 0, page: 0))
        XCTAssertEqual(after.sermons[anchored.sermon].id, previous.id)
        XCTAssertNil(after.thisWeek(today: today, calendar: calendar))
        XCTAssertNil(store.todaySermon(on: today, calendar: calendar).day)
    }

    func testBindingNamesTheSermonAndFallsBackToPassageThenDate() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "To the Church at Smyrna", cards: 1)
        try sermon(store, day(2026, 11, 15), title: nil, passage: "John 1:14-18", preacher: nil, cards: 1)
        try sermon(store, day(2026, 11, 8), title: nil, passage: nil, preacher: nil, cards: 1)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        XCTAssertEqual(reel.sermons[0].title, "To the Church at Smyrna")
        XCTAssertEqual(reel.sermons[0].meta, "Revelation 2:8-11 · Rev. Smith")
        XCTAssertEqual(reel.sermons[1].title, "John 1:14-18")
        XCTAssertNil(reel.sermons[1].meta)
        XCTAssertEqual(reel.sermons[2].title, "Sunday, November 8")
        XCTAssertEqual(reel.sermons[0].shortDate, "Nov 22")
        XCTAssertEqual(reel.sermons[0].dateCaps, "NOV 22")
    }

    func testAnOlderYearCarriesItsYearInTheShortDate() throws {
        let store = try makeStore()
        try sermon(store, day(2025, 11, 23), title: "The Means of Grace", cards: 1)
        let reel = try LordsDayReel(store: store, today: day(2026, 11, 26), calendar: calendar)
        XCTAssertEqual(reel.sermons[0].shortDate, "Nov 23, 2025")
    }

    // MARK: positions

    func testFlatIndexAndPositionRoundTrip() throws {
        let reel = LordsDayReel(testSermonPageCounts: [7, 5, 4])
        XCTAssertEqual(reel.flatIndex(of: ReelPosition(sermon: 0, page: 0)), 0)
        XCTAssertEqual(reel.flatIndex(of: ReelPosition(sermon: 1, page: 0)), 7)
        XCTAssertEqual(reel.flatIndex(of: ReelPosition(sermon: 2, page: 3)), 15)
        for flat in 0..<reel.pageCount {
            XCTAssertEqual(reel.flatIndex(of: reel.position(at: flat)), flat)
        }
        XCTAssertEqual(reel.position(at: 6), ReelPosition(sermon: 0, page: 6))
        XCTAssertEqual(reel.position(at: 7), ReelPosition(sermon: 1, page: 0))
        // Out of range clamps.
        XCTAssertEqual(reel.position(at: 99), ReelPosition(sermon: 2, page: 3))
        XCTAssertEqual(reel.position(at: -3), ReelPosition(sermon: 0, page: 0))
        XCTAssertEqual(reel.flatIndex(of: ReelPosition(sermon: 1, page: 40)), 11)
    }

    func testCountLabelsAndTopBar() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "To the Church at Smyrna", cards: 6)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        XCTAssertEqual(reel.countLabel(ReelPosition(sermon: 0, page: 0)), "6 cards")
        XCTAssertEqual(reel.countLabel(ReelPosition(sermon: 0, page: 4)), "5 of 7")
        // The reel's card drops its own binding (TKL-1154), so the top bar carries the passage.
        XCTAssertEqual(reel.topBarSubtitle(ReelPosition(sermon: 0, page: 4)), "NOV 22 · REVELATION 2:8-11 · 5 OF 7")
    }

    func testTopBarLeavesOutAMissingPassageOrOneThatIsTheTitle() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Untitled", passage: nil, cards: 2)
        try sermon(store, day(2026, 11, 15), title: nil, passage: "Romans 8:28-30", cards: 2)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        XCTAssertEqual(reel.topBarSubtitle(ReelPosition(sermon: 0, page: 1)), "NOV 22 · 2 OF 3")
        XCTAssertEqual(reel.sermons[1].title, "Romans 8:28-30")
        XCTAssertEqual(reel.topBarSubtitle(ReelPosition(sermon: 1, page: 0)), "NOV 15 · 1 OF 3")
    }

    // MARK: the dot rail

    func testRailShowsTheCurrentSermonsDotsWithNeighbourMarks() {
        let reel = LordsDayReel(testSermonPageCounts: [7, 5, 4])
        let first = reel.rail(at: ReelPosition(sermon: 0, page: 2))
        XCTAssertEqual(first, ReelRail(dots: 7, current: 2, hasPrevious: false, hasNext: true))
        let middle = reel.rail(at: ReelPosition(sermon: 1, page: 0))
        XCTAssertEqual(middle, ReelRail(dots: 5, current: 0, hasPrevious: true, hasNext: true))
        let last = reel.rail(at: ReelPosition(sermon: 2, page: 3))
        XCTAssertEqual(last, ReelRail(dots: 4, current: 3, hasPrevious: true, hasNext: false))
        // More sermons still to load count as a next one.
        let more = LordsDayReel(testSermonPageCounts: [7, 5, 4], hasMore: true)
        XCTAssertTrue(more.rail(at: ReelPosition(sermon: 2, page: 0)).hasNext)
    }

    // TKL-1122: the rail shows at most eight dots, a window that slides with the current page,
    // with its end dots smaller where more pages run past it.
    func testRailShowsEveryDotUpToEight() {
        let short = ReelRail(dots: 4, current: 1, hasPrevious: false, hasNext: true)
        XCTAssertEqual(short.window, 0..<4)
        XCTAssertEqual(short.windowDots, [.plain, .current, .plain, .plain])
        let eight = ReelRail(dots: 8, current: 7, hasPrevious: true, hasNext: false)
        XCTAssertEqual(eight.windowDots, [.plain, .plain, .plain, .plain, .plain, .plain, .plain, .current])
    }

    func testLongSermonsSlideAnEightDotWindow() {
        let start = ReelRail(dots: 23, current: 2, hasPrevious: false, hasNext: true)
        XCTAssertEqual(start.window, 0..<8)
        XCTAssertEqual(start.windowDots, [.plain, .plain, .current, .plain, .plain, .plain, .plain, .more])
        let middle = ReelRail(dots: 23, current: 10, hasPrevious: true, hasNext: true)
        XCTAssertEqual(middle.window, 7..<15)
        XCTAssertEqual(middle.windowDots, [.more, .plain, .plain, .current, .plain, .plain, .plain, .more])
        let end = ReelRail(dots: 23, current: 22, hasPrevious: true, hasNext: false)
        XCTAssertEqual(end.window, 15..<23)
        XCTAssertEqual(end.windowDots, [.more, .plain, .plain, .plain, .plain, .plain, .plain, .current])
        // A 40-card sermon takes the same room as an 8-card one.
        XCTAssertEqual(ReelRail(dots: 41, current: 20, hasPrevious: true, hasNext: true).windowDots.count, 8)
    }

    func testScrubMovesOneCardPerDotSpacingAcrossSermonsAndClamps() {
        XCTAssertEqual(ReelScrub.target(from: 4, dragOffset: 0, pageCount: 16), 4)
        XCTAssertEqual(ReelScrub.target(from: 4, dragOffset: ReelScrub.spacing * 3, pageCount: 16), 7)
        XCTAssertEqual(ReelScrub.target(from: 4, dragOffset: ReelScrub.spacing * 0.4, pageCount: 16), 4)
        XCTAssertEqual(ReelScrub.target(from: 4, dragOffset: ReelScrub.spacing * 0.6, pageCount: 16), 5)
        XCTAssertEqual(ReelScrub.target(from: 4, dragOffset: -ReelScrub.spacing * 10, pageCount: 16), 0)
        XCTAssertEqual(ReelScrub.target(from: 4, dragOffset: ReelScrub.spacing * 40, pageCount: 16), 15)
        XCTAssertEqual(ReelScrub.spacing, 14)
    }

    // MARK: loading earlier sermons as you near the end

    func testWindowLoadsEarlierSermonsAsYouNearTheEnd() throws {
        let store = try makeStore()
        for k in 0..<10 { try sermon(store, day(2026, 11, 22).addingTimeInterval(Double(-7 * k) * 86_400), title: "S\(k)", cards: 3) }
        let all = try LordsDayReel(store: store, calendar: calendar)
        let window = all.window(sermons: LordsDayReel.initialSermons)
        XCTAssertEqual(window.sermons.count, 3)
        XCTAssertTrue(window.hasMore)
        // Far from the end: nothing more.
        XCTAssertEqual(all.sermonsToLoad(loaded: 3, atFlat: 0), 3)
        // Within the lookahead of the loaded end: two more.
        XCTAssertEqual(all.sermonsToLoad(loaded: 3, atFlat: 9), 5)
        // Opening an earlier sermon loads through it and one past.
        XCTAssertEqual(all.sermonsToLoad(loaded: 3, through: 6), 8)
        // Never past what there is.
        XCTAssertEqual(all.sermonsToLoad(loaded: 9, atFlat: 35), 10)
        XCTAssertFalse(all.window(sermons: 10).hasMore)
    }

    // MARK: where the stack reopens

    func testStackReopensWhereYouLeftOffClamped() throws {
        let store = try makeStore()
        let note = try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 6)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        var memory = LordsDayStackMemory()
        XCTAssertEqual(memory.page(for: reel.sermons[0]), 0)
        memory.remember(page: 4, for: note.id)
        XCTAssertEqual(memory.page(for: reel.sermons[0]), 4)
        memory.remember(page: 40, for: note.id)
        XCTAssertEqual(memory.page(for: reel.sermons[0]), 6)
        // It survives a round trip through its stored form.
        let restored = LordsDayStackMemory(stored: memory.stored)
        XCTAssertEqual(restored.page(for: reel.sermons[0]), 6)
        XCTAssertEqual(LordsDayStackMemory(stored: ["junk": 3, note.id.uuidString: -2]).page(for: reel.sermons[0]), 0)
    }

    // MARK: opening the reel from the journal (TKL-1085 pass 2)

    func testTheJournalOpensTheReelAtThatSermonNotTheTop() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 6)
        let chain = try sermon(store, day(2026, 11, 8), title: "The Golden Chain", cards: 4)
        let unkept = try sermon(store, day(2026, 11, 15), title: "Not kept yet", cards: 0)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        var memory = LordsDayStackMemory()
        // Never read: its cover.
        XCTAssertEqual(reel.opening(sermon: chain.id, memory: memory), ReelPosition(sermon: 1, page: 0))
        // Read before, from either place: the card last read, which the landing page shares.
        memory.remember(page: 3, for: chain.id)
        XCTAssertEqual(reel.opening(sermon: chain.id, memory: memory), ReelPosition(sermon: 1, page: 3))
        XCTAssertEqual(reel.flatIndex(of: reel.opening(sermon: chain.id, memory: memory)!), 7 + 3)
        // A sermon with no kept cards isn't in the reel.
        XCTAssertNil(reel.opening(sermon: unkept.id, memory: memory))
        XCTAssertNil(reel.opening(sermon: UUID(), memory: memory))
    }

    /// TKL-1237: finishing a review opens the sermon just kept, on its cover, even when it is an
    /// earlier Sunday than one already kept; the reel itself stays newest Sunday first.
    func testKeepingASermonOpensItEvenWhenANewerSundayIsKept() throws {
        let store = try makeStore()
        let today = day(2026, 11, 26)
        try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 3)
        try sermon(store, day(2026, 11, 1), title: "Kept by His Power", cards: 2)
        let caughtUp = LordsDayNote(serviceDate: day(2026, 11, 8), passageRef: "Romans 8:28-30", sermonTitle: "The Golden Chain")
        try store.save(caughtUp)
        XCTAssertNil(try LordsDayReel(store: store, calendar: calendar).openingAfterKeeping(caughtUp.id))

        try store.keepCards([
            KeptCard(kind: .keyPoint, body: "Those he called he justified", verseRef: nil, attribution: nil, editedByUser: false),
            KeptCard(kind: .keyPoint, body: "Not one link breaks", verseRef: nil, attribution: nil, editedByUser: false),
        ], for: caughtUp, captureRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let reel = try LordsDayReel(store: store, today: today, calendar: calendar)
        XCTAssertEqual(reel.sermons.map(\.title), ["Smyrna", "The Golden Chain", "Kept by His Power"])
        XCTAssertEqual(reel.thisWeek(today: today, calendar: calendar)?.title, "Smyrna")
        let opening = try XCTUnwrap(reel.openingAfterKeeping(caughtUp.id))
        XCTAssertEqual(reel.sermons[opening.sermon].id, caughtUp.id)
        XCTAssertEqual(opening, ReelPosition(sermon: 1, page: 0))
        // The newest Sunday's keep opens it too, at the top of the reel.
        XCTAssertEqual(reel.openingAfterKeeping(reel.sermons[0].id), ReelPosition(sermon: 0, page: 0))
    }

    func testTheStackPeeksTheTwoCardsAfterTheTopOne() {
        XCTAssertEqual(LordsDayStackMemory.peeking(after: 4, pageCount: 7), [5, 6])
        XCTAssertEqual(LordsDayStackMemory.peeking(after: 6, pageCount: 7), [0, 1])
        XCTAssertEqual(LordsDayStackMemory.peeking(after: 0, pageCount: 2), [1, 0])
    }

    // MARK: swiping the landing stack sideways (TKL-1096)

    func testTheStackSwipesNewestToOldestWithoutWrapping() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 6)
        try sermon(store, day(2026, 11, 15), title: "Grace upon Grace", cards: 3)
        try sermon(store, day(2026, 11, 8), title: "The Golden Chain", cards: 4)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        // Older is the next sermon along; newer the one before.
        XCTAssertEqual(reel.stackStep(from: 0, by: 1), 1)
        XCTAssertEqual(reel.stackStep(from: 1, by: -1), 0)
        // At either end it stays put: no wrapping round.
        XCTAssertEqual(reel.stackStep(from: 2, by: 1), 2)
        XCTAssertEqual(reel.stackStep(from: 0, by: -1), 0)
        XCTAssertEqual(LordsDayReel(testSermonPageCounts: []).stackStep(from: 0, by: 1), 0)
    }

    func testTheStackOpensOnThisWeekAndKeepsTheSermonYouSwipedTo() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 6)
        let chain = try sermon(store, day(2026, 11, 8), title: "The Golden Chain", cards: 4)
        let reel = try LordsDayReel(store: store, today: day(2026, 11, 26), calendar: calendar)
        let thursday = day(2026, 11, 26)
        XCTAssertEqual(reel.stackSermon(shown: nil, today: thursday, calendar: calendar), 0)
        XCTAssertEqual(reel.stackSermon(shown: chain.id, today: thursday, calendar: calendar), 1)
        // A sermon no longer kept falls back to this week's.
        XCTAssertEqual(reel.stackSermon(shown: UUID(), today: thursday, calendar: calendar), 0)
        // With no sermon this week there is no stack.
        XCTAssertNil(reel.stackSermon(shown: nil, today: day(2026, 12, 3), calendar: calendar))
        XCTAssertEqual(reel.stackSermon(shown: chain.id, today: day(2026, 12, 3), calendar: calendar), 1)
    }

    func testTheStackHeaderNamesThisWeekOrTheSermonsDate() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 6)
        try sermon(store, day(2026, 11, 15), title: "Grace upon Grace", cards: 3)
        try sermon(store, day(2025, 11, 23), title: "A year ago", cards: 2)
        let thursday = day(2026, 11, 26)
        let reel = try LordsDayReel(store: store, today: thursday, calendar: calendar)
        XCTAssertEqual(reel.stackHeader(reel.sermons[0], today: thursday, calendar: calendar), "THIS WEEK'S SERMON")
        XCTAssertEqual(reel.stackHeader(reel.sermons[1], today: thursday, calendar: calendar), "NOV 15")
        XCTAssertEqual(reel.stackHeader(reel.sermons[2], today: thursday, calendar: calendar), "NOV 23, 2025")
    }

    func testTheStackHintSaysWhereTheSwipeGoes() {
        let three = LordsDayReel(testSermonPageCounts: [7, 5, 4])
        XCTAssertEqual(three.stackHint(at: 0), "Tap to open · swipe for earlier")
        XCTAssertEqual(three.stackHint(at: 1), "Tap to open · swipe for earlier")
        XCTAssertEqual(three.stackHint(at: 2), "Tap to open · your first kept")
        XCTAssertEqual(LordsDayReel(testSermonPageCounts: [7]).stackHint(at: 0), "Tap to open the stack")
    }

    // MARK: the landing page's state

    func testLandingStates() {
        func state(sunday: Bool = false, thisWeek: Bool = false, kept: Bool = false, reading: Bool = false,
                   failed: Bool = false, review: Bool = false, empty: Bool = false, waiting: Bool = false) -> LordsDayLanding.Kind {
            LordsDayLanding.kind(isSunday: sunday, hasThisWeeksSermon: thisWeek, hasAnyKeptSermon: kept,
                                 isReadingNotes: reading, readFailed: failed, hasPendingReview: review,
                                 pendingReviewIsEmpty: empty, waitingForNetwork: waiting)
        }
        XCTAssertEqual(state(), .firstSunday)
        XCTAssertEqual(state(kept: true), .noSermon)
        XCTAssertEqual(state(sunday: true, kept: true), .sundayBeforeNotes)
        XCTAssertEqual(state(sunday: true), .firstSunday)
        XCTAssertEqual(state(thisWeek: true, kept: true), .week)
        XCTAssertEqual(state(sunday: true, thisWeek: true, kept: true), .week)
        XCTAssertEqual(state(kept: true, review: true), .reviewPending)
        XCTAssertEqual(state(review: true), .reviewPending)
        XCTAssertEqual(state(kept: true, reading: true), .readingNotes)
        XCTAssertEqual(state(kept: true, reading: true, failed: true), .readFailed)
        // TKL-1242: notes that stopped only because the phone is offline are waiting, not failed.
        XCTAssertEqual(state(kept: true, failed: true, review: true, waiting: true), .waitingForNetwork)
        XCTAssertEqual(state(failed: true, review: true, waiting: true), .waitingForNetwork)
        XCTAssertEqual(state(thisWeek: true, kept: true, failed: true, review: true, waiting: true), .waitingForNetwork)
        // A real failure online still shows the error card.
        XCTAssertEqual(state(kept: true, failed: true, review: true, waiting: false), .readFailed)
        // Once the retry is running, it is reading again.
        XCTAssertEqual(state(kept: true, reading: true, review: true, waiting: false), .readingNotes)
        // A draft waiting takes the stack's place even when the week already has kept cards.
        XCTAssertEqual(state(thisWeek: true, kept: true, review: true), .reviewPending)
        // TKL-1103: a second capture that drafted nothing doesn't hide the sermon just kept.
        XCTAssertEqual(state(thisWeek: true, kept: true, review: true, empty: true), .week)
        XCTAssertEqual(state(sunday: true, thisWeek: true, kept: true, review: true, empty: true), .week)
        // With no sermon kept this week, the empty review still shows so it can be discarded.
        XCTAssertEqual(state(kept: true, review: true, empty: true), .reviewPending)
    }

    // TKL-1103 review round 1: with the kept stack showing, the empty review still needs a way in.
    func testWeekKeepsAWayBackToAnEmptyReview() {
        XCTAssertTrue(LordsDayLanding.showsEmptyReviewNote(kind: .week, hasPendingReview: true, pendingReviewIsEmpty: true))
        XCTAssertFalse(LordsDayLanding.showsEmptyReviewNote(kind: .week, hasPendingReview: false, pendingReviewIsEmpty: false))
        XCTAssertFalse(LordsDayLanding.showsEmptyReviewNote(kind: .reviewPending, hasPendingReview: true, pendingReviewIsEmpty: true),
                       "the review stack is the way in there")
        XCTAssertFalse(LordsDayLanding.showsEmptyReviewNote(kind: .week, hasPendingReview: true, pendingReviewIsEmpty: false))
    }

    func testHeaderTitle() {
        XCTAssertEqual(LordsDayLanding.title(kind: .week, isSunday: false), "This week")
        XCTAssertEqual(LordsDayLanding.title(kind: .week, isSunday: true), "Today")
        XCTAssertEqual(LordsDayLanding.title(kind: .firstSunday, isSunday: true), "Your first Sunday") // TKL-1167
    }

    func testThisWeeksSermonAndAYearAgo() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 22), title: "Smyrna", cards: 2)
        try sermon(store, day(2025, 11, 23), title: "The Means of Grace", cards: 6)
        try sermon(store, day(2026, 11, 15), title: "Grace upon Grace", cards: 2)
        let reel = try LordsDayReel(store: store, calendar: calendar)
        // Thursday 26 Nov 2026: this week's sermon is the 22nd's.
        XCTAssertEqual(reel.thisWeek(today: day(2026, 11, 26), calendar: calendar)?.title, "Smyrna")
        XCTAssertEqual(reel.earlier(today: day(2026, 11, 26), calendar: calendar).map(\.title), ["Grace upon Grace", "The Means of Grace"])
        // Sunday 29th: no sermon kept for the new week yet.
        XCTAssertNil(reel.thisWeek(today: day(2026, 11, 29), calendar: calendar))
        XCTAssertEqual(reel.earlier(today: day(2026, 11, 29), calendar: calendar).first?.title, "Smyrna")
        // A year before the 26th falls in the week of 23 Nov 2025.
        XCTAssertEqual(reel.yearAgo(today: day(2026, 11, 26), calendar: calendar)?.title, "The Means of Grace")
        XCTAssertNil(reel.yearAgo(today: day(2026, 6, 10), calendar: calendar))
    }

    // MARK: sharing the whole sermon (TKL-1150)

    func testShareImagesIncludeEveryCardOfOnlyTheSelectedSermonInOrder() throws {
        let store = try makeStore()
        try sermon(store, day(2026, 11, 15), title: "Earlier sermon", cards: 2)
        let note = LordsDayNote(serviceDate: day(2026, 11, 22), sermonTitle: "Selected sermon")
        try store.save(note)
        try store.appendCard(to: note, kind: .keyPoint, body: "First point")
        try store.appendCard(to: note, kind: .quote, body: "Second card")
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Rom.8.28")
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Rev.2.10")
        let sermon = try XCTUnwrap(try LordsDayReel(store: store, calendar: calendar).sermons.first)
        let verse = "And we know that for those who love God all things work together for good."
        let images = sermon.shareImages(dark: true) { $0 == "Rom.8.28" ? verse : nil }
        XCTAssertEqual(images.map(\.position), [1, 2, 3, 4])
        let actual = try images.map { try XCTUnwrap($0.png()) }
        XCTAssertTrue(actual.allSatisfy { $0.starts(with: [0x89, 0x50, 0x4E, 0x47]) })
        let expected = try sermon.cards.map { card in
            try XCTUnwrap(card.sharePNG(verseText: card.verseOsis == "Rom.8.28" ? verse : nil, dark: true))
        }
        XCTAssertEqual(actual, expected)
    }

    // A verse card whose ESV text isn't bundled names its reference, so the share can fetch
    // the text (as the card on screen does) rather than export the citation alone.
    func testShareImageOfAVerseWithoutBundledTextFetchesItsText() throws {
        let store = try makeStore()
        let note = LordsDayNote(serviceDate: day(2026, 11, 22), sermonTitle: "Smyrna")
        try store.save(note)
        try store.appendCard(to: note, kind: .keyPoint, body: "A point")
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Rom.8.28")
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Rev.2.10")
        let sermon = try XCTUnwrap(try LordsDayReel(store: store, calendar: calendar).sermons.first)
        let bundled = "And we know that for those who love God all things work together for good."
        let images = sermon.shareImages(dark: false) { $0 == "Rom.8.28" ? bundled : nil }

        XCTAssertEqual(images.map(\.missingVerseOsis), [nil, nil, "Rev.2.10"])

        let fetched = "Do not fear what you are about to suffer. Be faithful unto death."
        let verseCard = sermon.cards[2]
        XCTAssertEqual(images[2].png(fetchedVerseText: fetched), verseCard.sharePNG(verseText: fetched, dark: false))
        XCTAssertNotEqual(images[2].png(fetchedVerseText: fetched), images[2].png())
        // Text already at hand wins over anything fetched; other cards ignore it.
        XCTAssertEqual(images[1].png(fetchedVerseText: fetched), images[1].png())
        XCTAssertEqual(images[0].png(fetchedVerseText: fetched), images[0].png())
    }
}
