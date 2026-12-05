import Foundation

// Computed Insights for the sermon journal's fourth swipe page (TKL-1058,
// approved design TKL-951 revision 2): Memories, Wrapped, Recurring themes,
// Scripture coverage, Cross-references, and Series. All pure values worked out
// locally from the kept journal entries.

public struct JournalMemoryPast: Identifiable, Equatable, Sendable {
    public let yearsAgo: Int
    public let entry: JournalEntry
    public var id: UUID { entry.id }
}

public struct JournalMemoryCameBack: Identifiable, Equatable, Sendable {
    public let book: Int
    public let chapter: Int
    public let label: String
    public let yearSpan: Int
    /// Chronological (oldest first); tapping opens the newest (`entries.last`).
    public let entries: [JournalEntry]
    public var id: String { "\(book):\(chapter)" }
}

public struct JournalMemories: Equatable, Sendable {
    public let yearsPast: [JournalMemoryPast]
    public let cameBack: [JournalMemoryCameBack]
    public init(yearsPast: [JournalMemoryPast] = [], cameBack: [JournalMemoryCameBack] = []) {
        self.yearsPast = yearsPast
        self.cameBack = cameBack
    }
}

public struct JournalWrapped: Equatable, Sendable {
    public struct TopText: Equatable, Sendable {
        public let label: String
        public let count: Int
    }
    public struct TopLine: Equatable, Sendable {
        public let text: String
        public let reference: String?
        public let count: Int
    }
    public struct TopTopic: Equatable, Sendable {
        public let chapter: Int
        public let count: Int
    }

    public static let minimumSermons = 8

    public let year: Int
    public let sermonCount: Int
    public let bookCount: Int
    public let bookNames: [String]
    public let cardCount: Int
    public let longestRun: Int
    public let topText: TopText?
    public let topLine: TopLine?
    public let topTopic: TopTopic?
    public let newChaptersCount: Int
    /// 66 fractions (0...1), one per book in canonical order, for the Wrapped canon bar.
    public let bookFillFractions: [Double]

    public var isReady: Bool { sermonCount >= Self.minimumSermons }
}

public struct JournalTopicHeatRow: Identifiable, Equatable, Sendable {
    public let chapter: Int
    public let shortTitle: String
    /// One count per year in `JournalRecurringThemes.years`.
    public let counts: [Int]
    public var id: Int { chapter }
}

public struct JournalRecurringTextRow: Identifiable, Equatable, Sendable {
    public let book: Int
    public let chapter: Int
    public let shortLabel: String
    public let yearsPresent: Set<Int>
    public let totalCount: Int
    public var id: String { "\(book):\(chapter)" }
}

public struct JournalRecurringThemes: Equatable, Sendable {
    public let years: [Int]
    public let topTopics: [JournalTopicHeatRow]
    public let maxTopicCell: Int
    public let topTexts: [JournalRecurringTextRow]
    public init(years: [Int] = [], topTopics: [JournalTopicHeatRow] = [], maxTopicCell: Int = 1, topTexts: [JournalRecurringTextRow] = []) {
        self.years = years
        self.topTopics = topTopics
        self.maxTopicCell = maxTopicCell
        self.topTexts = topTexts
    }
}

public struct JournalBookCoverage: Identifiable, Equatable, Sendable {
    public let bookIndex: Int
    public let chapterCount: Int
    public let preachedCount: Int
    public var fraction: Double { chapterCount > 0 ? Double(preachedCount) / Double(chapterCount) : 0 }
    public var id: Int { bookIndex }
}

public struct JournalScriptureCoverage: Equatable, Sendable {
    public static let totalChapters = 1189

    public let preachedChapters: Int
    public let percent: Int
    public let preachedBooks: Int
    public let books: [JournalBookCoverage]
    public let neverPreachedShortNames: [String]
    public init(preachedChapters: Int = 0, percent: Int = 0, preachedBooks: Int = 0, books: [JournalBookCoverage] = [], neverPreachedShortNames: [String] = []) {
        self.preachedChapters = preachedChapters
        self.percent = percent
        self.preachedBooks = preachedBooks
        self.books = books
        self.neverPreachedShortNames = neverPreachedShortNames
    }
}

public struct JournalCrossReferenceArc: Equatable, Sendable {
    public let fromGlobalChapter: Int
    public let toGlobalChapter: Int
}

public struct JournalCrossReferences: Equatable, Sendable {
    public let arcs: [JournalCrossReferenceArc]
    public let referenceCount: Int
    public let sermonCount: Int
    public init(arcs: [JournalCrossReferenceArc] = [], referenceCount: Int = 0, sermonCount: Int = 0) {
        self.arcs = arcs
        self.referenceCount = referenceCount
        self.sermonCount = sermonCount
    }
}

public struct JournalSermonSeries: Identifiable, Equatable, Sendable {
    public let bookIndex: Int
    public let bookName: String
    public let startDate: Date
    public let endDate: Date
    public let count: Int
    public var id: String { "\(bookIndex)-\(Int(startDate.timeIntervalSince1970))" }
}

extension LordsDayJournal {
    /// Global 0-based chapter offset (0..<1189) for the start of each book in `BIBLE_BOOKS`.
    public static let bookChapterOffsets: [Int] = {
        var offsets: [Int] = []
        var total = 0
        for book in BIBLE_BOOKS {
            offsets.append(total)
            total += book.chapters
        }
        return offsets
    }()

    public static func globalChapterIndex(book: Int, chapter: Int) -> Int {
        guard bookChapterOffsets.indices.contains(book) else { return 0 }
        return bookChapterOffsets[book] + max(chapter - 1, 0)
    }

    public static func shortBookName(_ book: BibleBook) -> String {
        guard let first = book.osis.first, first.isNumber else { return book.osis }
        return "\(first) \(book.osis.dropFirst())"
    }

    // MARK: Memories

    public func memories(on today: Date = Date(), calendar: Calendar = .current) -> JournalMemories {
        let todayYear = calendar.component(.year, from: today)
        let jan1 = calendar.date(from: DateComponents(year: todayYear, month: 1, day: 1)) ?? today
        let days = calendar.dateComponents([.day], from: jan1, to: calendar.startOfDay(for: today)).day ?? 0
        let todayWeek = min(max(days / 7, 0), 52)

        let yearsPast = entries
            .filter { $0.year < todayYear && $0.weekOfYear == todayWeek }
            .prefix(3)
            .map { JournalMemoryPast(yearsAgo: todayYear - $0.year, entry: $0) }

        // Group sermons by (book, chapter), skipping consecutive Sundays (within 21 days) so a multi-week
        // run through one chapter counts as a single preaching occasion.
        var byChapter: [ChapterKey: [JournalEntry]] = [:]
        for entry in entries {
            guard let book = entry.bookIndex, let chapter = entry.chapter else { continue }
            byChapter[ChapterKey(book: book, chapter: chapter), default: []].append(entry)
        }
        var cameBack: [JournalMemoryCameBack] = []
        for (key, group) in byChapter where group.count > 1 {
            let chronological = group.sorted { $0.serviceDate < $1.serviceDate }
            var distinct: [JournalEntry] = []
            for item in chronological {
                if let prev = distinct.last,
                   let gap = calendar.dateComponents([.day], from: prev.serviceDate, to: item.serviceDate).day,
                   gap <= 21 {
                    continue
                }
                distinct.append(item)
            }
            guard distinct.count > 1,
                  let first = distinct.first, let last = distinct.last,
                  last.year - first.year >= 2 else { continue }
            cameBack.append(JournalMemoryCameBack(
                book: key.book,
                chapter: key.chapter,
                label: "\(BIBLE_BOOKS[key.book].name) \(key.chapter)",
                yearSpan: last.year - first.year,
                entries: distinct
            ))
        }
        cameBack.sort { ($0.entries.last?.serviceDate ?? .distantPast) > ($1.entries.last?.serviceDate ?? .distantPast) }
        return JournalMemories(yearsPast: yearsPast, cameBack: Array(cameBack.prefix(2)))
    }

    // MARK: Wrapped

    public func wrapped(in hits: [JournalHit], selectedYear: Int?, calendar: Calendar = .current) -> JournalWrapped? {
        let targetYear: Int
        if let selectedYear {
            targetYear = selectedYear
        } else if let latest = hits.map(\.entry.year).max() {
            targetYear = latest
        } else {
            return nil
        }

        let yearEntries = hits.map(\.entry).filter { $0.year == targetYear }.sorted { $0.serviceDate < $1.serviceDate }
        guard !yearEntries.isEmpty else { return nil }

        var bookSet: [Int] = []
        var chapterCounts: [ChapterKey: Int] = [:]
        var topicCounts: [Int: Int] = [:]
        var lineCounts: [String: (text: String, ref: String?, count: Int)] = [:]
        var cardCount = 0

        for entry in yearEntries {
            cardCount += entry.cards.count
            if let b = entry.bookIndex {
                if !bookSet.contains(b) { bookSet.append(b) }
                if let c = entry.chapter {
                    chapterCounts[ChapterKey(book: b, chapter: c), default: 0] += 1
                }
            }
            for t in entry.topics { topicCounts[t, default: 0] += 1 }
            // Look for lines (quotes or verses) that came back across sermons in the year.
            var seenInSermon = Set<String>()
            for card in entry.cards {
                let candidateText: String?
                let ref: String?
                switch card.kind {
                case .quote:
                    candidateText = normalizedNoteField(card.body)
                    ref = card.attribution ?? entry.passage
                case .verse:
                    candidateText = card.verseText() ?? card.readableReference
                    ref = card.readableReference
                case .keyPoint:
                    candidateText = nil
                    ref = nil
                }
                guard let text = candidateText else { continue }
                let key = journalFold(text)
                guard seenInSermon.insert(key).inserted else { continue }
                let prev = lineCounts[key]
                lineCounts[key] = (text: prev?.text ?? text, ref: prev?.ref ?? ref, count: (prev?.count ?? 0) + 1)
            }
        }

        // Longest run of consecutive Sundays (6...8 calendar days apart to tolerate DST / Saturday-Sunday offsets).
        var bestRun = 1
        var currentRun = 1
        for i in 1..<yearEntries.count {
            let days = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: yearEntries[i - 1].serviceDate),
                to: calendar.startOfDay(for: yearEntries[i].serviceDate)
            ).day ?? 0
            if (6...8).contains(days) {
                currentRun += 1
                bestRun = max(bestRun, currentRun)
            } else if days > 0 {
                currentRun = 1
            }
        }

        let topText = chapterCounts
            .sorted { ($0.value, -$0.key.book, -$0.key.chapter) > ($1.value, -$1.key.book, -$1.key.chapter) }
            .first
            .map { JournalWrapped.TopText(label: "\(BIBLE_BOOKS[$0.key.book].name) \($0.key.chapter)", count: $0.value) }

        let topLine = lineCounts.values
            .filter { $0.count >= 2 }
            .sorted { ($0.count, $0.text) > ($1.count, $1.text) }
            .first
            .map { JournalWrapped.TopLine(text: $0.text, reference: $0.ref, count: $0.count) }

        let topTopic = topicCounts
            .sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }
            .first
            .map { JournalWrapped.TopTopic(chapter: $0.key, count: $0.value) }

        let priorChapters = Set(entries.filter { $0.year < targetYear }.compactMap { e -> ChapterKey? in
            guard let b = e.bookIndex, let c = e.chapter else { return nil }
            return ChapterKey(book: b, chapter: c)
        })
        let yearChapters = Set(chapterCounts.keys)
        let newChaptersCount = yearChapters.subtracting(priorChapters).count

        let bookFillFractions: [Double] = BIBLE_BOOKS.enumerated().map { idx, book in
            let lit = yearChapters.filter { $0.book == idx }.count
            return book.chapters > 0 ? Double(lit) / Double(book.chapters) : 0
        }

        return JournalWrapped(
            year: targetYear,
            sermonCount: yearEntries.count,
            bookCount: bookSet.count,
            bookNames: bookSet.map { BIBLE_BOOKS[$0].name },
            cardCount: cardCount,
            longestRun: bestRun,
            topText: topText,
            topLine: topLine,
            topTopic: topTopic,
            newChaptersCount: newChaptersCount,
            bookFillFractions: bookFillFractions
        )
    }

    // MARK: Recurring themes

    public func recurringThemes(in hits: [JournalHit]) -> JournalRecurringThemes {
        let ys = ascendingYears
        let yearIndex = Dictionary(uniqueKeysWithValues: ys.enumerated().map { ($1, $0) })
        var topicTotals: [Int: Int] = [:]
        var topicByYear: [Int: [Int]] = [:]

        for hit in hits {
            let yi = yearIndex[hit.entry.year]
            for topic in hit.entry.topics {
                topicTotals[topic, default: 0] += 1
                var row = topicByYear[topic] ?? Array(repeating: 0, count: ys.count)
                if let yi { row[yi] += 1 }
                topicByYear[topic] = row
            }
        }

        let topTopicChapters = topicTotals
            .sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }
            .prefix(8)
            .map(\.key)

        var maxCell = 0
        let topTopics: [JournalTopicHeatRow] = topTopicChapters.compactMap { chapter in
            guard let info = WCFChapter.chapter(chapter) else { return nil }
            let counts = topicByYear[chapter] ?? Array(repeating: 0, count: ys.count)
            maxCell = max(maxCell, counts.max() ?? 0)
            return JournalTopicHeatRow(chapter: chapter, shortTitle: info.shortTitle, counts: counts)
        }

        var textCounts: [ChapterKey: (count: Int, years: Set<Int>)] = [:]
        for hit in hits {
            if let b = hit.entry.bookIndex, let c = hit.entry.chapter {
                let key = ChapterKey(book: b, chapter: c)
                var curr = textCounts[key] ?? (0, [])
                curr.count += 1
                curr.years.insert(hit.entry.year)
                textCounts[key] = curr
            }
            if hits.count > 1 {
                for key in hit.entry.citedChapters {
                    var curr = textCounts[key] ?? (0, [])
                    curr.count += 1
                    curr.years.insert(hit.entry.year)
                    textCounts[key] = curr
                }
            }
        }

        let topTexts = textCounts
            .sorted { ($0.value.count, -$0.key.book, -$0.key.chapter) > ($1.value.count, -$1.key.book, -$1.key.chapter) }
            .prefix(6)
            .map { key, val in
                JournalRecurringTextRow(
                    book: key.book,
                    chapter: key.chapter,
                    shortLabel: "\(Self.shortBookName(BIBLE_BOOKS[key.book])) \(key.chapter)",
                    yearsPresent: val.years,
                    totalCount: val.count
                )
            }

        return JournalRecurringThemes(years: ys, topTopics: topTopics, maxTopicCell: max(maxCell, 1), topTexts: topTexts)
    }

    // MARK: Scripture coverage

    public func scriptureCoverage(in hits: [JournalHit]) -> JournalScriptureCoverage {
        var lit = Set<ChapterKey>()
        for hit in hits {
            if let b = hit.entry.bookIndex, let c = hit.entry.chapter {
                lit.insert(ChapterKey(book: b, chapter: c))
            }
        }
        var preachedPerBook = Array(repeating: 0, count: BIBLE_BOOKS.count)
        for key in lit where preachedPerBook.indices.contains(key.book) {
            preachedPerBook[key.book] += 1
        }
        let books = BIBLE_BOOKS.enumerated().map { idx, book in
            JournalBookCoverage(bookIndex: idx, chapterCount: book.chapters, preachedCount: preachedPerBook[idx])
        }
        let preachedBooks = books.filter { $0.preachedCount > 0 }.count
        let never = books.filter { $0.preachedCount == 0 }.map { Self.shortBookName(BIBLE_BOOKS[$0.bookIndex]) }
        let percent = Int((Double(lit.count) * 100.0 / Double(JournalScriptureCoverage.totalChapters)).rounded())
        return JournalScriptureCoverage(
            preachedChapters: lit.count,
            percent: percent,
            preachedBooks: preachedBooks,
            books: books,
            neverPreachedShortNames: never
        )
    }

    // MARK: Cross-references

    public func crossReferences(in hits: [JournalHit]) -> JournalCrossReferences {
        var arcs: [JournalCrossReferenceArc] = []
        var refCount = 0
        for hit in hits {
            refCount += hit.entry.citedChapters.count
            guard let b = hit.entry.bookIndex, let c = hit.entry.chapter else { continue }
            let from = Self.globalChapterIndex(book: b, chapter: c)
            for cited in hit.entry.citedChapters {
                let to = Self.globalChapterIndex(book: cited.book, chapter: cited.chapter)
                if from != to {
                    arcs.append(JournalCrossReferenceArc(fromGlobalChapter: from, toGlobalChapter: to))
                }
            }
        }
        return JournalCrossReferences(arcs: arcs, referenceCount: refCount, sermonCount: hits.count)
    }

    // MARK: Series

    public func series(in hits: [JournalHit], calendar: Calendar = .current) -> [JournalSermonSeries] {
        let chronological = hits.map(\.entry).sorted { $0.serviceDate < $1.serviceDate }
        var found: [JournalSermonSeries] = []
        var runBook: Int?
        var runStart: Date?
        var runEnd: Date?
        var runCount = 0

        func flush() {
            if let b = runBook, let s = runStart, let e = runEnd, runCount >= 3 {
                found.append(JournalSermonSeries(bookIndex: b, bookName: BIBLE_BOOKS[b].name, startDate: s, endDate: e, count: runCount))
            }
            runBook = nil; runStart = nil; runEnd = nil; runCount = 0
        }

        for entry in chronological {
            guard let b = entry.bookIndex else {
                flush()
                continue
            }
            if let current = runBook, current == b,
               let prev = runEnd,
               let gap = calendar.dateComponents([.day], from: prev, to: entry.serviceDate).day,
               gap <= 21 {
                runEnd = entry.serviceDate
                runCount += 1
            } else {
                flush()
                runBook = b
                runStart = entry.serviceDate
                runEnd = entry.serviceDate
                runCount = 1
            }
        }
        flush()

        return Array(found.sorted { $0.startDate > $1.startDate }.prefix(18))
    }
}
