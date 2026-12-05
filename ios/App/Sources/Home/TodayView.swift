// Today (TKL-825, approved prototype TKL-885): the one thing to do now. One
// primary card chosen by DomainKit's planToday, then "Also today", and an
// avatar opening Settings. A new guest gets only the two pillars. Its look is
// the prototype's (TKL-938); check changes with ios/scripts/prototype-shots.
//
// The sermon side comes from the Lord's Day store (TKL-859): this week's
// sermon stack's current card (cards aren't tied to days, TKL-1062/TKL-941),
// or on a Sunday with no notes yet, "photograph your notes", which opens the
// camera (TKL-860) on the Lord's Day tab. The prototype's
// "Share this week's line" strip is not built yet.
//
// A long press on a child (the hero or their row) offers Edit, the same sheet
// as Settings → Children → Edit; a tap still starts the session (TKL-1214).
//
// The last row of "Also today" (or a single row under the pillars on the
// empty Today) is the family's Bible reading: their next chapter, opening the
// verse reader on it (TKL-1220, approved design TKL-1219).
import SwiftUI
import SwiftData
import DomainKit

struct TodayView: View {
    @Binding var path: NavigationPath
    let openTab: (RootTab) -> Void
    /// Opens the Lord's Day tab with the notes camera up.
    let startCapture: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(SyncService.self) private var sync
    // Observed only so Today re-renders when children or progress change.
    @Query private var observedChildren: [LocalChild]
    @Query private var observedTracks: [ChildCatechismTrack]
    @Query private var observedSettings: [ProgressSettings]
    @Query private var observedNotes: [LordsDayNote]
    @Query private var observedCards: [NoteCard]
    @Query private var observedReading: [FamilyReadingState]
    @Environment(\.scenePhase) private var scenePhase
    /// Bumped when the day may have changed, so the sermon card follows the calendar.
    @State private var clockTick = 0

    @State private var showsSettings = false
    @State private var showsAddChild = false
    @State private var showsSessionError = false
    @State private var editingChild: EditingChild?

    private var store: LocalProgressStore { sync.progressStore(in: modelContext) }

    private var familyReading: FamilyReadingRow {
        #if DEBUG
        if let fixture = Self.familyReadingFixture { return fixture }
        #endif
        let place = store.familyReading()
        return familyReadingRow(
            lastChapter: place?.lastChapter, lastDay: place?.lastDay, today: familyReadingDay(Date())
        )
    }

    #if DEBUG
    /// `-FamilyReadingFixture first|mid|done`: the Bible row in that state
    /// (prototype: nothing read; Genesis 2 read yesterday; Genesis 3 read today).
    private static var familyReadingFixture: FamilyReadingRow? {
        let today = familyReadingDay(Date())
        switch UserDefaults.standard.string(forKey: "FamilyReadingFixture") {
        case "first": return familyReadingRow(lastChapter: nil, lastDay: nil, today: today)
        case "mid": return familyReadingRow(lastChapter: "Gen.2", lastDay: "2000-01-01", today: today)
        case "done": return familyReadingRow(lastChapter: "Gen.3", lastDay: today, today: today)
        default: return nil
        }
    }
    #endif

    private var plan: TodayPlan {
        let memory = LordsDayStackMemory(
            stored: UserDefaults.standard.dictionary(forKey: LordsDayTabView.memoryKey) as? [String: Int] ?? [:]
        )
        let sermon = LordsDayStore(context: modelContext).todaySermon(stackMemory: memory)
        return planToday(TodayInput(
            children: store.todayChildren(), activeChildId: store.activeChildId,
            sermonDay: sermon.day, sundayCaptureDue: sermon.sundayCaptureDue,
            familyReading: familyReading
        ))
    }

    var body: some View {
        let _ = observedChildren.map(\.updatedAt)
        let _ = observedTracks.map(\.updatedAt)
        let _ = observedSettings.first?.activeChildId
        let _ = observedNotes.map(\.updatedAt)
        let _ = observedCards.map(\.updatedAt)
        let _ = observedReading.map(\.updatedAt)
        let _ = clockTick
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    switch plan {
                    case .empty:
                        emptyState
                        storageLine.padding(.top, 20)
                    case .plan(let primary, let also):
                        hero(primary)
                        if !also.isEmpty {
                            Text("Also today")
                                .chapelCaps()
                                .padding(.top, ChapelSpace.xl)
                                .padding(.bottom, ChapelSpace.s)
                            TodayList(items: also, row: row)
                        }
                        storageLine.padding(.top, ChapelSpace.l)
                    }
                }
                .padding(.horizontal, ChapelSpace.gutter)
                .padding(.bottom, 100) // clears the floating tab bar
                .frame(maxWidth: 704)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await sync.refresh() }
            // Scrolled content stops under the status bar, as in the prototype.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background(Color.ccPaper)
            }
            .background(Color.ccPaper)
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations(path: $path)
        }
        .tint(.ccInk)
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .sheet(isPresented: $showsAddChild) { AddChildView() }
        .sheet(item: $editingChild) { EditChildView(childId: $0.id) }
        // Back from the Lord's Day tab, its stack may sit on another card.
        .onAppear { clockTick += 1 }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { clockTick += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            clockTick += 1
        }
        #if DEBUG
        // Screenshot hook: `-OpenSheet settings|addChild` opens that sheet on Today.
        .onAppear {
            switch UserDefaults.standard.string(forKey: "OpenSheet") {
            case "settings": showsSettings = true
            case "addChild": showsAddChild = true
            default: break
            }
        }
        // `-FamilyReadingOpen YES` taps the Bible row: the reader on the
        // family's next chapter (with `-ProofTextReaderCard verse|end`, at that card).
        .task {
            guard UserDefaults.standard.bool(forKey: "FamilyReadingOpen") else { return }
            try? await Task.sleep(for: .milliseconds(300))
            path.append(ScriptureRoute.reader(.familyReading(chapterOsis: familyReading.chapterToOpen)))
        }
        // `-TodayEditChild <name>` opens that child's Edit, as choosing Edit in
        // the long-press menu on their row does (TKL-1214). It waits a moment
        // for `-SeedChildren`, which the root view adds as it appears.
        .task {
            guard let name = UserDefaults.standard.string(forKey: "TodayEditChild") else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if let child = store.todayChildren().first(where: { $0.name == name }) {
                editingChild = EditingChild(id: child.id)
            }
        }
        #endif
        .alert("Couldn’t start practice", isPresented: $showsSessionError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The child selection couldn’t be saved. Please try again.")
        }
        .hotReload()   // hot reload: redraws when the engine swaps in new code (TKL-1269)
    }

    // MARK: header

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE · d MMMM" // "Thursday · 21 November"
        return f
    }()

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: ChapelSpace.xs) {
                Text(Self.dateFormatter.string(from: Date()))
                    .chapelCaps()
                Text("Today")
                    .font(.ccTitle)
                    .tracking(0.25)
                    .foregroundStyle(.ccInk)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            Button { showsSettings = true } label: {
                PersonIcon(color: .ccInk)
                    .frame(width: 18, height: 18)
                    .frame(width: ChapelSize.avatar, height: ChapelSize.avatar)
                    .background(Color.ccFill, in: Circle())
                    .contentShape(Circle().inset(by: -3)) // a 44pt target
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(.top, ChapelSpace.s)
        .padding(.bottom, ChapelSpace.l)
    }

    /// Nothing syncs yet, so this is true for everyone (signed-in is TKL-930).
    private var storageLine: some View {
        Text("On this iPhone")
            .font(.ccUI(13))
            .foregroundStyle(.ccInk3)
    }

    // MARK: empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: ChapelSpace.m) {
            Text("Two ways to begin. Do either; the other will wait.")
                .chapelReading()
                .foregroundStyle(.ccInk)
                .padding(.bottom, ChapelSpace.xs)
            PillarCard(
                eyebrow: "Catechism",
                title: "Catechize a child",
                text: "One question a day from the Shorter Catechism, the Catechism for Young Children or another historic catechism.",
                action: "Add your first child →"
            ) { showsAddChild = true }
            PillarCard(
                eyebrow: "The Lord’s Day",
                title: "Keep Sunday’s sermon",
                text: "Photograph your notes after church. The app turns them into a card for each day of the week.",
                action: "Photograph Sunday’s notes →"
            ) { startCapture() }
            TodayList(items: [.familyReading(familyReading)], row: row)
        }
    }

    // MARK: primary card

    @ViewBuilder
    private func hero(_ item: TodayItem) -> some View {
        switch item {
        case .catechism(let child):
            ChapelHeroCard(
                eyebrow: "\(child.name) · \(child.programShortTitle) · Q. \(child.questionNumber)",
                text: child.finished ? "All \(child.totalQuestions) questions learned." : (child.question ?? ""),
                progress: Double(child.learned) / Double(max(child.totalQuestions, 1)),
                detail: child.practisedToday
                    ? "Practiced today · \(child.learned) of \(child.totalQuestions) learned"
                    : "\(child.learned) of \(child.totalQuestions) learned",
                button: child.finished
                    ? "Review with \(child.name)"
                    : child.practisedToday
                        ? "Keep going at Q. \(child.questionNumber)"
                        : "Begin Q. \(child.questionNumber) with \(child.name)"
            ) { begin(child) }
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: ChapelRadius.card, style: .circular))
            .contextMenu { editMenu(child) }
        case .sermonDay(let day):
            ChapelHeroCard(
                eyebrow: "From Sunday’s sermon · \(day.countLabel)",
                text: day.text,
                progress: nil,
                detail: day.attribution,
                button: "Open the sermon’s cards"
            ) { openTab(.lordsDay) }
        case .captureSunday:
            ChapelHeroCard(
                eyebrow: "The Lord’s Day",
                text: "After church, photograph your sermon notes. Your week builds from them.",
                progress: nil,
                detail: LordsDayStore(context: modelContext).lastSundayLine(),
                button: "Photograph notes"
            ) { startCapture() }
        case .familyReading:
            EmptyView() // only ever a row
        }
    }

    // MARK: rows

    @ViewBuilder
    private func row(_ item: TodayItem) -> some View {
        switch item {
        case .catechism(let child):
            Button { begin(child) } label: {
                ChapelListRow(
                    title: child.name,
                    // Each child's own catechism (TKL-1117), then their question.
                    detail: child.practisedToday
                        ? "\(child.programShortTitle) · Q. \(child.learned) done today"
                        : "\(child.programShortTitle) · Q. \(child.questionNumber) · \(child.question ?? "")",
                    done: child.practisedToday || child.finished
                ) {
                    Text(String(child.name.prefix(1)))
                }
            }
            .buttonStyle(.plain)
            .contextMenu { editMenu(child) }
        case .sermonDay(let day):
            Button { openTab(.lordsDay) } label: {
                ChapelListRow(title: day.sermonTitle, detail: "\(day.countLabel) · \(day.kind) · \(day.text)", done: false) {
                    sermonIcon
                }
            }
            .buttonStyle(.plain)
        case .captureSunday:
            Button { startCapture() } label: {
                ChapelListRow(title: "Photograph Sunday’s notes", detail: "Your week builds from them", done: false) {
                    sermonIcon
                }
            }
            .buttonStyle(.plain)
        case .familyReading(let reading):
            Button {
                path.append(ScriptureRoute.reader(.familyReading(chapterOsis: reading.chapterToOpen)))
            } label: {
                ChapelListRow(title: reading.title, detail: reading.detail, done: reading.done) {
                    BibleIcon(color: .ccInk2).frame(width: 17, height: 17)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reading.done
                ? "\(reading.title) read today. Open \(familyReadingChapterName(reading.chapterToOpen))"
                : "\(reading.title). \(reading.detail)")
            .accessibilityIdentifier("today.familyReading")
        }
    }

    /// The long-press menu on a child: Edit, and nothing else (TKL-1214).
    private func editMenu(_ child: TodayChild) -> some View {
        Button("Edit \(child.name)") { editingChild = EditingChild(id: child.id) }
            .accessibilityIdentifier("today.editChild")
    }

    private var sermonIcon: some View {
        TabIcon(tab: .lordsDay, color: .ccInk2, lineWidth: 1.8)
            .frame(width: 17, height: 17)
    }

    /// Starts this child's session: they become the active child (SessionView
    /// works on the active child), then their catechism is pushed.
    private func begin(_ child: TodayChild) {
        do {
            let slug = try store.selectChildForSession(child)
            path.append(slug)
        } catch {
            showsSessionError = true
        }
    }
}

private struct PillarCard: View {
    let eyebrow: String
    let title: String
    let text: String
    let action: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                Text(eyebrow).chapelCaps()
                Text(title)
                    .font(.ccH2)
                    .foregroundStyle(.ccInk)
                    .padding(.top, ChapelSpace.s)
                    .padding(.bottom, 6)
                Text(text)
                    .chapelReading(size: 15.5)
                    .foregroundStyle(.ccInk2)
                Text(action)
                    .font(.ccUI(15, weight: .semibold))
                    .foregroundStyle(.ccChapel)
                    .padding(.top, 14)
            }
            .multilineTextAlignment(.leading)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chapelCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct TodayList<Row: View>: View {
    let items: [TodayItem]
    let row: (TodayItem) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Rectangle().fill(Color.ccLine).frame(height: 1) }
                row(item)
            }
        }
        .chapelCard()
    }
}
