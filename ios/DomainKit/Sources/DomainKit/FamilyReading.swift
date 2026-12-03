// TKL-1220: family Bible reading, one chapter a day (approved design TKL-1219).
// Today shows a "Bible" row with the family's next chapter; it opens the
// verse reader on that whole chapter (`ReaderSource.familyReading`). Reaching
// the end page saves the chapter at once. The place is one value per account:
// the last chapter finished (OSIS, "Gen.2") and the local day it was
// finished ("2026-12-01"), synced as the single `family_reading` row. No
// plans, streaks or way to change the place (TKL-1221).
import Foundation
import SwiftData

// MARK: - Next chapter and Today's row

private let familyBookIndex: [String: Int] = Dictionary(
    uniqueKeysWithValues: BIBLE_BOOKS.enumerated().map { ($1.osis, $0) }
)

/// The chapter after `last`, crossing books (Genesis 50 → Exodus 1) and
/// wrapping at the end (Revelation 22 → Genesis 1). Nothing read yet, or a
/// place that doesn't parse, starts at Genesis 1.
public func familyReadingNextChapter(after last: String?) -> String {
    let start = "Gen.1"
    guard let last else { return start }
    let parts = last.split(separator: ".")
    guard parts.count == 2, let book = familyBookIndex[String(parts[0])], let chapter = Int(parts[1]),
          chapter >= 1, chapter <= BIBLE_BOOKS[book].chapters else { return start }
    if chapter < BIBLE_BOOKS[book].chapters { return "\(BIBLE_BOOKS[book].osis).\(chapter + 1)" }
    return "\(BIBLE_BOOKS[(book + 1) % BIBLE_BOOKS.count].osis).1"
}

/// "Genesis 3"; a single Psalm reads "Psalm 23".
public func familyReadingChapterName(_ osis: String) -> String {
    let parts = osis.split(separator: ".")
    guard parts.count == 2 else { return parseOsisBibleReference(osis) }
    let book = parts[0] == "Ps" ? "Psalm" : (bibleBookByAbbreviation[String(parts[0])] ?? String(parts[0]))
    return "\(book) \(parts[1])"
}

/// The local calendar day of `date` as "yyyy-MM-dd".
public func familyReadingDay(_ date: Date, calendar: Calendar = .current) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// Today's "Bible" row.
public struct FamilyReadingRow: Equatable, Sendable {
    public let title: String
    public let detail: String
    /// Read today: done style with the gilt tick, until local midnight.
    public let done: Bool
    /// The chapter a tap opens (the next one, even when today's is read).
    public let chapterToOpen: String

    public init(title: String, detail: String, done: Bool, chapterToOpen: String) {
        self.title = title
        self.detail = detail
        self.done = done
        self.chapterToOpen = chapterToOpen
    }
}

/// The row's three states, from the stored place and today's local day. The
/// verse count is left out: it isn't known without fetching the chapter.
public func familyReadingRow(lastChapter: String?, lastDay: String?, today: String) -> FamilyReadingRow {
    let next = familyReadingNextChapter(after: lastChapter)
    guard let lastChapter else {
        return FamilyReadingRow(
            title: "Read the Bible together", detail: "Start at Genesis 1, a chapter a day",
            done: false, chapterToOpen: next
        )
    }
    if lastDay == today {
        return FamilyReadingRow(
            title: familyReadingChapterName(lastChapter),
            detail: "Read today · \(familyReadingChapterName(next)) tomorrow",
            done: true, chapterToOpen: next
        )
    }
    return FamilyReadingRow(
        title: familyReadingChapterName(next), detail: "Your family’s next chapter", done: false, chapterToOpen: next
    )
}

// MARK: - Stored place

/// The family's place: one row on this device (the guest's, or the signed-in
/// account's synced copy).
@Model
public final class FamilyReadingState {
    public internal(set) var lastChapter: String
    public internal(set) var lastDay: String
    public internal(set) var updatedAt: Date

    init(lastChapter: String, lastDay: String, updatedAt: Date) {
        self.lastChapter = lastChapter
        self.lastDay = lastDay
        self.updatedAt = updatedAt
    }
}

public struct FamilyReadingPlace: Equatable, Sendable {
    public let lastChapter: String
    public let lastDay: String
}

struct FamilyReadingSyncPayload: Codable {
    let last_chapter: String
    let last_day: String
}

enum FamilyReadingStore {
    static func state(in context: ModelContext) throws -> FamilyReadingState? {
        try context.fetch(FetchDescriptor<FamilyReadingState>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])).first
    }

    /// Writes the place, keeping a single row.
    @discardableResult
    static func write(lastChapter: String, lastDay: String, updatedAt: Date, in context: ModelContext) throws -> FamilyReadingState {
        let all = try context.fetch(FetchDescriptor<FamilyReadingState>())
        for extra in all.dropFirst() { context.delete(extra) }
        if let existing = all.first {
            existing.lastChapter = lastChapter
            existing.lastDay = lastDay
            existing.updatedAt = updatedAt
            return existing
        }
        let created = FamilyReadingState(lastChapter: lastChapter, lastDay: lastDay, updatedAt: updatedAt)
        context.insert(created)
        return created
    }

    static func payload(_ state: FamilyReadingState) throws -> Data {
        try JSONEncoder().encode(FamilyReadingSyncPayload(last_chapter: state.lastChapter, last_day: state.lastDay))
    }
}

extension LocalProgressStore {
    /// The family's place, or nil before the first chapter is finished.
    public func familyReading() -> FamilyReadingPlace? {
        guard let state = try? FamilyReadingStore.state(in: context) else { return nil }
        return FamilyReadingPlace(lastChapter: state.lastChapter, lastDay: state.lastDay)
    }

    /// The reader reached the end page of `chapter`: save it as the last
    /// chapter finished, today. Signed in, the account row is queued too.
    public func finishFamilyReading(chapter: String, now: Date = Date(), calendar: Calendar = .current) throws {
        let stamped = SyncTimestamp.truncate(now)
        let state = try FamilyReadingStore.write(
            lastChapter: chapter, lastDay: familyReadingDay(now, calendar: calendar), updatedAt: stamped, in: context
        )
        if let subject = syncSubject {
            try SyncMetaStore.enqueueOutbox(
                subject: subject, table: SyncTable.familyReading,
                rowId: SyncTable.familyReadingRowId(subject: subject),
                payload: try FamilyReadingStore.payload(state), updatedAt: stamped, in: context
            )
        }
        try commitChanges(didSyncWrite: syncSubject != nil)
    }
}

// MARK: - Sync

/// The account's single `family_reading` row. Its id is the same on every
/// device for one account, so last write wins across them.
@MainActor
final class FamilyReadingSyncAdapter: SyncTableAdapter {
    let table = SyncTable.familyReading

    /// Added after the other tables (TKL-1220): a sync API deployed before it
    /// refuses the table, which must not stop the rest of sync.
    var optionalOnServer: Bool { true }

    func localUpdatedAt(id: String, in context: ModelContext) throws -> Date? {
        try FamilyReadingStore.state(in: context)?.updatedAt
    }

    func apply(_ record: SyncRecord, in context: ModelContext) throws {
        guard let data = record.payload,
              let payload = try? JSONDecoder().decode(FamilyReadingSyncPayload.self, from: data) else { return }
        try FamilyReadingStore.write(
            lastChapter: payload.last_chapter, lastDay: payload.last_day, updatedAt: record.updatedAt, in: context
        )
    }

    func remove(_ record: SyncRecord, in context: ModelContext) throws {
        for state in try context.fetch(FetchDescriptor<FamilyReadingState>()) { context.delete(state) }
    }
}
