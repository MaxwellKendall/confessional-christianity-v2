import Foundation
import SwiftData
import XCTest
@testable import DomainKit

/// TKL-1159: what each widget shows in each size and state of the approved TKL-1157 design.
/// The widget extension only lays these out; every word and colour choice is decided here.
@MainActor final class WidgetFacesTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    // MARK: Lord's Day card faces

    func testAKeyPointShowsItsWordsUnderAKindLabelWithNoFooterLine() {
        let card = LordsDayFeedCard(sample: .keyPoint, body: "The hatred of the world is part of our heritage.", palette: .vellum,
                                    attributionLine: "From your notes on Be Faithful")
        let face = LordsDayWidgetCardFace(card: card, verseText: nil)
        XCTAssertEqual(face.kindCaps, "KEY POINT")
        XCTAssertNil(face.lead)
        XCTAssertEqual(face.text, "The hatred of the world is part of our heritage.")
        XCTAssertFalse(face.isQuote)
        XCTAssertNil(face.reference)
        XCTAssertNil(face.attribution)
        XCTAssertEqual(face.palette, .vellum)
    }

    func testAVerseOpensWithAGiltLeadAndCarriesItsReference() {
        let card = LordsDayFeedCard(sample: .verse, reference: "Revelation 2:10", verseOsis: "Rev.2.10", palette: .hymnal)
        let face = LordsDayWidgetCardFace(card: card, verseText: "Be thou faithful unto death, and I will give thee a crown of life.")
        XCTAssertEqual(face.kindCaps, "VERSE")
        XCTAssertEqual(face.lead, "Be thou faithful")
        XCTAssertEqual(face.text, "unto death, and I will give thee a crown of life.")
        XCTAssertEqual(face.reference, "Revelation 2:10")
        XCTAssertNil(face.attribution)
    }

    func testAVerseWithoutBundledTextShowsItsReferenceAsTheWords() {
        let card = LordsDayFeedCard(sample: .verse, reference: "Matthew 16:24", verseOsis: "Matt.16.24", palette: .psalter)
        let face = LordsDayWidgetCardFace(card: card, verseText: nil)
        XCTAssertNil(face.lead)
        XCTAssertEqual(face.text, "Matthew 16:24")
        XCTAssertNil(face.reference)
    }

    func testAQuoteHasAQuoteMarkAndADashedSpeaker() {
        let card = LordsDayFeedCard(sample: .quote, body: "I see Christ wrestling there.", palette: .vespers, attributionLine: "Margaret Wilson")
        let face = LordsDayWidgetCardFace(card: card, verseText: nil)
        XCTAssertEqual(face.kindCaps, "QUOTE")
        XCTAssertTrue(face.isQuote)
        XCTAssertEqual(face.attribution, "— Margaret Wilson")
        XCTAssertNil(face.reference)
    }

    func testDarkModeSwapsLightPalettesForTheirDarkSiblings() {
        let card = LordsDayFeedCard(sample: .keyPoint, body: "x", palette: .vellum)
        let face = LordsDayWidgetCardFace(card: card, verseText: nil)
        XCTAssertEqual(face.palette(dark: false), .vellum)
        XCTAssertEqual(face.palette(dark: true), .vespers)
        XCTAssertEqual(LordsDayWidgetCardFace(card: LordsDayFeedCard(sample: .keyPoint, body: "x", palette: .ironstone), verseText: nil)
            .palette(dark: true), .psalter)
    }

    // MARK: Lord's Day sermon lines

    func testTheSermonLinesMatchTheDesign() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: day(2026, 11, 29), passageRef: "Revelation 2:8-11", sermonTitle: "Be Faithful unto Death",
                                preacher: "Rev. J. Reid")
        try store.save(note)
        try store.appendCard(to: note, kind: .keyPoint, body: "One")
        let entry = try XCTUnwrap(LordsDayWidgetTimeline(store: store, pendingReview: nil, now: day(2026, 11, 30), calendar: calendar).entries.first)
        let sermon = try XCTUnwrap(entry.sermon)
        XCTAssertEqual(sermon.title, "Be Faithful unto Death")
        XCTAssertEqual(sermon.dateLine, "Sun · Nov 29")
        XCTAssertEqual(sermon.mediumMeta, "Revelation 2:8-11 · Sun · Nov 29")
        XCTAssertEqual(sermon.largeMeta, "Rev. J. Reid · Sun · Nov 29")
        XCTAssertEqual(sermon.passage, "Revelation 2:8-11")
        XCTAssertEqual(entry.positionLine, "1 of 1")
    }

    /// The first-Sunday sample (TKL-1167) keeps its SAMPLE flag alongside the design's sermon lines.
    func testTheSampleSermonKeepsItsFlagAndItsLines() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: day(2026, 11, 29), sermonTitle: "The Sample Sermon", isSample: true)
        try store.save(note)
        try store.appendCard(to: note, kind: .keyPoint, body: "One")
        let entry = try XCTUnwrap(LordsDayWidgetTimeline(store: store, pendingReview: nil, now: day(2026, 11, 30), calendar: calendar).entries.first)
        XCTAssertTrue(entry.isSample)
        XCTAssertEqual(entry.sermon?.title, "The Sample Sermon")
    }

    func testSermonLinesLeaveOutWhatTheNotesDidNotSay() {
        let bare = LordsDayWidgetSermon(title: "Sunday, November 29", passage: nil, preacher: nil, dateLine: "Sun · Nov 29")
        XCTAssertEqual(bare.mediumMeta, "Sun · Nov 29")
        XCTAssertEqual(bare.largeMeta, "Sun · Nov 29")
    }

    /// A sermon with no title is named by its passage; the meta line doesn't say it twice.
    func testAPassageThatIsTheTitleIsNotRepeatedInTheMetaLine() {
        let untitled = LordsDayWidgetSermon(title: "Romans 8:28–30", passage: "Romans 8:28–30", preacher: nil, dateLine: "Sun · Nov 29")
        XCTAssertEqual(untitled.mediumMeta, "Sun · Nov 29")
    }

    /// A long deck shows a window of pips around the current card, so the row never overflows.
    func testPipsShowEveryCardUpToEightThenAWindowAroundTheCurrentOne() {
        XCTAssertEqual(widgetPips(index: 2, count: 6), WidgetPips(first: 0, count: 6, current: 2))
        XCTAssertEqual(widgetPips(index: 0, count: 22), WidgetPips(first: 0, count: 8, current: 0))
        XCTAssertEqual(widgetPips(index: 10, count: 22), WidgetPips(first: 7, count: 8, current: 3))
        XCTAssertEqual(widgetPips(index: 21, count: 22), WidgetPips(first: 14, count: 8, current: 7))
        XCTAssertEqual(widgetPips(index: 0, count: 0), WidgetPips(first: 0, count: 0, current: 0))
    }

    // MARK: waiting and empty copy

    func testWaitingCopyCountsTheDraftedCards() {
        XCTAssertEqual(LordsDayWidgetCopy.waitingHeadline, "Sunday’s cards are ready")
        XCTAssertEqual(LordsDayWidgetCopy.waitingShort(count: 6), "6 to review")
        XCTAssertEqual(LordsDayWidgetCopy.waitingShort(count: nil), "Ready to review")
        XCTAssertEqual(LordsDayWidgetCopy.waitingMedium(count: 6), "6 cards are waiting for you to keep.")
        XCTAssertEqual(LordsDayWidgetCopy.waitingMedium(count: 1), "1 card is waiting for you to keep.")
        XCTAssertEqual(LordsDayWidgetCopy.waitingMedium(count: nil), "Your cards are waiting for you to keep.")
        XCTAssertEqual(LordsDayWidgetCopy.waitingLarge(count: 6, title: "Be Faithful unto Death", passage: "Revelation 2:8–11"),
                       "6 cards from Be Faithful unto Death (Revelation 2:8–11) are waiting for you to keep. Keep the ones worth carrying into the week.")
        XCTAssertEqual(LordsDayWidgetCopy.waitingLarge(count: 2, title: nil, passage: "Romans 8"),
                       "2 cards from Romans 8 are waiting for you to keep. Keep the ones worth carrying into the week.")
        XCTAssertEqual(LordsDayWidgetCopy.waitingLarge(count: nil, title: nil, passage: nil),
                       "Your cards are waiting for you to keep. Keep the ones worth carrying into the week.")
        XCTAssertEqual(LordsDayWidgetCopy.lockWaiting(count: 6), "6 cards to review")
        XCTAssertEqual(LordsDayWidgetCopy.lockWaiting(count: 1), "1 card to review")
        XCTAssertEqual(LordsDayWidgetCopy.lockWaiting(count: nil), "Cards to review")
    }

    func testPendingReviewDetailsComeFromTheStoreAndTheAppGroupCount() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: day(2026, 11, 29), passageRef: "Romans 8:28-30", sermonTitle: "The Golden Chain")
        try store.save(note)
        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: note.id, pendingReviewCount: 4, now: day(2026, 11, 30), calendar: calendar)
        let entry = try XCTUnwrap(timeline.entries.first)
        XCTAssertEqual(entry.reviewCount, 4)
        XCTAssertEqual(entry.reviewTitle, "The Golden Chain")
        XCTAssertEqual(entry.reviewPassage, "Romans 8:28-30")
        XCTAssertEqual(entry.state, .waiting)
    }

    func testStatesFollowTheEntry() throws {
        XCTAssertEqual(LordsDayWidgetEntry.empty(date: Date(), reviewNoteId: nil).state, .empty)
        XCTAssertEqual(LordsDayWidgetEntry.empty(date: Date(), reviewNoteId: UUID()).state, .waiting)
    }

    func testEmptyCopyMatchesTheApprovedDesign() {
        XCTAssertEqual(LordsDayWidgetCopy.emptySmall, "Photograph Sunday’s sermon notes")
        XCTAssertEqual(LordsDayWidgetCopy.emptyHeadline, "Carry Sunday’s sermon into the week")
        XCTAssertEqual(LordsDayWidgetCopy.emptyMedium, "Photograph your notes and a card from them shows here each day.")
        XCTAssertEqual(LordsDayWidgetCopy.emptyLarge,
                       "Photograph your sermon notes after church. The app drafts cards from them, and the ones you keep show here, a new one every few hours.")
        XCTAssertEqual(LordsDayWidgetCopy.lockEmpty, "Photograph Sunday’s notes")
    }

    func testTheInlineLockScreenLineIsTheCardsReferenceElseThePassage() {
        let verse = LordsDayWidgetCardFace(card: LordsDayFeedCard(sample: .verse, reference: "Revelation 2:10", verseOsis: "Rev.2.10", palette: .hymnal),
                                           verseText: "Be thou faithful unto death, and I will give thee a crown of life.")
        let point = LordsDayWidgetCardFace(card: LordsDayFeedCard(sample: .keyPoint, body: "x", palette: .vellum), verseText: nil)
        XCTAssertEqual(LordsDayWidgetCopy.inline(card: verse, passage: "Revelation 2:8-11"), "Revelation 2:10")
        XCTAssertEqual(LordsDayWidgetCopy.inline(card: point, passage: "Revelation 2:8-11"), "Revelation 2:8-11")
        XCTAssertEqual(LordsDayWidgetCopy.inline(card: point, passage: nil), "Lord’s Day")
        XCTAssertEqual(LordsDayWidgetCopy.inline(card: nil, passage: "Revelation 2:8-11"), "Lord’s Day")
    }

    // MARK: catechism face

    func testTheCatechismFaceNamesTheChildAndTheirCatechism() throws {
        let wsc = try XCTUnwrap(PROGRAMS.first { $0.contentId.rawValue == "WSC" })
        let face = CatechismWidgetFace(childName: "Samuel", program: wsc, questionNumber: 9)
        XCTAssertEqual(face.initial, "S")
        XCTAssertEqual(face.shortName, "WSC")
        XCTAssertEqual(face.catechismName, "Westminster Shorter Catechism")
        XCTAssertEqual(face.total, 107)
        XCTAssertEqual(face.question, "What is the work of creation?")
        XCTAssertTrue(face.answer.hasPrefix("The work of creation is"))
        XCTAssertEqual(face.progress, 8.0 / 107.0, accuracy: 0.0001)
        XCTAssertEqual(face.smallCaption, "OF 107 · WSC")
        XCTAssertEqual(face.mediumCaption, "Q. 9 OF 107")
        XCTAssertEqual(face.largeHeading, "Q. 9 of 107")
        XCTAssertEqual(face.continueLine, "Continue with Samuel")
        XCTAssertEqual(face.lockCaption, "SAMUEL · Q. 9")
    }

    func testYoungChildrenUseTheirCatechismsShortName() throws {
        let cfyc = try XCTUnwrap(PROGRAMS.first { $0.contentId == .cfyc })
        let face = CatechismWidgetFace(childName: "Thomas", program: cfyc, questionNumber: 4)
        XCTAssertEqual(face.shortName, "CfYC")
        XCTAssertEqual(face.question, "How can you glorify God?")
        XCTAssertEqual(face.answer, "By loving him and doing what he commands.")
    }

    func testAQuestionPastTheEndShowsTheLastOne() throws {
        let cfyc = try XCTUnwrap(PROGRAMS.first { $0.contentId == .cfyc })
        XCTAssertEqual(CatechismWidgetFace(childName: "T", program: cfyc, questionNumber: 999).number, cfyc.totalQuestions)
    }

    func testEmptyCatechismCopyMatchesTheApprovedDesign() {
        XCTAssertEqual(CatechismWidgetFace.emptySmall, "Add a child to begin the catechism")
        XCTAssertEqual(CatechismWidgetFace.emptyHeadline, "Teach them diligently")
        XCTAssertEqual(CatechismWidgetFace.emptyMedium, "Add a child and their next question shows here, ready for the dinner table.")
        XCTAssertEqual(CatechismWidgetFace.emptyLarge,
                       "Add a child and pick a catechism. Their next question, its answer and the Scripture behind it show here.")
        XCTAssertEqual(CatechismWidgetFace.addChild, "Add a child")
    }
}
