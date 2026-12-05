import Foundation
import SwiftData
import Testing
@testable import DomainKit

// The sermon journal, pass 2 (TKL-1058): stream `journal` / `done.journal` decoding,
// note storage & sync of `topics` and `fairCopy`, Topic lens, Fair copy parsing,
// and Insights (Memories, Wrapped, Recurring themes, Scripture coverage, Cross-references, Series).

@MainActor struct LordsDayJournalPass2Tests {
    private static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private var calendar: Calendar { Self.calendar }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 10))!
    }

    // MARK: 1. Stream events & review persistence

    @Test func cardsEventDecodesPageJournalAndDoneJournal() throws {
        let pageLine = ##"{"type":"journal","page":0,"journal":{"topics":[17,5,8,99,0,5],"fairCopy":"# Smyrna\n- Be faithful\n> Crown of life"}}"##
        let parsed = try LordsDayCardsEvent.parse(line: pageLine)
        #expect(parsed == .journal(0, PageJournal(topics: [17, 5, 8], fairCopy: "# Smyrna\n- Be faithful\n> Crown of life")))

        let doneLine = ##"{"type":"done","cards":[],"rejected":0,"failedPages":[],"costUsd":0.01,"journal":{"topics":[{"chapter":17,"title":"Of the Perseverance of the Saints"},{"chapter":5,"title":"Of Providence"}],"keyPoints":["Christ walks among his lampstands."],"references":[{"reference":"Revelation 2:10","osis":"Rev.2.10"}],"fairCopy":"# Smyrna\n- Be faithful"}}"##
        let doneParsed = try LordsDayCardsEvent.parse(line: doneLine)
        let expectedDone = DoneJournal(
            topics: [
                .init(chapter: 17, title: "Of the Perseverance of the Saints"),
                .init(chapter: 5, title: "Of Providence"),
            ],
            keyPoints: ["Christ walks among his lampstands."],
            references: [.init(reference: "Revelation 2:10", osis: "Rev.2.10")],
            fairCopy: "# Smyrna\n- Be faithful"
        )
        #expect(doneParsed == .done(failedPages: [], journal: expectedDone))

        // Older done event without journal still parses cleanly with journal == nil.
        let legacyDone = try LordsDayCardsEvent.parse(line: #"{"type":"done","cards":[],"rejected":0,"failedPages":[1],"costUsd":0.01}"#)
        #expect(legacyDone == .done(failedPages: [1], journal: nil))
    }

    @Test func reviewMergesPageJournalsInPageOrderAndSurvivesSaveReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tkl1058-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteId = UUID()
        var review = LordsDayReview(noteId: noteId, pageCount: 2)
        _ = review.begin()
        review.apply(.started(pages: 2))
        // Page 1 arrives before page 0; merged order must follow page order.
        review.apply(.page(1, cardCount: 0, extractedText: "Page two notes"))
        review.apply(.journal(1, PageJournal(topics: [8, 5], fairCopy: "# Part 2\n- Crown of life")))
        review.apply(.page(0, cardCount: 0, extractedText: "Page one notes"))
        review.apply(.journal(0, PageJournal(topics: [17, 5], fairCopy: "# Part 1\n- Do not fear")))
        review.apply(.done(failedPages: []))

        #expect(review.journalTopics == [17, 5, 8])
        #expect(review.journalFairCopy == "# Part 1\n- Do not fear" + SermonNotes.pageJoiner + "# Part 2\n- Crown of life")

        try review.save(root: root)
        let loaded = try #require(try LordsDayReview.load(noteId: noteId, root: root))
        #expect(loaded.journalTopics == [17, 5, 8])
        #expect(loaded.journalFairCopy == review.journalFairCopy)
    }

    @Test func reviewFallsBackToDoneJournalWhenNoPageJournalEventsArrived() {
        var review = LordsDayReview(noteId: UUID(), pageCount: 1)
        _ = review.begin()
        review.apply(.started(pages: 1))
        review.apply(.page(0, cardCount: 0, extractedText: "Typed notes"))
        review.apply(.done(
            failedPages: [],
            journal: DoneJournal(
                topics: [.init(chapter: 11, title: "Of Justification")],
                keyPoints: [],
                references: [],
                fairCopy: "- Justified by faith"
            )
        ))
        #expect(review.journalTopics == [11])
        #expect(review.journalFairCopy == "- Justified by faith")
    }

    @Test func batchImportPreservesPageJournalIntoMaterializedReview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tkl1058-batch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let draft = try BatchImportDraft(root: root)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        _ = try draft.addPage(jpeg, takenAt: day(2026, 11, 22))
        var reader = BatchChunkReader(chunk: 0..<1)
        reader.apply(.started(pages: 1))
        reader.apply(.page(0, cardCount: 1, extractedText: "Smyrna notes", generationId: "g1"))
        reader.apply(.journal(0, PageJournal(topics: [17, 5], fairCopy: "# Smyrna\n- Endure")))
        reader.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Endure in Christ.", sourceKey: "g1:0")))
        reader.apply(.done(failedPages: []))
        try draft.record(reader)
        let grouping = try draft.proposeGroups()
        let group = try #require(grouping.groups.first)
        let made = try draft.materialize(group, now: day(2026, 11, 22), calendar: calendar)
        let materialized = try #require(try LordsDayReview.load(noteId: made.noteId, root: root))
        #expect(materialized.journalTopics == [17, 5])
        #expect(materialized.journalFairCopy == "# Smyrna\n- Endure")
    }

    // MARK: 2. Store persistence, sync, and legacy notes

    @Test func keepCardsPersistsTopicsAndFairCopyAndSyncsBothWays() throws {
        let config = ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)
        let ctxA = ModelContext(try ModelContainer(for: progressSchema, configurations: [config]))
        let ctxB = ModelContext(try ModelContainer(for: progressSchema, configurations: [config]))

        let storeA = LordsDayStore(context: ctxA, syncSubject: "user-journal-pass2")
        let note = LordsDayNote(serviceDate: day(2026, 11, 22), passageRef: "Revelation 2:8-11", sermonTitle: "To the Church at Smyrna")
        try storeA.save(note)
        try storeA.keepCards(
            [KeptCard(kind: .keyPoint, body: "Christ walks among his lampstands.", verseRef: nil, attribution: nil, editedByUser: false)],
            for: note,
            transcript: "Do not fear.",
            topics: [17, 5, 8],
            fairCopy: "# Smyrna\n- Do not fear."
        )

        #expect(note.topics == [17, 5, 8])
        #expect(note.fairCopy == "# Smyrna\n- Do not fear.")

        // Round-trip through the sync payload + adapter into a clean store.
        let encoded = try LordsDayNoteSyncPayload.encode(note)
        let noteAdapter = try #require(LordsDaySyncAdapters.all().first { $0.table == SyncTable.lordsDayNotes })
        let noteRecord = SyncRecord(
            table: SyncTable.lordsDayNotes,
            id: note.id.uuidString.lowercased(),
            childId: nil,
            noteId: note.id.uuidString.lowercased(),
            payload: encoded,
            updatedAt: note.updatedAt,
            deletedAt: nil,
            changeId: 1
        )
        try noteAdapter.apply(noteRecord, in: ctxB)
        let storeB = LordsDayStore(context: ctxB)
        let pulledNote = try #require(try storeB.note(id: note.id))
        #expect(pulledNote.topics == [17, 5, 8])
        #expect(pulledNote.fairCopy == "# Smyrna\n- Do not fear.")
        try storeB.keepCards(
            [KeptCard(kind: .keyPoint, body: "Christ walks among his lampstands.", verseRef: nil, attribution: nil, editedByUser: false)],
            for: pulledNote
        )
        let pulledJournal = try LordsDayJournal(store: storeB, calendar: calendar)
        let pulled = try #require(pulledJournal.entries.first)
        #expect(pulled.topics == [17, 5, 8])
        #expect(pulled.fairCopy == "# Smyrna\n- Do not fear.")
    }

    @Test func legacyPayloadWithoutTopicsOrFairCopyDecodesAsUnavailable() throws {
        let config = ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)
        let ctx = ModelContext(try ModelContainer(for: progressSchema, configurations: [config]))
        let legacyJSON = #"{"service_date":"2025-03-02T15:00:00.000Z","passage_ref":"Romans 8:28","sermon_title":"The Golden Chain","extracted_text":"Old notes","created_at":"2025-03-02T15:00:00.000Z"}"#
        let noteId = UUID()
        let record = SyncRecord(
            table: SyncTable.lordsDayNotes,
            id: noteId.uuidString.lowercased(),
            childId: nil,
            noteId: noteId.uuidString.lowercased(),
            payload: Data(legacyJSON.utf8),
            updatedAt: day(2025, 3, 2),
            deletedAt: nil,
            changeId: 1
        )
        let noteAdapter = try #require(LordsDaySyncAdapters.all().first { $0.table == SyncTable.lordsDayNotes })
        try noteAdapter.apply(record, in: ctx)
        let store = LordsDayStore(context: ctx)
        let note = try #require(try store.note(id: noteId))
        #expect(note.topics.isEmpty)
        #expect(note.fairCopy == nil)
    }

    @Test func appSyncTransportRetriesNoteWithoutPass2FieldsAgainstOlderServer() async throws {
        final class CaptureHTTP: @unchecked Sendable {
            var bodies: [[String: Any]] = []
            var responses: [String] = []
            func fetch(_ req: URLRequest) async throws -> (Data, URLResponse) {
                let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:]
                bodies.append(json)
                let body = responses.removeFirst()
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), resp)
            }
        }
        let http = CaptureHTTP()
        let noteId = UUID().uuidString.lowercased()
        let cardId = UUID().uuidString.lowercased()
        let opNote = UUID()
        let opCard = UUID()
        // First push: older server rejects note for unknown `topics`/`fair_copy` and card for missing parent.
        // Second push: fallback strips `topics` and `fair_copy` and succeeds for both.
        http.responses = [
            #"{"data":{"pushSync":[{"id":"\#(opNote.uuidString.lowercased())","status":"REJECTED","reason":"INVALID_INPUT"},{"id":"\#(opCard.uuidString.lowercased())","status":"REJECTED","reason":"UNAUTHORIZED"}]}}"#,
            #"{"data":{"pushSync":[{"id":"\#(opNote.uuidString.lowercased())","status":"ACCEPTED","reason":null},{"id":"\#(opCard.uuidString.lowercased())","status":"ACCEPTED","reason":null}]}}"#,
        ]
        let transport = AppSyncTransport(
            endpoint: URL(string: "https://sync.example.com/graphql")!,
            tokenProvider: { _ in "tok" },
            fetch: { try await http.fetch($0) }
        )
        let acked = try await transport.push([
            SyncChange(
                id: opNote, table: SyncTable.lordsDayNotes, rowId: noteId, noteId: noteId,
                payload: Data(##"{"service_date":"2026-11-22T05:00:00.000Z","topics":"17,5","fair_copy":"# Smyrna","created_at":"2026-11-22T10:00:00.000Z"}"##.utf8),
                updatedAt: day(2026, 11, 22)
            ),
            SyncChange(
                id: opCard, table: SyncTable.noteCards, rowId: cardId, noteId: noteId,
                payload: Data(#"{"kind":"key_point","body":"Endure","position":0,"edited_by_user":false,"created_at":"2026-11-22T10:00:00.000Z"}"#.utf8),
                updatedAt: day(2026, 11, 22)
            ),
        ])
        #expect(acked == [opNote, opCard])
        #expect(http.bodies.count == 2)
        let retryChanges = try #require((http.bodies[1]["variables"] as? [String: Any])?["changes"] as? [[String: Any]])
        #expect(retryChanges.count == 2)
        let retryPayload = try #require(retryChanges[0]["payload"] as? String)
        #expect(!retryPayload.contains("topics"))
        #expect(!retryPayload.contains("fair_copy"))
    }

    // MARK: 3. WCF Chapters & Topic Lens

    @Test func wcfChaptersCoverAll33HeadsWithRomanAndShortTitles() {
        #expect(WCFChapter.all.count == 33)
        #expect(WCFChapter.chapter(1)?.roman == "I")
        #expect(WCFChapter.chapter(1)?.title == "Of the Holy Scripture")
        #expect(WCFChapter.chapter(1)?.shortTitle == "Holy Scripture")
        #expect(WCFChapter.chapter(11)?.roman == "XI")
        #expect(WCFChapter.chapter(11)?.shortTitle == "Justification")
        #expect(WCFChapter.chapter(17)?.roman == "XVII")
        #expect(WCFChapter.chapter(33)?.roman == "XXXIII")
        #expect(WCFChapter.chapter(11)?.libraryEntryId == "WCoF-11-1")
        #expect(WCFChapter.chapter(0) == nil)
        #expect(WCFChapter.chapter(34) == nil)
    }

    @Test func topicFilterCombinesWithTimeAndScriptureAndIgnoresItsOwnLens() {
        let rom = BIBLE_BOOKS.firstIndex { $0.osis == "Rom" }!
        let entries = [
            JournalEntry(id: UUID(), serviceDate: day(2024, 5, 5), passage: "Romans 3:21-26", title: "Justified by Faith", preacher: nil,
                         transcript: nil, cards: [JournalCard(kind: .keyPoint, body: "Righteousness apart from the law.")],
                         topics: [11, 14], fairCopy: "# Romans 3\n- Justified freely", calendar: calendar),
            JournalEntry(id: UUID(), serviceDate: day(2024, 6, 2), passage: "Romans 8:28-30", title: "The Golden Chain", preacher: nil,
                         transcript: nil, cards: [JournalCard(kind: .keyPoint, body: "God works all things for good.")],
                         topics: [5, 17], fairCopy: nil, calendar: calendar),
            JournalEntry(id: UUID(), serviceDate: day(2025, 3, 2), passage: "Galatians 2:15-21", title: "Not by Works", preacher: nil,
                         transcript: nil, cards: [JournalCard(kind: .keyPoint, body: "A person is justified by faith.")],
                         topics: [11], fairCopy: nil, calendar: calendar),
        ]
        let journal = LordsDayJournal(entries: entries)
        let combined = JournalFilter(year: 2024, book: rom, topic: 11)
        #expect(combined.topicLabel == "XI · Justification")
        #expect(journal.search("", filter: combined).map(\.entry.title) == ["Justified by Faith"])
        // Topic lens ignores its own filter so all topics in 2024 Romans still show counts.
        #expect(journal.search("", filter: combined, ignoring: .topic).count == 2)
        // Search also matches topic titles and fair copy text.
        #expect(journal.search("justification").count == 2)
        #expect(journal.search("freely").map(\.entry.title) == ["Justified by Faith"])

        let rows = journal.topicRows(hits: journal.search(""), sort: .count)
        #expect(rows.count == 33)
        #expect(rows[0].chapter == 11)
        #expect(rows[0].count == 2)
        #expect(rows[0].yearlyCounts == [1, 1]) // 2024, 2025

        let inOrder = journal.topicRows(hits: journal.search(""), sort: .wcf)
        #expect(inOrder.map(\.chapter) == Array(1...33))
    }

    // MARK: 4. Fair copy parser

    @Test func fairCopyParsesHeadingsBulletsQuotesParagraphsAndPageBreaks() {
        let raw = """
        > I see Christ wrestling there.
        # The Smyrna Church Tested (Rev 2:10)
        - Do not fear: Christ walks among his lampstands (Rev 1:20).
        Faithfulness unto death entails going to Christ by faith.
        \u{000C}
        > Be faithful unto death, and I will give you the crown of life.
        """
        let blocks = FairCopyParser.parse(raw)
        #expect(blocks == [
            .quote("I see Christ wrestling there."),
            .heading("The Smyrna Church Tested (Rev 2:10)"),
            .bullet("Do not fear: Christ walks among his lampstands (Rev 1:20)."),
            .paragraph("Faithfulness unto death entails going to Christ by faith."),
            .pageBreak,
            .quote("Be faithful unto death, and I will give you the crown of life."),
        ])
    }

    // MARK: 5. Insights (Memories, Wrapped, Themes, Coverage, Cross-references, Series)

    @Test func insightsComputeMemoriesWrappedThemesCoverageArcsAndSeries() throws {
        let end = day(2026, 11, 22)
        let entries = JournalFixture.synthetic(count: 500, endingOn: end, calendar: calendar)
        let journal = LordsDayJournal(entries: entries)
        let start = Date()

        // Synthetic corpus carries real Smyrna topics + fairCopy, and 2024 Romans + Justification.
        let smyrna = try #require(journal.entries.first)
        #expect(smyrna.passage == "Revelation 2:8-11")
        #expect(smyrna.topics == [17, 5, 8])
        #expect(smyrna.fairCopy != nil)

        let rom = BIBLE_BOOKS.firstIndex { $0.osis == "Rom" }!
        let combinedHits = journal.search("", filter: JournalFilter(year: 2024, book: rom, topic: 11))
        #expect(!combinedHits.isEmpty)

        // Memories
        let memories = journal.memories(on: end, calendar: calendar)
        #expect(!memories.yearsPast.isEmpty)
        #expect(memories.yearsPast.allSatisfy { $0.yearsAgo >= 1 })
        #expect(!memories.cameBack.isEmpty)
        #expect(memories.cameBack.allSatisfy { $0.yearSpan >= 2 })

        // Wrapped
        let allHits = journal.search("")
        let wrapped = try #require(journal.wrapped(in: allHits, selectedYear: nil, calendar: calendar))
        #expect(wrapped.isReady)
        #expect(wrapped.sermonCount >= 8)
        #expect(wrapped.bookCount > 0)
        #expect(wrapped.longestRun >= 1)
        #expect(wrapped.topTopic != nil)
        #expect(wrapped.bookFillFractions.count == 66)

        // Wrapped under 8 sermons is not ready
        let tinyJournal = LordsDayJournal(entries: Array(entries.prefix(3)))
        let tinyWrapped = try #require(tinyJournal.wrapped(in: tinyJournal.search(""), selectedYear: nil, calendar: calendar))
        #expect(!tinyWrapped.isReady)
        #expect(tinyWrapped.sermonCount == 3)

        // Recurring themes
        let themes = journal.recurringThemes(in: allHits)
        #expect(themes.topTopics.count == 8)
        #expect(themes.topTexts.count == 6)
        #expect(themes.maxTopicCell >= 1)

        // Scripture coverage
        let coverage = journal.scriptureCoverage(in: allHits)
        #expect(coverage.preachedChapters > 50)
        #expect(coverage.books.count == 66)
        #expect(coverage.preachedBooks > 15)

        // Cross-references & Series
        let arcs = journal.crossReferences(in: allHits)
        #expect(arcs.referenceCount > 0)
        #expect(!arcs.arcs.isEmpty)

        let series = journal.series(in: allHits)
        #expect(!series.isEmpty)
        #expect(series.allSatisfy { $0.count >= 3 })

        #expect(Date().timeIntervalSince(start) < 0.5)
    }
}
