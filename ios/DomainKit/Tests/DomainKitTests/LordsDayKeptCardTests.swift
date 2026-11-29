// TKL-1114: a kept sermon's cards can be edited, redrafted and removed (with
// Undo) from the reel. Edits save through LordsDayStore and sync on the card's
// existing upsert path; a remove is the existing tombstone, and Undo inserts a
// copy. Redraft works from the kept note alone (the review's in-memory page
// transcription is gone after keep): it sends the typed notes when the note has
// them, else the sermon's own kept cards.
import Foundation
import SwiftData
import Testing
@testable import DomainKit

private func stamp(_ seconds: TimeInterval) -> Date {
    SyncTimestamp.truncate(Date(timeIntervalSince1970: 1_795_200_000 + seconds))
}

@MainActor
private func makeContext() throws -> ModelContext {
    let container = try ModelContainer(
        for: progressSchema,
        configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)]
    )
    return ModelContext(container)
}

@MainActor
@Suite("Lord's Day kept cards: edit, redraft, remove")
struct LordsDayKeptCardTests {
    private let subject = "22222222-2222-4222-8222-222222222222"

    /// A kept sermon: a key point, a quote and a verse.
    private func keptSermon(_ store: LordsDayStore, typed: String? = nil) throws -> (LordsDayNote, [NoteCard]) {
        let note = LordsDayNote(serviceDate: stamp(0), passageRef: "Rom.8.28", sermonTitle: "All Things", preacher: "Rev. Smith",
                                extractedText: typed, createdAt: stamp(0), updatedAt: stamp(0))
        try store.save(note)
        try store.keepCards([
            KeptCard(kind: .keyPoint, body: "God's purpose decides what good means.", verseRef: nil, attribution: nil, editedByUser: false),
            KeptCard(kind: .quote, body: "Not all things ARE good.", verseRef: nil, attribution: "Rev. Smith", editedByUser: false),
            KeptCard(kind: .verse, body: "", verseRef: "Rom.8.28", attribution: nil, editedByUser: false),
        ], for: note)
        return (note, try store.cards(for: note))
    }

    private func outbox(_ ctx: ModelContext) throws -> [SyncOutboxEntry] {
        try ctx.fetch(FetchDescriptor<SyncOutboxEntry>())
    }

    // MARK: Edit

    @Test("editing a kept quote changes its words and who said it, marks it edited and queues one card upsert")
    func editQuote() throws {
        let ctx = try makeContext()
        var now = stamp(10)
        let store = LordsDayStore(context: ctx, syncSubject: subject, now: { now })
        let (note, cards) = try keptSermon(store)
        let before = try outbox(ctx).count
        now = stamp(20)
        let quote = cards[1]
        try store.editCard(quote, to: KeptCard(kind: .quote, body: "Not all things are good.", verseRef: nil,
                                               attribution: "Martin Luther", editedByUser: true))
        let after = try store.cards(for: note)
        #expect(after.map(\.id) == cards.map(\.id))
        #expect(after[1].body == "Not all things are good.")
        #expect(after[1].attribution == "Martin Luther")
        #expect(after[1].editedByUser)
        #expect(after[1].updatedAt == stamp(20))
        let added = try outbox(ctx).dropFirst(before)
        #expect(added.count == 1)
        #expect(added.first?.table == SyncTable.noteCards)
        #expect(added.first?.rowId == quote.id.uuidString.lowercased())
        #expect(added.first?.deletedAt == nil)
    }

    @Test("editing a key point into a verse keeps only the reference; a bad verse changes nothing")
    func editToVerse() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, now: { stamp(10) })
        let (note, cards) = try keptSermon(store)
        #expect(throws: LordsDayError.invalidVerse) {
            try store.editCard(cards[0], to: KeptCard(kind: .verse, body: "", verseRef: " ", attribution: nil, editedByUser: true))
        }
        #expect(try store.cards(for: note)[0].kind == .keyPoint)
        #expect(try store.cards(for: note)[0].body == "God's purpose decides what good means.")

        try store.editCard(cards[0], to: KeptCard(kind: .verse, body: "ignored", verseRef: "Rom.8.30", attribution: "dropped", editedByUser: true))
        let card = try store.cards(for: note)[0]
        #expect(card.kind == .verse)
        #expect(card.body == "")
        #expect(card.verseRef == "Rom.8.30")
        #expect(card.attribution == nil)
    }

    @Test("an edit on one device reaches the other through sync")
    func editSyncs() async throws {
        let server = FakeCardServer()
        let ctx1 = try makeContext(), ctx2 = try makeContext()
        var now = stamp(1)
        let store1 = LordsDayStore(context: ctx1, syncSubject: subject, now: { now })
        let store2 = LordsDayStore(context: ctx2, syncSubject: subject, now: { now })
        let engine1 = SyncEngine(context: ctx1, transport: server, tables: LordsDaySyncAdapters.all(), subject: subject)
        let engine2 = SyncEngine(context: ctx2, transport: server, tables: LordsDaySyncAdapters.all(), subject: subject)
        let (note, cards) = try keptSermon(store1)
        try await engine1.sync()
        try await engine2.sync()

        now = stamp(30)
        try store1.editCard(cards[0], to: KeptCard(kind: .keyPoint, body: "Edited after keep.", verseRef: nil, attribution: nil, editedByUser: true))
        try await engine1.sync()
        try await engine2.sync()
        let on2 = try store2.cards(for: try #require(try store2.note(id: note.id)))
        #expect(on2.map(\.id) == cards.map(\.id))
        #expect(on2[0].body == "Edited after keep.")
        #expect(on2[0].editedByUser)
    }

    // MARK: Remove and Undo

    @Test("Remove tombstones the card; Undo inserts a copy in the same place, and both sync")
    func removeAndUndo() async throws {
        let server = FakeCardServer()
        let ctx1 = try makeContext(), ctx2 = try makeContext()
        var now = stamp(1)
        let store1 = LordsDayStore(context: ctx1, syncSubject: subject, now: { now })
        let store2 = LordsDayStore(context: ctx2, syncSubject: subject, now: { now })
        let engine1 = SyncEngine(context: ctx1, transport: server, tables: LordsDaySyncAdapters.all(), subject: subject)
        let engine2 = SyncEngine(context: ctx2, transport: server, tables: LordsDaySyncAdapters.all(), subject: subject)
        let (note, cards) = try keptSermon(store1)
        try await engine1.sync()
        try await engine2.sync()

        now = stamp(10)
        try store1.removeCard(cards[1])
        #expect(try store1.cards(for: note).map(\.id) == [cards[0].id, cards[2].id])
        try await engine1.sync()
        try await engine2.sync()
        #expect(try store2.cards(for: try #require(try store2.note(id: note.id))).count == 2)

        now = stamp(20)
        let restored = try store1.restoreCard(cards[1])
        #expect(restored.id != cards[1].id)
        let live = try store1.cards(for: note)
        #expect(live.map(\.id) == [cards[0].id, restored.id, cards[2].id])
        #expect(restored.kind == .quote)
        #expect(restored.body == "Not all things ARE good.")
        #expect(restored.attribution == "Rev. Smith")
        try await engine1.sync()
        try await engine2.sync()
        let on2 = try store2.cards(for: try #require(try store2.note(id: note.id)))
        #expect(on2.map(\.body) == live.map(\.body))
    }

    @Test("Undo of a card that is still live changes nothing")
    func undoLiveCard() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, now: { stamp(10) })
        let (note, cards) = try keptSermon(store)
        #expect(throws: LordsDayError.cardNotRemoved) { try store.restoreCard(cards[0]) }
        #expect(try store.cards(for: note).count == 3)
    }

    @Test("looks up a live card by id, and not one that was removed")
    func cardById() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, now: { stamp(10) })
        let (_, cards) = try keptSermon(store)
        #expect(try store.card(id: cards[2].id)?.verseRef == "Rom.8.28")
        try store.removeCard(cards[2])
        #expect(try store.card(id: cards[2].id) == nil)
    }

    // MARK: Redraft

    @Test("redraft of a kept card needs no page transcription: it sends the sermon's own kept cards")
    func redraftFromKeptCards() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, now: { stamp(10) })
        let (note, cards) = try keptSermon(store)
        let request = try #require(LordsDayRedraftRequest.keptCard(cards[0], of: note, among: cards))
        #expect(request.kind == .keyPoint)
        #expect(request.extractedText == "God's purpose decides what good means.\nNot all things ARE good.\nRom.8.28")
        #expect(request.avoid == ["God's purpose decides what good means.", "Not all things ARE good.", "Rom.8.28"])
        #expect(request.passage == "Rom.8.28")
        #expect(request.title == "All Things")
        #expect(request.preacher == "Rev. Smith")
        let json = try #require(try JSONSerialization.jsonObject(with: request.body()) as? [String: Any])
        #expect(json["extractedText"] as? String == request.extractedText)
        #expect(json["kind"] as? String == "key_point")
    }

    @Test("redraft of a typed note's card sends the typed notes")
    func redraftFromTypedNotes() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, now: { stamp(10) })
        let (note, cards) = try keptSermon(store, typed: "  The golden chain has no weak link.  ")
        let request = try #require(LordsDayRedraftRequest.keptCard(cards[1], of: note, among: cards))
        #expect(request.extractedText == "The golden chain has no weak link.")
        #expect(request.kind == .quote)
    }

    @Test("a redrafted card replaces the kept one in place, unedited, and syncs as an upsert")
    func applyRedraft() throws {
        let ctx = try makeContext()
        var now = stamp(10)
        let store = LordsDayStore(context: ctx, syncSubject: subject, now: { now })
        let (note, cards) = try keptSermon(store)
        try store.editCard(cards[0], to: KeptCard(kind: .keyPoint, body: "Mine.", verseRef: nil, attribution: nil, editedByUser: true))
        now = stamp(20)
        let replacement = try KeptCard(redraft: DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "  A fresh point.  "))
        try store.editCard(cards[0], to: replacement)
        let card = try store.cards(for: note)[0]
        #expect(card.id == cards[0].id)
        #expect(card.body == "A fresh point.")
        #expect(!card.editedByUser)
        #expect(try outbox(ctx).last?.rowId == cards[0].id.uuidString.lowercased())
    }

    @Test("a redraft reply is read the way the review reads it")
    func keptCardFromRedraft() throws {
        let verse = try KeptCard(redraft: DraftCardPayload(kind: "verse", page: 0, order: 0, text: "x", reference: "Romans 8:30", osis: "Rom.8.30"))
        #expect(verse == KeptCard(kind: .verse, body: "", verseRef: "Rom.8.30", attribution: nil, editedByUser: false))
        let quote = try KeptCard(redraft: DraftCardPayload(kind: "quote", page: 0, order: 0, text: "Said.", attribution: "Rev. Smith"))
        #expect(quote.attribution == "Rev. Smith")
        #expect(throws: LordsDayReviewError.verseNeedsReference) {
            try KeptCard(redraft: DraftCardPayload(kind: "verse", page: 0, order: 0))
        }
        #expect(throws: LordsDayReviewError.versesHaveNoWords) {
            try KeptCard(redraft: DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "  "))
        }
        #expect(throws: LordsDayReviewError.noSuchCard) {
            try KeptCard(redraft: DraftCardPayload(kind: "poem", page: 0, order: 0, text: "x"))
        }
    }

    // MARK: The reel stays on its page

    @Test("an edit keeps the reel on the same page; removing the last page's card clamps to the new end")
    func reelStaysSane() throws {
        let ctx = try makeContext()
        var now = stamp(10)
        let store = LordsDayStore(context: ctx, now: { now })
        let (note, cards) = try keptSermon(store)
        let old = try LordsDayReel(store: store, today: stamp(0))
        let onVerse = ReelPosition(sermon: 0, page: 3)

        now = stamp(20)
        try store.editCard(cards[1], to: KeptCard(kind: .keyPoint, body: "Now a point.", verseRef: nil, attribution: nil, editedByUser: true))
        let edited = try LordsDayReel(store: store, today: stamp(0))
        #expect(edited.reanchor(ReelPosition(sermon: 0, page: 2), from: old) == ReelPosition(sermon: 0, page: 2))
        #expect(edited.sermons[0].card(atPage: 2)?.body == "Now a point.")

        now = stamp(30)
        try store.removeCard(cards[2])
        let removed = try LordsDayReel(store: store, today: stamp(0))
        #expect(removed.sermons[0].pageCount == 3)
        #expect(removed.reanchor(onVerse, from: edited) == ReelPosition(sermon: 0, page: 2))
        var memory = LordsDayStackMemory()
        memory.remember(page: 3, for: note.id)
        #expect(memory.page(for: removed.sermons[0]) == 2)
    }

    @Test("removing the last card drops the sermon from the reel")
    func lastCardDropsSermon() throws {
        let ctx = try makeContext()
        var now = stamp(10)
        let store = LordsDayStore(context: ctx, now: { now })
        let (note, cards) = try keptSermon(store)
        now = stamp(20)
        try store.removeCard(cards[0])
        try store.removeCard(cards[1])
        #expect(LordsDayStore.removingDropsSermon(remaining: try store.cards(for: note).count))
        #expect(!LordsDayStore.removingDropsSermon(remaining: 2))
        try store.removeNote(note, captureRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        #expect(try LordsDayReel(store: store, today: stamp(0)).sermons.isEmpty)
    }
}

/// A minimal shared server: last write wins per row, every device sees every row.
private final class FakeCardServer: SyncTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [String: [String: SyncRecord]] = [:]
    private var seq: Int64 = 0
    private var stream: [SyncRecord] = []

    func push(_ changes: [SyncChange]) async throws -> Set<UUID> {
        lock.withLock {
            for change in changes {
                let rowId = change.rowId.lowercased()
                if let previous = rows[change.table]?[rowId], previous.updatedAt >= change.updatedAt { continue }
                seq += 1
                let noteId = (change.noteId ?? (change.table == SyncTable.lordsDayNotes ? rowId : nil))?.lowercased()
                let record = SyncRecord(table: change.table, id: rowId, childId: nil, noteId: noteId, payload: change.payload,
                                        updatedAt: change.updatedAt, deletedAt: change.deletedAt, changeId: seq)
                rows[change.table, default: [:]][rowId] = record
                stream.append(record)
            }
            return Set(changes.map(\.id))
        }
    }

    func pull(table: String, after cursor: SyncCursor?, limit: Int) async throws -> [SyncRecord] {
        lock.withLock {
            let afterId = cursor?.changeId ?? 0
            let live = stream.filter { $0.table == table && $0.changeId > afterId && rows[table]?[$0.id]?.changeId == $0.changeId }
            return Array(live.sorted { $0.changeId < $1.changeId }.prefix(limit))
        }
    }
}
