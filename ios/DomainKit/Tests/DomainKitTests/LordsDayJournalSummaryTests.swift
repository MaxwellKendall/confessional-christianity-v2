import Foundation
import Testing
@testable import DomainKit

// The landing page's "Your journal" section (TKL-1164, design TKL-1163): the count of kept
// Lord's Days, this year's grid of Sundays, the books preached and "A year ago".

struct LordsDayJournalSummaryTests {
    private static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private var calendar: Calendar { Self.calendar }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func sermon(_ date: Date, _ passage: String? = nil, id: UUID = UUID()) -> LordsDayJournalSummary.Sermon {
        .init(id: id, serviceDate: date, passage: passage)
    }

    private func summary(_ sermons: [LordsDayJournalSummary.Sermon], today: Date) -> LordsDayJournalSummary {
        LordsDayJournalSummary(sermons: sermons, today: today, calendar: calendar)
    }

    // Thursday 2026-12-03: this week's Sunday is Nov 29, the 48th Sunday of 2026 (index 47).
    private var thursday: Date { day(2026, 12, 3) }

    @Test func noSermonsIsAnEmptyGridUpToThisWeek() {
        let s = summary([], today: thursday)
        #expect(s.keptCount == 0)
        #expect(s.year == 2026)
        #expect(s.cells.count == 52) // 2026 has 52 Sundays: Jan 4 to Dec 27
        #expect(calendar.isDate(s.firstSunday, inSameDayAs: day(2026, 1, 4)))
        #expect(s.thisWeek == 47)
        #expect(s.sundaysSoFar == 48)
        #expect(s.keptThisYear == 0)
        #expect(s.cells[0] == .missed)
        #expect(s.cells[47] == .missed)
        #expect(s.cells[48] == .future)
        #expect(s.cells[51] == .future)
        #expect(s.booksPreached == 0)
        #expect(s.bookBars.isEmpty)
        #expect(s.yearAgo == nil)
    }

    @Test func oneSermonFillsItsSunday() {
        let id = UUID()
        let s = summary([sermon(day(2026, 11, 22), "Revelation 2:8-11", id: id)], today: thursday)
        #expect(s.keptCount == 1)
        #expect(s.keptThisYear == 1)
        #expect(s.cells[46] == .kept(id))
        #expect(s.cells.filter(\.isKept).count == 1)
        #expect(s.booksPreached == 1)
        #expect(s.bookBars == [1])
    }

    @Test func twoSermonsOnOneSundayCountOnceOnTheGridAndOpenTheFirst() {
        let first = UUID(), second = UUID()
        let s = summary([sermon(day(2026, 11, 29), "Revelation 2:8-11", id: first),
                         sermon(day(2026, 11, 29, hour: 18), "Romans 8:28-30", id: second)], today: thursday)
        #expect(s.keptCount == 1)
        #expect(s.keptThisYear == 1)
        #expect(s.cells[47] == .kept(first))
        #expect(s.cells.filter(\.isKept).count == 1)
        #expect(s.booksPreached == 2)
    }

    @Test func aYearBoundaryKeepsLastYearOutOfThisYearsGridButInTheCount() {
        let jan = UUID()
        // Wednesday 2026-01-07: this week's Sunday is Jan 4, the first of 2026.
        let s = summary([sermon(day(2025, 12, 28), "John 1:14", id: UUID()), sermon(day(2026, 1, 4), "John 1:15", id: jan)],
                        today: day(2026, 1, 7))
        #expect(s.year == 2026)
        #expect(s.keptCount == 2)
        #expect(s.thisWeek == 0)
        #expect(s.sundaysSoFar == 1)
        #expect(s.keptThisYear == 1)
        #expect(s.cells[0] == .kept(jan))
        #expect(s.booksPreached == 1)
        #expect(s.bookBars == [2])
    }

    @Test func theWeekBeforeTheFirstSundayOfANewYearStillShowsLastYear() {
        // Friday 2027-01-01: this week began Sunday 2026-12-27, the last of 2026.
        let id = UUID()
        let s = summary([sermon(day(2026, 12, 27), id: id)], today: day(2027, 1, 1))
        #expect(s.year == 2026)
        #expect(s.thisWeek == 51)
        #expect(s.cells.count == 52)
        #expect(s.cells[51] == .kept(id))
        #expect(s.sundaysSoFar == 52)
    }

    @Test func aYearWith53SundaysHas53Cells() {
        // 2023 began on a Sunday: 53 Sundays.
        let s = summary([], today: day(2023, 12, 31))
        #expect(s.cells.count == 53)
        #expect(s.thisWeek == 52)
    }

    @Test func aYearAgoIsTheSermonOfTheSameWeekLastYear() {
        let ago = UUID()
        let s = summary([sermon(day(2026, 11, 22), "Revelation 2:8-11"), sermon(day(2025, 11, 30), "Acts 2:42-47", id: ago),
                         sermon(day(2025, 11, 23), "Acts 2:1-4")], today: thursday)
        #expect(s.yearAgo == ago)
        #expect(s.keptCount == 3)
    }

    @Test func bookBarsAreTheTwelveMostPreachedBooksInCanonOrder() {
        // Romans three times, Genesis twice, then twelve other books once.
        var sermons: [LordsDayJournalSummary.Sermon] = []
        var week = 0
        func add(_ passage: String) {
            sermons.append(sermon(calendar.date(byAdding: .day, value: -7 * week, to: day(2026, 11, 29))!, passage))
            week += 1
        }
        for _ in 0..<3 { add("Romans 8:28") }
        for _ in 0..<2 { add("Genesis 1:1") }
        for book in ["Exodus 3:14", "Psalm 23", "Isaiah 53:5", "Matthew 5:3", "Mark 1:1", "Luke 2:1", "John 1:1",
                     "Acts 2:42", "Hebrews 1:1", "James 1:2", "1 Peter 1:3", "Revelation 2:8"] { add(book) }
        add("Advent sermon")
        let s = summary(sermons, today: thursday)
        #expect(s.booksPreached == 14)
        #expect(s.bookBars.count == 12)
        #expect(s.bookBars.first == 2) // Genesis, first in canon
        #expect(s.bookBars.contains(3)) // Romans
        #expect(s.bookBars.reduce(0, +) == 15) // 3 + 2 + ten of the twelve single books
    }
}
