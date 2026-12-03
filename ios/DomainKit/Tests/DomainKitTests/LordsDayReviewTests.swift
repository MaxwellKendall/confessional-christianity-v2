import Foundation
import SwiftData
import XCTest
@testable import DomainKit

final class LordsDayCardsEventTests: XCTestCase {
    func testParsesEveryStreamEvent() throws {
        XCTAssertEqual(try LordsDayCardsEvent.parse(line: #"{"type":"started","pages":2,"model":"gemini-3.8-flash"}"#), .started(pages: 2))
        XCTAssertEqual(try LordsDayCardsEvent.parse(line: #"{"type":"page","page":1,"extractedText":"notes","rejected":2}"#), .page(1, cardCount: nil, extractedText: "notes"))
        XCTAssertEqual(try LordsDayCardsEvent.parse(line: #"{"type":"page","page":1,"extractedText":"notes","rejected":2,"cardCount":3}"#), .page(1, cardCount: 3, extractedText: "notes"))
        XCTAssertEqual(try LordsDayCardsEvent.parse(line: #"{"type":"error","page":0,"code":"unreadable","message":"x"}"#), .pageFailed(0))
        XCTAssertEqual(try LordsDayCardsEvent.parse(line: #"{"type":"error","page":1,"code":"replay_unavailable","message":"gone"}"#), .pageReplayUnavailable(1))
        XCTAssertEqual(try LordsDayCardsEvent.parse(line: #"{"type":"done","cards":[],"rejected":0,"failedPages":[1],"costUsd":0.01}"#), .done(failedPages: [1]))
        let card = try LordsDayCardsEvent.parse(line: #"{"type":"card","card":{"id":"p0-1","sourceKey":"gen-1:1","kind":"quote","page":0,"order":1,"text":"He is not finished.","attribution":"Rev. Smith"}}"#)
        XCTAssertEqual(card, .card(DraftCardPayload(kind: "quote", page: 0, order: 1, text: "He is not finished.", attribution: "Rev. Smith", sourceKey: "gen-1:1")))
    }

    func testIgnoresBlankAndUnknownLinesButRejectsGarbage() throws {
        XCTAssertNil(try LordsDayCardsEvent.parse(line: "   "))
        XCTAssertNil(try LordsDayCardsEvent.parse(line: #"{"type":"heartbeat"}"#))
        XCTAssertThrowsError(try LordsDayCardsEvent.parse(line: "not json"))
    }
}

final class LordsDayReviewTests: XCTestCase {
    private let noteId = UUID()

    private func card(_ kind: String, page: Int, order: Int, text: String? = nil, osis: String? = nil, reference: String? = nil, attribution: String? = nil) -> LordsDayCardsEvent {
        .card(DraftCardPayload(kind: kind, page: page, order: order, text: text, reference: reference, osis: osis, attribution: attribution))
    }

    /// A two-page review whose drafting finished with a key point, a quote and a verse.
    /// Cards arrive kept (TKL-1053), so nothing has to be decided before finishing.
    private func readyReview() -> LordsDayReview {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.started(pages: 2))
        review.apply(.page(1, cardCount: 1))
        review.apply(card("verse", page: 1, order: 0, osis: "Rom.8.28", reference: "Romans 8:28"))
        review.apply(.page(0, cardCount: 2))
        review.apply(card("quote", page: 0, order: 1, text: "He is not finished.", attribution: "Rev. Smith"))
        review.apply(card("key_point", page: 0, order: 0, text: "God's purpose decides what is good."))
        review.apply(.done(failedPages: []))
        return review
    }

    func testCardsFillInAsTheyArriveInPageOrder() {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        XCTAssertEqual(review.phase, .notStarted)
        XCTAssertEqual(review.begin(), [0, 1])
        XCTAssertTrue(review.isDrafting)
        XCTAssertEqual(review.progress, 0)
        review.apply(.page(1, cardCount: 1))
        XCTAssertEqual(review.progress, 0, "a page header alone does not mark the page read before its cards arrive")
        review.apply(card("verse", page: 1, order: 0, osis: "Rom.8.28", reference: "Romans 8:28"))
        XCTAssertEqual(review.cards.count, 1)
        XCTAssertEqual(review.progress, 0.5)
        XCTAssertFalse(review.canFinish, "no finishing while cards are still arriving")
        review.apply(.page(0, cardCount: 1))
        review.apply(card("key_point", page: 0, order: 0, text: "Point"))
        XCTAssertEqual(review.cards.map(\.kind), [.keyPoint, .verse])
        review.apply(.done(failedPages: []))
        XCTAssertEqual(review.phase, .ready)
        XCTAssertFalse(review.isDrafting)
        XCTAssertTrue(review.canFinish, "cards arrive kept, so the whole set can be accepted at once")
    }

    func testEveryDraftStartsKeptSoTheWholeSetIsAcceptedInOneAction() {
        var review = readyReview()
        XCTAssertEqual(review.cards.map(\.decision), [.keep, .keep, .keep])
        XCTAssertEqual(review.keptCount, 3)
        XCTAssertEqual(review.undecidedCount, 0, "nothing waits on the user")
        XCTAssertTrue(review.canFinish, "accepting every card is one action, not one per card")
        XCTAssertEqual(review.keptCards().count, 3)

        // Removing is the deliberate act.
        review.remove(review.cards[1].id)
        XCTAssertEqual(review.keptCount, 2)
        XCTAssertTrue(review.canFinish)
        XCTAssertEqual(review.keptCards().map(\.kind), [.keyPoint, .verse])

        // ...and it can be undone before finishing.
        review.keep(review.cards[1].id)
        XCTAssertEqual(review.keptCount, 3)
    }

    func testPageEventsCarryTheTranscriptionSoDraftingCanShowIt() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.started(pages: 2))
        XCTAssertNil(review.transcription(forPage: 0), "nothing read yet")
        XCTAssertNil(review.newestTranscription)

        review.apply(.page(0, cardCount: 1, extractedText: "Page one, as the model read it."))
        XCTAssertEqual(review.transcription(forPage: 0), "Page one, as the model read it.")
        XCTAssertEqual(review.newestTranscription, "Page one, as the model read it.")

        review.apply(.page(1, cardCount: 1, extractedText: "Page two."))
        XCTAssertEqual(review.transcription(forPage: 1), "Page two.")
        XCTAssertEqual(review.newestTranscription, "Page two.", "the most recently read page")
        XCTAssertEqual(review.transcription(forPage: 0), "Page one, as the model read it.", "earlier pages are kept")
    }

    func testTheNotesTranscriptJoinsEveryReadPageInPageOrderAndSurvivesASavedReview() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 3)
        _ = review.begin()
        review.apply(.started(pages: 3))
        XCTAssertNil(review.notesTranscript, "nothing read yet")
        review.apply(.page(1, cardCount: 0, extractedText: "Page two."))
        review.apply(.page(0, cardCount: 0, extractedText: "Page one."))
        XCTAssertEqual(review.notesTranscript, "Page one.\n\u{000C}\nPage two.", "in page order, not arrival order")

        // TKL-1229: a review closed mid-way and reopened still has what was read.
        let reopened = try JSONDecoder().decode(LordsDayReview.self, from: JSONEncoder().encode(review))
        XCTAssertEqual(reopened.notesTranscript, "Page one.\n\u{000C}\nPage two.")
        XCTAssertEqual(reopened.transcription(forPage: 1), "Page two.")
    }

    func testAPageEventWithoutTranscriptionLeavesNoText() {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.started(pages: 1))
        review.apply(.page(0, cardCount: 1))
        XCTAssertNil(review.transcription(forPage: 0))
    }

    func testDraftedVerseKeepsOnlyItsReference() {
        let review = readyReview()
        let verse = review.cards.first { $0.kind == .verse }!
        XCTAssertEqual(verse.verseRef, "Rom.8.28")
        XCTAssertEqual(verse.text, "")
        XCTAssertFalse(verse.editedByUser)
        // A verse with no OSIS keeps the human reference rather than nothing.
        var other = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = other.begin()
        other.apply(card("verse", page: 0, order: 0, reference: "Psalms 86:5"))
        XCTAssertEqual(other.cards.first?.verseRef, "Psalms 86:5")
        // A verse event carrying text never puts that text on the card.
        other.apply(card("verse", page: 0, order: 1, text: "For you, O Lord, are good", osis: "Ps.86.5"))
        XCTAssertEqual(other.cards.last?.text, "")
    }

    func testUnknownKindsAndDuplicateEventsAreDropped() {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(card("prayer", page: 0, order: 0, text: "Lord, help"))
        review.apply(card("key_point", page: 0, order: 1, text: "Point"))
        review.apply(card("key_point", page: 0, order: 1, text: "Point"))
        XCTAssertEqual(review.cards.count, 1)
    }

    func testSwitchingToVerseNeedsAPickedReference() throws {
        var review = readyReview()
        let point = review.cards[0]
        XCTAssertThrowsError(try review.setKind(point.id, to: .verse))
        try review.chooseVerse(point.id, osis: "John.3.16")
        let verse = review.card(point.id)!
        XCTAssertEqual(verse.kind, .verse)
        XCTAssertEqual(verse.verseRef, "John.3.16")
        XCTAssertTrue(verse.editedByUser)
        XCTAssertEqual(review.keptCards().first { $0.verseRef == "John.3.16" }?.body, "", "a kept verse stores only its reference")
        XCTAssertThrowsError(try review.chooseVerse(point.id, osis: "  "))
        // Switching back restores the words it had before.
        try review.setKind(point.id, to: .keyPoint)
        XCTAssertEqual(review.card(point.id)?.text, "God's purpose decides what is good.")
        XCTAssertNil(review.card(point.id)?.verseRef)
    }

    func testEditingMarksTheCardEditedButKeepingDoesNot() throws {
        var review = readyReview()
        let quote = review.cards[1]
        review.remove(quote.id)
        review.keep(quote.id)
        XCTAssertFalse(review.card(quote.id)!.editedByUser)
        try review.editText(quote.id, to: "He is not finished.")
        XCTAssertFalse(review.card(quote.id)!.editedByUser, "saving unchanged words is not an edit")
        try review.editText(quote.id, to: "  He is not finished with you.  ")
        XCTAssertEqual(review.card(quote.id)?.text, "He is not finished with you.")
        XCTAssertTrue(review.card(quote.id)!.editedByUser)
        XCTAssertThrowsError(try review.editText(review.cards[2].id, to: "Scripture typed by hand"), "verse words can't be typed")
    }

    func testQuoteAttributionCanBeChangedAndCleared() throws {
        var review = readyReview()
        let quote = review.cards[1]
        XCTAssertEqual(quote.attribution, "Rev. Smith")
        try review.editAttribution(quote.id, to: "Rev. Jones")
        XCTAssertEqual(review.card(quote.id)?.attribution, "Rev. Jones")
        try review.editAttribution(quote.id, to: "   ")
        XCTAssertEqual(review.card(quote.id)?.attribution, "", "cleared is stored as empty, not as 'use the preacher'")
        XCTAssertTrue(review.card(quote.id)!.editedByUser)
        XCTAssertEqual(review.keptCards()[1].attribution, "")
        XCTAssertThrowsError(try review.editAttribution(review.cards[0].id, to: "Someone"), "only quotes are attributed")
    }

    func testKeptCardsComeOutInOrderWithoutRemovedOnes() throws {
        var review = readyReview()
        review.remove(review.cards[0].id)
        let kept = review.keptCards()
        XCTAssertEqual(kept.map(\.kind), [.quote, .verse])
        XCTAssertEqual(kept[0].attribution, "Rev. Smith")
        XCTAssertNil(kept[1].attribution)
        review.remove(review.cards[1].id)
        review.remove(review.cards[2].id)
        XCTAssertFalse(review.canFinish, "a week needs at least one card")
    }

    func testAKeptCardWithNoWordsBlocksFinishing() throws {
        var review = readyReview()
        let verse = review.cards[2]
        try review.setKind(verse.id, to: .quote)
        XCTAssertEqual(review.blockingCardIndex, 2)
        XCTAssertFalse(review.canFinish)
        try review.editText(verse.id, to: "Words")
        XCTAssertNil(review.blockingCardIndex)
        XCTAssertTrue(review.canFinish)
    }

    func testFailedPagesAreRetriedAloneAndMappedBack() {
        var review = LordsDayReview(noteId: noteId, pageCount: 3)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(card("key_point", page: 0, order: 0, text: "One"))
        review.apply(.pageFailed(1))
        review.apply(.page(2, cardCount: 1))
        review.apply(card("key_point", page: 2, order: 0, text: "Three"))
        review.apply(.done(failedPages: [1]))
        XCTAssertEqual(review.phase, .ready)
        XCTAssertEqual(review.failedPages, [1])
        XCTAssertTrue(review.canRetry)
        for card in review.cards { review.keep(card.id) }
        XCTAssertFalse(review.canFinish, "an unread failed page blocks finishing until retried or explicitly skipped")
        XCTAssertEqual(review.unhandledUnreadPages, [1])
        review.skipUnreadPages()
        XCTAssertTrue(review.canFinish, "the cards that did arrive can be kept after explicitly skipping unread pages")
        // The retry sends only page 1; the server numbers it 0, and clears its skipped state.
        XCTAssertEqual(review.begin(), [1])
        review.apply(.page(0, cardCount: 1))
        review.apply(card("quote", page: 0, order: 0, text: "Two words here"))
        review.apply(.done(failedPages: []))
        XCTAssertEqual(review.cards.map(\.text), ["One", "Two words here", "Three"])
        XCTAssertEqual(review.failedPages, [])
        XCTAssertEqual(review.skippedPages, [])
        XCTAssertFalse(review.canRetry)
    }

    func testAStreamThatStopsEarlyIsInterruptedAndResumable() {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(card("key_point", page: 0, order: 0, text: "One"))
        review.interrupt()
        XCTAssertEqual(review.phase, .interrupted)
        XCTAssertTrue(review.canRetry)
        review.keep(review.cards[0].id)
        XCTAssertFalse(review.canFinish, "an unread page blocks finishing until retried or explicitly skipped")
        XCTAssertEqual(review.begin(), [1])
    }

    func testFinishBlockedWhenMidPageDropLeavesUnreadPageUntilSkippedOrCompleted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("unread-drop-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        // Two-card stream drops after the first card: page 0 is still unread.
        review.apply(.page(0, cardCount: 2))
        review.apply(card("key_point", page: 0, order: 0, text: "First card"))
        review.interrupt()

        review.keep("p0-0")
        XCTAssertEqual(review.unreadPages, [0])
        XCTAssertEqual(review.unhandledUnreadPages, [0])
        XCTAssertFalse(review.canFinish, "keeping the first card of a dropped page must not unlock finish")

        // Explicit skip unlocks finish and persists across save/load.
        review.skipUnreadPages()
        XCTAssertEqual(review.unhandledUnreadPages, [])
        XCTAssertTrue(review.canFinish)
        try review.save(root: root)
        let reopened = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(reopened.skippedPages, [0])
        XCTAssertTrue(reopened.canFinish)
    }

    func testReorderedRetryPreservesEditsWithoutDroppingOrDuplicatingCards() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("reorder-retry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 2))
        review.apply(card("key_point", page: 0, order: 0, text: "Card A"))
        review.interrupt()

        // Edit and keep Card A, then persist and reopen before retrying.
        let cardAId = try XCTUnwrap(review.cards.first?.id)
        try review.editText(cardAId, to: "Edited A")
        try review.setKind(cardAId, to: .quote)
        review.keep(cardAId)
        try review.save(root: root)
        review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))

        // Retry returns [B, A] in reversed order, so B has positional order 0 and A has order 1.
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(card("key_point", page: 0, order: 0, text: "Card B"))
        review.apply(card("key_point", page: 0, order: 1, text: "Card A"))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.readPages, [0])
        XCTAssertEqual(review.unreadPages, [])
        XCTAssertEqual(review.cards.count, 2, "neither dropped B nor duplicated A")
        XCTAssertEqual(review.cards.map(\.text), ["Card B", "Edited A"])
        let reconciledA = try XCTUnwrap(review.card(cardAId))
        XCTAssertEqual(reconciledA.text, "Edited A")
        XCTAssertEqual(reconciledA.kind, .quote)
        XCTAssertTrue(reconciledA.editedByUser)
        XCTAssertEqual(reconciledA.decision, .keep)
        let newB = try XCTUnwrap(review.cards.first { $0.id != cardAId })
        XCTAssertEqual(newB.text, "Card B")
        XCTAssertEqual(newB.decision, .keep)
        XCTAssertFalse(newB.editedByUser)
    }

    func testReorderedRetryPreservesEditedVerseCardWithoutDuplicating() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "verse", page: 0, order: 0, reference: "Romans 8:28", osis: "Rom.8.28")))
        review.interrupt()

        let verseId = try XCTUnwrap(review.cards.first?.id)
        try review.chooseVerse(verseId, osis: "Rom.8.29")
        review.keep(verseId)

        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(card("key_point", page: 0, order: 0, text: "God works all things together"))
        review.apply(.card(DraftCardPayload(kind: "verse", page: 0, order: 1, reference: "Romans 8:28", osis: "Rom.8.28")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.cards.count, 2)
        let keptVerse = try XCTUnwrap(review.card(verseId))
        XCTAssertEqual(keptVerse.verseRef, "Rom.8.29")
        XCTAssertTrue(keptVerse.kept)
        XCTAssertTrue(keptVerse.editedByUser)
    }

    func testDropBetweenPageHeaderAndLastCardReplaysWithoutLosingEditsOrDuplicating() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        XCTAssertEqual(review.begin(), [0, 1])
        // Page 0 completes fully.
        review.apply(.page(0, cardCount: 1))
        review.apply(card("key_point", page: 0, order: 0, text: "Page zero"))
        XCTAssertEqual(review.readPages, [0])
        // Page 1 header announces 2 cards, but the stream drops after only the first card.
        review.apply(.page(1, cardCount: 2))
        review.apply(card("quote", page: 1, order: 0, text: "Original words", attribution: "Rev. Smith"))
        review.interrupt()

        XCTAssertEqual(review.readPages, [0], "page 1 is not read until all its cards arrive")
        XCTAssertEqual(review.unreadPages, [1])
        XCTAssertTrue(review.canRetry)

        // User edits and keeps the card that already arrived on page 1.
        try review.editText("p1-0", to: "Edited words")
        review.keep("p1-0")

        // Retry sends only page 1 (numbered 0 in the retry request).
        XCTAssertEqual(review.begin(), [1])
        review.apply(.page(0, cardCount: 2))
        review.apply(card("quote", page: 0, order: 0, text: "Original words", attribution: "Rev. Smith"))
        review.apply(card("key_point", page: 0, order: 1, text: "Second card from page 1"))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.readPages, [0, 1])
        XCTAssertEqual(review.unreadPages, [])
        XCTAssertFalse(review.canRetry)
        XCTAssertEqual(review.cards.map(\.id), ["p0-0", "p1-0", "p1-1"])
        XCTAssertEqual(review.card("p1-0")?.text, "Edited words", "edit on partial page survived retry")
        XCTAssertEqual(review.card("p1-0")?.editedByUser, true)
        XCTAssertEqual(review.card("p1-0")?.decision, .keep)
        XCTAssertEqual(review.card("p1-1")?.text, "Second card from page 1")
        XCTAssertEqual(review.card("p1-1")?.decision, .keep)
    }

    func testDropAfterPageHeaderWithNoCardCountReplaysPage() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: nil))
        review.apply(card("key_point", page: 0, order: 0, text: "First"))
        review.interrupt()
        XCTAssertEqual(review.unreadPages, [0], "without cardCount, a page is not read until done arrives")
        XCTAssertTrue(review.canRetry)

        try review.editText("p0-0", to: "Edited")
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: nil))
        review.apply(card("key_point", page: 0, order: 0, text: "First"))
        review.apply(card("key_point", page: 0, order: 1, text: "Second"))
        review.apply(.done(failedPages: []))
        XCTAssertEqual(review.readPages, [0])
        XCTAssertEqual(review.cards.map(\.text), ["Edited", "Second"])
    }

    // TKL-1228: cards stream before their page event. If the page then fails, the server cached
    // nothing for that draft, so its cards must not pin the page to a replay that can't happen.
    func testAPageThatFailsAfterStreamingCardsDropsThemAndRetriesFresh() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Kept page.", sourceKey: "gen-a:0")))
        review.apply(.page(0, cardCount: 1, generationId: "gen-a"))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 1, order: 0, text: "Streamed.", sourceKey: "gen-b:0")))
        review.apply(.card(DraftCardPayload(kind: "quote", page: 1, order: 1, text: "Also streamed here.", sourceKey: "gen-b:1")))
        review.apply(.pageFailed(1))
        review.apply(.done(failedPages: [1]))
        XCTAssertEqual(review.cards.map(\.text), ["Kept page."], "a failed page's streamed cards are dropped")
        XCTAssertEqual(review.failedPages, [1])
        XCTAssertFalse(review.hasPartialCards(on: 1))
        XCTAssertNil(review.generationId(forPage: 1))
        XCTAssertEqual(review.begin(), [1])
        XCTAssertEqual(review.replayOnlyRequestIndices(for: [1]), [], "the retry drafts the page afresh")
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Fresh.", sourceKey: "gen-c:0")))
        review.apply(.page(0, cardCount: 1, generationId: "gen-c"))
        review.apply(.done(failedPages: []))
        XCTAssertEqual(review.readPages, [0, 1])
        XCTAssertEqual(review.cards.map(\.text), ["Kept page.", "Fresh."])
    }

    func testAFailedPageKeepsAStreamedCardThePersonEdited() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "One.", sourceKey: "gen-b:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Two.", sourceKey: "gen-b:1")))
        try review.editText(review.cards[0].id, to: "Mine now.")
        review.apply(.pageFailed(0))
        XCTAssertEqual(review.cards.map(\.text), ["Mine now."])
    }

    func testAPageThatFailsAfterItsPageEventKeepsItsCards() {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 2, generationId: "gen-a"))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "One.", sourceKey: "gen-a:0")))
        review.apply(.pageFailed(0))
        XCTAssertEqual(review.cards.map(\.text), ["One."], "the server cached that page: a retry replays it")
    }

    func testReplayWithServerSourceKeysEndsWithExactOriginalCardsAfterEditAndDrop() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("server-replay-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        // Stream drops after card 1 of 2 (with server-assigned sourceKey).
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-abc:0")))
        review.interrupt()

        // User edits text, switches kind, keeps card 1, saves and reopens.
        let firstId = try XCTUnwrap(review.cards.first?.id)
        try review.editText(firstId, to: "Pray continually in every circumstance.")
        try review.setKind(firstId, to: .quote)
        review.keep(firstId)
        try review.save(root: root)
        review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))

        // Retry replays the exact generated page (same sourceKeys, even if wording/order differed).
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-abc:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Rejoice always.", sourceKey: "gen-abc:1")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.readPages, [0])
        XCTAssertEqual(review.unreadPages, [])
        XCTAssertEqual(review.cards.count, 2, "page ends with exactly its original two cards")
        XCTAssertEqual(review.cards.map(\.text), ["Pray continually in every circumstance.", "Rejoice always."])
        XCTAssertEqual(review.card(firstId)?.kind, .quote)
        XCTAssertEqual(review.card(firstId)?.decision, .keep)
        XCTAssertEqual(review.card(firstId)?.editedByUser, true)
        XCTAssertEqual(review.cards[1].decision, .keep)
        XCTAssertEqual(review.cards[1].editedByUser, false)
    }

    func testLegacyReviewWithoutSourceKeyPreservesEditedCardWithoutDuplicatingOnRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-review-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // A review.json saved by an earlier build (before sourceKey existed):
        // card 1 arrived, the user edited its wording and kind and kept it, and the stream dropped before card 2.
        let legacyJSON = """
        {
          "noteId": "\(noteId.uuidString)",
          "pageCount": 1,
          "phase": "interrupted",
          "cards": [
            {
              "id": "p0-0",
              "page": 0,
              "order": 0,
              "kind": "quote",
              "words": "Pray continually in every circumstance.",
              "attribution": "Rev. Smith",
              "decision": "keep",
              "editedByUser": true
            }
          ],
          "readPages": [],
          "failedPages": [],
          "requestPages": [0]
        }
        """
        let file = LordsDayReview.url(noteId: noteId, root: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(legacyJSON.utf8).write(to: file)

        var review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(review.cards.count, 1)
        XCTAssertNil(review.cards[0].sourceKey, "legacy cards must not synthesize a sourceKey from edited text")

        // Retry replays the original generated page (with server sourceKeys).
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-legacy:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Rejoice always.", sourceKey: "gen-legacy:1")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.readPages, [0])
        XCTAssertEqual(review.cards.count, 2, "legacy edited card must not be duplicated on retry")
        XCTAssertEqual(review.cards.map(\.text), ["Pray continually in every circumstance.", "Rejoice always."])
        XCTAssertEqual(review.card("p0-0")?.kind, .quote)
        XCTAssertEqual(review.card("p0-0")?.attribution, "Rev. Smith")
        XCTAssertEqual(review.card("p0-0")?.decision, .keep)
        XCTAssertEqual(review.card("p0-0")?.editedByUser, true)
        XCTAssertEqual(review.card("p0-0")?.sourceKey, "gen-legacy:0", "matched legacy card backfills server sourceKey")
        XCTAssertEqual(review.cards[1].decision, .keep)
    }

    func testLegacyReviewWithUneditedCardDoesNotDuplicateEvenWhenReorderedOnRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-unedited-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyJSON = """
        {
          "noteId": "\(noteId.uuidString)",
          "pageCount": 1,
          "phase": "interrupted",
          "cards": [
            {
              "id": "p0-0",
              "page": 0,
              "order": 0,
              "kind": "key_point",
              "words": "Pray without ceasing.",
              "decision": "keep",
              "editedByUser": false
            }
          ],
          "readPages": [],
          "failedPages": [],
          "requestPages": [0]
        }
        """
        let file = LordsDayReview.url(noteId: noteId, root: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(legacyJSON.utf8).write(to: file)

        var review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Rejoice always.", sourceKey: "gen-2:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Pray without ceasing.", sourceKey: "gen-2:1")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.cards.count, 2)
        XCTAssertEqual(review.cards.map(\.text), ["Rejoice always.", "Pray without ceasing."])
        XCTAssertEqual(review.card("p0-0")?.decision, .keep)
        XCTAssertEqual(review.card("p0-0")?.sourceKey, "gen-2:1")
    }

    func testContentDerivedSourceKeyFromPriorBuildUpgradesToServerSourceKeyWithoutDuplicating() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("content-key-upgrade-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // A review.json saved by build 54f9adc (which stored content-derived sourceKey before server sourceKey existed).
        let priorBuildJSON = """
        {
          "noteId": "\(noteId.uuidString)",
          "pageCount": 1,
          "phase": "interrupted",
          "cards": [
            {
              "id": "p0-0",
              "page": 0,
              "order": 0,
              "kind": "quote",
              "words": "My edited words",
              "decision": "keep",
              "editedByUser": true,
              "sourceKey": "key_point:pray without ceasing"
            }
          ],
          "readPages": [],
          "failedPages": [],
          "requestPages": [0]
        }
        """
        let file = LordsDayReview.url(noteId: noteId, root: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(priorBuildJSON.utf8).write(to: file)

        var review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-srv:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Rejoice always.", sourceKey: "gen-srv:1")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.cards.count, 2)
        XCTAssertEqual(review.cards.map(\.text), ["My edited words", "Rejoice always."])
        XCTAssertEqual(review.card("p0-0")?.sourceKey, "gen-srv:0")
    }

    func testMultiPageRetryRemappedToRequestPageZeroMatchesServerSourceKey() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        XCTAssertEqual(review.begin(), [0, 1])
        review.apply(.page(0, cardCount: 1))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Page zero point.", sourceKey: "gen-p0:0")))
        // Page 1 drops after its first card.
        review.apply(.page(1, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 1, order: 0, text: "Pray without ceasing.", sourceKey: "gen-p1:0")))
        review.interrupt()

        // User edits and keeps page 1's first card.
        try review.editText("p1-0", to: "Pray always in Christ.")
        review.keep("p1-0")

        // Retry sends only page 1; the server replays the cached page numbered as request page 0 with the same sourceKeys.
        XCTAssertEqual(review.begin(), [1])
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-p1:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Give thanks in all circumstances.", sourceKey: "gen-p1:1")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.readPages, [0, 1])
        XCTAssertEqual(review.unreadPages, [])
        XCTAssertEqual(review.cards.count, 3)
        XCTAssertEqual(review.cards.map(\.text), ["Page zero point.", "Pray always in Christ.", "Give thanks in all circumstances."])
        XCTAssertEqual(review.card("p1-0")?.decision, .keep)
        XCTAssertEqual(review.card("p1-0")?.editedByUser, true)
    }

    func testPartialUnreadPageMarksReplayOnlyAndSurfacesReplayUnavailableWithoutDuplicating() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("replay-unavailable-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        XCTAssertEqual(review.begin(), [0, 1])
        // Page 0 drops after card 1; page 1 received no cards yet.
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-0:0")))
        review.interrupt()

        try review.editText("p0-0", to: "Pray continually.")
        review.keep("p0-0")
        try review.save(root: root)
        review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))

        // Delayed retry: page 0 is replay-only (with expected gen-0); page 1 can still generate fresh.
        let sent = review.begin()
        XCTAssertEqual(sent, [0, 1])
        XCTAssertEqual(review.replayOnlyRequestIndices(for: sent), [0])
        XCTAssertEqual(review.expectedGenerationIds(for: sent), [0: "gen-0"])

        // Server says page 0's original draft is gone, while page 1 drafts cleanly.
        review.apply(.pageReplayUnavailable(0))
        review.apply(.page(1, cardCount: 1))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 1, order: 0, text: "Give thanks.", sourceKey: "gen-1:0")))
        review.apply(.done(failedPages: [0]))

        XCTAssertEqual(review.readPages, [1])
        XCTAssertEqual(review.replayUnavailablePages, [0])
        XCTAssertEqual(review.failedPages, [0])
        XCTAssertFalse(review.canRetry, "no retryable unread pages remain once only replay-unavailable pages are left")
        XCTAssertFalse(review.canFinish, "missing original page must be explicitly acknowledged before finishing")
        XCTAssertEqual(review.cards.count, 2, "zero duplicate cards appended")
        XCTAssertEqual(review.cards.map(\.text), ["Pray continually.", "Give thanks."])
        XCTAssertEqual(review.card("p0-0")?.editedByUser, true)

        // Persists replayUnavailablePages across save/load.
        try review.save(root: root)
        var reopened = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(reopened.replayUnavailablePages, [0])
        XCTAssertFalse(reopened.canRetry)
        XCTAssertFalse(reopened.canFinish)

        // User chooses to keep what's here.
        reopened.skipUnreadPages()
        XCTAssertTrue(reopened.canFinish)
        XCTAssertEqual(reopened.keptCards().map(\.body), ["Pray continually.", "Give thanks."])
    }

    func testLegacyReviewWithoutSourceKeyMarksReplayOnlyAndNeverDuplicatesWhenReplayUnavailable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-unavail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyJSON = """
        {
          "noteId": "\(noteId.uuidString)",
          "pageCount": 1,
          "phase": "interrupted",
          "cards": [
            {
              "id": "p0-0",
              "page": 0,
              "order": 0,
              "kind": "quote",
              "words": "Pray continually.",
              "decision": "keep",
              "editedByUser": true
            }
          ],
          "readPages": [],
          "failedPages": [],
          "requestPages": [0]
        }
        """
        let file = LordsDayReview.url(noteId: noteId, root: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(legacyJSON.utf8).write(to: file)

        var review = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        let sent = review.begin()
        XCTAssertEqual(sent, [0])
        XCTAssertEqual(review.replayOnlyRequestIndices(for: sent), [0])
        XCTAssertEqual(review.expectedGenerationIds(for: sent), [:])

        review.apply(.pageReplayUnavailable(0))
        review.apply(.done(failedPages: [0]))

        XCTAssertEqual(review.cards.count, 1)
        XCTAssertEqual(review.card("p0-0")?.text, "Pray continually.")
        XCTAssertEqual(review.replayUnavailablePages, [0])
        XCTAssertFalse(review.canRetry)
        XCTAssertFalse(review.canFinish)
        review.skipUnreadPages()
        XCTAssertTrue(review.canFinish)
    }

    func testMismatchedServerGenerationOnRetryIsRejectedWithoutDuplicatingEditedCard() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray without ceasing.", sourceKey: "gen-A:0")))
        review.interrupt()

        try review.editText("p0-0", to: "Pray continually.")
        review.keep("p0-0")

        // Even if a server returns a fresh generation (gen-B) instead of replaying gen-A, the client rejects it.
        XCTAssertEqual(review.begin(), [0])
        review.apply(.page(0, cardCount: 2))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Pray always.", sourceKey: "gen-B:0")))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 1, text: "Rejoice always.", sourceKey: "gen-B:1")))
        review.apply(.done(failedPages: []))

        XCTAssertEqual(review.cards.count, 1, "mismatched generation must never append duplicate cards")
        XCTAssertEqual(review.card("p0-0")?.text, "Pray continually.")
        XCTAssertEqual(review.readPages, [])
        XCTAssertEqual(review.replayUnavailablePages, [0])
        XCTAssertEqual(review.failedPages, [0])
        XCTAssertFalse(review.canRetry)
        XCTAssertFalse(review.canFinish)
    }

    func testEditsSurviveARetry() throws {
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(card("key_point", page: 0, order: 0, text: "One"))
        review.interrupt()
        try review.editText(review.cards[0].id, to: "Mine")
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(card("key_point", page: 0, order: 0, text: "Two"))
        review.apply(.done(failedPages: []))
        XCTAssertEqual(review.cards.map(\.text), ["Mine", "Two"])
    }

    func testPersistsAndADraftingReviewReopensInterrupted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(try LordsDayReview.load(noteId: noteId, root: root))
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(card("quote", page: 0, order: 0, text: "Saved words", attribution: "Rev. Smith"))
        review.keep("p0-0")
        try review.save(root: root)
        let reopened = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(reopened.cards, review.cards)
        XCTAssertEqual(reopened.card("p0-0")?.decision, .keep)
        XCTAssertEqual(reopened.phase, .interrupted, "a run the app didn't finish can't still be drafting after a relaunch")
        try LordsDayReview.delete(noteId: noteId, root: root)
        XCTAssertNil(try LordsDayReview.load(noteId: noteId, root: root))
    }

    func testReplaceMarksCardRedraftedClearsEditedAndPersists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("redraft-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var review = readyReview()
        let id = review.cards[0].id
        try review.editText(id, to: "User edit first")
        XCTAssertTrue(review.card(id)!.editedByUser)
        XCTAssertFalse(review.card(id)!.redrafted)

        try review.replace(id, with: DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Freshly drafted point."))
        let replaced = try XCTUnwrap(review.card(id))
        XCTAssertEqual(replaced.id, id)
        XCTAssertEqual(replaced.text, "Freshly drafted point.")
        XCTAssertTrue(replaced.redrafted)
        XCTAssertFalse(replaced.editedByUser, "redrafting is the model's work, not a user edit")

        try review.save(root: root)
        let reopened = try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root))
        XCTAssertEqual(reopened.card(id)?.redrafted, true)
        XCTAssertEqual(reopened.card(id)?.editedByUser, false)

        try review.editText(id, to: "Refined after redraft")
        XCTAssertEqual(review.card(id)?.editedByUser, true)
    }

    /// TKL-1148: the model's thought headings show while drafting, like batch import (TKL-1098),
    /// but never reach the saved review or a replay request.
    func testThoughtIsTransientAndNeverSavedOrReplayed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("thought-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        review.apply(.thought(0, "Ignored before drafting"))
        XCTAssertNil(review.latestThought)

        _ = review.begin()
        review.apply(.started(pages: 2))
        XCTAssertNil(review.latestThought)
        review.apply(.thought(0, "  Reading the\nheading "))
        XCTAssertEqual(review.latestThought, "Reading the heading")
        review.apply(.thought(0, "   "))
        XCTAssertEqual(review.latestThought, "Reading the heading", "a blank thought never blanks the line")
        review.apply(.thought(5, "Not a page in this request"))
        XCTAssertEqual(review.latestThought, "Reading the heading")
        review.apply(.page(0, cardCount: 1, extractedText: "notes", generationId: "gen-1"))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "A point.", sourceKey: "gen-1:0")))
        review.apply(.thought(1, "Checking the verse references"))
        XCTAssertEqual(review.latestThought, "Checking the verse references")

        // Mid-draft save: nothing of the thought is written, and a reload has none.
        try review.save(root: root)
        let saved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [])
        let savedText = try FileManager.default.subpathsOfDirectory(atPath: root.path)
            .map { root.appendingPathComponent($0) }
            .filter { !$0.hasDirectoryPath }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .joined()
        XCTAssertFalse(saved.isEmpty)
        XCTAssertFalse(savedText.contains("verse references"))
        XCTAssertFalse(savedText.contains("Reading the heading"))
        let encoded = String(decoding: try JSONEncoder().encode(review), as: UTF8.self)
        XCTAssertFalse(encoded.contains("verse references"))
        XCTAssertNil(try XCTUnwrap(LordsDayReview.load(noteId: noteId, root: root)).latestThought)

        // The stream drops: the line clears, and the replay request carries no thought.
        review.interrupt()
        XCTAssertNil(review.latestThought)
        let pages = review.begin()
        let request = LordsDayCardsRequest(
            pages: pages.map { _ in Data([0xFF, 0xD8]) }, typedText: nil, passage: nil, title: nil, preacher: nil,
            replayOnlyPages: review.replayOnlyRequestIndices(for: pages),
            expectedGenerationIds: review.expectedGenerationIds(for: pages)
        )
        let body = String(decoding: try request.body(), as: UTF8.self)
        XCTAssertFalse(body.contains("verse references"))
        XCTAssertFalse(body.contains("Reading the heading"))

        // Drafting ends: the line clears.
        review.apply(.thought(0, "Finding the main points"))
        XCTAssertEqual(review.latestThought, "Finding the main points")
        review.apply(.done(failedPages: []))
        XCTAssertNil(review.latestThought)
        review.apply(.thought(0, "Too late"))
        XCTAssertNil(review.latestThought)
    }
}

@MainActor final class LordsDayKeepTests: XCTestCase {
    func testKeepingReplacesTheNotesCardsInOrder() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: Date(timeIntervalSince1970: 1_700_000_000))
        try store.save(note)
        try store.appendCard(to: note, kind: .keyPoint, body: "old")
        try store.keepCards([
            KeptCard(kind: .quote, body: "Words", verseRef: nil, attribution: "", editedByUser: true),
            KeptCard(kind: .verse, body: "", verseRef: "Rom.8.28", attribution: nil, editedByUser: false),
        ], for: note)
        let cards = try store.cards(for: note)
        XCTAssertEqual(cards.map(\.kind), [.quote, .verse])
        XCTAssertEqual(cards.map(\.position), [0, 1])
        XCTAssertEqual(cards.map(\.editedByUser), [true, false])
        XCTAssertEqual(cards[0].attribution, "")
        XCTAssertEqual(cards[1].verseRef, "Rom.8.28")
        XCTAssertThrowsError(try store.keepCards([KeptCard(kind: .verse, body: "typed scripture", verseRef: "Rom.8.28", attribution: nil, editedByUser: true)], for: note))
        XCTAssertEqual(try store.cards(for: note).count, 2, "a rejected keep changes nothing")
    }

    func testAClearedAttributionDoesNotFallBackToThePreacher() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let note = LordsDayNote(serviceDate: date, passageRef: "Romans 8:28-30", preacher: "Rev. Smith")
        try store.save(note)
        try store.keepCards([
            KeptCard(kind: .quote, body: "Cleared", verseRef: nil, attribution: "", editedByUser: true),
            KeptCard(kind: .quote, body: "Unset", verseRef: nil, attribution: nil, editedByUser: false),
            KeptCard(kind: .quote, body: "Named", verseRef: nil, attribution: "Rev. Jones", editedByUser: true),
        ], for: note)
        let feed = LordsDayFeed(note: note, cards: try store.cards(for: note), today: date)
        XCTAssertEqual(feed.cards.map(\.attributionLine), [nil, "Rev. Smith", "Rev. Jones"])
    }

    func testPendingReviewIsReachableForNoteDatedEightDaysAgo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pending-old-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 25))!
        let eightDaysAgo = calendar.date(byAdding: .day, value: -8, to: today)!

        let oldNote = LordsDayNote(serviceDate: eightDaysAgo, passageRef: "Psalm 98", extractedText: "Sing a new song")
        try store.save(oldNote)
        var review = LordsDayReview(noteId: oldNote.id, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Sing to the Lord.")))
        review.apply(.done(failedPages: []))
        try review.save(root: root)

        // Outside the current week window, yet still reachable by its saved note id.
        XCTAssertNil(try store.currentWeek(on: today, calendar: calendar))
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [oldNote.id])
        XCTAssertEqual(try store.note(id: oldNote.id)?.id, oldNote.id)

        // While it is an active in-progress capture, it is not a pending review.
        try CaptureDraft.setActive(oldNote.id, root: root)
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [])
        try CaptureDraft.setActive(nil, root: root)

        // After finishing, it leaves pending reviews.
        review.keep("p0-0")
        try store.keepCards(review.keptCards(), for: oldNote)
        try LordsDayReview.delete(noteId: oldNote.id, root: root)
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [])
    }

    func testNewerZeroCardPendingReviewDoesNotHideOlderPendingReview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pending-multi-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 25))!
        let eightDaysAgo = calendar.date(byAdding: .day, value: -8, to: today)!

        let older = LordsDayNote(serviceDate: eightDaysAgo, passageRef: "Psalm 98", extractedText: "Sing a new song", updatedAt: eightDaysAgo)
        try store.save(older)
        var olderReview = LordsDayReview(noteId: older.id, pageCount: 1)
        _ = olderReview.begin()
        olderReview.apply(.page(0, cardCount: 1))
        olderReview.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Sing to the Lord.")))
        olderReview.apply(.done(failedPages: []))
        try olderReview.save(root: root)

        let newer = LordsDayNote(serviceDate: today, passageRef: "Romans 8", extractedText: "Blank notes", updatedAt: today)
        try store.save(newer)
        var newerReview = LordsDayReview(noteId: newer.id, pageCount: 1)
        _ = newerReview.begin()
        newerReview.apply(.page(0, cardCount: 0))
        newerReview.apply(.done(failedPages: []))
        try newerReview.save(root: root)
        XCTAssertFalse(newerReview.canFinish)

        let pending = try store.pendingReviewNotes(root: root)
        XCTAssertEqual(pending.map(\.id), [newer.id, older.id], "both newer zero-card and older pending reviews remain listed")
        XCTAssertEqual(try store.note(id: older.id)?.id, older.id)
        XCTAssertEqual(try LordsDayReview.load(noteId: older.id, root: root)?.cards.count, 1)
    }
    // TKL-1103: a review that drafted nothing could never be finished, so it stayed "Draft · Review".
    func testZeroCardReviewIsDiscardedAndLeavesPendingReviews() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discard-empty-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))

        let note = LordsDayNote(serviceDate: Date())
        try store.save(note)
        try CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        var review = LordsDayReview(noteId: note.id, pageCount: 1)
        XCTAssertFalse(review.hasNothingToKeep, "a review not yet read is not empty")
        _ = review.begin()
        XCTAssertFalse(review.hasNothingToKeep, "nothing to discard while the notes are being read")
        review.apply(.page(0, cardCount: 0))
        review.apply(.done(failedPages: []))
        try review.save(root: root)
        XCTAssertFalse(review.canFinish)
        XCTAssertTrue(review.hasNothingToKeep)
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [note.id])

        try store.discardPendingReview(note, root: root)

        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [])
        XCTAssertFalse(LordsDayReview.exists(noteId: note.id, root: root))
        XCTAssertEqual(CaptureDraft.savedPageCount(noteId: note.id, root: root), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(note.id.uuidString).path))
        XCTAssertNil(try store.note(id: note.id), "a note with no cards goes with its review")
    }

    // TKL-1085 pass 4: "no cards found" offers Retake and Type instead; the page stays saved.
    func testReopeningAnEmptyReviewResumesItsCaptureWithThePhotosKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("reopen-empty-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))

        let note = LordsDayNote(serviceDate: Date(), passageRef: "Romans 8")
        try store.save(note)
        try CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        var review = LordsDayReview(noteId: note.id, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 0))
        review.apply(.done(failedPages: []))
        try review.save(root: root)
        XCTAssertTrue(review.hasNothingToKeep)

        try store.reopenCapture(note, root: root)

        XCTAssertEqual(try CaptureDraft.activeNoteId(root: root), note.id, "the capture resumes this note")
        XCTAssertFalse(LordsDayReview.exists(noteId: note.id, root: root), "Done drafts it afresh")
        XCTAssertEqual(CaptureDraft.savedPageCount(noteId: note.id, root: root), 1, "the page stays saved")
        XCTAssertEqual(try store.note(id: note.id)?.passageRef, "Romans 8")
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [], "it is the capture in progress, not a review")

        // Done on the capture: it is a pending review again, not yet drafted.
        try CaptureDraft.setActive(nil, root: root)
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [note.id])
    }

    func testReopeningAReviewWithCardsToKeepIsRefused() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("reopen-kept-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))

        let note = LordsDayNote(serviceDate: Date())
        try store.save(note)
        try CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        var review = LordsDayReview(noteId: note.id, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "A card worth keeping.")))
        review.apply(.done(failedPages: []))
        try review.save(root: root)

        XCTAssertThrowsError(try store.reopenCapture(note, root: root))
        XCTAssertTrue(LordsDayReview.exists(noteId: note.id, root: root), "drafted cards are never thrown away by a retake")
        XCTAssertNil(try CaptureDraft.activeNoteId(root: root))
    }

    func testDiscardingAReviewKeepsANoteThatAlreadyHasCards() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discard-kept-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))

        let note = LordsDayNote(serviceDate: Date(), passageRef: "Romans 8")
        try store.save(note)
        try store.keepCards([KeptCard(kind: .keyPoint, body: "Kept already", verseRef: nil, attribution: nil, editedByUser: false)], for: note)
        try CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        var review = LordsDayReview(noteId: note.id, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 1))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Removed by the reader.")))
        review.apply(.done(failedPages: []))
        review.remove("p0-0")
        try review.save(root: root)
        XCTAssertTrue(review.hasNothingToKeep, "every card removed leaves nothing to keep")
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [note.id])

        try store.discardPendingReview(note, root: root)

        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [])
        XCTAssertEqual(try store.note(id: note.id)?.id, note.id)
        XCTAssertEqual(try store.cards(for: note).map(\.body), ["Kept already"])
    }

    // TKL-1103 review round 1: a signed-in device must not tombstone a note account-wide just because
    // its own copy has no cards yet; another device may already have kept and synced cards for it.
    func testSyncedDiscardStaysLocalSoAnotherDevicesKeptCardsSurvive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discard-synced-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let store = LordsDayStore(context: context, syncSubject: "sub-a")

        let note = LordsDayNote(serviceDate: Date(), extractedText: "Some words the reader saw")
        try store.save(note)
        try CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        var review = LordsDayReview(noteId: note.id, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 0))
        review.apply(.done(failedPages: []))
        try review.save(root: root)
        let outboxBefore = try context.fetch(FetchDescriptor<SyncOutboxEntry>()).count

        try store.discardPendingReview(note, root: root)

        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [], "the discarded review leaves this device's pending list")
        XCTAssertFalse(LordsDayReview.exists(noteId: note.id, root: root))
        XCTAssertEqual(CaptureDraft.savedPageCount(noteId: note.id, root: root), 0)
        let outbox = try context.fetch(FetchDescriptor<SyncOutboxEntry>())
        XCTAssertEqual(outbox.count, outboxBefore, "discard writes nothing to sync")
        XCTAssertTrue(outbox.allSatisfy { $0.deletedAt == nil }, "no tombstone goes to the account")
        XCTAssertNil(try store.note(id: note.id)?.deletedAt, "the synced note itself is left alone")

        // Device B's kept card arrives on the next pull: the sermon shows in the reel.
        try store.appendCard(to: note, kind: .keyPoint, body: "Kept on the other phone.")
        let reel = try LordsDayReel(store: store)
        XCTAssertEqual(reel.sermons.map(\.id), [note.id])
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [])
    }

    func testANewReadingOfADiscardedNoteIsPendingAgain() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discard-again-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container), syncSubject: "sub-a")
        let note = LordsDayNote(serviceDate: Date())
        try store.save(note)
        try CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        try store.discardPendingReview(note, root: root)
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [])

        var review = LordsDayReview(noteId: note.id, pageCount: 1)
        _ = review.begin()
        try review.save(root: root)
        XCTAssertEqual(try store.pendingReviewNotes(root: root).map(\.id), [note.id])
    }

    func testRetryUsesSavedGenerationWhenStreamDropsAfterPageHeader() throws {
        var review = LordsDayReview(noteId: UUID(), pageCount: 2)
        XCTAssertEqual(review.begin(), [0, 1])
        let header = try XCTUnwrap(LordsDayCardsEvent.parse(line: """
        {"type":"page","page":1,"cardCount":2,"generationId":"original-page"}
        """))
        review.apply(header)
        review.interrupt()

        let saved = try JSONEncoder().encode(review)
        var reopened = try JSONDecoder().decode(LordsDayReview.self, from: saved)
        XCTAssertEqual(reopened.readPages, [])
        XCTAssertTrue(reopened.cards.isEmpty)
        let pages = reopened.begin()
        XCTAssertEqual(reopened.replayOnlyRequestIndices(for: pages), [1])
        XCTAssertEqual(reopened.expectedGenerationIds(for: pages), [1: "original-page"])

        reopened.apply(.page(1, cardCount: 1, generationId: "different-page"))
        reopened.apply(.card(DraftCardPayload(
            kind: "key_point", page: 1, order: 0, text: "New words.", sourceKey: "different-page:0"
        )))
        XCTAssertTrue(reopened.cards.isEmpty)
        XCTAssertEqual(reopened.replayUnavailablePages, [1])
    }

}
