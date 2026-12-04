import Foundation
import XCTest
@testable import DomainKit

/// TKL-1235: a verse card on the review screen shows its scripture text, resolved the way a
/// kept card resolves it, and uses text the app already saved without going to the network.
final class ReviewVerseTextTests: XCTestCase {
    private let noteId = UUID()
    private let psalm = "Your righteousness, O God, reaches the high heavens. You who have done great things, O God, who is like you?"

    private func tempStore() -> StoredVerseTexts {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return StoredVerseTexts(url: dir.appendingPathComponent("VerseTexts.json"))
    }

    /// A review holding one verse card exactly as the drafting endpoint streams it.
    private func drafted(_ payload: DraftCardPayload) throws -> ReviewCard {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(.card(payload))
        review.apply(.done(failedPages: []))
        return try XCTUnwrap(review.cards.first)
    }

    /// What the same card is once kept: the journal/reel card built from the kept verseRef.
    private func keptShape(of card: ReviewCard) -> JournalCard {
        let kept = KeptCard(kind: card.kind, body: card.text, verseRef: card.verseRef, attribution: nil, editedByUser: false)
        return JournalCard(kind: kept.kind, body: kept.body, reference: kept.verseRef, attribution: nil, paletteName: nil)
    }

    func testADraftedVerseCardResolvesToTheSameOsisAndCitationAsTheKeptCard() throws {
        // The endpoint sends both a readable reference and an OSIS id (cards.ts).
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Psalm 71:19", osis: "Ps.71.19"))
        let kept = keptShape(of: card)
        XCTAssertEqual(card.verseOsis, "Ps.71.19")
        XCTAssertEqual(card.verseOsis, kept.verseOsis)
        XCTAssertEqual(card.verseReference, kept.readableReference)
        XCTAssertEqual(card.verseReference, parseOsisBibleReference("Ps.71.19"))
    }

    func testADraftedVerseCardWithOnlyAReadableReferenceStillResolves() throws {
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Revelation 2:10"))
        XCTAssertEqual(card.verseOsis, "Rev.2.10")
        XCTAssertEqual(card.verseOsis, keptShape(of: card).verseOsis)
        XCTAssertEqual(card.verseReference, "Revelation 2:10")
    }

    func testADraftedRangeResolvesLikeTheKeptCard() throws {
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Romans 8:28-30", osis: "Rom.8.28-Rom.8.30"))
        XCTAssertEqual(card.verseOsis, "Rom.8.28-Rom.8.30")
        XCTAssertEqual(card.verseOsis, keptShape(of: card).verseOsis)
        XCTAssertEqual(card.verseReference, keptShape(of: card).readableReference)
    }

    func testABundledDraftedVerseResolvesToItsText() throws {
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Revelation 2:10", osis: "Rev.2.10"))
        let state = VerseCardTextState(osis: card.verseOsis, lookup: tempStore().lookup())
        XCTAssertEqual(state.text, bundledEsvText(for: "Rev.2.10")?.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertNotNil(state.text)
    }

    func testSavedTextIsUsedInReviewWithNoFetch() throws {
        XCTAssertNil(bundledEsvText(for: "Ps.71.19"), "the test needs a verse outside the bundle")
        let store = tempStore()
        store.save(psalm, for: "Ps.71.19")
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Psalm 71:19", osis: "Ps.71.19"))
        let lookup = store.lookup()
        let state = VerseCardTextState(osis: card.verseOsis, lookup: lookup)
        XCTAssertEqual(state.text, psalm)
        XCTAssertFalse(state.needsFetch(for: card.verseOsis, lookup: lookup), "a saved verse must not go to the network")
    }

    func testAnUnsavedUnbundledVerseNeedsAFetchAndExplainsItselfMeanwhile() throws {
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Psalm 71:19", osis: "Ps.71.19"))
        let lookup = tempStore().lookup()
        let state = VerseCardTextState(osis: card.verseOsis, lookup: lookup)
        XCTAssertNil(state.text)
        XCTAssertTrue(state.needsFetch(for: card.verseOsis, lookup: lookup))
        XCTAssertEqual(VerseCardCopy.missingText(osis: card.verseOsis), "The verse appears when you're online.")
    }

    func testAReferenceThatDoesNotParseSaysToOpenItInTheBible() throws {
        let card = try drafted(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "the passage he read"))
        XCTAssertNil(card.verseOsis)
        XCTAssertEqual(card.verseReference, "the passage he read")
        XCTAssertEqual(VerseCardCopy.missingText(osis: card.verseOsis), "Open it in your Bible.")
    }

    func testNonVerseCardsHaveNoVerse() throws {
        let card = try drafted(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Do not fear."))
        XCTAssertNil(card.verseOsis)
        XCTAssertNil(card.verseReference)
    }
}
