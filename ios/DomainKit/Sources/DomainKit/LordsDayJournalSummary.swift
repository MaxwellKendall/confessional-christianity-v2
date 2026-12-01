// The Lord's Day landing page's "Your journal" section (TKL-1164, design TKL-1163):
// how many Lord's Days are kept, this year's grid of Sundays, the books preached and
// the sermon of this week a year ago. Pure: the landing page builds it from the reel.
import Foundation

public struct LordsDayJournalSummary: Equatable, Sendable {
    /// A kept sermon, as the summary needs it.
    public struct Sermon: Equatable, Sendable {
        public let id: UUID
        public let serviceDate: Date
        /// The passage as written or as OSIS; nil or unparsed leaves it out of the books.
        public let passage: String?
        public init(id: UUID, serviceDate: Date, passage: String?) {
            self.id = id; self.serviceDate = serviceDate; self.passage = passage
        }
    }

    public enum Cell: Equatable, Sendable {
        /// A kept Sunday; tapping it opens this sermon (the first of that Sunday's).
        case kept(UUID)
        /// A Sunday gone by with nothing kept.
        case missed
        /// A Sunday still to come this year.
        case future

        public var isKept: Bool { if case .kept = self { return true } else { return false } }
        public var sermonID: UUID? { if case .kept(let id) = self { return id } else { return nil } }
    }

    /// Lord's Days kept, all time: two sermons on one Sunday count once.
    public let keptCount: Int
    /// The year of this week's Sunday, whose grid is shown.
    public let year: Int
    /// One cell per Sunday of `year`, January first.
    public let cells: [Cell]
    /// The first cell's Sunday; cell `i` is `7 * i` days later.
    public let firstSunday: Date
    /// This week's Sunday's cell.
    public let thisWeek: Int
    /// "{keptThisYear} of {sundaysSoFar} Sundays".
    public let sundaysSoFar: Int
    public let keptThisYear: Int
    /// Distinct books the sermons' passages are in.
    public let booksPreached: Int
    /// Sermons per book for the most-preached books (at most 12), in canon order.
    public let bookBars: [Int]
    /// This week's sermon a year ago, if one was kept.
    public let yearAgo: UUID?

    public static let maxBookBars = 12

    /// `sermons` newest first, as the reel orders them.
    public init(sermons: [Sermon], today: Date, calendar: Calendar = .current) {
        let sunday = { (date: Date) in lastSunday(onOrBefore: date, calendar: calendar) }
        let thisSunday = sunday(today)
        let year = calendar.component(.year, from: thisSunday)
        let jan1 = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? thisSunday
        let firstSunday = calendar.date(byAdding: .day, value: 6, to: jan1).map(sunday) ?? jan1
        let nextJan1 = calendar.date(byAdding: .year, value: 1, to: jan1) ?? jan1
        func index(of sunday: Date) -> Int {
            (calendar.dateComponents([.day], from: firstSunday, to: sunday).day ?? 0) / 7
        }
        let count = max(index(of: calendar.date(byAdding: .day, value: -1, to: nextJan1).map(sunday) ?? thisSunday) + 1, 1)
        let now = min(max(index(of: thisSunday), 0), count - 1)

        var cells: [Cell] = (0..<count).map { $0 <= now ? .missed : .future }
        var sundays = Set<Date>()
        var books: [Int: Int] = [:]
        let agoSunday = calendar.date(byAdding: .year, value: -1, to: today).map(sunday)
        var yearAgo: UUID?
        for sermon in sermons {
            let day = sunday(sermon.serviceDate)
            sundays.insert(day)
            if day >= firstSunday, day < nextJan1 {
                let i = index(of: day)
                if cells.indices.contains(i), !cells[i].isKept { cells[i] = .kept(sermon.id) }
            }
            if yearAgo == nil, day == agoSunday { yearAgo = sermon.id }
            if let book = sermon.passage.flatMap(JournalEntry.locate)?.book { books[book, default: 0] += 1 }
        }
        let top = books.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.prefix(Self.maxBookBars)

        keptCount = sundays.count
        self.year = year
        self.cells = cells
        self.firstSunday = firstSunday
        thisWeek = now
        sundaysSoFar = now + 1
        keptThisYear = cells.prefix(now + 1).filter(\.isKept).count
        booksPreached = books.count
        bookBars = top.sorted { $0.key < $1.key }.map(\.value)
        self.yearAgo = yearAgo
    }
}

extension LordsDayJournalSummary {
    /// The section for the landing page, from the reel's sermons.
    public init(reel: LordsDayReel, today: Date, calendar: Calendar = .current) {
        self.init(sermons: reel.sermons.map { Sermon(id: $0.id, serviceDate: $0.serviceDate, passage: $0.passageOsis ?? $0.passage) },
                  today: today, calendar: calendar)
    }
}
