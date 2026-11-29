// The Lord's Day tab (pillar two, TKL-825). Its landing page (TKL-1063, design
// TKL-1062) shows this week's sermon as a stack that opens the reel of every
// kept sermon, the earlier Lord's Days, and each state of the week: Sunday
// before notes, notes being read (drafting carries on while you're away; a
// tap opens the review, TKL-863), drafts waiting for review, no sermon, before
// a first Sunday, offline and a failed read. All of it comes from the local
// store. The header opens the camera (TKL-860); the landing page's journal section
// opens the sermon journal (TKL-944, TKL-1164).
import SwiftUI
import SwiftData
import WidgetKit
import DomainKit

struct LordsDayTabView: View {
    @Binding var path: NavigationPath
    /// Every tab stays mounted from launch; only an on-screen reel may fetch verse text.
    var isActive = true
    @Binding var startsCapture: Bool
    @Binding var reminder: ReminderRoute?
    /// A Lord's Day widget's tap (TKL-1158): the reel on its card, the review, or the camera.
    @Binding var widgetLink: WidgetLink?
    @Environment(\.modelContext) private var context
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Query private var observedNotes: [LordsDayNote]
    @Query private var observedCards: [NoteCard]
    @State private var capture: CaptureModel?
    @State private var batch: BatchImportModel?
    /// An import closed with "Keep for later" (TKL-1109): it keeps reading, and picks its read back
    /// up by itself when the network returns or the person signs in; reopening the import shows it.
    @State private var parkedBatch: BatchImportModel?
    /// Set by the capture's "Import several sermons", so its cover's dismissal opens the import.
    @State private var importAfterCapture = false
    /// Drafting cards needs an account: a signed-out capture asks to sign in first,
    /// then opens the camera (or typing) it was asked for.
    @State private var captureAfterSignIn: Bool?
    @State private var showsCaptureSignIn = false
    @State private var status = CaptureStatus()
    @State private var reel = LordsDayReel(testSermonPageCounts: [])
    @State private var review: ReviewModel?
    /// The newest note waiting on drafting or review, observed for the landing page.
    @State private var pending: ReviewModel?
    @State private var reelStart: ReelOpening?
    @State private var editingSermonNote: LordsDayNote?
    @State private var memory = LordsDayStackMemory()
    @State private var offline = false
    @State private var now = Date()
    /// Set by the capture's Done, so its cover's dismissal starts reading the notes.
    @State private var draftAfterCapture: UUID?
    /// Set by the review's Done, so its cover's dismissal opens the sermon just kept (TKL-1237).
    @State private var openAfterReview: UUID?
    /// The How it works checklist, read from the store on each refresh (TKL-1167).
    @State private var firstSunday = FirstSundayProgress(drafted: false, kept: false)
    @Environment(\.scenePhase) private var scenePhase

    private let calendar = Calendar.current

    var body: some View {
        NavigationStack(path: $path) {
            landing
                .toolbar(.hidden, for: .navigationBar)
                .appDestinations(path: $path)
                .navigationDestination(for: JournalRoute.self) { route in
                    JournalView(onCapture: {
                        path = NavigationPath()
                        startCapture()
                    }, onOpenReel: openReel(sermon:), onOpenNotes: openNotes(sermon:query:), onOpenLibraryChapter: { chapter in
                        if let info = WCFChapter.chapter(chapter) {
                            path.append(LibraryRoute.entry(slug: "westminster-confession-of-faith", entryId: info.libraryEntryId))
                        }
                    }, initialSermon: route.sermonID,
                       initialLens: route == .scripture ? .scripture : .time, focusesSearch: route == .search,
                       onDeleted: sermonDeleted)
                }
        }
        .tint(.ccInk)
        .fullScreenCover(item: $capture, onDismiss: afterCapture) { model in
            CaptureView(model: model, onClose: { capture = nil }, onFinish: {
                draftAfterCapture = model.noteId
                capture = nil
            }, onImportSeveral: {
                importAfterCapture = true
                capture = nil
            })
        }
        .fullScreenCover(item: $batch, onDismiss: refresh) { model in
            BatchImportView(model: model, onClose: {
                parkedBatch = BatchImportDraft.exists() ? model : nil
                batch = nil
            }, onKeep: {
                ReminderScheduler.shared.refresh(in: context, keptSermon: true)
            }, onJournal: {
                batch = nil
                path.append(JournalRoute.journal)
            })
        }
        .fullScreenCover(item: $review, onDismiss: afterReview) { model in
            ReviewView(model: model, onClose: { review = nil }, onFinish: { outcome in
                // The sample's keep is the first-Sunday lesson's loop-done landing page (TKL-1167).
                // A discard leaves nothing to open.
                openAfterReview = outcome == .kept && !model.isSample ? model.noteId : nil
                review = nil
                // Only a kept sermon offers reminders: not the sample (TKL-1167), not a discard (TKL-1104).
                ReminderScheduler.shared.refresh(in: context, keptSermon: outcome == .kept && !model.isSample)
            }, onReopenCapture: { typing in
                review = nil
                pending = nil
                // Let the review's cover finish closing before the capture covers the tab.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { reopenCapture(typing: typing) }
            })
        }
        .fullScreenCover(item: $reelStart, onDismiss: refresh) { opening in
            LordsDayReelView(reel: reel, start: opening.position, resurfaced: opening.resurfaced, thisWeek: opening.thisWeek,
                             notesHighlight: opening.notesHighlight, allowsNetwork: scenePhase == .active,
                             editsCards: true, generator: makeGenerator(),
                             onPage: remember, onChanged: refresh, onDeleted: sermonDeleted, onClose: { reelStart = nil })
        }
        .sheet(isPresented: $showsCaptureSignIn, onDismiss: {
            auth.cancelCode()
            // The sheet closes itself once it has said who is signed in (TKL-1254); then the capture opens.
            guard let typing = captureAfterSignIn else { return }
            captureAfterSignIn = nil
            guard auth.phase.isSignedIn else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { startCapture(typing: typing) }
        }) {
            SignInSheet()
        }
        .onChange(of: auth.phase.isSignedIn) { _, signedIn in
            if signedIn { resumeParkedBatch(online: !offline) }
        }
        .sheet(item: $editingSermonNote) { note in
            EditSermonDetailsSheet(initial: SermonDetailsEdit(note: note)) { edit in
                try sync.lordsDayStore(in: context).updateDetails(edit, for: note)
                refresh()
            }
        }
        .onAppear(perform: refresh)
        #if DEBUG
        .task {
            // Screenshot hook: `-SeedSampleSermon YES` keeps the first-Sunday sample in the app's store (TKL-1167).
            if UserDefaults.standard.bool(forKey: "SeedSampleSermon") { seedSampleSermon() }
            // Screenshot hook: `-OpenJournal YES` pushes the journal on launch.
            if UserDefaults.standard.bool(forKey: "OpenJournal"), path.isEmpty { path.append(JournalRoute.journal) }
            // `-LordsDayStartCapture YES` taps Photograph notes: signed out, it asks to sign in first.
            if UserDefaults.standard.bool(forKey: "LordsDayStartCapture") { startCapture() }
            // `-LordsDayOpenReel N` opens the tab's own reel at sermon N's cover once the store has it (TKL-1115).
            if UserDefaults.standard.object(forKey: "LordsDayOpenReel") != nil {
                let n = UserDefaults.standard.integer(forKey: "LordsDayOpenReel")
                for _ in 0..<40 where !reel.sermons.indices.contains(n) {
                    try? await Task.sleep(for: .milliseconds(250))
                    refresh()
                }
                // `-LordsDayOpenReelPage P` opens it on that page instead (TKL-1114).
                let page = UserDefaults.standard.integer(forKey: "LordsDayOpenReelPage")
                if reel.sermons.indices.contains(n) { reelStart = ReelOpening(position: ReelPosition(sermon: n, page: page)) }
            }
        }
        #endif
        .onChange(of: reminder, initial: true) { _, route in
            guard let route else { return }
            reminder = nil
            openReminder(route)
        }
        .onChange(of: widgetLink, initial: true) { _, link in
            guard let link else { return }
            widgetLink = nil
            openWidgetLink(link)
        }
        .onChange(of: startsCapture, initial: true) { _, requested in
            guard requested else { return }
            startCapture()
            startsCapture = false
        }
        .onChange(of: isActive) { _, active in
            if active { refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onChange(of: sync.lastSyncedAt) { _, _ in
            refresh()
        }
        .onChange(of: observedNotes.map(\.updatedAt)) { _, _ in
            refresh()
        }
        .onChange(of: observedCards.map(\.updatedAt)) { _, _ in
            refresh()
        }
        .onChange(of: pending?.review.phase) { _, phase in
            // Drafting finished while the landing page was showing it.
            if phase != .drafting { refresh() }
        }
        .task {
            for await online in NetworkConnectivity.shared.onlineUpdates() {
                offline = !online
                resumeParkedBatch(online: online)
                if online, let pending, pending.review.retryWhenOnline, pending.review.canRetry {
                    pending.retry()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refresh()
        }
        .hotReload()   // hot reload: redraws when the engine swaps in new code (TKL-1269)
    }

    private var isSunday: Bool { calendar.component(.weekday, from: now) == 1 }

    private var landing: some View {
        // The first-Sunday sample never stands in for a Sunday (TKL-1167): the landing's state comes
        // from real notes only, and the sample's own review is reached from the checklist.
        let real = pending?.isSample == true ? nil : pending
        let draft = real.map(Self.draft(from:))
        let reading = real?.review.isDrafting ?? false
        let failed = real.map { model in
            !model.review.isDrafting && (model.failure != nil || !model.review.failedPages.isEmpty)
                && !model.review.unhandledUnreadPages.isEmpty
        } ?? false
        let realReel = reel.withoutSamples
        let thisWeek = realReel.thisWeek(today: now, calendar: calendar)
        let kind = LordsDayLanding.kind(isSunday: isSunday, hasThisWeeksSermon: thisWeek != nil,
                                        hasAnyKeptSermon: !realReel.sermons.isEmpty, isReadingNotes: reading,
                                        readFailed: failed, hasPendingReview: real != nil || status.reviewableReal,
                                        pendingReviewIsEmpty: real?.review.hasNothingToKeep ?? false,
                                        waitingForNetwork: real?.review.retryWhenOnline ?? false)
        let emptyReviewWaiting = LordsDayLanding.showsEmptyReviewNote(
            kind: kind, hasPendingReview: real != nil, pendingReviewIsEmpty: real?.review.hasNothingToKeep ?? false)
        // Once a real sermon is here (kept on another phone and synced), the sample steps aside.
        let shownReel = kind == .firstSunday || realReel.sermons.isEmpty ? reel : realReel
        return LordsDayLandingView(
            reel: shownReel, kind: kind, today: now, isSunday: isSunday, offline: offline,
            memory: memory, draft: draft, emptyReviewWaiting: emptyReviewWaiting,
            calendar: calendar,
            // The landing may show the reel without the sample; open the same sermon in the full reel.
            onOpenReel: { reelStart = ReelOpening(position: reel.reanchor($0, from: shownReel)) },
            onEditSermon: { noteId in
                if let note = try? sync.lordsDayStore(in: context).note(id: noteId) {
                    editingSermonNote = note
                }
            },
            onJournal: { path.append(JournalRoute.journal) },
            onSearchJournal: { path.append(JournalRoute.search) },
            onScriptureLens: { path.append(JournalRoute.scripture) },
            onOpenSermon: openReel(sermon:),
            onCapture: { startCapture() },
            onType: { startCapture(typing: true) },
            onTryIt: tryWithSamplePage,
            firstSunday: firstSunday,
            onOpenReview: openPendingReview,
            onRetry: { pending?.retry() },
            onRefresh: {
                await sync.refresh()
                refresh()
            }
        )
    }

    static func draft(from model: ReviewModel) -> LandingDraft {
        let review = model.review
        let kept = review.cards.filter(\.kept)
        return LandingDraft(
            title: model.title, passage: model.passage, preacher: model.preacher,
            dateCaps: model.serviceDate.formatted(.dateTime.month(.abbreviated).day()).uppercased(),
            pageCount: review.pageCount, pagesRead: review.readPages.count, progress: review.progress,
            arrived: kept.map { $0.kind == .verse ? ($0.verseRef.map(Self.readable) ?? "") : $0.words }.filter { !$0.isEmpty },
            cardCount: kept.count, failedPage: review.failedPages.min() ?? review.unhandledUnreadPages.first
        )
    }

    private static func readable(_ ref: String) -> String {
        ref.contains(".") ? parseOsisBibleReference(ref) : ref
    }

    private func makeStoreProvider() -> @MainActor () -> LordsDayStore {
        { [sync, context] in sync.lordsDayStore(in: context) }
    }

    /// The capture resumes the note `ReviewModel.reopenCapture` made active, photos and all.
    private func reopenCapture(typing: Bool) {
        let model = CaptureModel(context: context, storeProvider: makeStoreProvider())
        model.typingReplacesPages = typing
        model.startsTyping = typing
        capture = model
    }

    private func startCapture(typing: Bool = false) {
        if auth.isConfigured && !auth.phase.isSignedIn && !OnlineReplayGenerator.isOn {
            captureAfterSignIn = typing
            showsCaptureSignIn = true
            return
        }
        let model = CaptureModel(context: context, storeProvider: makeStoreProvider())
        model.startsTyping = typing
        capture = model
    }

    /// The journal opens the same reel as the landing page, at that sermon on the
    /// card last read there (TKL-1085 pass 2). Closing it returns to the journal,
    /// which stays pushed with its filters and scroll.
    private func openReminder(_ route: ReminderRoute) {
        guard let id = route.sermonID else {
            path = NavigationPath()
            reelStart = nil
            return
        }
        refresh()
        guard let index = reel.index(of: id) else { return }
        if route.kind == .resurfaced {
            // The earlier sermon opens directly in the reel at the line, not in this week's stack (TKL-1073).
            path = NavigationPath()
            let page = min(max(1, route.page ?? 1), reel.sermons[index].pageCount - 1)
            let position = ReelPosition(sermon: index, page: page)
            let thisWeek = reel.thisWeek(today: Date(), calendar: calendar).flatMap { reel.opening(sermon: $0.id, memory: memory) }
            reelStart = ReelOpening(position: position, resurfaced: position, thisWeek: index == thisWeek?.sermon ? nil : thisWeek)
        } else if let page = route.page {
            path = NavigationPath()
            reelStart = ReelOpening(position: ReelPosition(sermon: index, page: min(max(0, page), reel.sermons[index].pageCount - 1)))
        }
    }

    /// A widget's place (TKL-1158). Whatever cover or sheet is up, here or on the
    /// Catechism tab, gives way first; a catechism widget's link only closes this tab's.
    private func openWidgetLink(_ link: WidgetLink) {
        capture = nil; batch = nil; review = nil; reelStart = nil; editingSermonNote = nil
        path = NavigationPath()
        if case .catechismChild = link { return }
        if case .addChild = link { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            refresh()
            switch link {
            case .lordsDayCard(let id, _):
                guard let index = reel.index(of: id), let page = link.reelPage else { return }
                reelStart = ReelOpening(position: ReelPosition(sermon: index, page: min(page, reel.sermons[index].pageCount - 1)))
            case .lordsDayReview(let id):
                // Kept since the widget last drew: its sermon is in the reel now.
                if reel.index(of: id) != nil { openReel(sermon: id) } else { openReview(noteId: id) }
            case .lordsDayCapture:
                startCapture()
            case .catechismChild, .addChild:
                break
            }
        }
    }

    private func openReel(sermon id: UUID) {
        refresh()
        guard let position = reel.opening(sermon: id, memory: memory) else { return }
        reelStart = ReelOpening(position: position)
    }

    /// A journal hit in the notes (TKL-1231): the reel on the notes page holding it, its words highlighted;
    /// where the sermon was last read when no notes page holds it.
    private func openNotes(sermon id: UUID, query: String) {
        refresh()
        guard let index = reel.index(of: id) else { return }
        guard let page = reel.sermons[index].notesPageIndex(holding: query) else { return openReel(sermon: id) }
        reelStart = ReelOpening(position: ReelPosition(sermon: index, page: page),
                                notesHighlight: ReelNotesHighlight(sermon: id, page: page, query: query))
    }

    private func remember(_ sermon: ReelSermon, _ page: Int) {
        memory.remember(page: page, for: sermon.id)
        UserDefaults.standard.set(memory.stored, forKey: Self.memoryKey)
    }

    private func sermonDeleted(_ id: UUID) {
        memory.forget(id)
        UserDefaults.standard.set(memory.stored, forKey: Self.memoryKey)
        refresh()
        ReminderScheduler.shared.refresh(in: context)
    }

    static let memoryKey = "LordsDayStackMemory"

    /// "Try it with a sample page" (TKL-1167): the real review on the bundled page, drafted by
    /// replaying recorded drafts. No network call, no model.
    private func tryWithSamplePage() {
        if let pending, pending.isSample { review = pending; return }
        guard let model = try? FirstSundaySample.session(context: context, storeProvider: makeStoreProvider()) else { return }
        model.startIfNeeded()
        pending = model
        review = model
    }

    #if DEBUG
    private func seedSampleSermon() {
        let store = sync.lordsDayStore(in: context)
        guard ((try? context.fetch(FetchDescriptor<LordsDayNote>(predicate: #Predicate { $0.isSample }))) ?? []).isEmpty else { return }
        let note = LordsDayNote(serviceDate: CaptureModel.lastSunday(onOrBefore: Date()), passageRef: "Revelation 2:8-11",
                                sermonTitle: FirstSundaySample.title, isSample: true)
        try? store.save(note)
        try? store.keepCards(FixtureCardsGenerator.firstSunday.pages[0].compactMap { card in
            guard let kind = CardKind(rawValue: card.kind) else { return nil }
            return KeptCard(kind: kind, body: card.text ?? "", verseRef: card.osis, attribution: card.attribution, editedByUser: false)
        }, for: note)
        refresh()
    }
    #endif

    /// The sample's review always replays; every other note is read by the model.
    private func generator(for note: LordsDayNote) -> CardsGenerator {
        note.isSample ? FixtureCardsGenerator.firstSunday : makeGenerator()
    }

    /// Capture drafts and reviews are app-private, so the widget learns which note waits on
    /// review from the App Group, and redraws whenever the tab's notes or cards change (TKL-1158).
    /// `cardCount` is how many cards that review drafted, for "6 to review" (TKL-1159).
    static func publishForWidget(pendingReview: UUID?, cardCount: Int? = nil) {
        let defaults = UserDefaults(suiteName: sharedAppGroupID)
        if defaults?.string(forKey: LordsDayWidgetTimeline.pendingReviewKey) != pendingReview?.uuidString {
            defaults?.set(pendingReview?.uuidString, forKey: LordsDayWidgetTimeline.pendingReviewKey)
        }
        let count = pendingReview == nil ? nil : cardCount
        if defaults?.object(forKey: LordsDayWidgetTimeline.pendingReviewCountKey) as? Int != count {
            defaults?.set(count, forKey: LordsDayWidgetTimeline.pendingReviewCountKey)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "LordsDayWidget")
    }

    /// A batch whose read was requested and stopped (offline, signed out) resumes with the import
    /// closed; one never opened this launch is loaded from its saved state first.
    private func resumeParkedBatch(online: Bool) {
        guard online, batch == nil, BatchImportDraft.exists() else { return }
        if parkedBatch == nil {
            parkedBatch = try? BatchImportModel(context: context, storeProvider: makeStoreProvider(), generator: makeGenerator())
        }
        parkedBatch?.resumeReading(online: online, signedIn: auth.phase.isSignedIn)
    }

    private func makeGenerator() -> CardsGenerator {
        if OnlineReplayGenerator.isOn { return OnlineReplayGenerator() }
        return LiveCardsGenerator(accessToken: { [auth] forceRefresh in
            await auth.accessToken(forceRefresh: forceRefresh)
        })
    }

    /// Finishing a capture starts reading the notes; the landing page shows it, and a tap opens the review.
    private func afterCapture() {
        refresh()
        if importAfterCapture {
            importAfterCapture = false
            // An untouched capture leaves nothing behind; one with pages stays saved to resume.
            batch = parkedBatch ?? (try? BatchImportModel(context: context, storeProvider: makeStoreProvider(), generator: makeGenerator()))
            parkedBatch = nil
            return
        }
        guard let id = draftAfterCapture else { return }
        draftAfterCapture = nil
        guard let note = try? sync.lordsDayStore(in: context).note(id: id) else { return }
        let model = ReviewModel.session(for: note, context: context, storeProvider: makeStoreProvider(), generator: makeGenerator())
        model.startIfNeeded()
        pending = model
    }

    /// Keeping a sermon opens it on its cover, whatever its service date (TKL-1237): an earlier
    /// Sunday caught up on isn't this week's stack, so the landing page alone would look unchanged.
    /// A discarded review leaves nothing in the reel, so it just returns to the landing page.
    private func afterReview() {
        refresh()
        guard let id = openAfterReview else { return }
        openAfterReview = nil
        guard let position = reel.openingAfterKeeping(id) else { return }
        let thisWeek = reel.thisWeek(today: now, calendar: calendar).flatMap { reel.opening(sermon: $0.id, memory: memory) }
        reelStart = ReelOpening(position: position, thisWeek: thisWeek?.sermon == position.sermon ? nil : thisWeek)
    }

    private func openPendingReview() {
        if let pending { review = pending; return }
        guard let first = status.pendingReviews.first else { return }
        openReview(noteId: first.id)
    }

    private func openReview(noteId: UUID) {
        guard let note = try? sync.lordsDayStore(in: context).note(id: noteId) else { return }
        review = ReviewModel.session(for: note, context: context, storeProvider: makeStoreProvider(), generator: generator(for: note))
    }

    private func refresh() {
        now = Date()
        let store = sync.lordsDayStore(in: context)
        // A real sermon synced from another phone replaces the sample here too (TKL-1167),
        // before the status reads pending reviews, so it never lists the removed sample (TKL-1176).
        try? store.removeSampleIfRealSermonKept()
        status = CaptureStatus(context: context, now: now, calendar: calendar)
        reel = (try? LordsDayReel(store: store, today: now, calendar: calendar)) ?? LordsDayReel(testSermonPageCounts: [])
        memory = LordsDayStackMemory(stored: UserDefaults.standard.dictionary(forKey: Self.memoryKey) as? [String: Int] ?? [:])
        firstSunday = (try? FirstSundayProgress(store: store)) ?? FirstSundayProgress(drafted: false, kept: false)
        // A review with cards to keep comes before one that drafted nothing (TKL-1103).
        let shown = status.pendingReviews.first { item in
            ReviewModel.activeSessionIds.contains(item.id)
                || !((try? LordsDayReview.load(noteId: item.id))?.hasNothingToKeep ?? false)
        } ?? status.pendingReviews.first
        if let first = shown, let note = try? store.note(id: first.id) {
            pending = ReviewModel.session(for: note, context: context, storeProvider: makeStoreProvider(), generator: generator(for: note))
        } else {
            pending = nil
        }
        let drafted = shown.flatMap { try? LordsDayReview.load(noteId: $0.id) }?.cards.count
        Self.publishForWidget(pendingReview: shown?.id, cardCount: drafted.flatMap { $0 > 0 ? $0 : nil })
        // Keep the newest real sermon's verse texts saved in the App Group after sync or edits (TKL-1209).
        if let newest = reel.withoutSamples.sermons.first {
            let cards = newest.cards
            Task { await KeptVerseTexts.save(for: cards) }
        }
        Task {
            let online = await NetworkConnectivity.shared.isOnline()
            offline = !online
            if online, let pending, pending.review.retryWhenOnline, pending.review.canRetry {
                pending.retry()
            }
        }
    }
}

/// Where the reel opens.
private struct ReelOpening: Identifiable {
    let id = UUID()
    let position: ReelPosition
    /// A resurfaced line's page (TKL-1073): that card wears "From an earlier Sunday".
    var resurfaced: ReelPosition?
    /// Where "This week" in the top bar goes back to.
    var thisWeek: ReelPosition?
    /// A journal search's words on the notes page opened from it (TKL-1231).
    var notesHighlight: ReelNotesHighlight?
}

private struct PendingReviewItem: Identifiable, Equatable {
    let id: UUID
    let label: String
    var isSample = false
}

/// What the tab says about notes waiting to be finished or reviewed.
private struct CaptureStatus {
    var resumable = false
    /// All pending reviews, newest first, each addressable by its saved note id so
    /// a newer review (even one with zero cards) never hides an older saved review.
    var pendingReviews: [PendingReviewItem] = []
    var reviewable: Bool { !pendingReviews.isEmpty }
    /// A real note waits for review; the sample's doesn't change the landing's state (TKL-1167).
    var reviewableReal: Bool { pendingReviews.contains { !$0.isSample } }
    var savedLine: String?

    init() {}

    @MainActor init(context: ModelContext, now: Date, calendar: Calendar) {
        resumable = (try? CaptureDraft.activeNoteId()) != nil
        let store = LordsDayStore(context: context)
        let pending = (try? store.pendingReviewNotes(activeSessionIds: ReviewModel.activeSessionIds)) ?? []
        pendingReviews = pending.map { note in
            let date = note.serviceDate.formatted(.dateTime.month(.abbreviated).day())
            let heading = SermonHeading(note: note, date: date)
            let label = heading.hasSermonName ? "\(heading.headline) · \(date)" : date
            return PendingReviewItem(id: note.id, label: label, isSample: note.isSample)
        }
        guard let note = pending.first ?? (try? store.currentWeek(on: now, calendar: calendar)) else { return }
        let pages = CaptureDraft.savedPageCount(noteId: note.id)
        let what = pages > 0 ? "\(pages) page\(pages == 1 ? "" : "s")" : "typed notes"
        let date = note.serviceDate.formatted(.dateTime.weekday(.wide).day().month())
        let heading = SermonHeading(note: note, date: date)
        savedLine = "Saved: \(heading.hasSermonName ? "\(heading.headline), \(date)" : date) · \(what)."
    }
}
