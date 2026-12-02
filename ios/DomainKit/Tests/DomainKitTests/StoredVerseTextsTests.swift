import Foundation
import SwiftData
import XCTest
@testable import DomainKit

/// TKL-1184: a kept verse card's text, saved where the widget can read it with no network.
/// Ps.71.19 is outside the bundled proof-text map, as most drafted sermon verses are.
@MainActor final class StoredVerseTextsTests: XCTestCase {
    private let psalm = "Your righteousness, O God, reaches the high heavens. You who have done great things, O God, who is like you?"

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func tempStore() -> StoredVerseTexts {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return StoredVerseTexts(url: dir.appendingPathComponent("VerseTexts.json"))
    }

    // MARK: The store

    func testASavedTextReadsBackFromAFreshInstanceOfTheSameFile() {
        XCTAssertNil(bundledEsvText(for: "Ps.71.19"), "the test needs a verse outside the bundle")
        let store = tempStore()
        XCTAssertNil(store.text(for: "Ps.71.19"))
        store.save("  \(psalm)\n", for: "Ps.71.19")
        // Another process (the widget) opens the same file cold.
        let cold = StoredVerseTexts(url: store.url)
        XCTAssertEqual(cold.text(for: "Ps.71.19"), psalm)
        XCTAssertEqual(cold.all(), ["Ps.71.19": psalm])
    }

    func testEmptyTextIsNeverSavedAndDoesNotEraseAStoredOne() {
        let store = tempStore()
        store.save("   ", for: "Ps.71.19")
        XCTAssertNil(store.text(for: "Ps.71.19"))
        store.save(psalm, for: "Ps.71.19")
        store.save("", for: "Ps.71.19")
        XCTAssertEqual(store.text(for: "Ps.71.19"), psalm)
    }

    func testLookupPrefersTheStoredTextThenTheBundleThenNothing() {
        let store = tempStore()
        store.save(psalm, for: "Ps.71.19")
        let lookup = store.lookup()
        XCTAssertEqual(lookup("Ps.71.19"), psalm)
        XCTAssertEqual(lookup("Rev.2.10"), bundledEsvText(for: "Rev.2.10"))
        XCTAssertNil(lookup("Matt.16.24"))
    }

    func testAMissingOrBrokenFileReadsAsEmpty() throws {
        let store = tempStore()
        XCTAssertEqual(store.all(), [:])
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.url)
        XCTAssertEqual(store.all(), [:])
        store.save(psalm, for: "Ps.71.19")
        XCTAssertEqual(store.text(for: "Ps.71.19"), psalm)
    }

    func testOnlyVerseCardsMissingFromTheBundleNeedSaving() {
        let kept = [
            KeptCard(kind: .verse, body: "", verseRef: "Ps.71.19", attribution: nil, editedByUser: false),
            KeptCard(kind: .verse, body: "", verseRef: "Rev.2.10", attribution: nil, editedByUser: false),
            KeptCard(kind: .keyPoint, body: "The first table", verseRef: nil, attribution: nil, editedByUser: false),
            KeptCard(kind: .verse, body: "", verseRef: "Psalm 71:19", attribution: nil, editedByUser: false),
        ]
        XCTAssertEqual(StoredVerseTexts.osisToSave(for: kept), ["Ps.71.19"])
    }

    // MARK: The widget

    func testAStoredVerseTextReachesTheWidgetCardFaceWithItsReferenceInTheFooter() {
        let card = LordsDayFeedCard(sample: .verse, reference: "Psalms 71:19", verseOsis: "Ps.71.19", palette: .hymnal)
        let entry = LordsDayWidgetEntry.fixture(card: card, index: 0, count: 1,
                                                sermon: .init(title: "T", passage: nil, preacher: nil, dateLine: "Sun · Nov 29"),
                                                verseText: psalm)
        let face = LordsDayWidgetCardFace(entry: entry)
        XCTAssertEqual(face?.lead, "Your righteousness,")
        XCTAssertEqual([face?.lead, face?.text].compactMap { $0 }.joined(separator: " "), psalm)
        XCTAssertEqual(face?.reference, "Psalms 71:19")
        XCTAssertEqual(LordsDayWidgetCopy.inline(card: face, passage: "Exodus 20"), "Psalms 71:19")
    }

    func testAVerseWithNoTextAnywhereKeepsTheCitationFace() {
        let card = LordsDayFeedCard(sample: .verse, reference: "Psalms 71:19", verseOsis: "Ps.71.19", palette: .hymnal)
        let entry = LordsDayWidgetEntry.fixture(card: card, index: 0, count: 1,
                                                sermon: .init(title: "T", passage: nil, preacher: nil, dateLine: "Sun · Nov 29"))
        let face = LordsDayWidgetCardFace(entry: entry)
        XCTAssertNil(face?.lead)
        XCTAssertEqual(face?.text, "Psalms 71:19")
        XCTAssertNil(face?.reference)
    }

    func testABundledVerseStillShowsWithoutAStoredText() {
        let card = LordsDayFeedCard(sample: .verse, reference: "Revelation 2:10", verseOsis: "Rev.2.10", palette: .hymnal)
        let entry = LordsDayWidgetEntry.fixture(card: card, index: 0, count: 1,
                                                sermon: .init(title: "T", passage: nil, preacher: nil, dateLine: "Sun · Nov 29"))
        XCTAssertEqual(LordsDayWidgetCardFace(entry: entry)?.reference, "Revelation 2:10")
    }

    func testTheTimelineEntryCarriesTheStoredVerseText() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: day(2026, 11, 29), passageRef: "Exodus 20:1-11",
                                sermonTitle: "Summary of the First Table of the Law")
        try store.save(note)
        try store.appendCard(to: note, kind: .keyPoint, body: "Love the Lord your God")
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Ps.71.19")
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Rev.2.10")
        let texts = tempStore()
        texts.save(psalm, for: "Ps.71.19")

        let timeline = try LordsDayWidgetTimeline(store: store, pendingReview: nil, verseText: texts.lookup(),
                                                  now: day(2026, 11, 29, hour: 0), calendar: calendar)
        XCTAssertEqual(timeline.entries.map(\.verseText), [nil, psalm, bundledEsvText(for: "Rev.2.10")])

        let bare = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: day(2026, 11, 29, hour: 0), calendar: calendar)
        XCTAssertEqual(bare.entries.map(\.verseText), [nil, nil, bundledEsvText(for: "Rev.2.10")])
    }

    // MARK: Sharing

    func testTheCoverShareUsesTheStoredTextSoItNeedsNoFetch() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: day(2026, 11, 29), sermonTitle: "Summary of the First Table of the Law")
        try store.save(note)
        try store.appendCard(to: note, kind: .verse, body: "", verseRef: "Ps.71.19")
        let sermon = try XCTUnwrap(LordsDayReel(store: store, today: day(2026, 11, 30), calendar: calendar).sermons.first)
        let texts = tempStore()
        XCTAssertEqual(sermon.shareImages(dark: false, verseText: texts.lookup()).map(\.missingVerseOsis), ["Ps.71.19"])
        texts.save(psalm, for: "Ps.71.19")
        XCTAssertEqual(sermon.shareImages(dark: false, verseText: texts.lookup()).map(\.missingVerseOsis), [nil])
    }
}
