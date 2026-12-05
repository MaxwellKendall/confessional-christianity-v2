import Foundation

// Reviewing the drafted cards before the week is kept (TKL-863, repaired in
// TKL-940). A model read someone's handwriting; nothing becomes a NoteCard
// until the user has explicitly kept it. Drafts arrive one event at a time from
// `POST /api/lords-day/cards` (an NDJSON stream, src/lib/lordsDay/handler.ts),
// are saved to a file beside the note's photos after every change, and survive
// leaving the screen or the app. A page counts as read only after all its cards
// have arrived. A Verse card only ever holds a reference: the generator never
// supplies Scripture text, and the user can't type it either.

// MARK: The stream

/// One card as the endpoint drafts it (`DraftCard` in src/lib/lordsDay/cards.ts).
public struct DraftCardPayload: Codable, Equatable, Sendable {
    public var kind: String
    public var page: Int
    public var order: Int
    public var text: String?
    public var reference: String?
    public var osis: String?
    public var attribution: String?
    /// Server-assigned immutable card identity, preserved across retries of the same page.
    public var sourceKey: String?

    public init(kind: String, page: Int, order: Int, text: String? = nil, reference: String? = nil, osis: String? = nil, attribution: String? = nil, sourceKey: String? = nil) {
        self.kind = kind; self.page = page; self.order = order; self.text = text
        self.reference = reference; self.osis = osis; self.attribution = attribution; self.sourceKey = sourceKey
    }
}

/// One page's journal data from `POST /api/lords-day/cards` (TKL-1058).
public struct PageJournal: Codable, Equatable, Sendable {
    /// WCF chapter numbers, 1...33, most central first.
    public var topics: [Int]
    /// The notes set in type (`# `, `- `, `> ` lines); nil when absent or rejected.
    public var fairCopy: String?

    public var isEmpty: Bool { topics.isEmpty && normalizedNoteField(fairCopy) == nil }

    public init(topics: [Int] = [], fairCopy: String? = nil) {
        self.topics = WCFChapter.sanitize(topics)
        self.fairCopy = normalizedNoteField(fairCopy)
    }

    private enum CodingKeys: String, CodingKey { case topics, fairCopy }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawTopics = try c.decodeIfPresent([Int].self, forKey: .topics) ?? []
        let rawFairCopy = try c.decodeIfPresent(String.self, forKey: .fairCopy)
        self.init(topics: rawTopics, fairCopy: rawFairCopy)
    }
}

/// The merged `done.journal` summary from `POST /api/lords-day/cards` (TKL-1058).
public struct DoneJournal: Codable, Equatable, Sendable {
    public struct Topic: Codable, Equatable, Sendable {
        public let chapter: Int
        public let title: String
        public init(chapter: Int, title: String) { self.chapter = chapter; self.title = title }
    }

    public struct Reference: Codable, Equatable, Sendable {
        public let reference: String
        public let osis: String
        public init(reference: String, osis: String) { self.reference = reference; self.osis = osis }
    }

    public let topics: [Topic]
    public let keyPoints: [String]
    public let references: [Reference]
    public let fairCopy: String?

    public init(topics: [Topic] = [], keyPoints: [String] = [], references: [Reference] = [], fairCopy: String? = nil) {
        self.topics = topics
        self.keyPoints = keyPoints
        self.references = references
        self.fairCopy = normalizedNoteField(fairCopy)
    }

    public var pageJournal: PageJournal {
        PageJournal(topics: topics.map(\.chapter), fairCopy: fairCopy)
    }
}

/// The events of the generator's NDJSON stream that the review uses.
public enum LordsDayCardsEvent: Equatable, Sendable {
    case started(pages: Int)
    /// A headline of what the model is thinking while it reads that page (TKL-1098). Shown while
    /// reading, never kept.
    case thought(Int, String)
    /// That page was read; `cardCount` (when supplied by the server) tells how many card events follow,
    /// and `extractedText` is the model's transcription of it, shown while the rest is still drafting.
    case page(Int, cardCount: Int? = nil, extractedText: String? = nil, generationId: String? = nil)
    case card(DraftCardPayload)
    /// Which sermon that page's notes say this is (TKL-1061); sent only when they name something.
    case sermon(Int, SermonDetails)
    /// WCF chapter tags and fair copy for that page (TKL-1058); sent only when present.
    case journal(Int, PageJournal)
    /// That page failed; the others continue.
    case pageFailed(Int)
    /// The original generated page is no longer available to replay; existing partial cards stay untouched.
    case pageReplayUnavailable(Int)
    case done(failedPages: [Int], journal: DoneJournal? = nil)

    private struct Line: Decodable {
        let type: String
        let pages: Int?
        let page: Int?
        let code: String?
        let generationId: String?
        let cardCount: Int?
        let extractedText: String?
        let card: DraftCardPayload?
        let failedPages: [Int]?
        let sermon: SermonDetails?
        let text: String?
    }

    private struct JournalLine: Decodable {
        let page: Int?
        let journal: PageJournal?
    }

    private struct DoneLine: Decodable {
        let failedPages: [Int]?
        let journal: DoneJournal?
    }

    /// Nil for a blank line or an event type this app doesn't know (the server may add some).
    public static func parse(line: String) throws -> LordsDayCardsEvent? {
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let data = Data(line.utf8)
        let decoder = JSONDecoder()
        let event = try decoder.decode(Line.self, from: data)
        switch event.type {
        case "started": return .started(pages: event.pages ?? 0)
        case "page": return event.page.map { .page($0, cardCount: event.cardCount, extractedText: event.extractedText, generationId: event.generationId) }
        case "card": return event.card.map(LordsDayCardsEvent.card)
        case "thought":
            guard let page = event.page, let text = event.text else { return nil }
            return .thought(page, text)
        case "sermon":
            guard let page = event.page, let sermon = event.sermon else { return nil }
            return .sermon(page, sermon)
        case "journal":
            let decoded = try decoder.decode(JournalLine.self, from: data)
            guard let page = decoded.page, let journal = decoded.journal, !journal.isEmpty else { return nil }
            return .journal(page, journal)
        case "error":
            guard let page = event.page else { return nil }
            return event.code == "replay_unavailable" ? .pageReplayUnavailable(page) : .pageFailed(page)
        case "done":
            let decoded = try decoder.decode(DoneLine.self, from: data)
            return .done(failedPages: decoded.failedPages ?? [], journal: decoded.journal)
        default: return nil
        }
    }
}

// MARK: The review

public enum LordsDayReviewError: Error, Equatable {
    case noSuchCard, verseNeedsReference, versesHaveNoWords, onlyQuotesAreAttributed, unreviewedCards, unreadPagesRemaining, nothingToKeep, cardsToKeep
}

/// One drafted card as the user is reviewing it.
public struct ReviewCard: Codable, Equatable, Identifiable, Sendable {
    public enum Decision: String, Codable, Equatable, Sendable {
        /// Legacy: only in reviews saved before cards arrived kept. Reads as kept.
        case undecided
        case keep
        case remove
    }

    /// Stable card id on this review (`p<page>-<index>`).
    public let id: String
    public let page: Int
    public fileprivate(set) var order: Int
    public fileprivate(set) var kind: CardKind
    /// The words of a key point or quote. Kept while the card is a verse, so switching back restores them.
    public fileprivate(set) var words: String
    /// A verse's reference (OSIS when known); nil for other kinds.
    public fileprivate(set) var verseRef: String?
    /// A quote's attribution. Nil uses the note's preacher; empty means the user cleared it.
    public fileprivate(set) var attribution: String?
    public fileprivate(set) var decision: Decision
    public fileprivate(set) var editedByUser: Bool
    /// True after the user redrafted this card from the notes (TKL-1085).
    public fileprivate(set) var redrafted: Bool
    /// Immutable identity of the drafted source payload, separate from user edits,
    /// so a retry reconciles against the card it originally drafted.
    /// Nil for cards loaded from a review saved by an earlier build before `sourceKey` existed.
    public fileprivate(set) var sourceKey: String?

    /// Kept unless explicitly removed. `undecided` only ever comes from a review
    /// saved before cards began arriving kept (TKL-1053); it reads as kept.
    public var kept: Bool { decision != .remove }
    public var isRemoved: Bool { decision == .remove }
    public var isUndecided: Bool { decision == .undecided }

    /// What the card shows: a verse has no words of its own.
    public var text: String { kind == .verse ? "" : words }
    /// A kept key point or quote needs words.
    public var isComplete: Bool { kind == .verse ? normalizedNoteField(verseRef) != nil : normalizedNoteField(words) != nil }

    /// A verse card's OSIS id, resolved exactly as the kept card resolves it (TKL-1235), so review
    /// looks up and fetches the same text the reel and widget show. Nil for other cards and for
    /// a reference that doesn't parse.
    public var verseOsis: String? {
        guard kind == .verse, let ref = normalizedNoteField(verseRef) else { return nil }
        return LordsDayFeed.osis(for: ref)
    }

    /// A verse card's citation as the kept card shows it: "Psalms 71:19" for an OSIS id, else as written.
    public var verseReference: String? {
        JournalCard(kind: kind, body: "", reference: kind == .verse ? verseRef : nil).readableReference
    }

    private enum CodingKeys: String, CodingKey {
        case id, page, order, kind, words, verseRef, attribution, decision, editedByUser, redrafted, sourceKey
    }

    init(id: String, page: Int, order: Int, kind: CardKind, words: String, verseRef: String?, attribution: String?, decision: Decision, editedByUser: Bool, redrafted: Bool = false, sourceKey: String? = nil) {
        self.id = id; self.page = page; self.order = order; self.kind = kind
        self.words = words; self.verseRef = verseRef; self.attribution = attribution
        self.decision = decision; self.editedByUser = editedByUser; self.redrafted = redrafted
        self.sourceKey = sourceKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        page = try c.decode(Int.self, forKey: .page)
        order = try c.decode(Int.self, forKey: .order)
        kind = try c.decode(CardKind.self, forKey: .kind)
        words = try c.decode(String.self, forKey: .words)
        verseRef = try c.decodeIfPresent(String.self, forKey: .verseRef)
        attribution = try c.decodeIfPresent(String.self, forKey: .attribution)
        // Legacy review.json files without a decision default to undecided so nothing unseen is kept.
        decision = try c.decodeIfPresent(Decision.self, forKey: .decision) ?? .keep
        editedByUser = try c.decode(Bool.self, forKey: .editedByUser)
        redrafted = try c.decodeIfPresent(Bool.self, forKey: .redrafted) ?? false
        // Preserve nil when absent on reviews saved by earlier builds: deriving from possibly-edited
        // fields would fail to reconcile against the replayed original page.
        sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey)
    }

    static func makeSourceKey(kind: CardKind, words: String, verseRef: String?) -> String {
        if kind == .verse {
            let ref = (verseRef ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "verse:\(ref)"
        }
        let normalized = words
            .precomposedStringWithCompatibilityMapping
            .lowercased()
            .replacingOccurrences(of: "['’‘`]", with: "", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return "\(kind.rawValue):\(normalized)"
    }

    /// Extracts the server generation identifier from a server-assigned `sourceKey` (`"<generationId>:<order>"`),
    /// returning nil for legacy nil keys or prior-build content-derived keys (`"key_point:..."`, `"quote:..."`, `"verse:..."`).
    static func serverGenerationId(from sourceKey: String?) -> String? {
        guard let key = normalizedNoteField(sourceKey),
              let colon = key.lastIndex(of: ":") else { return nil }
        let prefix = String(key[..<colon])
        let suffix = String(key[key.index(after: colon)...])
        guard !prefix.isEmpty, CardKind(rawValue: prefix) == nil, Int(suffix) != nil else { return nil }
        return prefix
    }
}

/// What finishing the review hands to `LordsDayStore.keepCards`.
public struct KeptCard: Equatable, Sendable {
    public let kind: CardKind
    public let body: String
    public let verseRef: String?
    public let attribution: String?
    public let editedByUser: Bool
    public init(kind: CardKind, body: String, verseRef: String?, attribution: String?, editedByUser: Bool) {
        self.kind = kind; self.body = body; self.verseRef = verseRef; self.attribution = attribution; self.editedByUser = editedByUser
    }
}

extension KeptCard {
    /// A redraft reply (TKL-1053) as a card: the review's replacement and a kept card's (TKL-1114).
    public init(redraft draft: DraftCardPayload) throws {
        guard let kind = CardKind(rawValue: draft.kind) else { throw LordsDayReviewError.noSuchCard }
        let reference = normalizedNoteField(draft.osis) ?? normalizedNoteField(draft.reference)
        if kind == .verse && reference == nil { throw LordsDayReviewError.verseNeedsReference }
        let words = kind == .verse ? "" : (draft.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if kind != .verse && words.isEmpty { throw LordsDayReviewError.versesHaveNoWords }
        self.init(kind: kind, body: words, verseRef: kind == .verse ? reference : nil,
                  attribution: kind == .quote ? draft.attribution : nil, editedByUser: false)
    }
}

extension LordsDayRedraftRequest {
    /// Redrafting a card after its sermon is kept (TKL-1114). The review's page transcriptions
    /// live only in memory and are gone after keep, so this needs only the kept note: its typed
    /// notes when it has them, else the sermon's own kept cards, one per line. Every kept card
    /// goes in `avoid`, so the answer is a new one. Nil when there is nothing to send.
    @MainActor public static func keptCard(_ card: NoteCard, of note: LordsDayNote, among cards: [NoteCard]) -> LordsDayRedraftRequest? {
        let fingerprints = cards.map { $0.kind == .verse ? ($0.verseRef ?? "") : $0.body }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let text = normalizedNoteField(note.extractedText) ?? normalizedNoteField(fingerprints.joined(separator: "\n")) else {
            return nil
        }
        return LordsDayRedraftRequest(
            extractedText: text, kind: card.kind, avoid: fingerprints,
            passage: normalizedNoteField(note.passageRef), title: normalizedNoteField(note.sermonTitle),
            preacher: normalizedNoteField(note.preacher)
        )
    }
}

public struct LordsDayReview: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// Nothing has been sent yet.
        case notStarted
        /// A request is streaming cards in.
        case drafting
        /// The stream stopped before it said it was done (offline, closed, killed). Retry reads the rest.
        case interrupted
        /// The stream finished; some pages may have failed.
        case ready
    }

    public let noteId: UUID
    /// Photos, or 1 for typed notes.
    public let pageCount: Int
    public private(set) var phase: Phase = .notStarted
    public private(set) var cards: [ReviewCard] = []
    public private(set) var readPages: Set<Int> = []
    public private(set) var failedPages: Set<Int> = []
    /// Unread pages whose original generated draft is no longer available to replay.
    /// Existing partial cards stay untouched; the user chooses to keep what arrived rather than append a fresh generation.
    public private(set) var replayUnavailablePages: Set<Int> = []
    /// Unread pages the user explicitly chose to skip so the already-read cards can be finished.
    public private(set) var skippedPages: Set<Int> = []
    /// Set when drafting failed because the device was offline; persisted so the generator
    /// automatically retries when connectivity returns (even after an app kill, TKL-1069).
    public private(set) var retryWhenOnline: Bool = false
    /// The note's service date was a guess (nothing on the pages or photos said it; batch import,
    /// TKL-1107), so the review header says so until the person saves the details.
    public private(set) var dateIsGuess: Bool = false
    /// What each note page said about the sermon (TKL-1061), persisted so a resumed review still has it.
    private var pageSermons: [Int: SermonDetails] = [:]
    /// What each note page tagged for the journal (TKL-1058), persisted so a resumed review still has it.
    private var pageJournals: [Int: PageJournal] = [:]
    /// Fallback from `done.journal` if a stream supplied only the summary without per-page journal events.
    private var doneJournal: PageJournal? = nil
    /// The note page each page of the request in flight stands for (a retry sends only some).
    private var requestPages: [Int] = []
    /// In-flight page completion state (cleared on begin / done / interrupt; not persisted).
    private var expectedCardCounts: [Int: Int] = [:]
    private var receivedCardCounts: [Int: Int] = [:]
    private var seenPagesWithoutCount: Set<Int> = []
    /// Cards this run added to a page before its `page` event (TKL-1228: the server streams cards
    /// as the model writes them). If that page then fails, nothing was cached for that draft.
    private var cardsBeforePageEvent: [Int: Set<String>] = [:]
    private var pageGenerationIds: [Int: String] = [:]
    private var rejectedGenerationPages: Set<Int> = []
    /// Each read page's transcription, in the order the pages came back. Shown while
    /// drafting instead of a placeholder (TKL-1053), and saved on the note when it is kept
    /// (TKL-1229), so it is kept with the saved review too.
    private struct PageTranscription: Codable, Equatable, Sendable {
        let page: Int
        let text: String
    }
    private var pageText: [PageTranscription] = []
    /// The newest thing the model said it was doing (TKL-1148, as batch import does since TKL-1098),
    /// shown under the drafting line. Only while drafting: never saved, sent or replayed.
    public private(set) var latestThought: String?

    private enum CodingKeys: String, CodingKey {
        case noteId, pageCount, phase, cards, readPages, failedPages, replayUnavailablePages, skippedPages, retryWhenOnline, requestPages, pageGenerationIds, dateIsGuess, pageText, pageJournals, doneJournal
        case pageSermons = "sermon"
    }

    public init(noteId: UUID, pageCount: Int) {
        self.noteId = noteId
        self.pageCount = max(pageCount, 1)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        noteId = try c.decode(UUID.self, forKey: .noteId)
        pageCount = try c.decode(Int.self, forKey: .pageCount)
        phase = try c.decode(Phase.self, forKey: .phase)
        cards = try c.decode([ReviewCard].self, forKey: .cards)
        readPages = try c.decode(Set<Int>.self, forKey: .readPages)
        failedPages = try c.decode(Set<Int>.self, forKey: .failedPages)
        replayUnavailablePages = try c.decodeIfPresent(Set<Int>.self, forKey: .replayUnavailablePages) ?? []
        skippedPages = try c.decodeIfPresent(Set<Int>.self, forKey: .skippedPages) ?? []
        retryWhenOnline = try c.decodeIfPresent(Bool.self, forKey: .retryWhenOnline) ?? false
        dateIsGuess = try c.decodeIfPresent(Bool.self, forKey: .dateIsGuess) ?? false
        requestPages = try c.decode([Int].self, forKey: .requestPages)
        pageGenerationIds = try c.decodeIfPresent([Int: String].self, forKey: .pageGenerationIds) ?? [:]
        // Reviews saved before TKL-1061 have no sermon.
        pageSermons = try c.decodeIfPresent([Int: SermonDetails].self, forKey: .pageSermons) ?? [:]
        // Reviews saved before TKL-1229 kept no transcription.
        pageText = try c.decodeIfPresent([PageTranscription].self, forKey: .pageText) ?? []
        // Reviews saved before TKL-1058 kept no journal topics or fair copy.
        pageJournals = try c.decodeIfPresent([Int: PageJournal].self, forKey: .pageJournals) ?? [:]
        doneJournal = try c.decodeIfPresent(PageJournal.self, forKey: .doneJournal)
    }

    /// WCF chapter tags merged in page order without repeats (TKL-1058).
    public var journalTopics: [Int] {
        var out: [Int] = []
        for page in pageJournals.keys.sorted() {
            for topic in pageJournals[page]?.topics ?? [] where !out.contains(topic) {
                out.append(topic)
            }
        }
        if out.isEmpty, let fallback = doneJournal?.topics {
            return WCFChapter.sanitize(fallback)
        }
        return WCFChapter.sanitize(out)
    }

    /// Each read page's fair copy joined in page order by `SermonNotes.pageJoiner` (TKL-1058).
    public var journalFairCopy: String? {
        let copies = pageJournals.keys.sorted().compactMap { pageJournals[$0]?.fairCopy }
        if let joined = SermonNotes.joined(copies) { return joined }
        return normalizedNoteField(doneJournal?.fairCopy)
    }

    /// The sermon the notes name: each field from the earliest note page that has it; nil when none named anything.
    public var sermon: SermonDetails? {
        let merged = pageSermons.keys.sorted().reduce(SermonDetails(title: nil, preacher: nil, passage: nil, church: nil, serviceDate: nil)) {
            $0.filling(from: pageSermons[$1]!)
        }
        return merged.isEmpty ? nil : merged
    }

    public var isDrafting: Bool { phase == .drafting }
    public var progress: Double { Double(readPages.count + failedPages.count) / Double(pageCount) }
    public var unreadPages: [Int] { (0..<pageCount).filter { !readPages.contains($0) } }
    /// Unread pages that can still be retried (excludes pages whose original draft is permanently unavailable).
    public var retryablePages: [Int] { unreadPages.filter { !replayUnavailablePages.contains($0) } }
    /// Unread pages that have neither completed nor been explicitly skipped by the user.
    public var unhandledUnreadPages: [Int] { unreadPages.filter { !skippedPages.contains($0) } }
    public var canRetry: Bool { !isDrafting && phase != .notStarted && !retryablePages.isEmpty }
    /// Whether this note page already has partial cards from an earlier interrupted stream.
    public func hasPartialCards(on page: Int) -> Bool { cards.contains { $0.page == page } }
    /// The server generation id already associated with partial cards on `page`, if known.
    public func generationId(forPage page: Int) -> String? {
        pageGenerationIds[page] ?? cards.lazy.filter { $0.page == page }.compactMap { ReviewCard.serverGenerationId(from: $0.sourceKey) }.first
    }
    /// Request page indices (within `sentPages`) that already have partial cards and must only replay.
    public func replayOnlyRequestIndices(for sentPages: [Int]) -> [Int] {
        sentPages.enumerated().compactMap { index, notePage in (hasPartialCards(on: notePage) || pageGenerationIds[notePage] != nil) ? index : nil }
    }
    /// Expected server generation IDs (keyed by request page index) for partial pages in `sentPages`.
    public func expectedGenerationIds(for sentPages: [Int]) -> [Int: String] {
        var result: [Int: String] = [:]
        for (index, notePage) in sentPages.enumerated() {
            if let genId = generationId(forPage: notePage) { result[index] = genId }
        }
        return result
    }
    /// The first kept card that can't be kept as it is (a key point or quote with no words).
    public var blockingCardIndex: Int? { cards.firstIndex { $0.kept && !$0.isComplete } }
    /// What the model read on that page, once it has been read.
    public func transcription(forPage page: Int) -> String? { pageText.first { $0.page == page }?.text }
    /// The most recently read page's transcription.
    public var newestTranscription: String? { pageText.last?.text }
    /// Every read page's transcription in page order, joined by `SermonNotes.pageJoiner`: what the
    /// model read from the photos, saved on the note when it is kept (TKL-1229), and split back
    /// into the reel's notes pages (TKL-1231).
    public var notesTranscript: String? {
        SermonNotes.joined(pageText.sorted { $0.page < $1.page }.map(\.text))
    }
    /// How many pages have come back with their words.
    public var transcribedPageCount: Int { pageText.count }
    public var undecidedCount: Int { cards.filter(\.isUndecided).count }
    public var firstUndecidedIndex: Int? { cards.firstIndex(where: \.isUndecided) }
    public var keptCount: Int { cards.filter(\.kept).count }
    public var canFinish: Bool {
        !isDrafting && !cards.isEmpty && keptCount > 0 && blockingCardIndex == nil && unhandledUnreadPages.isEmpty
    }
    /// The notes have been read (or tried) and nothing is kept: the review can't be finished,
    /// only discarded (TKL-1103).
    public var hasNothingToKeep: Bool { phase != .notStarted && !isDrafting && keptCount == 0 }

    public func card(_ id: String) -> ReviewCard? { cards.first { $0.id == id } }

    /// Explicitly skip remaining unread pages so the cards already reviewed can be finished.
    public mutating func skipUnreadPages() {
        guard !isDrafting else { return }
        skippedPages.formUnion(unreadPages)
    }

    /// Records whether the note's service date was guessed (TKL-1107).
    public mutating func setDateIsGuess(_ guessed: Bool) {
        dateIsGuess = guessed
    }

    /// Marks that drafting failed because the device was offline, so it retries once connectivity returns.
    public mutating func markWaitingForNetwork() {
        retryWhenOnline = true
    }

    /// Starts a run for every retryable unread page and returns those note pages, in order.
    public mutating func begin() -> [Int] {
        requestPages = retryablePages
        failedPages.subtract(requestPages)
        skippedPages.subtract(requestPages)
        retryWhenOnline = false
        clearInFlightPageTracking()
        phase = .drafting
        return requestPages
    }

    public mutating func apply(_ event: LordsDayCardsEvent) {
        guard phase == .drafting else { return }
        switch event {
        case .started:
            break
        case .thought(let requestPage, let text):
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard notePage(requestPage) != nil, !line.isEmpty else { return }
            latestThought = line
        case .page(let requestPage, let cardCount, let extractedText, let generationId):
            guard let page = notePage(requestPage), !rejectedGenerationPages.contains(page) else { return }
            if let generationId {
                if let original = self.generationId(forPage: page), original != generationId {
                    rejectedGenerationPages.insert(page)
                    failedPages.insert(page)
                    replayUnavailablePages.insert(page)
                    return
                }
                pageGenerationIds[page] = generationId
            }
            if let extractedText, !extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pageText.removeAll { $0.page == page }
                pageText.append(PageTranscription(page: page, text: extractedText))
            }
            failedPages.remove(page)
            if let cardCount {
                let expected = max(0, cardCount)
                if expected == 0 && hasPartialCards(on: page) {
                    // A genuine replay of a page that already produced cards cannot declare 0 cards.
                    rejectedGenerationPages.insert(page)
                    failedPages.insert(page)
                    replayUnavailablePages.insert(page)
                    return
                }
                expectedCardCounts[page] = expected
                if (receivedCardCounts[page] ?? 0) >= expected {
                    readPages.insert(page)
                    skippedPages.remove(page)
                }
            } else {
                // Without a declared card count, wait for `done` so a drop mid-page replays it.
                seenPagesWithoutCount.insert(page)
            }
        case .sermon(let requestPage, let details):
            guard let page = notePage(requestPage), !rejectedGenerationPages.contains(page), !details.isEmpty else { return }
            pageSermons[page] = details
        case .journal(let requestPage, let journal):
            guard let page = notePage(requestPage), !rejectedGenerationPages.contains(page), !journal.isEmpty else { return }
            pageJournals[page] = journal
        case .pageFailed(let page):
            guard let page = notePage(page), !readPages.contains(page) else { return }
            failedPages.insert(page)
            // Its draft never finished, so the server can't replay it: drop the cards it streamed
            // (unless the person already edited one) so a retry drafts the page afresh.
            if expectedCardCounts[page] == nil, !seenPagesWithoutCount.contains(page), let streamed = cardsBeforePageEvent[page] {
                cards.removeAll { streamed.contains($0.id) && !$0.editedByUser }
                receivedCardCounts[page] = nil
                cardsBeforePageEvent[page] = nil
            }
        case .pageReplayUnavailable(let page):
            if let page = notePage(page), !readPages.contains(page) {
                rejectedGenerationPages.insert(page)
                failedPages.insert(page)
                replayUnavailablePages.insert(page)
            }
        case .card(let draft):
            guard let page = notePage(draft.page), !rejectedGenerationPages.contains(page) else { return }
            // Defense in depth: if this page already has cards from a known server generation,
            // never accept cards from a different generation (prevents duplicate edited cards).
            if let existingGen = generationId(forPage: page) {
                let incomingGen = ReviewCard.serverGenerationId(from: draft.sourceKey)
                if incomingGen != existingGen {
                    rejectedGenerationPages.insert(page)
                    readPages.remove(page)
                    failedPages.insert(page)
                    replayUnavailablePages.insert(page)
                    return
                }
            }
            receivedCardCounts[page, default: 0] += 1
            if let expected = expectedCardCounts[page], receivedCardCounts[page, default: 0] >= expected {
                readPages.insert(page)
                failedPages.remove(page)
                skippedPages.remove(page)
            }
            guard let kind = CardKind(rawValue: draft.kind) else { return }
            let reference = normalizedNoteField(draft.osis) ?? normalizedNoteField(draft.reference)
            if kind == .verse && reference == nil { return }
            let words = kind == .verse ? "" : (draft.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let serverSourceKey = normalizedNoteField(draft.sourceKey)
            let fallbackSourceKey = ReviewCard.makeSourceKey(kind: kind, words: words, verseRef: kind == .verse ? reference : nil)
            let incomingSourceKey = serverSourceKey ?? fallbackSourceKey
            // Reconcile by server-assigned source identity first, then content-derived identity,
            // then legacy (sourceKey == nil) reconciliation so retries never lose edits or duplicate cards.
            if let existingIndex = existingCardIndex(
                on: page,
                order: draft.order,
                serverSourceKey: serverSourceKey,
                fallbackSourceKey: fallbackSourceKey
            ) {
                cards[existingIndex].order = draft.order
                if cards[existingIndex].sourceKey == nil || (serverSourceKey != nil && cards[existingIndex].sourceKey != serverSourceKey) {
                    cards[existingIndex].sourceKey = incomingSourceKey
                }
                cards.sort { ($0.page, $0.order, $0.id) < ($1.page, $1.order, $1.id) }
                return
            }
            let id = allocateCardId(page: page, preferredOrder: draft.order)
            if expectedCardCounts[page] == nil, !seenPagesWithoutCount.contains(page) { cardsBeforePageEvent[page, default: []].insert(id) }
            cards.append(ReviewCard(
                id: id, page: page, order: draft.order, kind: kind,
                words: words,
                verseRef: kind == .verse ? reference : nil,
                attribution: kind == .quote ? normalizedNoteField(draft.attribution) : nil,
                decision: .keep, editedByUser: false, sourceKey: incomingSourceKey
            ))
            cards.sort { ($0.page, $0.order, $0.id) < ($1.page, $1.order, $1.id) }
        case .done(let failed, let done):
            if let summary = done?.pageJournal, !summary.isEmpty {
                doneJournal = summary
            }
            let failedSet = Set(failed.compactMap(notePage))
            for page in failedSet where !readPages.contains(page) { failedPages.insert(page) }
            for page in seenPagesWithoutCount where !failedSet.contains(page) && !rejectedGenerationPages.contains(page) {
                readPages.insert(page)
                failedPages.remove(page)
                skippedPages.remove(page)
            }
            for (page, expected) in expectedCardCounts where (receivedCardCounts[page] ?? 0) < expected && !readPages.contains(page) {
                failedPages.insert(page)
            }
            clearInFlightPageTracking()
            phase = .ready
        }
    }

    private func existingCardIndex(on page: Int, order: Int, serverSourceKey: String?, fallbackSourceKey: String) -> Int? {
        if let serverSourceKey,
           let index = cards.firstIndex(where: { $0.page == page && $0.sourceKey == serverSourceKey }) {
            return index
        }
        if let index = cards.firstIndex(where: { $0.page == page && $0.sourceKey == fallbackSourceKey }) {
            return index
        }
        // Legacy cards saved by earlier builds have sourceKey == nil.
        // 1) Unedited legacy cards match by content (handles reordered replays).
        if let index = cards.firstIndex(where: {
            $0.page == page && $0.sourceKey == nil && !$0.editedByUser &&
            ReviewCard.makeSourceKey(kind: $0.kind, words: $0.words, verseRef: $0.verseRef) == fallbackSourceKey
        }) {
            return index
        }
        // 2) Edited legacy cards (original wording was never stored) match their original slot on the replayed page.
        let legacyId = "p\(page)-\(order)"
        if let index = cards.firstIndex(where: {
            $0.page == page && $0.sourceKey == nil && $0.editedByUser && ($0.order == order || $0.id == legacyId)
        }) {
            return index
        }
        // 3) Fallback for attribution-only edited legacy cards if reordered.
        return cards.firstIndex(where: {
            $0.page == page && $0.sourceKey == nil && $0.editedByUser &&
            ReviewCard.makeSourceKey(kind: $0.kind, words: $0.words, verseRef: $0.verseRef) == fallbackSourceKey
        })
    }

    private func allocateCardId(page: Int, preferredOrder: Int) -> String {
        let preferred = "p\(page)-\(preferredOrder)"
        if card(preferred) == nil { return preferred }
        var index = 0
        while card("p\(page)-\(index)") != nil { index += 1 }
        return "p\(page)-\(index)"
    }

    /// The stream ended without `done`.
    public mutating func interrupt() {
        if phase == .drafting { phase = .interrupted }
        clearInFlightPageTracking()
    }

    private mutating func clearInFlightPageTracking() {
        latestThought = nil
        expectedCardCounts = [:]
        receivedCardCounts = [:]
        seenPagesWithoutCount = []
        cardsBeforePageEvent = [:]
        rejectedGenerationPages = []
    }

    private func notePage(_ requestPage: Int) -> Int? {
        requestPages.indices.contains(requestPage) ? requestPages[requestPage] : nil
    }

    // MARK: Changes the user makes

    public mutating func keep(_ id: String) { update(id) { $0.decision = .keep } }
    public mutating func remove(_ id: String) { update(id) { $0.decision = .remove } }

    /// Key point or quote. Verse goes through `chooseVerse`, because a verse needs a picked reference.
    public mutating func setKind(_ id: String, to kind: CardKind) throws {
        guard kind != .verse else { throw LordsDayReviewError.verseNeedsReference }
        try change(id) { card in
            guard card.kind != kind else { return false }
            card.kind = kind
            card.verseRef = nil
            return true
        }
    }

    /// Makes the card a Verse holding only `osis`, picked in the reader.
    public mutating func chooseVerse(_ id: String, osis: String) throws {
        guard let reference = normalizedNoteField(osis) else { throw LordsDayReviewError.verseNeedsReference }
        try change(id) { card in
            guard card.kind != .verse || card.verseRef != reference else { return false }
            card.kind = .verse
            card.verseRef = reference
            return true
        }
    }

    /// Swaps one card's words for a freshly drafted replacement, keeping its id,
    /// page, order and keep/remove decision (TKL-1053). A redraft is the model's
    /// work, not the reader's, so `editedByUser` is cleared and `redrafted` is set.
    public mutating func replace(_ id: String, with draft: DraftCardPayload) throws {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { throw LordsDayReviewError.noSuchCard }
        let kept = try KeptCard(redraft: draft)
        var card = cards[index]
        card.kind = kept.kind
        card.words = kept.body
        card.verseRef = kept.verseRef
        card.attribution = kept.attribution
        card.editedByUser = false
        card.redrafted = true
        cards[index] = card
    }

    public mutating func editText(_ id: String, to text: String) throws {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try change(id) { card in
            guard card.kind != .verse else { throw LordsDayReviewError.versesHaveNoWords }
            guard card.words != words else { return false }
            card.words = words
            return true
        }
    }

    /// Blank clears it: the card then names no one, not even the preacher.
    public mutating func editAttribution(_ id: String, to text: String) throws {
        let attribution = normalizedNoteField(text) ?? ""
        try change(id) { card in
            guard card.kind == .quote else { throw LordsDayReviewError.onlyQuotesAreAttributed }
            guard card.attribution != attribution else { return false }
            card.attribution = attribution
            return true
        }
    }

    /// The kept cards, in order, as they will be stored.
    public func keptCards() -> [KeptCard] {
        cards.filter(\.kept).map { card in
            KeptCard(kind: card.kind, body: card.text, verseRef: card.kind == .verse ? card.verseRef : nil,
                     attribution: card.kind == .quote ? card.attribution : nil, editedByUser: card.editedByUser)
        }
    }

    private mutating func update(_ id: String, _ body: (inout ReviewCard) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        body(&cards[index])
    }

    /// `body` returns whether it changed the card; a real change marks it edited.
    private mutating func change(_ id: String, _ body: (inout ReviewCard) throws -> Bool) throws {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { throw LordsDayReviewError.noSuchCard }
        var card = cards[index]
        if try body(&card) {
            card.editedByUser = true
            cards[index] = card
        }
    }

    // MARK: Saved beside the note's photos

    /// `<root>/<noteId>/review.json`, in the app-private capture folder (excluded from backup).
    public static func url(noteId: UUID, root: URL = CaptureDraft.defaultRoot) -> URL {
        root.appendingPathComponent(noteId.uuidString, isDirectory: true).appendingPathComponent("review.json")
    }

    public static func exists(noteId: UUID, root: URL = CaptureDraft.defaultRoot) -> Bool {
        FileManager.default.fileExists(atPath: url(noteId: noteId, root: root).path)
    }

    /// A review saved mid-run comes back interrupted: nothing is streaming into it any more.
    public static func load(noteId: UUID, root: URL = CaptureDraft.defaultRoot) throws -> LordsDayReview? {
        guard let data = try? Data(contentsOf: url(noteId: noteId, root: root)) else { return nil }
        var review = try JSONDecoder().decode(LordsDayReview.self, from: data)
        review.interrupt()
        return review
    }

    public func save(root: URL = CaptureDraft.defaultRoot) throws {
        let file = Self.url(noteId: noteId, root: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    public static func delete(noteId: UUID, root: URL = CaptureDraft.defaultRoot) throws {
        let file = url(noteId: noteId, root: root)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
