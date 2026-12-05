// App shell: three tabs, Today · Catechism · The Lord's Day (TKL-825), behind
// a plain ZStack, kept mounted so each tab's own navigation state survives
// switching, with the prototype's floating bar (FloatingTabBarView)
// overlaid on top. A real TabView was tried first, but even with its system
// tab bar hidden via .toolbar(.hidden, for: .tabBar), the hidden bar kept
// consuming taps in its own screen-edge strip — e.g. a CTA sitting flush against the bottom (ignoresSafeArea) would register on
// whichever hidden native tab item shared its coordinates instead of its own
// action. The ZStack avoids a system tab bar existing at all, so there's
// nothing hidden-but-still-tappable underneath. Visibility is a property of
// whatever screen is on top, not of which tab it's pushed on:
// immersive/chrome-free screens (Session, Prayer, etc.) opt out via
// .hidesFloatingTabBar() so they read the same whether reached from their
// home tab or deep-linked from another tab's navigationDestination(for:).
import SwiftUI
import SwiftData
import DomainKit

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Query private var children: [LocalChild]
    @Query private var sermons: [LordsDayNote]
    @Query private var reminderCards: [NoteCard]
    @Environment(\.scenePhase) private var scenePhase
    @State private var lordsDayReminder: ReminderRoute?
    /// A widget tap (TKL-1158), handed to the tab it opens.
    @State private var lordsDayLink: WidgetLink?
    @State private var catechismLink: WidgetLink?
    @State private var reminderAsk: ReminderAsk?
    private let reminderScheduler = ReminderScheduler.shared
    @AppStorage("didCompleteOnboarding") private var didCompleteOnboarding = false
    @State private var showsSignIn = false
    @State private var showsGuestMerge = false
    @State private var startsCapture = false
    @State private var selected: RootTab = RootView.initialTab
    @State private var todayPath = NavigationPath()
    @State private var catechismPath = NavigationPath()
    @State private var lordsDayPath = NavigationPath()

    // Since all tabs stay mounted, each tracks its own "does my top
    // screen want the bar hidden" independently — a single shared flag would
    // let a hidden request from an inactive tab hide the bar for whichever
    // tab is actually on screen.
    @State private var todayHidesBar = false
    @State private var catechismHidesBar = false
    @State private var lordsDayHidesBar = false

    private var isTabBarVisible: Bool {
        switch selected {
        case .today: return !todayHidesBar
        case .catechism: return !catechismHidesBar
        case .lordsDay: return !lordsDayHidesBar
        }
    }

    var body: some View {
        Group {
            if shouldShowOnboarding {
                OnboardingView(
                    existingNames: children.map(\.name),
                    onBegin: beginCatechism,
                    onSermon: beginSermon,
                    onSignIn: auth.isConfigured ? { showsSignIn = true } : nil
                )
            } else {
                tabs
            }
        }
        .onOpenURL { WidgetLinkRouter.shared.open($0) }
        .onChange(of: WidgetLinkRouter.shared.pending, initial: true) { _, link in
            guard let link else { return }
            WidgetLinkRouter.shared.pending = nil
            openWidgetLink(link)
        }
        .task {
            #if DEBUG
            if fireReminderForScreenshots() { return }
            #endif
            reminderScheduler.refresh(in: modelContext)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshReminders() }
        }
        .onChange(of: sermons.map(\.updatedAt)) { _, _ in refreshReminders() }
        .onChange(of: reminderCards.map(\.updatedAt)) { _, _ in refreshReminders() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshReminders()
        }
        .onChange(of: reminderScheduler.route, initial: true) { _, route in
            guard let route else { return }
            #if DEBUG
            if UserDefaults.standard.string(forKey: "FireReminder") == nil { didCompleteOnboarding = true }
            #else
            didCompleteOnboarding = true
            #endif
            if route.kind == .catechism {
                selected = .catechism
            } else {
                selected = .lordsDay
                lordsDayReminder = route
            }
            reminderScheduler.route = nil
        }
        // The reminders ask follows the first kept week (TKL-1073), once the review's cover has gone.
        .onChange(of: reminderScheduler.ask, initial: true) { _, ask in
            guard let ask else { return reminderAsk = nil }
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                if reminderScheduler.ask == ask { reminderAsk = ask }
            }
        }
        .sheet(item: $reminderAsk, onDismiss: { reminderScheduler.declineAsk() }) { ask in
            ReminderAskSheet(ask: ask)
        }
        .sheet(isPresented: $showsSignIn, onDismiss: {
            auth.cancelCode()
            if sync.pendingGuestMerge != nil && !sync.isSettingsPresenting {
                showsGuestMerge = true
            }
        }) {
            OnboardingSignInView()
        }
        .fullScreenCover(isPresented: $showsGuestMerge) {
            GuestDataMergeHostView(onDone: { showsGuestMerge = false })
        }
        .onChange(of: sync.pendingGuestMerge, initial: true) { _, pending in
            if pending == nil {
                showsGuestMerge = false
            } else if !showsSignIn && !sync.isSettingsPresenting {
                showsGuestMerge = true
            }
        }
        .onChange(of: hasLocalHistory, initial: true) { _, hasHistory in
            #if DEBUG
            if UserDefaults.standard.string(forKey: "FireReminder") != nil { return }
            #endif
            if hasHistory { didCompleteOnboarding = true }
        }
        .onChange(of: auth.phase.isSignedIn, initial: true) { _, signedIn in
            if signedIn {
                didCompleteOnboarding = true
                showsSignIn = false
            }
        }
        .hotReload()   // hot reload: redraws when the engine swaps in new code (TKL-1269)
    }

    /// Every widget opens the app at the place it shows (TKL-1158). Both tabs hear
    /// every link, so the one not opened closes whatever sheet or cover it had up.
    private func openWidgetLink(_ link: WidgetLink) {
        widgetLog.log("root follows \(link.url.absoluteString, privacy: .public)")
        didCompleteOnboarding = true
        switch link {
        case .lordsDayCard, .lordsDayReview, .lordsDayCapture: selected = .lordsDay
        case .catechismChild, .addChild: selected = .catechism
        }
        lordsDayLink = link
        catechismLink = link
    }

    private func refreshReminders() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "FireReminder") != nil { return }
        #endif
        reminderScheduler.refresh(in: modelContext)
    }

    private var shouldShowOnboarding: Bool {
        #if DEBUG
        let args = UserDefaults.standard
        if args.string(forKey: "OnboardingPage") != nil { return !didCompleteOnboarding }
        if ["StartTab", "OpenSheet", "SeedChildren", "SeedSermonWeek", "SeedOutsideVerse", "FireReminder"].contains(where: { args.object(forKey: $0) != nil }) {
            return false
        }
        #endif
        return !didCompleteOnboarding && !hasLocalHistory && !auth.phase.isSignedIn
    }

    private var hasLocalHistory: Bool { !children.isEmpty || !sermons.isEmpty }

    private func beginCatechism(name: String) -> Bool {
        guard !didCompleteOnboarding else { return true }
        do {
            try sync.progressStore(in: modelContext).addChild(name: name)
            todayPath.append(LibraryRoute.session(programSlug: PROGRAMS[0].slug, questionNumber: 1))
            selected = .today
            didCompleteOnboarding = true
            return true
        } catch {
            return false
        }
    }

    private func beginSermon() {
        selected = .lordsDay
        startsCapture = true
        didCompleteOnboarding = true
    }

    private var tabs: some View {
        ZStack {
            TodayView(path: $todayPath, openTab: { selected = $0 }, startCapture: beginSermon)
                .onHidesFloatingTabBarChange { todayHidesBar = $0 }
                .opacity(selected == .today ? 1 : 0)
                .allowsHitTesting(selected == .today)
            CatechismTabView(path: $catechismPath, widgetLink: $catechismLink)
                .onHidesFloatingTabBarChange { catechismHidesBar = $0 }
                .opacity(selected == .catechism ? 1 : 0)
                .allowsHitTesting(selected == .catechism)
            LordsDayTabView(
                path: $lordsDayPath, isActive: selected == .lordsDay, startsCapture: $startsCapture,
                reminder: $lordsDayReminder, widgetLink: $lordsDayLink
            )
                .onHidesFloatingTabBarChange { lordsDayHidesBar = $0 }
                .opacity(selected == .lordsDay ? 1 : 0)
                .allowsHitTesting(selected == .lordsDay)
        }
        .overlay {
            if isTabBarVisible {
                FloatingTabBarView(selected: $selected)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isTabBarVisible)
        #if DEBUG
        .task {
            seedChildrenForScreenshots()
            seedSermonWeekForScreenshots()
        }
        .onChange(of: sync.activeSubject, initial: true) { _, subject in
            guard subject != nil else { return }
            runSyncTestActionIfConfigured()
        }
        #endif
    }

    private static var initialTab: RootTab {
        #if DEBUG
        // Screenshot hook: `-StartTab today|catechism|lordsDay`.
        if let raw = UserDefaults.standard.string(forKey: "StartTab"), let tab = RootTab(rawValue: raw) {
            return tab
        }
        #endif
        return .today
    }

    #if DEBUG
    private func fireReminderForScreenshots() -> Bool {
        guard let raw = UserDefaults.standard.string(forKey: "FireReminder"),
              let kind = PlannedReminder.Kind(rawValue: raw) else { return false }
        let calendar = Calendar.current
        let sunday = lastSunday(onOrBefore: Date(), calendar: calendar)
        let earlier = calendar.date(byAdding: .day, value: -7, to: sunday)!
        let store = LordsDayStore(context: modelContext)
        if !UserDefaults.standard.bool(forKey: "FireReminderWithoutNotes") {
            _ = SampleSermonWeek.seed(container: modelContext.container, today: sunday, calendar: calendar)
        }
        let note = LordsDayNote(serviceDate: earlier, passageRef: "Romans 8:28–30", sermonTitle: "The Golden Chain")
        try? store.save(note)
        try? store.keepCards([
            KeptCard(kind: .keyPoint, body: "God’s purpose, not my circumstances, decides what is good.",
                     verseRef: nil, attribution: nil, editedByUser: false)
        ], for: note)
        if let journal = try? LordsDayJournal(store: store, calendar: calendar) {
            let settings = ReminderSettings(weekday: .init(hour: 9), saturday: .init(hour: 9), catechism: .init(hour: 17))
            let plan = ReminderPlanner.plan(settings: settings, now: sunday, calendar: calendar, entries: journal.entries)
            if let request = plan.first(where: { $0.kind == kind }) {
                reminderScheduler.fire(request, calendar: calendar)
            }
        }
        return true
    }

    /// Screenshot hook: `-SeedChildren "Samuel:9:WSC,Thomas:4:CfYC"` adds those
    /// children at those questions of those catechisms (default the Shorter
    /// Catechism), only when there are none.
    private func seedChildrenForScreenshots() {
        guard let spec = UserDefaults.standard.string(forKey: "SeedChildren") else { return }
        let store = LocalProgressStore(context: modelContext)
        guard store.todayChildren().isEmpty else { return }
        for seed in ChildCatechism.parseSeed(spec) {
            _ = try? store.addChild(name: seed.name, catechismId: seed.program.contentId.rawValue, startingQuestion: seed.question)
        }
    }

    /// Screenshot hook: `-SeedSermonWeek YES` saves the sample week (last Sunday's
    /// notes and six kept cards) to the app's own store, only when it has no notes.
    /// `-FreshLordsDayStore YES` first clears every Lord's Day note left by an earlier run
    /// (TKL-1162: UI tests share one simulator store, so a leftover note skipped the seed).
    private func seedSermonWeekForScreenshots() {
        var empty = sermons.isEmpty
        if UserDefaults.standard.bool(forKey: "FreshLordsDayStore") {
            SampleSermonWeek.clearLordsDay(container: modelContext.container)
            empty = true
        }
        if UserDefaults.standard.bool(forKey: "SeedOutsideVerse"), empty { seedOutsideVerse(); return }
        guard UserDefaults.standard.bool(forKey: "SeedSermonWeek"), empty else { return }
        let sample = SampleSermonWeek.seed(container: modelContext.container)
        if UserDefaults.standard.bool(forKey: "SeedSameDaySermon") {
            SampleSermonWeek.seedSameDayCompanion(container: modelContext.container, sample: sample)
        }
    }

    /// Screenshot hook (TKL-1184): `-SeedOutsideVerse YES` keeps last Sunday's sermon with a verse card
    /// the bundle doesn't hold (Psalm 71:19) through the real keep path, which fetches and saves its
    /// text to the App Group for the widget.
    private func seedOutsideVerse() {
        let store = LordsDayStore(context: modelContext)
        let note = LordsDayNote(serviceDate: lastSunday(onOrBefore: Date(), calendar: .current), passageRef: "Exodus 20:1-11",
                                sermonTitle: "Summary of the First Table of the Law", preacher: "Rev. J. Reid")
        try? store.save(note)
        let kept = [KeptCard(kind: .verse, body: "", verseRef: "Ps.71.19", attribution: nil, editedByUser: false)]
        try? store.keepCards(kept, for: note)
        Task { await KeptVerseTexts.save(for: kept) }
    }

    /// Two-simulator sync proof hooks (TKL-1068, TKL-1069):
    /// - `-SyncTestAddChild "Samuel:1"` adds that child on WSC and advances N questions once signed in.
    /// - `-SyncTestEditLatestNoteTitle "<title>"` updates the latest live sermon note's title through `sync.lordsDayStore`.
    private func runSyncTestActionIfConfigured() {
        if let spec = UserDefaults.standard.string(forKey: "SyncTestAddChild") {
            let bits = spec.split(separator: ":").map(String.init)
            if let name = bits.first, !name.isEmpty {
                let advances = Int(bits.dropFirst().first ?? "1") ?? 1
                let store = sync.progressStore(in: modelContext)
                if !store.todayChildren().contains(where: { $0.name == name }),
                   let child = try? store.addChild(name: name) {
                    try? store.selectChild(childId: child.id)
                    _ = store.resumeOrStartTrack(childId: child.id, catechismId: "WSC")
                    for _ in 0..<max(0, advances) {
                        _ = store.advanceQuestion(childId: child.id, catechismId: "WSC", totalQuestions: PROGRAMS[0].totalQuestions)
                    }
                }
            }
        }
        if let newTitle = UserDefaults.standard.string(forKey: "SyncTestEditLatestNoteTitle"), !newTitle.isEmpty {
            let store = sync.lordsDayStore(in: modelContext)
            if let latest = try? modelContext.fetch(FetchDescriptor<LordsDayNote>())
                .filter({ $0.deletedAt == nil })
                .max(by: { $0.updatedAt < $1.updatedAt }),
               latest.sermonTitle != newTitle {
                try? store.update(latest) { $0.sermonTitle = newTitle }
            }
        }
    }
    #endif
}
