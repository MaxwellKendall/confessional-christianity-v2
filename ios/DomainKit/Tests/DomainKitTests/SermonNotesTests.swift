import Foundation
import SwiftData
import XCTest
@testable import DomainKit

/// A kept sermon's reel ends with its notes (TKL-1231, design TKL-1230).
@MainActor final class SermonNotesTests: XCTestCase {
    private let pageOne = "Rom 8:28-30   Called acc. to His purpose\nRev Hughes — 23 Nov\n\n\"All things\" — not all things ARE good\n   = those who are called"
    private let pageTwo = "v30 the golden chain:\nforeknew, predestined, called\n\n2. assurance rests on His purpose, not my [?]\n3. pray for [?] this week"

    // MARK: splitting

    func testPhotographedPagesSplitOnThePageJoinerAndKeepTheirOwnBlankLines() {
        let text = SermonNotes.joined([pageOne, pageTwo])!
        let pages = SermonNotes.pages(from: text, photographed: true)
        XCTAssertEqual(pages.map(\.text), [pageOne, pageTwo], "a blank line inside a page is not a page break")
        XCTAssertEqual(pages.map(\.index), [0, 1])
        XCTAssertEqual(pages.map(\.count), [2, 2])
    }

    func testJoiningDropsEmptyPagesAndNothingIsNil() {
        XCTAssertNil(SermonNotes.joined([]))
        XCTAssertNil(SermonNotes.joined(["  ", "\n"]))
        XCTAssertEqual(SermonNotes.joined(["One.", " ", "Two."]).map { SermonNotes.pages(from: $0, photographed: true).map(\.text) }, ["One.", "Two."])
    }

    func testTypedNotesAreOnePageWhateverTheirBlankLines() {
        let typed = "Romans 8:28-30.\n\nFour things.\n\n\nPray for the Millers."
        let pages = SermonNotes.pages(from: typed, photographed: false)
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].text, typed)
    }

    func testNoTextIsNoPage() {
        XCTAssertEqual(SermonNotes.pages(from: nil, photographed: true), [])
        XCTAssertEqual(SermonNotes.pages(from: " \n ", photographed: false), [])
    }

    func testAPageKeepsItsIndentationButNotItsSurroundingNewlines() {
        let text = SermonNotes.joined(["\n   indented first line\nnext\n", "second"])!
        XCTAssertEqual(SermonNotes.pages(from: text, photographed: true).first?.text, "   indented first line\nnext")
    }

    func testTheReviewSavesPagesWithTheJoiner() {
        var review = LordsDayReview(noteId: UUID(), pageCount: 2)
        _ = review.begin()
        review.apply(.started(pages: 2))
        review.apply(.page(1, cardCount: 0, extractedText: pageTwo))
        review.apply(.page(0, cardCount: 0, extractedText: pageOne))
        XCTAssertEqual(SermonNotes.pages(from: review.notesTranscript, photographed: true).map(\.text), [pageOne, pageTwo])
    }

    // MARK: labels

    func testPhotographedLabelsCountPagesOnlyWhenThereAreSeveral() {
        let two = SermonNotes.pages(from: SermonNotes.joined([pageOne, pageTwo]), photographed: true)
        XCTAssertEqual(two[1].label, "Your notes, as read")
        XCTAssertEqual(two[1].subLine, "Page 2 of 2 · Read from your photo, line by line. Nothing added.")
        let one = SermonNotes.pages(from: pageOne, photographed: true)
        XCTAssertEqual(one[0].label, "Your notes, as read")
        XCTAssertEqual(one[0].subLine, "Read from your photo, line by line. Nothing added.")
        XCTAssertEqual(one[0].footerNote, "The photos stay on this phone.")
    }

    func testTypedLabels() {
        let page = SermonNotes.pages(from: "Pray for the Millers.", photographed: false)[0]
        XCTAssertEqual(page.label, "Your notes")
        XCTAssertEqual(page.subLine, "As you typed them on Sunday.")
        XCTAssertNil(page.footerNote)
    }

    func testAPageWithAnUnreadWordShowsTheLegend() {
        let pages = SermonNotes.pages(from: SermonNotes.joined([pageOne, pageTwo]), photographed: true)
        XCTAssertFalse(pages[0].hasUnclearWord)
        XCTAssertTrue(pages[1].hasUnclearWord)
        XCTAssertEqual(pages[1].footerNote, "a word that couldn't be read")
        XCTAssertEqual(SermonNotes.unclearExplanation, "Couldn't make out this word on the photo. The rest of the line is as written.")
    }

    // MARK: [?] spans

    func testUnreadWordsBecomeTheirOwnRuns() {
        let page = SermonNotes.pages(from: "not my [?]\npray for [?] this week", photographed: true)[0]
        XCTAssertEqual(page.runs(), [.text("not my "), .unclear, .text("\npray for "), .unclear, .text(" this week")])
    }

    func testOnlyTheExactMarkIsUnclear() {
        let page = SermonNotes.pages(from: "[?][?] a [ ? ] b [?", photographed: true)[0]
        XCTAssertEqual(page.runs(), [.unclear, .unclear, .text(" a [ ? ] b [?")])
    }

    // MARK: search hits

    func testTheHitIsOnThePageThatHoldsIt() {
        let pages = SermonNotes.pages(from: SermonNotes.joined([pageOne, pageTwo]), photographed: true)
        XCTAssertEqual(SermonNotes.pageIndex(holding: "golden chain", in: pages), 1)
        XCTAssertEqual(SermonNotes.pageIndex(holding: "ALL THINGS", in: pages), 0)
        XCTAssertEqual(SermonNotes.pageIndex(holding: "zebra golden", in: pages), 1, "the first word found decides, as the snippet does")
        XCTAssertNil(SermonNotes.pageIndex(holding: "zebra", in: pages))
        XCTAssertNil(SermonNotes.pageIndex(holding: "  ", in: pages))
    }

    func testTheHitIsHighlightedAndTheRestIsAsWritten() {
        let page = SermonNotes.pages(from: "v30 the Golden chain: foreknew\nnot my [?] golden", photographed: true)[0]
        XCTAssertEqual(page.runs(highlighting: "golden chain"), [
            .text("v30 the "), .match("Golden chain"), .text(": foreknew\nnot my "), .unclear, .text(" "), .match("golden"),
        ])
        XCTAssertEqual(page.runs(highlighting: nil), page.runs())
    }

    func testHighlightMatchesCurlyApostrophesAndAccentsWithoutChangingTheText() {
        let page = SermonNotes.pages(from: "God’s purpose, not mine; naïve", photographed: false)[0]
        XCTAssertEqual(page.runs(highlighting: "god's naive"), [.match("God’s"), .text(" purpose, not mine; "), .match("naïve")])
    }

    // MARK: the reel

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func makeStore() throws -> LordsDayStore {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        return LordsDayStore(context: ModelContext(container))
    }

    private func keep(_ store: LordsDayStore, text: String?, cards: Int = 3) throws -> LordsDayNote {
        let note = LordsDayNote(serviceDate: calendar.date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 9))!,
                                sermonTitle: "Called According to His Purpose", extractedText: text)
        try store.save(note)
        for i in 0..<cards { try store.appendCard(to: note, kind: .keyPoint, body: "Point \(i)") }
        return note
    }

    private func emptyRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)", isDirectory: true)
    }

    func testTheReelEndsWithOneNotesPagePerPhotographedPage() throws {
        let store = try makeStore()
        _ = try keep(store, text: SermonNotes.joined([pageOne, pageTwo]))
        let sermon = try LordsDayReel(store: store, calendar: calendar, captureRoot: emptyRoot()).sermons[0]
        XCTAssertEqual(sermon.cardCount, 3, "notes pages aren't cards")
        XCTAssertEqual(sermon.pageCount, 6, "cover, three cards, two notes pages")
        XCTAssertNil(sermon.notesPage(atPage: 3))
        XCTAssertNotNil(sermon.card(atPage: 3))
        XCTAssertEqual(sermon.notesPage(atPage: 4)?.text, pageOne)
        XCTAssertEqual(sermon.notesPage(atPage: 5)?.text, pageTwo)
        XCTAssertNil(sermon.card(atPage: 4))
        XCTAssertEqual(sermon.notesPage(atPage: 4)?.label, "Your notes, as read", "two pages joined were photographed")
        XCTAssertEqual(sermon.palette(atPage: 5), .lectern)
        XCTAssertEqual(sermon.countLabel(atPage: 0), "3 cards")
        XCTAssertEqual(sermon.notesPageIndex(holding: "golden chain"), 5)
        XCTAssertNil(sermon.notesPageIndex(holding: "zebra"))
    }

    func testOnePageIsPhotographedWhenItsPhotosAreSaved() throws {
        let store = try makeStore()
        let note = try keep(store, text: pageOne)
        let root = emptyRoot()
        let draft = try CaptureDraft(noteId: note.id, root: root)
        _ = try draft.addPage(Data([0xFF, 0xD8]))
        let sermon = try LordsDayReel(store: store, calendar: calendar, captureRoot: root).sermons[0]
        XCTAssertEqual(sermon.pageCount, 5)
        XCTAssertEqual(sermon.notesPage(atPage: 4)?.label, "Your notes, as read")
        XCTAssertEqual(sermon.notesPage(atPage: 4)?.subLine, "Read from your photo, line by line. Nothing added.")
    }

    func testTypedNotesAreOneNotesPage() throws {
        let store = try makeStore()
        _ = try keep(store, text: "Romans 8.\n\nPray for the Millers.")
        let sermon = try LordsDayReel(store: store, calendar: calendar, captureRoot: emptyRoot()).sermons[0]
        XCTAssertEqual(sermon.pageCount, 5)
        XCTAssertEqual(sermon.notesPage(atPage: 4)?.label, "Your notes")
    }

    func testASermonKeptWithoutTextEndsAtItsLastCard() throws {
        let store = try makeStore()
        _ = try keep(store, text: nil)
        let sermon = try LordsDayReel(store: store, calendar: calendar, captureRoot: emptyRoot()).sermons[0]
        XCTAssertEqual(sermon.pageCount, 4)
        XCTAssertNil(sermon.notesPage(atPage: 3))
        XCTAssertNil(sermon.notesPageIndex(holding: "Point"))
    }

    func testTheRailDrawsNotesPagesAsBars() throws {
        let store = try makeStore()
        _ = try keep(store, text: SermonNotes.joined([pageOne, pageTwo]))
        let reel = try LordsDayReel(store: store, calendar: calendar, captureRoot: emptyRoot())
        let rail = reel.rail(at: ReelPosition(sermon: 0, page: 1))
        XCTAssertEqual(rail.dots, 6)
        XCTAssertEqual(rail.notes, 2)
        XCTAssertEqual((0..<6).map(rail.isNotesPage), [false, false, false, false, true, true])
        XCTAssertEqual(ReelRail(dots: 4, current: 0, hasPrevious: false, hasNext: false).notes, 0, "old callers draw no bars")
    }

    // MARK: journal

    func testAJournalHitInTheNotesSaysSo() {
        let entry = JournalEntry(id: UUID(), serviceDate: Date(), passage: "Romans 8:28-30", title: "Called", preacher: nil,
                                 transcript: SermonNotes.joined([pageOne, pageTwo]),
                                 cards: [JournalCard(kind: .keyPoint, body: "Election is God's choosing.", reference: nil, attribution: nil, paletteName: nil)],
                                 isSample: false, calendar: calendar)
        let journal = LordsDayJournal(entries: [entry])
        XCTAssertEqual(journal.search("golden chain").first?.snippet?.inNotes, true)
        XCTAssertEqual(journal.search("election").first?.snippet?.inNotes, false, "a card hit isn't in the notes")
        XCTAssertNil(journal.search("romans").first?.snippet, "the cover's own words need no snippet")
    }
}
