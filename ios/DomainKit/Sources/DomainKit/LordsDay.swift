import Foundation
import OSLog
import SwiftData

public enum CardKind: String, Codable, CaseIterable, Sendable {
    case keyPoint = "key_point", quote, verse
}

@Model public final class LordsDayNote {
    @Attribute(.unique) public var id: UUID
    public var userId: UUID?
    public var serviceDate: Date
    public var passageRef: String?
    public var sermonTitle: String?
    public var preacher: String?
    public var church: String?
    public var extractedText: String?
    /// Comma-separated WCF chapter numbers (1...33), optional for lightweight SwiftData migration (TKL-1058).
    public var topicsCSV: String? = nil
    /// Handwritten notes set in type (`# `, `- `, `> ` lines), optional so pre-pass-2 notes decode as unavailable (TKL-1058).
    public var fairCopy: String? = nil
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    /// The first-Sunday onboarding's sample sermon (TKL-1167): it lives only on this phone
    /// (never synced or merged into an account), is labelled SAMPLE wherever it shows, and the
    /// first real sermon kept removes it. Defaulted, so existing stores migrate lightly.
    public var isSample: Bool = false

    /// Validated WCF chapter tags (1...33), stored in `topicsCSV`.
    public var topics: [Int] {
        get { WCFChapter.parseCSV(topicsCSV) }
        set { topicsCSV = WCFChapter.formatCSV(newValue) }
    }

    public init(id: UUID = UUID(), userId: UUID? = nil, serviceDate: Date, passageRef: String? = nil, sermonTitle: String? = nil, preacher: String? = nil, church: String? = nil, extractedText: String? = nil, topics: [Int] = [], fairCopy: String? = nil, createdAt: Date = Date(), updatedAt: Date = Date(), deletedAt: Date? = nil, isSample: Bool = false) {
        self.id = id; self.userId = userId; self.serviceDate = SyncTimestamp.truncate(serviceDate)
        self.isSample = isSample
        self.passageRef = passageRef; self.sermonTitle = sermonTitle; self.preacher = preacher
        self.church = church; self.extractedText = extractedText
        self.topicsCSV = WCFChapter.formatCSV(topics)
        self.fairCopy = normalizedNoteField(fairCopy)
        self.createdAt = SyncTimestamp.truncate(createdAt)
        self.updatedAt = SyncTimestamp.truncate(updatedAt)
        self.deletedAt = deletedAt.map(SyncTimestamp.truncate)
    }

    func applySynced(
        serviceDate: Date,
        passageRef: String?,
        sermonTitle: String?,
        preacher: String?,
        church: String?,
        extractedText: String?,
        topicsCSV: String? = nil,
        fairCopy: String? = nil,
        createdAt: Date,
        updatedAt: Date,
        deletedAt: Date?
    ) {
        self.serviceDate = serviceDate
        self.passageRef = passageRef
        self.sermonTitle = sermonTitle
        self.preacher = preacher
        self.church = church
        self.extractedText = extractedText
        self.topicsCSV = WCFChapter.formatCSV(WCFChapter.parseCSV(topicsCSV))
        self.fairCopy = normalizedNoteField(fairCopy)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

@Model public final class NoteCard {
    @Attribute(.unique) public var id: UUID
    public var noteId: UUID
    public var userId: UUID?
    public private(set) var kind: CardKind
    public private(set) var body: String
    public private(set) var verseRef: String?
    public var attribution: String?
    public var palette: String?
    public var position: Int
    public var editedByUser: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    fileprivate init(noteId: UUID, userId: UUID?, kind: CardKind, body: String, verseRef: String?, position: Int, attribution: String? = nil, palette: String? = nil, editedByUser: Bool = false, now: Date = Date()) {
        let stamped = SyncTimestamp.truncate(now)
        self.id = UUID(); self.noteId = noteId; self.userId = userId; self.kind = kind
        self.body = body; self.verseRef = verseRef; self.position = position; self.attribution = attribution
        self.palette = palette; self.editedByUser = editedByUser; self.createdAt = stamped; self.updatedAt = stamped
    }

    init(
        id: UUID,
        noteId: UUID,
        userId: UUID? = nil,
        kind: CardKind,
        body: String,
        verseRef: String?,
        attribution: String?,
        palette: String?,
        position: Int,
        editedByUser: Bool,
        createdAt: Date,
        updatedAt: Date,
        deletedAt: Date?
    ) {
        self.id = id; self.noteId = noteId; self.userId = userId; self.kind = kind
        self.body = body; self.verseRef = verseRef; self.attribution = attribution
        self.palette = palette; self.position = position; self.editedByUser = editedByUser
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = deletedAt
    }

    func applySynced(
        noteId: UUID,
        kind: CardKind,
        body: String,
        verseRef: String?,
        attribution: String?,
        palette: String?,
        position: Int,
        editedByUser: Bool,
        createdAt: Date,
        updatedAt: Date,
        deletedAt: Date?
    ) {
        self.noteId = noteId; self.kind = kind; self.body = body; self.verseRef = verseRef
        self.attribution = attribution; self.palette = palette; self.position = position
        self.editedByUser = editedByUser; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    fileprivate func update(kind: CardKind, body: String, verseRef: String?, updatedAt: Date) {
        self.kind = kind; self.body = body; self.verseRef = verseRef
        editedByUser = true; self.updatedAt = updatedAt
    }

    /// Deterministic ordering across devices even when two devices append at the same position offline.
    public static func ordered(_ lhs: NoteCard, before rhs: NoteCard) -> Bool {
        if lhs.position != rhs.position { return lhs.position < rhs.position }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString.lowercased() < rhs.id.uuidString.lowercased()
    }
}

public enum LordsDayError: Error, Equatable { case invalidVerse, invalidOrder, invalidPassage, emptyCard, cardNotRemoved }

/// Sunday selects the first card; Monday through Saturday advance and clamp.
/// A new Sunday belongs to a new week. Calendar days, rather than seconds, handle DST.
public func todayCardIndex(serviceDate: Date, today: Date, cardCount: Int, calendar: Calendar = .current) -> Int? {
    guard cardCount > 0 else { return nil }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: serviceDate), to: calendar.startOfDay(for: today)).day ?? -1
    guard (0..<7).contains(days) else { return nil }
    return min(max(days - 1, 0), cardCount - 1)
}

@MainActor public final class LordsDayStore {
    private let context: ModelContext
    private let syncSubject: String?
    private let onLocalWrite: (@MainActor () -> Void)?
    private let now: () -> Date

    public init(
        context: ModelContext,
        syncSubject: String? = nil,
        onLocalWrite: (@MainActor () -> Void)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.context = context
        self.syncSubject = syncSubject
        self.onLocalWrite = onLocalWrite
        self.now = now
    }

    private func stampedNow(after previous: Date? = nil) -> Date {
        let current = now()
        guard let previous else { return SyncTimestamp.truncate(current) }
        return SyncTimestamp.monotonic(current, after: previous)
    }

    public func save(_ note: LordsDayNote) throws {
        note.serviceDate = SyncTimestamp.truncate(note.serviceDate)
        note.createdAt = SyncTimestamp.truncate(note.createdAt)
        note.updatedAt = SyncTimestamp.truncate(note.updatedAt)
        context.insert(note)
        try enqueueNoteUpsert(note)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    /// Fills the note's empty sermon fields from what the notes named, stamped with this
    /// store's clock (TKL-1111). Doesn't save; returns whether anything changed.
    @discardableResult
    public func fill(_ note: LordsDayNote, with details: SermonDetails, photoDates: [Date?] = [],
                     calendar: Calendar = .current) -> Bool {
        note.fill(with: details, photoDates: photoDates, calendar: calendar, now: now())
    }

    public func update(_ note: LordsDayNote, _ mutate: (LordsDayNote) -> Void) throws {
        mutate(note)
        note.updatedAt = stampedNow(after: note.updatedAt)
        try save(note)
    }

    /// Saves edited sermon details from the focused sheet (TKL-1085 pass 1),
    /// validating the passage on the server's OSIS path and syncing the note.
    public func updateDetails(_ edit: SermonDetailsEdit, for note: LordsDayNote) throws {
        let canonicalPassage: String?
        if let raw = normalizedNoteField(edit.passage) {
            guard case .valid(let canonical, _) = validateSermonPassage(raw) else {
                throw LordsDayError.invalidPassage
            }
            canonicalPassage = canonical
        } else {
            canonicalPassage = nil
        }
        try update(note) { note in
            note.sermonTitle = normalizedNoteField(edit.title)
            note.preacher = normalizedNoteField(edit.preacher)
            note.passageRef = canonicalPassage
            note.church = normalizedNoteField(edit.church)
            note.serviceDate = SyncTimestamp.truncate(edit.serviceDate)
        }
    }

    public func removeNote(_ note: LordsDayNote, captureRoot: URL = CaptureDraft.defaultRoot) throws {
        let ts = stampedNow(after: note.updatedAt)
        for card in try cards(for: note) {
            let cardTs = stampedNow(after: max(card.updatedAt, ts))
            card.deletedAt = cardTs
            card.updatedAt = cardTs
            try enqueueCardTombstone(card, deletedAt: cardTs)
        }
        note.deletedAt = ts
        note.updatedAt = ts
        try enqueueNoteTombstone(note, deletedAt: ts)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }

        // The database and outbox committed together. A filesystem failure cannot undo that delete.
        do {
            try Self.removeCaptureFiles(for: note.id, root: captureRoot)
        } catch {
            Logger(subsystem: "com.confessionalchristianity.app", category: "lordsDay")
                .error("Failed to clean up a deleted sermon capture: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Drops a review there is nothing to keep from (TKL-1103): its saved review and the
    /// note's photos go. A guest's note with no kept cards goes too. A signed-in device only
    /// forgets the review locally: its copy having no cards doesn't mean the account has none
    /// (another phone may have kept and synced cards for this note), so nothing is tombstoned.
    public func discardPendingReview(_ note: LordsDayNote, root: URL = CaptureDraft.defaultRoot) throws {
        try Self.removeCaptureFiles(for: note.id, root: root)
        guard try cards(for: note).isEmpty else { return }
        if syncSubject == nil || note.isSample {
            try removeNote(note, captureRoot: root)
        } else {
            try Self.markDiscarded(note.id, root: root)
        }
    }

    /// Takes a review that has nothing to keep back to its capture (TKL-1085 pass 4), for
    /// "no cards found": Retake and Type instead. The saved review goes, the note and its
    /// photos stay, and the note becomes the capture in progress, so the capture resumes it
    /// and its Done drafts it afresh. A review with cards to keep is never thrown away.
    public func reopenCapture(_ note: LordsDayNote, root: URL = CaptureDraft.defaultRoot) throws {
        if let review = try LordsDayReview.load(noteId: note.id, root: root), !review.hasNothingToKeep {
            throw LordsDayReviewError.cardsToKeep
        }
        let file = LordsDayReview.url(noteId: note.id, root: root)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        try CaptureDraft.setActive(note.id, root: root)
    }

    private static func removeCaptureFiles(for id: UUID, root: URL) throws {
        // review.json lives in the same per-sermon folder as the photos and page manifest.
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        if try CaptureDraft.activeNoteId(root: root) == id { try CaptureDraft.setActive(nil, root: root) }
    }

    private static func discardedMarker(_ noteId: UUID, root: URL) -> URL {
        root.appendingPathComponent("discarded-reviews", isDirectory: true).appendingPathComponent(noteId.uuidString)
    }

    private static func markDiscarded(_ noteId: UUID, root: URL) throws {
        let marker = discardedMarker(noteId, root: root)
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: marker, options: .atomic)
    }

    static func wasDiscarded(_ noteId: UUID, root: URL) -> Bool {
        FileManager.default.fileExists(atPath: discardedMarker(noteId, root: root).path)
    }

    public func cards(for note: LordsDayNote) throws -> [NoteCard] {
        try context.fetch(FetchDescriptor<NoteCard>())
            .filter { $0.noteId == note.id && $0.deletedAt == nil }
            .sorted(by: NoteCard.ordered)
    }

    @discardableResult public func appendCard(
        to note: LordsDayNote,
        kind: CardKind,
        body: String,
        verseRef: String? = nil,
        attribution: String? = nil,
        palette: String? = nil,
        editedByUser: Bool = false
    ) throws -> NoteCard {
        try validate(kind: kind, body: body, verseRef: verseRef)
        let ts = SyncTimestamp.truncate(now())
        let card = NoteCard(
            noteId: note.id, userId: note.userId, kind: kind, body: body, verseRef: verseRef,
            position: (try cards(for: note).map(\.position).max() ?? -1) + 1,
            attribution: attribution, palette: palette, editedByUser: editedByUser, now: ts
        )
        context.insert(card)
        try enqueueCardUpsert(card)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
        return card
    }

    public func saveCard(_ card: NoteCard) throws {
        try validate(kind: card.kind, body: card.body, verseRef: card.verseRef)
        card.updatedAt = stampedNow(after: card.updatedAt)
        try enqueueCardUpsert(card)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    public func reorderCards(for note: LordsDayNote, cards ordered: [NoteCard]) throws {
        let existing = try cards(for: note)
        guard ordered.count == existing.count, Set(ordered.map(\.id)) == Set(existing.map(\.id)) else { throw LordsDayError.invalidOrder }
        for (index, card) in ordered.enumerated() {
            let ts = stampedNow(after: card.updatedAt)
            card.position = index
            card.updatedAt = ts
            card.editedByUser = true
            try enqueueCardUpsert(card)
        }
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    public func editBody(of card: NoteCard, body: String) throws {
        try validate(kind: card.kind, body: body, verseRef: card.verseRef)
        let ts = stampedNow(after: card.updatedAt)
        card.update(kind: card.kind, body: body, verseRef: card.verseRef, updatedAt: ts)
        try enqueueCardUpsert(card)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    public func switchKind(of card: NoteCard, to kind: CardKind, verseRef: String? = nil) throws {
        let body = kind == .verse ? "" : card.body
        try validate(kind: kind, body: body, verseRef: verseRef)
        let ts = stampedNow(after: card.updatedAt)
        card.update(kind: kind, body: body, verseRef: kind == .verse ? verseRef : nil, updatedAt: ts)
        try enqueueCardUpsert(card)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    /// Finishing a review (TKL-863): the note's cards become exactly `kept`, in order.
    /// Every card is validated first, so a rejected keep changes nothing.
    /// Keeping a real sermon removes the sample (TKL-1167): it was never synced, so it goes
    /// locally, with its photos, and no tombstone.
    /// `transcript` is what the model read from photographed notes (TKL-1229): it fills the
    /// note's text only when the person typed none, so their own words are never replaced.
    /// `topics` and `fairCopy` carry the journal data drafted in the same cards call (TKL-1058).
    public func keepCards(_ kept: [KeptCard], for note: LordsDayNote, transcript: String? = nil,
                          topics: [Int] = [], fairCopy: String? = nil,
                          captureRoot: URL = CaptureDraft.defaultRoot) throws {
        for card in kept { try validate(kind: card.kind, body: card.body, verseRef: card.verseRef) }
        let replacedSamples = note.isSample ? [] : try removeSamples(except: note.id)
        let ts = stampedNow(after: note.updatedAt)
        note.updatedAt = ts
        if normalizedNoteField(note.extractedText) == nil, let transcript = normalizedNoteField(transcript) {
            note.extractedText = transcript
        }
        let cleanTopics = WCFChapter.sanitize(topics)
        if !cleanTopics.isEmpty { note.topics = cleanTopics }
        if let fairCopy = normalizedNoteField(fairCopy) { note.fairCopy = fairCopy }
        context.insert(note)
        // Always enqueue the parent note first so card writes on the server find an owned parent note.
        try enqueueNoteUpsert(note)
        for old in try cards(for: note) {
            let oldTs = stampedNow(after: max(old.updatedAt, ts))
            old.deletedAt = oldTs
            old.updatedAt = oldTs
            try enqueueCardTombstone(old, deletedAt: oldTs)
        }
        for (position, card) in kept.enumerated() {
            let created = NoteCard(
                noteId: note.id, userId: note.userId, kind: card.kind, body: card.body, verseRef: card.verseRef,
                position: position, attribution: card.kind == .quote ? card.attribution : nil,
                editedByUser: card.editedByUser, now: ts
            )
            context.insert(created)
            try enqueueCardUpsert(created)
        }
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
        for id in replacedSamples { try? Self.removeCaptureFiles(for: id, root: captureRoot) }
    }

    /// Deletes every sample note, its cards and its photos from this phone, and saves; returns their ids.
    func removeSamples(captureRoot: URL) throws -> [UUID] {
        let ids = try removeSamples(except: UUID())
        guard !ids.isEmpty else { return [] }
        try context.save()
        for id in ids { try? Self.removeCaptureFiles(for: id, root: captureRoot) }
        return ids
    }

    /// Deletes every sample note and its cards from this phone; returns their ids. Doesn't save.
    private func removeSamples(except keptId: UUID) throws -> [UUID] {
        let samples = try context.fetch(FetchDescriptor<LordsDayNote>(predicate: #Predicate { $0.isSample }))
            .filter { $0.id != keptId }
        guard !samples.isEmpty else { return [] }
        let ids = Set(samples.map(\.id))
        for card in try context.fetch(FetchDescriptor<NoteCard>()) where ids.contains(card.noteId) { context.delete(card) }
        for sample in samples { context.delete(sample) }
        return Array(ids)
    }

    /// Whether a note id is the sample's, so its cards stay out of the outbox too.
    private func isSampleNote(_ id: UUID) throws -> Bool {
        try !context.fetch(FetchDescriptor<LordsDayNote>(predicate: #Predicate { $0.id == id && $0.isSample })).isEmpty
    }

    /// Every live note, for the journal (TKL-944).
    func allNotes() throws -> [LordsDayNote] {
        try context.fetch(FetchDescriptor<LordsDayNote>(predicate: #Predicate { $0.deletedAt == nil }))
    }
    func allCards() throws -> [NoteCard] { try context.fetch(FetchDescriptor<NoteCard>()) }

    /// A kept card changed after keep (TKL-1114): an edit from the reel's card editor, or a
    /// redraft (`KeptCard(redraft:)`, unedited). Validated first; saves and syncs as an upsert.
    public func editCard(_ card: NoteCard, to kept: KeptCard) throws {
        let body = kept.kind == .verse ? "" : kept.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let verseRef = kept.kind == .verse ? normalizedNoteField(kept.verseRef) : nil
        if kept.kind != .verse && body.isEmpty { throw LordsDayError.emptyCard }
        try validate(kind: kept.kind, body: body, verseRef: kept.kind == .verse ? (verseRef ?? "") : nil)
        let ts = stampedNow(after: card.updatedAt)
        card.update(kind: kept.kind, body: body, verseRef: verseRef, updatedAt: ts)
        card.attribution = kept.kind == .quote ? kept.attribution : nil
        card.editedByUser = kept.editedByUser
        try enqueueCardUpsert(card)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    /// Undo of a removed kept card (TKL-1114): a copy goes back in the same place on the
    /// insert path (the removed row's tombstone stands, so devices never revive a delete).
    @discardableResult public func restoreCard(_ removed: NoteCard) throws -> NoteCard {
        guard removed.deletedAt != nil else { throw LordsDayError.cardNotRemoved }
        let ts = stampedNow(after: removed.updatedAt)
        let copy = NoteCard(
            noteId: removed.noteId, userId: removed.userId, kind: removed.kind, body: removed.body, verseRef: removed.verseRef,
            position: removed.position, attribution: removed.attribution, palette: removed.palette,
            editedByUser: removed.editedByUser, now: ts
        )
        // Same position as the cards beside it: break the tie on creation so it sorts back in place.
        copy.createdAt = removed.createdAt
        context.insert(copy)
        try enqueueCardUpsert(copy)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
        return copy
    }

    /// A live card by id.
    public func card(id: UUID) throws -> NoteCard? {
        try context.fetch(FetchDescriptor<NoteCard>()).first { $0.id == id && $0.deletedAt == nil }
    }

    /// Removing a kept card that leaves none drops the sermon (TKL-1114), so it asks first.
    public static func removingDropsSermon(remaining: Int) -> Bool { remaining <= 1 }

    public func removeCard(_ card: NoteCard) throws {
        let ts = stampedNow(after: card.updatedAt)
        card.deletedAt = ts
        card.updatedAt = ts
        try enqueueCardTombstone(card, deletedAt: ts)
        try context.save()
        if syncSubject != nil { onLocalWrite?() }
    }

    // MARK: Sync outbox helpers

    private func enqueueNoteUpsert(_ note: LordsDayNote) throws {
        guard let subject = syncSubject, !note.isSample else { return }
        let nid = note.id.uuidString.lowercased()
        let payload = try LordsDayNoteSyncPayload.encode(note)
        try SyncMetaStore.upsert(
            table: SyncTable.lordsDayNotes, rowId: nid, childId: "", naturalKey: nid,
            updatedAt: note.updatedAt, in: context
        )
        try SyncMetaStore.enqueueOutbox(
            subject: subject, table: SyncTable.lordsDayNotes, rowId: nid, childId: nil, noteId: nid,
            payload: payload, updatedAt: note.updatedAt, in: context
        )
    }

    private func enqueueNoteTombstone(_ note: LordsDayNote, deletedAt: Date) throws {
        guard let subject = syncSubject, !note.isSample else { return }
        let nid = note.id.uuidString.lowercased()
        try SyncMetaStore.upsert(
            table: SyncTable.lordsDayNotes, rowId: nid, childId: "", naturalKey: nid,
            updatedAt: deletedAt, in: context
        )
        try SyncMetaStore.enqueueOutbox(
            subject: subject, table: SyncTable.lordsDayNotes, rowId: nid, childId: nil, noteId: nid,
            payload: nil, updatedAt: deletedAt, deletedAt: deletedAt, in: context
        )
    }

    private func enqueueCardUpsert(_ card: NoteCard) throws {
        guard let subject = syncSubject, try !isSampleNote(card.noteId) else { return }
        let cid = card.id.uuidString.lowercased()
        let nid = card.noteId.uuidString.lowercased()
        let payload = try JSONEncoder().encode(NoteCardSyncPayload(
            kind: card.kind.rawValue,
            body: card.body,
            verse_ref: card.verseRef,
            attribution: card.attribution,
            palette: card.palette,
            position: card.position,
            edited_by_user: card.editedByUser,
            created_at: SyncTimestamp.format(card.createdAt)
        ))
        try SyncMetaStore.upsert(
            table: SyncTable.noteCards, rowId: cid, childId: "", naturalKey: nid,
            updatedAt: card.updatedAt, in: context
        )
        try SyncMetaStore.enqueueOutbox(
            subject: subject, table: SyncTable.noteCards, rowId: cid, childId: nil, noteId: nid,
            payload: payload, updatedAt: card.updatedAt, in: context
        )
    }

    private func enqueueCardTombstone(_ card: NoteCard, deletedAt: Date) throws {
        guard let subject = syncSubject, try !isSampleNote(card.noteId) else { return }
        let cid = card.id.uuidString.lowercased()
        let nid = card.noteId.uuidString.lowercased()
        try SyncMetaStore.upsert(
            table: SyncTable.noteCards, rowId: cid, childId: "", naturalKey: nid,
            updatedAt: deletedAt, in: context
        )
        try SyncMetaStore.enqueueOutbox(
            subject: subject, table: SyncTable.noteCards, rowId: cid, childId: nil, noteId: nid,
            payload: nil, updatedAt: deletedAt, deletedAt: deletedAt, in: context
        )
    }
    public func note(id: UUID) throws -> LordsDayNote? {
        try context.fetch(FetchDescriptor<LordsDayNote>()).first { $0.id == id && $0.deletedAt == nil }
    }
    /// Notes with a saved review, an active in-memory review session, or saved capture
    /// input not yet turned into cards — independent of service date or current week (TKL-940).
    public func pendingReviewNotes(root: URL = CaptureDraft.defaultRoot, activeSessionIds: Set<UUID> = []) throws -> [LordsDayNote] {
        let activeCaptureId = try? CaptureDraft.activeNoteId(root: root)
        let notes = try context.fetch(FetchDescriptor<LordsDayNote>())
            .filter { $0.deletedAt == nil && $0.id != activeCaptureId }
            .sorted { $0.updatedAt > $1.updatedAt }
        return try notes.filter { note in
            if activeSessionIds.contains(note.id) { return true }
            if LordsDayReview.exists(noteId: note.id, root: root) { return true }
            guard try cards(for: note).isEmpty, !Self.wasDiscarded(note.id, root: root) else { return false }
            return CaptureDraft.savedPageCount(noteId: note.id, root: root) > 0 || normalizedNoteField(note.extractedText) != nil
        }
    }
    public func currentWeek(on date: Date = Date(), calendar: Calendar = .current) throws -> LordsDayNote? {
        try context.fetch(FetchDescriptor<LordsDayNote>())
            .filter { $0.deletedAt == nil && !$0.isSample && todayCardIndex(serviceDate: $0.serviceDate, today: date, cardCount: 1, calendar: calendar) != nil }
            .max { ($0.serviceDate, $0.updatedAt) < ($1.serviceDate, $1.updatedAt) }
    }
    /// Newest note in the current week that already has kept cards.
    public func currentWeekWithCards(on date: Date = Date(), calendar: Calendar = .current) throws -> (note: LordsDayNote, cards: [NoteCard])? {
        let candidates = try context.fetch(FetchDescriptor<LordsDayNote>())
            .filter { $0.deletedAt == nil && !$0.isSample && todayCardIndex(serviceDate: $0.serviceDate, today: date, cardCount: 1, calendar: calendar) != nil }
            .sorted { ($0.serviceDate, $0.updatedAt) > ($1.serviceDate, $1.updatedAt) }
        for note in candidates {
            let noteCards = try cards(for: note)
            if !noteCards.isEmpty { return (note, noteCards) }
        }
        return nil
    }
    public func archive(before date: Date = Date(), calendar: Calendar = .current) throws -> [LordsDayNote] {
        let today = calendar.startOfDay(for: date)
        return try context.fetch(FetchDescriptor<LordsDayNote>()).filter { note in
            guard note.deletedAt == nil, let end = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: note.serviceDate)) else { return false }
            return end <= today
        }.sorted { $0.serviceDate > $1.serviceDate }
    }
    private func validate(kind: CardKind, body: String, verseRef: String?) throws {
        if kind == .verse && (!body.isEmpty || (verseRef?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)) { throw LordsDayError.invalidVerse }
    }
}
