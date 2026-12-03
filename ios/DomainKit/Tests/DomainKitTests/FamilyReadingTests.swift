// TKL-1220: family Bible reading, one chapter a day. The next chapter after the
// last one finished, Today's "Bible" row in its three states, the reader's
// whole-chapter source, the stored place (saved at once, synced as one
// account row) and the guest merge / sign-out paths.
import Foundation
import SwiftData
import Testing
@testable import DomainKit

@MainActor
private func makeContext() throws -> ModelContext {
    let container = try ModelContainer(
        for: progressSchema,
        configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)]
    )
    return ModelContext(container)
}

private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
    var c = DateComponents()
    c.year = y; c.month = m; c.day = d; c.hour = hour
    return Calendar(identifier: .gregorian).date(from: c)!
}

@Suite struct FamilyReadingNextChapterTests {
    @Test func nothingReadStartsAtGenesisOne() {
        #expect(familyReadingNextChapter(after: nil) == "Gen.1")
    }

    @Test func midBookIsTheNextChapter() {
        #expect(familyReadingNextChapter(after: "Gen.2") == "Gen.3")
        #expect(familyReadingNextChapter(after: "Ps.118") == "Ps.119")
    }

    @Test func endOfBookCrossesIntoTheNextBook() {
        #expect(familyReadingNextChapter(after: "Gen.50") == "Exod.1")
        #expect(familyReadingNextChapter(after: "Mal.4") == "Matt.1")
        #expect(familyReadingNextChapter(after: "Obad.1") == "Jonah.1")
    }

    @Test func revelationTwentyTwoWrapsToGenesisOne() {
        #expect(familyReadingNextChapter(after: "Rev.22") == "Gen.1")
    }

    @Test func anUnreadablePlaceStartsAtGenesisOne() {
        #expect(familyReadingNextChapter(after: "Nope.3") == "Gen.1")
        #expect(familyReadingNextChapter(after: "Gen.51") == "Gen.1")
        #expect(familyReadingNextChapter(after: "") == "Gen.1")
    }

    @Test func chapterNames() {
        #expect(familyReadingChapterName("Gen.3") == "Genesis 3")
        #expect(familyReadingChapterName("Ps.23") == "Psalm 23")
        #expect(familyReadingChapterName("1John.2") == "1 John 2")
    }

    @Test func dayStringIsTheLocalCalendarDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        // 03:30 UTC on Dec 3 is still Dec 2 in Chicago.
        let instant = Date(timeIntervalSince1970: 1_796_268_600) // 2026-12-03T03:30:00Z
        #expect(familyReadingDay(instant, calendar: calendar) == "2026-12-02")
    }
}

@Suite struct FamilyReadingRowTests {
    @Test func firstTime() {
        let row = familyReadingRow(lastChapter: nil, lastDay: nil, today: "2026-12-02")
        #expect(row == FamilyReadingRow(
            title: "Read the Bible together", detail: "Start at Genesis 1, a chapter a day",
            done: false, chapterToOpen: "Gen.1"
        ))
    }

    @Test func midReadingShowsTheNextChapter() {
        let row = familyReadingRow(lastChapter: "Gen.2", lastDay: "2026-12-01", today: "2026-12-02")
        #expect(row == FamilyReadingRow(
            title: "Genesis 3", detail: "Your family’s next chapter", done: false, chapterToOpen: "Gen.3"
        ))
    }

    @Test func readTodayIsDoneAndOpensTheNextChapterEarly() {
        let row = familyReadingRow(lastChapter: "Gen.3", lastDay: "2026-12-02", today: "2026-12-02")
        #expect(row == FamilyReadingRow(
            title: "Genesis 3", detail: "Read today · Genesis 4 tomorrow", done: true, chapterToOpen: "Gen.4"
        ))
    }

    @Test func readTodayAtTheEndOfTheBibleWraps() {
        let row = familyReadingRow(lastChapter: "Rev.22", lastDay: "2026-12-02", today: "2026-12-02")
        #expect(row.detail == "Read today · Genesis 1 tomorrow")
        #expect(row.chapterToOpen == "Gen.1")
    }

    @Test func aDayFromTheFutureStillCountsAsNotToday() {
        let row = familyReadingRow(lastChapter: "Gen.3", lastDay: "2026-12-05", today: "2026-12-02")
        #expect(!row.done)
        #expect(row.title == "Genesis 4")
    }
}

@Suite struct FamilyReadingReaderTests {
    private let verses = [
        ReaderVerse(osis: "Gen.3.1", verse: 1, text: "Now the serpent was more crafty"),
        ReaderVerse(osis: "Gen.3.2", verse: 2, text: "And the woman said to the serpent,"),
        ReaderVerse(osis: "Gen.3.3", verse: 3, text: "but God said,"),
    ]

    @Test func cardsAreIntroEveryVerseEnd() {
        let source = ReaderSource.familyReading(chapterOsis: "Gen.3")
        #expect(readerCards(for: source, verses: verses) == [
            .intro, .verse(verses[0]), .verse(verses[1]), .verse(verses[2]), .end,
        ])
    }

    @Test func noVersesIsIntroAndEnd() {
        #expect(readerCards(for: .familyReading(chapterOsis: "Gen.3"), verses: []) == [.intro, .end])
    }

    @Test func headerIsTheChapter() {
        #expect(readerHeaderTitle(for: .familyReading(chapterOsis: "Ps.23")) == "Psalm 23")
    }

    @Test func passageIsTheChapterItself() {
        #expect(readerPassageOsis(for: .familyReading(chapterOsis: "Gen.3")) == "Gen.3")
    }

    // TKL-881: a family-reading chapter is fetched for the one read and kept nowhere.
    @Test func familyReadingChapterIsNotKept() {
        #expect(readerKeepsFetchedText(for: .familyReading(chapterOsis: "Gen.3")) == false)
        #expect(readerFetchQuery(for: .familyReading(chapterOsis: "Gen.3")) == [
            ReaderFetchQueryItem(name: "osis", value: "Gen.3"),
            ReaderFetchQueryItem(name: "verses", value: "true"),
            ReaderFetchQueryItem(name: "store", value: "none"),
        ])
    }

    @Test func proofAndSermonTextsKeepTheirCache() {
        let proof = ReaderSource.proofText(catechismSlug: "wsc", questionNumber: 1, question: "Q", answer: "A", osis: "Rom.11.36")
        let sermon = ReaderSource.sermonText(passageOsis: "Rom.8.28", weekday: "Monday", dayIndex: 1, daysInWeek: 6, notesKeyPoint: nil)
        for source in [proof, sermon] {
            #expect(readerKeepsFetchedText(for: source))
            #expect(readerFetchQuery(for: source) == [
                ReaderFetchQueryItem(name: "osis", value: readerPassageOsis(for: source)),
                ReaderFetchQueryItem(name: "verses", value: "true"),
            ])
        }
    }
}

@MainActor
@Suite struct FamilyReadingStoreTests {
    @Test func finishingAChapterSavesThePlaceAndDay() throws {
        let context = try makeContext()
        let store = LocalProgressStore(context: context)
        #expect(store.familyReading() == nil)
        try store.finishFamilyReading(chapter: "Gen.1", now: day(2026, 12, 2))
        let place = try #require(store.familyReading())
        #expect(place.lastChapter == "Gen.1")
        #expect(place.lastDay == familyReadingDay(day(2026, 12, 2)))
        try store.finishFamilyReading(chapter: "Gen.2", now: day(2026, 12, 3))
        #expect(store.familyReading()?.lastChapter == "Gen.2")
        #expect(try context.fetch(FetchDescriptor<FamilyReadingState>()).count == 1)
    }

    @Test func aGuestQueuesNothing() throws {
        let context = try makeContext()
        try LocalProgressStore(context: context).finishFamilyReading(chapter: "Gen.1", now: day(2026, 12, 2))
        #expect(try context.fetch(FetchDescriptor<SyncOutboxEntry>()).isEmpty)
    }

    @Test func signedInQueuesOneAccountRow() throws {
        let context = try makeContext()
        let subject = "11111111-2222-3333-4444-555555555555"
        let store = LocalProgressStore(context: context, syncSubject: subject)
        try store.finishFamilyReading(chapter: "Gen.1", now: day(2026, 12, 2))
        try store.finishFamilyReading(chapter: "Gen.2", now: day(2026, 12, 3))
        let queued = try context.fetch(FetchDescriptor<SyncOutboxEntry>(sortBy: [SortDescriptor(\.sequence)]))
        #expect(queued.count == 2)
        let last = try #require(queued.last)
        #expect(last.table == SyncTable.familyReading)
        #expect(last.rowId == SyncTable.familyReadingRowId(subject: subject))
        #expect(last.childId == nil)
        #expect(last.noteId == nil)
        let payload = try JSONSerialization.jsonObject(with: try #require(last.payload)) as? [String: String]
        #expect(payload == ["last_chapter": "Gen.2", "last_day": familyReadingDay(day(2026, 12, 3))])
        // One row per account, the same on every device; different per account.
        #expect(SyncTable.familyReadingRowId(subject: subject) == SyncTable.familyReadingRowId(subject: subject.uppercased()))
        #expect(SyncTable.familyReadingRowId(subject: subject) != SyncTable.familyReadingRowId(subject: "99999999-2222-3333-4444-555555555555"))
        // The sync server accepts only this id for the account (infra/test/sync.test.mjs pins the same vector).
        #expect(SyncTable.familyReadingRowId(subject: "11111111-1111-4111-8111-111111111111") == "a0df1245-a5cb-57bb-82b8-78498c761618")
    }
}

/// A server holding one row per table and id, last write wins, one stream.
private final class FakeAccountRowServer: SyncTransport, @unchecked Sendable {
    var rows: [String: SyncRecord] = [:]
    var stream: [SyncRecord] = []
    var unknownTables: Set<String> = []

    func push(_ changes: [SyncChange]) async throws -> Set<UUID> {
        for change in changes {
            if let previous = rows[change.rowId], previous.updatedAt >= change.updatedAt { continue }
            let record = SyncRecord(
                table: change.table, id: change.rowId, payload: change.payload,
                updatedAt: change.updatedAt, deletedAt: change.deletedAt, changeId: Int64(stream.count + 1)
            )
            rows[change.rowId] = record
            stream.append(record)
        }
        return Set(changes.map(\.id))
    }

    func pull(table: String, after cursor: SyncCursor?, limit: Int) async throws -> [SyncRecord] {
        if unknownTables.contains(table) { throw AppSyncTransportError.graphQL(["Invalid sync page"]) }
        return Array(stream.filter { $0.table == table && $0.changeId > (cursor?.changeId ?? 0) }.prefix(limit))
    }
}

@MainActor
@Suite struct FamilyReadingSyncTests {
    private let subject = "11111111-2222-3333-4444-555555555555"

    @Test func aSecondDeviceSeesTheNextChapterAfterSync() async throws {
        let server = FakeAccountRowServer()
        let phoneA = try makeContext()
        let phoneB = try makeContext()
        try LocalProgressStore(context: phoneA, syncSubject: subject)
            .finishFamilyReading(chapter: "Gen.2", now: day(2026, 12, 2))
        try await SyncEngine(context: phoneA, transport: server, tables: AccountSyncAdapters.all(subject: subject), subject: subject).sync()
        try await SyncEngine(context: phoneB, transport: server, tables: AccountSyncAdapters.all(subject: subject), subject: subject).sync()
        let place = try #require(LocalProgressStore(context: phoneB, syncSubject: subject).familyReading())
        #expect(place.lastChapter == "Gen.2")
        #expect(familyReadingRow(lastChapter: place.lastChapter, lastDay: place.lastDay, today: "2026-12-03").title == "Genesis 3")
    }

    @Test func anOlderServerRowDoesNotRewindTheLocalPlace() async throws {
        let server = FakeAccountRowServer()
        let rowId = SyncTable.familyReadingRowId(subject: subject)
        server.stream = [SyncRecord(
            table: SyncTable.familyReading, id: rowId,
            payload: Data(#"{"last_chapter":"Gen.1","last_day":"2026-11-30"}"#.utf8),
            updatedAt: day(2026, 11, 30), changeId: 1
        )]
        let context = try makeContext()
        try LocalProgressStore(context: context).finishFamilyReading(chapter: "Gen.5", now: day(2026, 12, 2))
        try await SyncEngine(context: context, transport: server, tables: AccountSyncAdapters.all(subject: subject), subject: subject).pull()
        #expect(LocalProgressStore(context: context).familyReading()?.lastChapter == "Gen.5")
    }

    @Test func aServerWithoutTheTableDoesNotStopTheRestOfSync() async throws {
        let server = FakeAccountRowServer()
        server.unknownTables = [SyncTable.familyReading]
        let context = try makeContext()
        try await SyncEngine(context: context, transport: server, tables: AccountSyncAdapters.all(subject: subject), subject: subject).pull()
    }

    @Test func guestPlaceMergesOnSignInAndCountsAsGuestData() throws {
        let context = try makeContext()
        try LocalProgressStore(context: context).finishFamilyReading(chapter: "Gen.3", now: day(2026, 12, 2))
        let summary = try GuestDataMerge.summary(in: context)
        #expect(summary.hasData)
        #expect(summary.rows.contains(GuestDataSummary.Row(id: "family_reading", label: "Family Bible reading", value: "Genesis 3")))
        let count = try GuestDataMerge.enqueueGuestData(for: subject, in: context)
        #expect(count == 1)
        let entry = try #require(try context.fetch(FetchDescriptor<SyncOutboxEntry>()).first)
        #expect(entry.table == SyncTable.familyReading)
        #expect(entry.rowId == SyncTable.familyReadingRowId(subject: subject))
        #expect(try GuestDataMerge.enqueueGuestData(for: subject, in: context) == 0)
    }

    @Test func signOutClearsThePlace() throws {
        let context = try makeContext()
        try LocalProgressStore(context: context, syncSubject: subject).finishFamilyReading(chapter: "Gen.3", now: day(2026, 12, 2))
        try AccountDataCleanup.clearSyncedData(for: subject, in: context)
        #expect(LocalProgressStore(context: context).familyReading() == nil)
    }
}

@Suite struct FamilyReadingTodayPlanTests {
    private let row = familyReadingRow(lastChapter: "Gen.2", lastDay: "2026-12-01", today: "2026-12-02")
    private let samuel = TodayChild(
        id: UUID(), name: "Samuel", programSlug: "catechizing-shorter-catechism", programShortTitle: "Shorter",
        questionNumber: 9, totalQuestions: 107, question: "What is the work of creation?", learned: 8,
        practisedToday: false, finished: false
    )

    @Test func theBibleRowIsTheLastRowOfAlsoToday() {
        let sermon = TodaySermonDay(sermonTitle: "More than conquerors", countLabel: "1 of 5", kind: "Key point", text: "x", attribution: "y")
        let plan = planToday(TodayInput(children: [samuel], activeChildId: nil, sermonDay: sermon, familyReading: row))
        #expect(plan == .plan(primary: .catechism(samuel), also: [.sermonDay(sermon), .familyReading(row)]))
    }

    @Test func itIsAlsoTodayEvenWithNothingElse() {
        let plan = planToday(TodayInput(children: [samuel], activeChildId: nil, familyReading: row))
        #expect(plan == .plan(primary: .catechism(samuel), also: [.familyReading(row)]))
    }

    @Test func aNewGuestStillGetsTheEmptyState() {
        #expect(planToday(TodayInput(children: [], activeChildId: nil, familyReading: row)) == .empty)
    }
}
