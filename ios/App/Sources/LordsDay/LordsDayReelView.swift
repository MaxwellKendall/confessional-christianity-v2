// The reel (TKL-1063, design TKL-1062): one endless vertical pager of every
// card from every kept sermon, newest first, each sermon a cover then its
// cards. Earlier sermons join the pager as you near its end (all from the
// local store, so never a spinner). The top bar names the current sermon and
// "date · passage · N OF M", so the card itself has no binding row (TKL-1154); the dot rail overlays the card (TKL-1122,
// design TKL-1121): at most eight dots of the current sermon in a sliding
// window, with faint marks for the sermons either side. It shows while paging
// or scrubbing and fades 1.5 s after (always shown under Reduce Motion).
// Dragging on it scrubs card by card across sermons, and only then a bubble
// names the sermon.
import SwiftUI
import SwiftData
import DomainKit

struct LordsDayReelView: View {
    let reel: LordsDayReel
    let start: ReelPosition
    /// A resurfaced line's page, drawn with the "From an earlier Sunday" binding (TKL-1073).
    var resurfaced: ReelPosition?
    /// This week's card, for the top bar's "This week" when the reel opened on an earlier sermon.
    var thisWeek: ReelPosition?
    /// A notes page opened from a journal search, with the search's words to highlight (TKL-1231).
    var notesHighlight: ReelNotesHighlight?
    var allowsNetwork = true
    /// Each kept card offers Edit, Redraft and Remove (TKL-1114); off for fixtures not on the app's store.
    var editsCards = false
    /// Redraft's generator; nil hides Redraft.
    var generator: CardsGenerator?
    var onPage: (ReelSermon, Int) -> Void = { _, _ in }
    /// A sermon's details or one of its cards changed: rebuild the reel.
    var onChanged: () -> Void = {}
    var onDeleted: (UUID) -> Void
    let onClose: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync
    @State private var loaded: Int
    @State private var current: Int?
    /// The last page the reel settled on. Coming back from a pushed screen (the Bible reader) re-runs the
    /// pager's onAppear, which must return here, not to `start` (TKL-1161).
    @State private var settled: Int?
    @State private var path = NavigationPath()
    @State private var editingNote: LordsDayNote?
    @State private var deletion: SermonDeletion?
    @State private var editingCard: KeptCardEdit?
    @State private var redrafting: Set<UUID> = []
    @State private var redraftFailure: CardsGeneratorError?
    @State private var removed: NoteCard?
    @State private var removedHide: Task<Void, Never>?
    @State private var cardActionFailed = false
    @State private var scrubStart: Int?
    @State private var bubbleVisible = false
    @State private var bubbleHide: Task<Void, Never>?
    @State private var railVisible = false
    @State private var railHide: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var safeInsets = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)

    init(reel: LordsDayReel, start: ReelPosition, resurfaced: ReelPosition? = nil, thisWeek: ReelPosition? = nil,
         notesHighlight: ReelNotesHighlight? = nil, allowsNetwork: Bool = true, editsCards: Bool = false, generator: CardsGenerator? = nil,
         onPage: @escaping (ReelSermon, Int) -> Void = { _, _ in },
         onChanged: @escaping () -> Void = {},
         onDeleted: @escaping (UUID) -> Void = { _ in },
         onClose: @escaping () -> Void) {
        self.reel = reel
        self.start = start
        self.resurfaced = resurfaced
        self.thisWeek = thisWeek
        self.notesHighlight = notesHighlight
        self.allowsNetwork = allowsNetwork
        self.editsCards = editsCards
        self.generator = generator
        self.onPage = onPage
        self.onChanged = onChanged
        self.onDeleted = onDeleted
        self.onClose = onClose
        let loaded = reel.sermonsToLoad(loaded: min(LordsDayReel.initialSermons, reel.sermons.count), through: start.sermon)
        _loaded = State(initialValue: loaded)
        _current = State(initialValue: reel.flatIndex(of: start))
        #if DEBUG
        // Screenshot hook: `-LordsDayReelBubble YES` shows the scrub bubble as if dragging.
        _bubbleVisible = State(initialValue: UserDefaults.standard.bool(forKey: "LordsDayReelBubble"))
        #endif
    }

    private var window: LordsDayReel { reel.window(sermons: loaded) }
    private var flat: Int { current ?? reel.flatIndex(of: start) }
    private var position: ReelPosition { window.position(at: flat) }
    private var sermon: ReelSermon? { window.sermons.indices.contains(position.sermon) ? window.sermons[position.sermon] : nil }
    /// The rail draws on the card now (TKL-1149), so it takes the card's own ink.
    private var ink: Color {
        guard let sermon else { return .white }
        return Color(hex: LordsDayFeed.palette(sermon.palette(atPage: position.page), dark: colorScheme == .dark).ink)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                pager
                topBar
            }
            // Centred on the card beside it (the card's insets, in safe-area terms).
            .overlay(alignment: .trailing) {
                railWithBubble
                    .padding(.trailing, 12)
                    .padding(.top, 58).padding(.bottom, max(safeInsets.bottom, 18) - safeInsets.bottom)
            }
            .overlay(alignment: .bottom) { undoBanner }
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations(path: $path)
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { safeInsets = geo.safeAreaInsets }
                        .onChange(of: geo.safeAreaInsets) { _, insets in safeInsets = insets }
                }
            }
        }
        .onChange(of: current) { _, new in
            guard let new else { return }
            settled = new
            // No reveal on a page change: only a finger on the reel shows the rail (TKL-1149), so
            // opening the reel — a programmatic scroll — leaves the card clean.
            let more = reel.sermonsToLoad(loaded: loaded, atFlat: new)
            if more > loaded { loaded = more }
            let pos = window.position(at: new)
            if let sermon = window.sermons[safe: pos.sermon] { onPage(sermon, pos.page) }
            // A real sermon on screen counts the day opened (once a day); the sample never does (TKL-1167).
            if allowsNetwork, window.countsDayOpened(at: pos) { LoopCounter.dayOpened() }
        }
        .onChange(of: allowsNetwork, initial: true) { _, onScreen in
            if onScreen, window.countsDayOpened(at: position) { LoopCounter.dayOpened() }
        }
        .modifier(ConfirmSermonDeletion(target: $deletion, onDeleted: onDeleted))
        #if DEBUG
        .onAppear {
            if UserDefaults.standard.bool(forKey: "LordsDayConfirmDelete"), position.page == 0, let sermon {
                requestDeletion(sermon)
            }
            // Screenshot hooks (TKL-1114), on a card page: `-LordsDayReelEditCard YES` opens its editor,
            // `-LordsDayReelRedrafting YES` shows it redrafting, `-LordsDayReelRemoveCard YES` removes it (Undo showing).
            let d = UserDefaults.standard
            guard editsCards, let sermon, let card = sermon.card(atPage: position.page) else { return }
            if d.bool(forKey: "LordsDayReelEditCard") { beginEdit(card.id, sermon: sermon, page: position.page) }
            if d.bool(forKey: "LordsDayReelRedrafting") { redrafting.insert(card.id) }
            if d.bool(forKey: "LordsDayReelRemoveCard") { remove(card.id, sermon: sermon) }
        }
        #endif
        .sheet(item: $editingNote) { note in
            EditSermonDetailsSheet(initial: SermonDetailsEdit(note: note)) { edit in
                try sync.lordsDayStore(in: context).updateDetails(edit, for: note)
                onChanged()
            }
        }
        .sheet(item: $editingCard) { edit in
            KeptCardEditSheet(edit: edit) { kept in
                let store = sync.lordsDayStore(in: context)
                guard let card = try store.card(id: edit.id) else { return }
                let isSample = (try? store.note(id: card.noteId)?.isSample) ?? false
                try store.editCard(card, to: kept)
                // Save an edited verse card's text to the App Group for the widget and cover share (TKL-1209).
                if !isSample, kept.kind == .verse { Task { await KeptVerseTexts.save(for: [kept]) } }
                onChanged()
            }
        }
        .alert("Couldn't redraft the card", isPresented: Binding(
            get: { redraftFailure != nil },
            set: { if !$0 { redraftFailure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(redraftFailure == .noCard
                 ? "Nothing new came back for that card. The one you have is unchanged."
                 : redraftFailure == .offline
                 ? "You're offline. The card you have is unchanged."
                 : "That card couldn't be drafted again. The one you have is unchanged.")
        }
        .alert("Couldn't change the card", isPresented: $cardActionFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Please try again.")
        }
        .hotReload()   // hot reload: redraws when the engine swaps in new code (TKL-1269)
    }

    private func requestDeletion(_ sermon: ReelSermon, lastCard: Bool = false) {
        deletion = SermonDeletion(id: sermon.id, title: sermon.title, date: sermon.serviceDate, cardCount: sermon.cardCount,
                                  lastCard: lastCard)
    }

    // MARK: a kept card's actions (TKL-1114)

    private func cardActions(_ sermon: ReelSermon, page: Int) -> KeptCardActions? {
        guard editsCards, let card = sermon.card(atPage: page) else { return nil }
        return KeptCardActions(
            isRedrafting: redrafting.contains(card.id),
            edit: { beginEdit(card.id, sermon: sermon, page: page) },
            // The sample sermon never asks the model for anything (TKL-1167).
            redraft: generator == nil || sermon.isSample ? nil : { redraft(card.id) },
            remove: { remove(card.id, sermon: sermon) }
        )
    }

    private func beginEdit(_ id: UUID, sermon: ReelSermon, page: Int) {
        let store = sync.lordsDayStore(in: context)
        guard let card = try? store.card(id: id), let note = try? store.note(id: card.noteId) else { return }
        editingCard = KeptCardEdit(card: card, palette: sermon.palette(atPage: page), preacher: normalizedNoteField(note.preacher),
                                   passage: normalizedNoteField(note.passageRef))
    }

    /// Asks for another card in this one's place from the kept note alone; on any failure the card stays.
    private func redraft(_ id: UUID) {
        guard let generator, !redrafting.contains(id) else { return }
        let store = sync.lordsDayStore(in: context)
        guard let card = try? store.card(id: id), let note = try? store.note(id: card.noteId),
              let cards = try? store.cards(for: note),
              let request = LordsDayRedraftRequest.keptCard(card, of: note, among: cards) else {
            redraftFailure = .failed
            return
        }
        redrafting.insert(id)
        Task {
            defer { redrafting.remove(id) }
            do {
                let kept = try KeptCard(redraft: try await generator.redraft(request))
                let store = sync.lordsDayStore(in: context)
                // Removed while it redrafted: nothing to replace.
                guard let card = try store.card(id: id) else { return }
                let isSample = (try? store.note(id: card.noteId)?.isSample) ?? false
                try store.editCard(card, to: kept)
                if !isSample, kept.kind == .verse { Task { await KeptVerseTexts.save(for: [kept]) } }
                onChanged()
            } catch {
                redraftFailure = (error as? CardsGeneratorError) ?? .failed
            }
        }
    }

    /// Remove with Undo; the last card asks first, since the sermon goes with it.
    private func remove(_ id: UUID, sermon: ReelSermon) {
        let store = sync.lordsDayStore(in: context)
        guard let card = try? store.card(id: id), let note = try? store.note(id: card.noteId),
              let live = try? store.cards(for: note) else { return }
        if LordsDayStore.removingDropsSermon(remaining: live.count) {
            requestDeletion(sermon, lastCard: true)
            return
        }
        do {
            try store.removeCard(card)
        } catch {
            cardActionFailed = true
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { removed = card }
        removedHide?.cancel()
        removedHide = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { removed = nil }
        }
        onChanged()
    }

    private func undoRemove() {
        guard let card = removed else { return }
        removedHide?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { removed = nil }
        do {
            try sync.lordsDayStore(in: context).restoreCard(card)
            onChanged()
        } catch {
            cardActionFailed = true
        }
    }

    @ViewBuilder private var undoBanner: some View {
        if removed != nil {
            HStack(spacing: 12) {
                Text("Card removed").font(.ccUI(14, weight: .medium))
                Spacer(minLength: 8)
                Button("Undo", action: undoRemove)
                    .font(.ccUI(14, weight: .semibold))
                    .foregroundStyle(.ccGilt)
                    .accessibilityIdentifier("lordsDay.reel.undoRemove")
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 18)
            .frame(height: 48)
            .background(Color.black.opacity(0.82), in: Capsule())
            .padding(.horizontal, 28)
            .padding(.bottom, max(safeInsets.bottom, 18) + 64)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("lordsDay.reel.removedBanner")
        }
    }

    // MARK: pager

    private var pager: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(0..<window.pageCount, id: \.self) { index in
                        page(index)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            .ignoresSafeArea()
            // The rail is for swiping: a finger on the reel shows it, and it fades 1.5 s after the
            // last movement (TKL-1149). Observing only, so paging itself is untouched.
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in showRail() })
            .onAppear {
                // A paging LazyVStack drops its first scroll position (TKL-1020): scroll after layout. On a
                // later appearance (back from the reader), return to the page it was on (TKL-1161).
                let target = settled ?? reel.flatIndex(of: start)
                DispatchQueue.main.async {
                    proxy.scrollTo(target, anchor: .top)
                    current = target
                }
            }
            .background(ScrubScroller(target: scrubStart == nil ? nil : current, proxy: proxy))
            // Saving a sermon's details rebuilds the reel, which can reorder it (a date edit moves the
            // sermon): stay on the same sermon and page, found by id, not on the same flat index (TKL-1115).
            .onChange(of: reel) { old, new in
                let previous = old.position(at: flat)
                let anchored = new.reanchor(previous, from: old)
                let more = new.sermonsToLoad(loaded: min(loaded, new.sermons.count), through: anchored.sermon)
                if more != loaded { loaded = more }
                let target = new.flatIndex(of: anchored)
                guard !new.sermons.isEmpty else { onClose(); return }
                let next = new.sermons[anchored.sermon]
                if target == current {
                    guard old.sermons[safe: previous.sermon]?.id != next.id else { return }
                    onPage(next, anchored.page)
                }
                current = target
                DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }

    private func page(_ index: Int) -> some View {
        let pos = window.position(at: index)
        let sermon = window.sermons[pos.sermon]
        let isResurfaced = pos == resurfaced
        return SermonCardView(
            sermon: sermon,
            page: pos.page,
            large: true,
            resurfaced: isResurfaced,
            showsBinding: false,
            onWholeSermon: isResurfaced ? { jump(to: ReelPosition(sermon: pos.sermon, page: 0)) } : nil,
            allowsNetwork: allowsNetwork && index == flat,
            onEditDetails: pos.page == 0 ? {
                if let note = try? sync.lordsDayStore(in: context).note(id: sermon.id) {
                    editingNote = note
                }
            } : nil,
            onDeleteSermon: { requestDeletion(sermon) },
            cardActions: cardActions(sermon, page: pos.page),
            notesHighlight: notesHighlight.flatMap { $0.sermon == sermon.id && $0.page == pos.page ? $0.query : nil }
        )
        // Keep room for the top bar and home indicator while the card fills the width.
        .padding(.top, safeInsets.top + 58)
        .padding(.bottom, max(safeInsets.bottom, 18))
        .accessibilityIdentifier("lordsDay.reel.page.\(index)")
    }

    /// Scrolls the pager to `target`, loading sermons up to it first.
    private func jump(to target: ReelPosition) {
        let more = reel.sermonsToLoad(loaded: loaded, through: target.sermon)
        if more > loaded { loaded = more }
        withAnimation(.easeInOut(duration: 0.35)) { current = reel.flatIndex(of: target) }
    }

    // MARK: top bar

    private var topBar: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sermon?.title ?? "")
                    .font(.ccDisplay(14, semibold: true))
                    .lineLimit(1)
                    .id(sermon?.id)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                    .accessibilityIdentifier("lordsDay.reel.title")
                Text(position == resurfaced ? "FROM AN EARLIER SUNDAY" : window.topBarSubtitle(position))
                    .font(.ccDisplay(12)).tracking(12 * 0.16).opacity(0.85)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("lordsDay.reel.subtitle")
            }
            .animation(.easeOut(duration: 0.45), value: sermon?.id)
            Spacer(minLength: 12)
            if let thisWeek, position.sermon != thisWeek.sermon {
                Button { jump(to: thisWeek) } label: {
                    Text("This week").font(.ccUI(13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
                .accessibilityIdentifier("lordsDay.reel.thisWeek")
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.16), in: Circle())
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("lordsDay.reel.close")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 50, alignment: .bottom)
    }

    // MARK: the dot rail

    private var railWithBubble: some View {
        let rail = window.rail(at: position)
        var shown = railVisible || bubbleVisible
        #if DEBUG
        // Screenshot hook: -LordsDayRailHold YES keeps the rail up, to shoot it over a card.
        if UserDefaults.standard.bool(forKey: "LordsDayRailHold") { shown = true }
        #endif
        return ReelDotRail(rail: rail, ink: ink, animated: !reduceMotion)
            .overlay(alignment: .trailing) {
                if bubbleVisible, let sermon {
                    ReelBubble(date: position.sermon == 0 ? "THIS WEEK" : sermon.dateCaps, title: sermon.title)
                        .fixedSize()
                        .offset(x: -(ReelDotRail.margin + 4), y: ReelDotRail.offset(of: rail))
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .opacity(shown ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: shown)
            // Hidden, it is not there to touch: the card keeps its own right edge (TKL-1149).
            .allowsHitTesting(shown)
            .gesture(scrub)
            .accessibilityElement()
            .accessibilityLabel("Reel position")
            .accessibilityValue("\(sermon?.title ?? ""), \(position.page + 1) of \(rail.dots)")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1 : direction == .decrement ? -1 : 0
                let target = min(max(flat + step, 0), reel.pageCount - 1)
                let more = reel.sermonsToLoad(loaded: loaded, atFlat: target)
                if more > loaded { loaded = more }
                current = min(target, window.pageCount - 1)
            }
            .accessibilityIdentifier("lordsDay.reel.rail")
    }

    /// Shows the rail, then fades it 1.5 s after the last page change unless a scrub is under way.
    private func showRail() {
        railHide?.cancel()
        railVisible = true
        guard scrubStart == nil else { return }
        railHide = Task {
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, scrubStart == nil else { return }
            railVisible = false
        }
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let from = scrubStart ?? flat
                if scrubStart == nil {
                    scrubStart = from
                    railHide?.cancel()
                    railVisible = true
                    bubbleHide?.cancel()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { bubbleVisible = true }
                }
                // Load ahead so the scrub can run past what's on screen.
                var target = ReelScrub.target(from: from, dragOffset: value.translation.height, pageCount: reel.pageCount)
                let more = reel.sermonsToLoad(loaded: loaded, atFlat: target)
                if more > loaded { loaded = more }
                target = min(target, window.pageCount - 1)
                if target != current { current = target }
            }
            .onEnded { _ in
                scrubStart = nil
                showRail()
                bubbleHide?.cancel()
                guard !reduceMotion else { bubbleVisible = false; return }
                bubbleHide = Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.2)) { bubbleVisible = false }
                }
            }
    }
}

/// A journal search's words on the notes page that holds them (TKL-1231), found by sermon id so a rebuilt reel keeps it.
struct ReelNotesHighlight: Equatable {
    let sermon: UUID
    let page: Int
    let query: String
}

/// Keeps the pager on the scrubbed card while the rail is dragged.
private struct ScrubScroller: View {
    let target: Int?
    let proxy: ScrollViewProxy
    var body: some View {
        Color.clear.onChange(of: target) { _, new in
            guard let new else { return }
            proxy.scrollTo(new, anchor: .top)
        }
    }
}

/// The reel's DotRail (TKL-862, revised in TKL-1121): in the black margin right of the card, at most
/// eight dots of the current sermon (the current one a longer gilt pill, smaller end dots where the
/// sermon runs on), with two faint marks for the sermon before and after.
struct ReelDotRail: View {
    let rail: ReelRail
    var ink: Color = .white
    var animated = true

    /// The margin right of the card that holds the rail and its scrub target.
    static let margin: CGFloat = 30
    static let spacing: CGFloat = 7
    static let dot: CGFloat = 6
    static let on: CGFloat = 20
    static let near: CGFloat = 4
    static let gap: CGFloat = 3
    /// A notes page's mark: a small bar, so the rail shows where the cards end (TKL-1231).
    static let bar: CGFloat = 11

    var body: some View {
        VStack(spacing: Self.spacing) {
            if rail.hasPrevious { nearMarks; Color.clear.frame(width: 1, height: Self.gap) }
            ForEach(Array(zip(rail.window, rail.windowDots)), id: \.0) { index, kind in
                let notes = rail.isNotesPage(index)
                RoundedRectangle(cornerRadius: notes && kind != .current ? 2 : 3)
                    .fill(kind == .current ? Color.ccGilt : ink.opacity(kind == .more ? 0.36 : 0.55))
                    .frame(width: Self.dot, height: Self.height(kind, notes: notes))
                    .scaleEffect(kind == .more ? 0.65 : 1)
            }
            Color.clear.frame(width: 1, height: Self.gap)
            if rail.hasNext { nearMarks }
        }
        .padding(.vertical, 12)
        .frame(width: Self.margin)
        .contentShape(Rectangle())
        .animation(animated ? .easeOut(duration: 0.2) : nil, value: rail)
    }

    private var nearMarks: some View {
        VStack(spacing: Self.spacing) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.28)).frame(width: Self.near, height: Self.near)
            }
        }
    }

    static func height(_ kind: ReelRail.Dot, notes: Bool) -> CGFloat {
        kind == .current ? on : notes ? bar : dot
    }

    /// The current dot's centre relative to the rail's centre, for the bubble.
    static func offset(of rail: ReelRail) -> CGFloat {
        var items: [CGFloat] = []
        if rail.hasPrevious { items += [near * 2 + spacing, gap] }
        let first = items.count
        items += zip(rail.window, rail.windowDots).map { height($1, notes: rail.isNotesPage($0)) }
        items += [gap]
        if rail.hasNext { items += [near * 2 + spacing] }
        let total = items.reduce(0, +) + spacing * CGFloat(max(items.count - 1, 0))
        let currentIndex = rail.current - rail.window.lowerBound
        var y: CGFloat = 0
        for (i, h) in items.enumerated() {
            if i == first + currentIndex { return y + h / 2 - total / 2 }
            y += h + spacing
        }
        return 0
    }
}

/// While scrubbing: the sermon's date and title on a light Chapel card.
private struct ReelBubble: View {
    let date: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(date).font(.ccDisplay(10)).tracking(10 * 0.16).foregroundStyle(.ccGilt)
            Text(title).font(.ccDisplay(14, semibold: true)).foregroundStyle(.ccInk).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.ccLine, lineWidth: 1))
        // Always the light card, over any palette.
        .environment(\.colorScheme, .light)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
        .frame(maxWidth: 240, alignment: .trailing)
        .accessibilityIdentifier("lordsDay.reel.bubble")
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Snapshot of the sermon selected in the menu, so a refresh cannot retarget the confirmation.
struct SermonDeletion {
    let id: UUID
    let title: String
    let date: Date
    let cardCount: Int
    /// Removing a sermon's only card (TKL-1114): the sermon goes with it.
    var lastCard = false

    var alertTitle: String { lastCard ? "Remove the last card?" : "Delete sermon?" }
    var confirmTitle: String { lastCard ? "Remove card and sermon" : "Delete sermon" }

    var message: String {
        let day = date.formatted(date: .long, time: .omitted)
        if lastCard { return "\(title) · \(day)\n\nIt's this sermon's only card, so the sermon leaves your stack too." }
        let cards = cardCount == 1 ? "1 card will also be deleted." : "All \(cardCount) cards will also be deleted."
        return "\(title) · \(day)\n\n\(cards)"
    }
}

struct ConfirmSermonDeletion: ViewModifier {
    @Binding var target: SermonDeletion?
    let onDeleted: (UUID) -> Void
    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .alert(target?.alertTitle ?? "Delete sermon?", isPresented: Binding(
                get: { target != nil },
                set: { if !$0 { target = nil } }
            ), presenting: target) { sermon in
                Button(sermon.confirmTitle, role: .destructive) {
                    do {
                        let store = sync.lordsDayStore(in: context)
                        if let note = try store.note(id: sermon.id) { try store.removeNote(note) }
                        onDeleted(sermon.id)
                    } catch {
                        failed = true
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { sermon in
                Text(sermon.message)
            }
            .alert("Couldn't delete sermon", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Please try again.")
            }
    }
}
