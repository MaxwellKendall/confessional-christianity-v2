// TKL-1167: the first-Sunday onboarding's sample sermon. A sample note lives only on
// this phone (never in the sync outbox, never in a guest merge), is labelled as a
// sample wherever a sermon shows, stays out of Today, goes when the first real
// sermon is kept, and the How it works checklist is derived from the store.
import Foundation
import SwiftData
import Testing
@testable import DomainKit

@MainActor
private func makeContext() throws -> ModelContext {
    let container = try ModelContainer(
        for: progressSchema,
        configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)]
    )
    return ModelContext(container)
}

private let subject = "22222222-2222-4222-8222-222222222222"
private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()
/// Sunday 2026-11-22, noon UTC.
private let sunday = Date(timeIntervalSince1970: 1_795_348_800)
private let tuesday = sunday.addingTimeInterval(2 * 86_400)

private func tempRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("first-sunday-\(UUID().uuidString)", isDirectory: true)
}

private let keptCards = [
    KeptCard(kind: .keyPoint, body: "True union with Christ is a matter of the heart.", verseRef: nil, attribution: nil, editedByUser: false),
    KeptCard(kind: .verse, body: "", verseRef: "Rev.2.10", attribution: nil, editedByUser: false),
]

@MainActor
private func outbox(_ ctx: ModelContext) throws -> [SyncOutboxEntry] {
    try ctx.fetch(FetchDescriptor<SyncOutboxEntry>())
}

@Suite("Lord's Day first Sunday (TKL-1167)")
@MainActor
struct LordsDayFirstSundayTests {
    @Test("reminders read the journal without the sample, so a kept sample is not a kept sermon (TKL-1176)")
    func journalWithoutSample() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday, sermonTitle: "To the Church at Smyrna", isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        let onlySample = try LordsDayJournal(store: store, calendar: utc)
        #expect(onlySample.entries.count == 1)
        #expect(onlySample.withoutSample.isEmpty)

        let real = LordsDayNote(serviceDate: sunday.addingTimeInterval(-7 * 86_400), sermonTitle: "Real")
        let both = LordsDayJournal(entries: [
            JournalEntry(id: sample.id, serviceDate: sunday, passage: nil, title: nil, preacher: nil, transcript: nil, cards: [], isSample: true, calendar: utc),
            JournalEntry(id: real.id, serviceDate: real.serviceDate, passage: nil, title: "Real", preacher: nil, transcript: nil, cards: [], calendar: utc),
        ])
        #expect(both.withoutSample.entries.map(\.id) == [real.id])
    }

    @Test("a sample note and its cards never reach the sync outbox")
    func sampleNeverSyncs() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, syncSubject: subject)
        let sample = LordsDayNote(serviceDate: sunday, sermonTitle: "To the Church at Smyrna", isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        let card = try #require(try store.cards(for: sample).first)
        try store.editBody(of: card, body: "Edited.")
        try store.removeCard(card)
        try store.removeNote(sample, captureRoot: tempRoot())
        #expect(try outbox(ctx).isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<SyncRowMeta>()).isEmpty)
    }

    @Test("a real note still syncs beside a sample")
    func realNoteStillSyncs() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx, syncSubject: subject)
        try store.save(LordsDayNote(serviceDate: sunday, isSample: true))
        let real = LordsDayNote(serviceDate: sunday, sermonTitle: "Real")
        try store.save(real)
        try store.keepCards(keptCards, for: real)
        let rows = try outbox(ctx)
        #expect(rows.contains { $0.table == SyncTable.lordsDayNotes && $0.rowId == real.id.uuidString.lowercased() })
        #expect(rows.filter { $0.table == SyncTable.noteCards }.count == 2)
    }

    @Test("a guest merge leaves the sample behind")
    func guestMergeSkipsSample() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        #expect(try GuestDataMerge.summary(in: ctx).noteCount == 0)
        #expect(try GuestDataMerge.enqueueGuestData(for: subject, in: ctx) == 0)
        #expect(try outbox(ctx).isEmpty)
    }

    @Test("keeping the first real sermon removes the sample, its cards and its photos")
    func realKeepRemovesSample() throws {
        let ctx = try makeContext()
        let root = tempRoot()
        let store = LordsDayStore(context: ctx, syncSubject: subject)
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        let draft = try CaptureDraft(noteId: sample.id, root: root)
        try draft.addPage(Data([0xFF, 0xD8, 0xFF]))
        #expect(CaptureDraft.savedPageCount(noteId: sample.id, root: root) == 1)

        let real = LordsDayNote(serviceDate: sunday, sermonTitle: "Real")
        try store.save(real)
        try store.keepCards(keptCards, for: real, captureRoot: root)

        #expect(try store.note(id: sample.id) == nil)
        #expect(try ctx.fetch(FetchDescriptor<LordsDayNote>()).map(\.id) == [real.id])
        #expect(try ctx.fetch(FetchDescriptor<NoteCard>()).allSatisfy { $0.noteId == real.id })
        #expect(CaptureDraft.savedPageCount(noteId: sample.id, root: root) == 0)
        // Removing it was local: no tombstone for the sample went out.
        #expect(try !outbox(ctx).contains { $0.noteId == sample.id.uuidString.lowercased() })
    }

    @Test("keeping the sample again keeps the sample")
    func sampleKeepKeepsSample() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        try store.keepCards(Array(keptCards.prefix(1)), for: sample)
        #expect(try store.cards(for: sample).count == 1)
    }

    @Test("the sample is labelled in the reel and the journal, and stays out of Today")
    func sampleLabelled() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday, sermonTitle: "To the Church at Smyrna", isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)

        let reel = try LordsDayReel(store: store, today: tuesday, calendar: utc)
        #expect(reel.sermons.map(\.isSample) == [true])
        #expect(reel.withoutSamples.sermons.isEmpty)
        #expect(reel.sample?.id == sample.id)

        let journal = try LordsDayJournal(store: store, calendar: utc)
        #expect(journal.entries.map(\.isSample) == [true])

        #expect(store.todaySermon(on: tuesday, calendar: utc).day == nil)
        // Sunday's capture is still due: the sample isn't Sunday's notes.
        #expect(store.todaySermon(on: sunday, calendar: utc).sundayCaptureDue)
    }

    @Test("a real sermon isn't labelled")
    func realNotLabelled() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let real = LordsDayNote(serviceDate: sunday, sermonTitle: "Real")
        try store.save(real)
        try store.keepCards(keptCards, for: real)
        let reel = try LordsDayReel(store: store, today: tuesday, calendar: utc)
        #expect(reel.sermons.map(\.isSample) == [false])
        #expect(reel.withoutSamples.sermons.count == 1)
        #expect(reel.sample == nil)
        #expect(try LordsDayJournal(store: store, calendar: utc).entries.map(\.isSample) == [false])
    }

    // MARK: the How it works checklist

    @Test("nothing yet: no step done, the first is next")
    func checklistEmpty() throws {
        let store = LordsDayStore(context: try makeContext())
        let progress = try FirstSundayProgress(store: store, root: tempRoot())
        #expect(progress.steps == [false, false, false])
        #expect(progress.doneCount == 0)
        #expect(progress.current == 0)
    }

    @Test("a note captured but not yet drafted doesn't tick anything")
    func checklistCapturedOnly() throws {
        let root = tempRoot()
        let store = LordsDayStore(context: try makeContext())
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try CaptureDraft(noteId: sample.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        #expect(try FirstSundayProgress(store: store, root: root).doneCount == 0)
    }

    @Test("drafted cards waiting for review tick the first step")
    func checklistDrafted() throws {
        let root = tempRoot()
        let store = LordsDayStore(context: try makeContext())
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        var review = LordsDayReview(noteId: sample.id, pageCount: 1)
        _ = review.begin()
        review.apply(.started(pages: 1))
        review.apply(.page(0, cardCount: 1))
        review.apply(.card(DraftCardPayload(kind: "key_point", page: 0, order: 0, text: "Union with Christ is of the heart.")))
        try review.save(root: root)

        let progress = try FirstSundayProgress(store: store, root: root)
        #expect(progress.steps == [true, false, false])
        #expect(progress.doneCount == 1)
        #expect(progress.current == 1)
    }

    @Test("a kept sermon, sample or real, ticks every step")
    func checklistKept() throws {
        for isSample in [true, false] {
            let store = LordsDayStore(context: try makeContext())
            let note = LordsDayNote(serviceDate: sunday, isSample: isSample)
            try store.save(note)
            try store.keepCards(keptCards, for: note)
            let progress = try FirstSundayProgress(store: store, root: tempRoot())
            #expect(progress.steps == [true, true, true])
            #expect(progress.doneCount == 3)
            #expect(progress.current == nil)
        }
    }

    @Test("removing the kept sample un-ticks the checklist: no flag to drift")
    func checklistFollowsStore() throws {
        let root = tempRoot()
        let store = LordsDayStore(context: try makeContext())
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        #expect(try FirstSundayProgress(store: store, root: root).doneCount == 3)
        try store.removeNote(sample, captureRoot: root)
        #expect(try FirstSundayProgress(store: store, root: root).doneCount == 0)
    }

    // MARK: the landing

    @Test("onboarding shows until a real sermon is kept; the sample alone doesn't end it")
    func onboardingUntilRealKeep() {
        #expect(LordsDayLanding.kind(isSunday: false, hasThisWeeksSermon: false, hasAnyKeptSermon: false, isReadingNotes: false,
                                     readFailed: false, hasPendingReview: false) == .firstSunday)
        #expect(LordsDayLanding.title(kind: .firstSunday, isSunday: false, sampleKept: false) == "Your first Sunday")
        #expect(LordsDayLanding.title(kind: .firstSunday, isSunday: false, sampleKept: true) == "This week")
    }

    // MARK: fix-forward after [verify] (TKL-1167)

    @Test("the sample's verse is bundled, so its review and reel never fetch it")
    func sampleVerseBundled() {
        #expect(!FirstSundaySampleContent.verseOsis.isEmpty)
        for osis in FirstSundaySampleContent.verseOsis {
            #expect(bundledEsvText(for: osis)?.isEmpty == false, "\(osis) isn't in bible-text.json")
        }
        // The sample's cards never go to the live ESV client, bundled or not.
        #expect(!FirstSundaySampleContent.fetchesVerseLive(isSample: true))
        #expect(FirstSundaySampleContent.fetchesVerseLive(isSample: false))
    }

    @Test("a real sermon synced from another phone removes the sample, locally")
    func syncedRealRemovesSample() throws {
        let ctx = try makeContext()
        let root = tempRoot()
        let store = LordsDayStore(context: ctx, syncSubject: subject)
        let sample = LordsDayNote(serviceDate: sunday.addingTimeInterval(7 * 86_400), isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        try CaptureDraft(noteId: sample.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        #expect(try store.removeSampleIfRealSermonKept(captureRoot: root) == false)
        #expect(try store.note(id: sample.id) != nil)

        // Arrives by sync: inserted as the sync apply does, not through keepCards.
        let real = LordsDayNote(serviceDate: sunday, sermonTitle: "Real")
        ctx.insert(real)
        ctx.insert(NoteCard(id: UUID(), noteId: real.id, kind: .keyPoint, body: "Synced.", verseRef: nil, attribution: nil,
                            palette: nil, position: 0, editedByUser: false, createdAt: sunday, updatedAt: sunday, deletedAt: nil))
        try ctx.save()
        let before = try outbox(ctx).count

        #expect(try store.removeSampleIfRealSermonKept(captureRoot: root))
        #expect(try store.note(id: sample.id) == nil)
        #expect(try ctx.fetch(FetchDescriptor<NoteCard>()).allSatisfy { $0.noteId == real.id })
        #expect(CaptureDraft.savedPageCount(noteId: sample.id, root: root) == 0)
        #expect(try outbox(ctx).count == before)
        #expect(try LordsDayReel(store: store, today: tuesday, calendar: utc).sermons.map(\.id) == [real.id])
    }

    @Test("a position on the landing's reel opens the same sermon in the full reel")
    func landingPositionOpensSameSermon() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday.addingTimeInterval(7 * 86_400), isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        let real = LordsDayNote(serviceDate: sunday, sermonTitle: "Real")
        ctx.insert(real)
        ctx.insert(NoteCard(id: UUID(), noteId: real.id, kind: .keyPoint, body: "Synced.", verseRef: nil, attribution: nil,
                            palette: nil, position: 0, editedByUser: false, createdAt: sunday, updatedAt: sunday, deletedAt: nil))
        try ctx.save()

        let reel = try LordsDayReel(store: store, today: tuesday, calendar: utc)
        let landing = reel.withoutSamples
        let opened = reel.reanchor(ReelPosition(sermon: 0, page: 1), from: landing)
        #expect(reel.sermons[opened.sermon].id == real.id)
        #expect(opened.page == 1)
    }

    @Test("viewing or sharing the sample is never counted")
    func sampleNotCounted() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        let reel = try LordsDayReel(store: store, today: tuesday, calendar: utc)
        #expect(reel.sermons.first?.countsInAnalytics == false)
        #expect(!reel.countsDayOpened(at: ReelPosition(sermon: 0, page: 1)))
        #expect(!reel.countsDayOpened(at: ReelPosition(sermon: 3, page: 0)))

        let real = LordsDayNote(serviceDate: sunday, sermonTitle: "Real")
        let realCtx = try makeContext()
        let realStore = LordsDayStore(context: realCtx)
        try realStore.save(real)
        try realStore.keepCards(keptCards, for: real)
        let realReel = try LordsDayReel(store: realStore, today: tuesday, calendar: utc)
        #expect(realReel.sermons.first?.countsInAnalytics == true)
        #expect(realReel.countsDayOpened(at: ReelPosition(sermon: 0, page: 0)))
    }

    @Test("the widget labels the sample, and a real sermon wins over it")
    func widgetLabelsSample() throws {
        let ctx = try makeContext()
        let store = LordsDayStore(context: ctx)
        let sample = LordsDayNote(serviceDate: sunday, isSample: true)
        try store.save(sample)
        try store.keepCards(keptCards, for: sample)
        let alone = try LordsDayWidgetTimeline(store: store, pendingReview: nil, now: tuesday, calendar: utc)
        #expect(alone.entries.allSatisfy { $0.isSample && $0.sermonId == sample.id })

        // A newer sample beside an older real sermon (synced, before cleanup): the real one shows.
        let older = sunday.addingTimeInterval(-7 * 86_400)
        let reel = try LordsDayReel(store: store, today: tuesday, calendar: utc)
        let realNote = LordsDayNote(serviceDate: older, sermonTitle: "Real")
        let realCtx = try makeContext()
        let realStore = LordsDayStore(context: realCtx)
        try realStore.save(realNote)
        try realStore.keepCards(keptCards, for: realNote)
        let realSermons = try LordsDayReel(store: realStore, today: tuesday, calendar: utc).sermons
        let mixed = LordsDayWidgetTimeline(sermons: reel.sermons + realSermons, pendingReview: nil, now: tuesday, calendar: utc)
        #expect(mixed.entries.allSatisfy { !$0.isSample && $0.sermonId == realNote.id })
    }
}
