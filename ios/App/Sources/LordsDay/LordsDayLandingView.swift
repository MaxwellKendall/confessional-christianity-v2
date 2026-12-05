// The Lord's Day tab's landing page (TKL-1063, design TKL-1062): "The Lord's
// Day" with this week's title and the camera; this week's sermon as a stack
// that reopens on the card you were last on, swiped sideways to earlier
// sermons' stacks (TKL-1096), the one way back a Sunday; and "Your journal"
// (TKL-1164, design TKL-1163): the count kept, search, this year's grid of
// Sundays, the Scripture lens, a year ago, and the journal. Each state of the
// week (Sunday before notes, reading notes, review pending, no sermon, before
// a first Sunday, offline, read failed) is drawn here from plain inputs, so
// the tab and the screenshot fixture share it.
import SwiftUI
import SwiftData
import DomainKit

/// Notes being read, or read and waiting for review, as the landing page shows them.
struct LandingDraft {
    var title: String?
    var passage: String?
    var preacher: String?
    var dateCaps: String
    var pageCount: Int
    var pagesRead: Int
    var progress: Double
    /// The drafted cards' words, as they arrive.
    var arrived: [String]
    var cardCount: Int
    /// The first page that couldn't be read (0-based).
    var failedPage: Int?

    var meta: String? {
        let parts = [passage, preacher].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct LordsDayLandingView: View {
    let reel: LordsDayReel
    let kind: LordsDayLanding.Kind
    let today: Date
    var isSunday: Bool
    var offline = false
    /// Which page each sermon's stack reopens on.
    var memory = LordsDayStackMemory()
    /// The sermon the stack starts on (an index into the reel); nil is this week's.
    var startSermon: Int? = nil
    var draft: LandingDraft?
    /// A review with nothing to keep waits behind this week's kept stack (TKL-1103).
    var emptyReviewWaiting = false
    var calendar: Calendar = .current
    var onOpenReel: (ReelPosition) -> Void = { _ in }
    var onEditSermon: ((UUID) -> Void)? = nil
    var onJournal: () -> Void = {}
    /// The journal with search focused.
    var onSearchJournal: () -> Void = {}
    /// The journal on its Scripture lens.
    var onScriptureLens: () -> Void = {}
    /// Opens a kept sermon in the reel, as the journal's Read does.
    var onOpenSermon: (UUID) -> Void = { _ in }
    var onCapture: () -> Void = {}
    var onType: () -> Void = {}
    /// "Try it with a sample page" (TKL-1167).
    var onTryIt: () -> Void = {}
    /// The How it works checklist, from the store.
    var firstSunday = FirstSundayProgress(drafted: false, kept: false)
    var onOpenReview: () -> Void = {}
    var onRetry: () -> Void = {}
    var onRefresh: (@MainActor () async -> Void)? = nil
    /// Opens scrolled to the bottom, for screenshots of the journal section (DEBUG fixture only).
    var startsAtBottom = false

    /// The sermon the stack was swiped to; nil until it moves (this week's).
    @State private var shownSermon: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var earlier: [ReelSermon] { reel.earlier(today: today, calendar: calendar) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if offline && kind != .firstSunday { offlineNote.padding(.top, 10) }
                content
            }
            .padding(.bottom, 120)
            .frame(maxWidth: 704)
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            await onRefresh?()
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(startsAtBottom ? .bottom : .top)
        .background(Color.ccPaper)
        .accessibilityIdentifier("lordsDay.landing")
        .hotReload()   // hot reload: redraws when the engine swaps in new code (TKL-1269)
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("THE LORD'S DAY").font(.ccDisplay(12)).tracking(12 * 0.18).foregroundStyle(.ccInk3)
                Text(LordsDayLanding.title(kind: kind, isSunday: isSunday, sampleKept: reel.sample != nil))
                    .font(.ccDisplay(25, semibold: true)).foregroundStyle(.ccInk)
                    .accessibilityIdentifier("lordsDay.title")
            }
            Spacer()
            roundButton("camera", label: "Photograph Sunday's notes", id: "lordsDay.capture", action: onCapture)
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func roundButton(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .regular))
                .foregroundStyle(.ccInk)
                .frame(width: 40, height: 40)
                .background(Color.ccFill, in: Circle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: states

    @ViewBuilder private var content: some View {
        switch kind {
        case .week:
            if let index = reel.stackSermon(shown: shownSermon, today: today, calendar: calendar) { weekStack(at: index) }
            if emptyReviewWaiting { emptyReviewNote }
            journal
        case .sundayBeforeNotes:
            sundayCapture
            if let last = earlier.first { lastWeekNote(last) }
            journal
        case .readingNotes:
            reading
            journal
        case .reviewPending:
            reviewStack
            journal
        case .noSermon:
            // The journal section's "A year ago" tile stands in for the old year-ago block (TKL-1164).
            noSermon
            journal
        case .firstSunday:
            FirstSundayView(sample: reel.sample, progress: firstSunday, today: today, calendar: calendar,
                            onCapture: onCapture, onType: onType, onTryIt: onTryIt, onOpenReview: onOpenReview,
                            onOpenSample: { page in
                                if let id = reel.sample?.id, let index = reel.index(of: id) {
                                    onOpenReel(ReelPosition(sermon: index, page: page))
                                }
                            })
        case .readFailed:
            readFailed
            journal
        case .waitingForNetwork:
            waitingForNetwork
            journal
        }
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, ChapelSpace.gutter)
            .padding(.top, 18)
    }

    private func sectionHeader(_ title: String, action: String? = nil, id: String? = nil, perform: @escaping () -> Void = {},
                               trailing: String? = nil, titleID: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.ccDisplay(12)).tracking(12 * 0.16).foregroundStyle(.ccInk3)
                .accessibilityIdentifier(titleID ?? "")
            Spacer()
            if let action {
                Button(action, action: perform).font(.system(size: 14, weight: .semibold)).foregroundStyle(.ccChapel)
                    .accessibilityIdentifier(id ?? "")
            } else if let trailing {
                Text(trailing).font(.system(size: 13)).foregroundStyle(.ccInk3)
            }
        }
        .padding(.bottom, 10)
    }

    // MARK: the week's stack

    /// The stack, swiped sideways through every kept sermon, newest to oldest (TKL-1096). A paging
    /// horizontal scroll view: it locks to the swipe's direction, so vertical drags still scroll the
    /// page; it builds only the stacks on screen; and at the oldest sermon it bounces rather than wraps.
    private func weekStack(at index: Int) -> some View {
        let sermon = reel.sermons[index]
        return section {
            sectionHeader(reel.stackHeader(sermon, today: today, calendar: calendar), action: "All cards", id: "lordsDay.allCards",
                          perform: { onOpenReel(ReelPosition(sermon: index, page: 0)) }, titleID: "lordsDay.stackHeader")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(reel.sermons.enumerated()), id: \.element.id) { k, sermon in
                        stackPage(sermon, at: k)
                            .padding(.horizontal, ChapelSpace.gutter)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
                .padding(.bottom, 28)
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(get: { sermon.id }, set: { id in
                if let id, id != sermon.id { shownSermon = id }
            }))
            .padding(.horizontal, -ChapelSpace.gutter)
            .padding(.bottom, -28)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("lordsDay.deck")
        }
        .onChange(of: reel.sermons.map(\.id), initial: true) { _, ids in
            if let start = startSermon, shownSermon == nil, ids.indices.contains(start) { shownSermon = ids[start] }
        }
    }

    private func stackPage(_ sermon: ReelSermon, at index: Int) -> some View {
        let page = memory.page(for: sermon)
        let peeking = LordsDayStackMemory.peeking(after: page, pageCount: sermon.pageCount)
        return StackFrame(under: peeking.map { sermon.palette(atPage: $0) }) {
            SermonCardView(
                sermon: sermon,
                page: page,
                hint: reel.stackHint(at: index),
                // Pin the stack to this sermon by id, so the rebuild after saving keeps it on top (TKL-1115).
                onEditDetails: onEditSermon.map { edit in { shownSermon = sermon.id; edit(sermon.id) } }
            )
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpenReel(ReelPosition(sermon: index, page: page)) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the stack. Swipe up or down for another Lord's Day.")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            showSermon(reel.sermons[reel.stackStep(from: index, by: step)].id)
        }
        .accessibilityIdentifier(index == 0 ? "lordsDay.stack" : "lordsDay.stack.\(sermon.shortDate)")
    }

    private func showSermon(_ id: UUID) {
        if reduceMotion { shownSermon = id } else { withAnimation(.easeOut(duration: 0.3)) { shownSermon = id } }
    }

    private var reviewStack: some View {
        let draft = draft ?? LandingDraft(dateCaps: "", pageCount: 1, pagesRead: 0, progress: 0, arrived: [], cardCount: 0)
        let rotation = LordsDayFeed.rotation
        return section {
            sectionHeader("READY TO REVIEW", trailing: "\(draft.cardCount) card\(draft.cardCount == 1 ? "" : "s")")
            StackFrame(under: [rotation[2], rotation[1]]) {
                SermonCardView(
                    page: .cover(SermonCover(dateCaps: "SUNDAY · \(draft.dateCaps)", title: draft.title ?? "This week's sermon",
                                             passage: draft.passage, who: draft.preacher)),
                    binding: SermonCardBinding(title: nil, meta: nil, count: "Draft"),
                    palette: rotation[0],
                    hint: "\(draft.cardCount) cards drafted from \(draft.pageCount) page\(draft.pageCount == 1 ? "" : "s")"
                ) {
                    Button(action: onOpenReview) {
                        SermonPill(title: "Review", systemImage: "rectangle.stack", ink: Color(hex: rotation[0].ink))
                    }
                    .accessibilityIdentifier("lordsDay.review")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenReview)
            Text("Check the title and the cards, then keep them. Nothing shows in your stack until you do.")
                .font(.system(size: 13)).foregroundStyle(.ccInk3).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.top, 12)
        }
    }

    // MARK: capture states

    private var sundayCapture: some View {
        section {
            EmptyStackArt(top: "SUNDAY · \(dateCaps(today))", title: "This week's sermon", line: "From your notes")
            leadCopy("Photograph this morning's notes. They become a stack of cards to carry through the week.")
            captureButtons(primary: "Photograph notes").padding(.top, 20)
        }
    }

    /// Opens the review that drafted nothing, so it can be discarded (TKL-1103).
    private var emptyReviewNote: some View {
        section {
            Button(action: onOpenReview) {
                NotePanel(icon: "tray") {
                    Text("Other notes, nothing to keep").fontWeight(.semibold).foregroundStyle(.ccInk)
                        + Text("\nNo cards were drafted from them. Tap to review or discard.")
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lordsDay.emptyReview")
        }
    }

    private func lastWeekNote(_ sermon: ReelSermon) -> some View {
        section {
            NotePanel(icon: "rectangle.stack") {
                Text("Last week: \(sermon.title)").fontWeight(.semibold).foregroundStyle(.ccInk)
                    + Text("\n\([sermon.passage, "\(sermon.cards.count) cards, kept in the journal."].compactMap { $0 }.joined(separator: " · "))")
            }
            .onTapGesture { onOpenReel(ReelPosition(sermon: reel.index(of: sermon.id) ?? 0, page: 0)) }
        }
    }

    private var noSermon: some View {
        section {
            VStack(alignment: .leading, spacing: 0) {
                Text("NO SERMON THIS WEEK").font(.ccDisplay(11)).tracking(11 * 0.18).foregroundStyle(.ccInk3)
                Text("Missed Sunday's notes? You can still add them.")
                    .font(.ccBody(19)).foregroundStyle(.ccInk).padding(.top, 8)
                Button(action: onCapture) { Label("Add notes", systemImage: "camera") }
                    .buttonStyle(ChapelPrimaryButtonStyle())
                    .accessibilityIdentifier("lordsDay.addNotes")
                    .padding(.top, 16)
            }
            .panel()
        }
    }

    private func captureButtons(primary: String) -> some View {
        VStack(spacing: 8) {
            Button(action: onCapture) { Label(primary, systemImage: "camera") }
                .buttonStyle(ChapelPrimaryButtonStyle())
                .accessibilityIdentifier("lordsDay.photograph")
            Button("Type them instead", action: onType)
                .buttonStyle(ChapelQuietButtonStyle())
                .accessibilityIdentifier("lordsDay.type")
        }
    }

    private func leadCopy(_ text: String) -> some View {
        Text(text).font(.ccBody(19)).lineSpacing(4).foregroundStyle(.ccInk).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.horizontal, 8).padding(.top, 6)
    }

    // MARK: reading notes

    private var reading: some View {
        let draft = draft ?? LandingDraft(dateCaps: "", pageCount: 1, pagesRead: 0, progress: 0, arrived: [], cardCount: 0)
        return section {
            sectionHeader("READING YOUR NOTES",
                          trailing: draft.pagesRead >= draft.pageCount ? "Done" : "Page \(min(draft.pagesRead + 1, draft.pageCount)) of \(draft.pageCount)")
            VStack(alignment: .leading, spacing: 0) {
                PageThumbs(count: draft.pageCount, done: draft.pagesRead)
                Text("SERMON").font(.system(size: 11)).tracking(11 * 0.08).foregroundStyle(.ccInk3)
                if let title = draft.title {
                    Text(title).font(.ccDisplay(20, semibold: true)).foregroundStyle(.ccInk).transition(.opacity)
                } else {
                    Shimmer(widthFraction: 0.7)
                }
                if let meta = draft.meta {
                    Text(meta).font(.system(size: 13)).foregroundStyle(.ccInk3).padding(.top, 8)
                } else {
                    Shimmer(widthFraction: 0.5)
                }
                ProgressTrack(value: draft.progress).padding(.top, 10).padding(.bottom, 6)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(draft.arrived.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.ccBody(14)).foregroundStyle(.ccInk2).lineLimit(2)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.ccFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .transition(.opacity.combined(with: .offset(y: 6)))
                    }
                }
                .padding(.top, 10)
                Text("You can leave; the cards wait here for review.")
                    .font(.system(size: 13)).foregroundStyle(.ccInk3).padding(.top, 12)
            }
            .animation(.easeOut(duration: 0.4), value: draft.arrived.count)
            .panel()
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenReview)
            .accessibilityIdentifier("lordsDay.reading")
        }
    }

    private var readFailed: some View {
        let draft = draft ?? LandingDraft(dateCaps: "", pageCount: 1, pagesRead: 0, progress: 0, arrived: [], cardCount: 0)
        let failed = (draft.failedPage ?? draft.pagesRead) + 1
        let readOnly = draft.pagesRead == 1 ? "Review page 1 only" : "Review the pages read"
        return section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 16)).padding(.top, 1)
                VStack(alignment: .leading, spacing: 0) {
                    (Text("Couldn't read page \(failed).").fontWeight(.semibold)
                        + Text(draft.pagesRead > 0 ? " Page\(draft.pagesRead == 1 ? " 1 is" : "s read are") safe and \(draft.cardCount == 1 ? "its card is" : "its \(draft.cardCount) cards are") drafted." : ""))
                        .font(.system(size: 14))
                    HStack(spacing: 8) {
                        Button(action: onRetry) {
                            Text("Try again").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ccSurface)
                                .padding(.horizontal, 12).frame(height: 34).background(Color.ccDanger, in: Capsule())
                        }
                        .accessibilityIdentifier("lordsDay.retry")
                        if draft.pagesRead > 0 {
                            Button(action: onOpenReview) {
                                Text(readOnly).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34)
                            }
                            .accessibilityIdentifier("lordsDay.reviewRead")
                        }
                    }
                    .padding(.top, 12)
                }
            }
            .foregroundStyle(.ccDanger)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ccDangerFill, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                PageThumbs(count: draft.pageCount, done: draft.pagesRead)
                if let title = draft.title { Text(title).font(.ccDisplay(20, semibold: true)).foregroundStyle(.ccInk) }
                if let meta = draft.meta { Text(meta).font(.system(size: 13)).foregroundStyle(.ccInk3).padding(.top, 8) }
            }
            .panel()
            .padding(.top, 12)
        }
    }

    /// Notes saved while offline (TKL-1242): nothing failed, so no red card and no Try again.
    /// They are read by themselves once the phone is back online.
    private var waitingForNetwork: some View {
        let draft = draft ?? LandingDraft(dateCaps: "", pageCount: 1, pagesRead: 0, progress: 0, arrived: [], cardCount: 0)
        return section {
            sectionHeader("YOUR NOTES", trailing: "Saved")
            VStack(alignment: .leading, spacing: 0) {
                PageThumbs(count: draft.pageCount, done: draft.pagesRead)
                if let title = draft.title { Text(title).font(.ccDisplay(20, semibold: true)).foregroundStyle(.ccInk) }
                if let meta = draft.meta { Text(meta).font(.system(size: 13)).foregroundStyle(.ccInk3).padding(.top, 8) }
                Text(draft.pagesRead > 0
                     ? "What's read is safe. The rest will be read when you're back online."
                     : "Saved on this phone. They'll be read when you're back online.")
                    .font(.system(size: 13)).foregroundStyle(.ccInk3).padding(.top, 12)
            }
            .panel()
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenReview)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lordsDay.waitingForNetwork")
        }
    }

    private var offlineNote: some View {
        NotePanel(icon: "wifi.slash") {
            Text("Offline.").fontWeight(.semibold).foregroundStyle(.ccInk)
                + Text(" Your week is on this phone. New notes are read when you're back online.")
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .accessibilityIdentifier("lordsDay.offline")
    }

    // MARK: your journal (TKL-1164)

    /// Where the earlier-Sundays shelf was: the journal, from the reel's kept sermons. Nothing kept, nothing shown.
    @ViewBuilder private var journal: some View {
        if !reel.sermons.isEmpty {
            let summary = LordsDayJournalSummary(reel: reel, today: today, calendar: calendar)
            section {
                sectionHeader("YOUR JOURNAL", trailing: "\(summary.keptCount) Lord's Day\(summary.keptCount == 1 ? "" : "s") kept",
                              titleID: "lordsDay.journalSection")
                JournalSection(summary: summary, yearAgo: summary.yearAgo.flatMap { id in reel.sermons.first { $0.id == id } },
                               calendar: calendar, onSearch: onSearchJournal, onScripture: onScriptureLens,
                               onOpenSermon: onOpenSermon, onJournal: onJournal)
            }
        }
    }

    private func dateCaps(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day()).uppercased()
    }
}

// MARK: pieces

/// The stack: the top card with two cards peeking behind it.
private struct StackFrame<Card: View>: View {
    /// The light palettes of the two pages behind (next, then the one after).
    let under: [QuoteCardPalette]
    @ViewBuilder let card: () -> Card
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            if under.count > 1 { underCard(under[1]).scaleEffect(0.9, anchor: .top) }
            if under.count > 0 { underCard(under[0]).scaleEffect(0.95, anchor: .top).offset(y: 9) }
            card()
                .frame(height: 380)
                .shadow(color: .ccShadow, radius: 15, y: 10)
                .offset(y: 18)
        }
        .frame(height: 398, alignment: .top)
    }

    private func underCard(_ palette: QuoteCardPalette) -> some View {
        RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous)
            .fill(Color(hex: LordsDayFeed.palette(palette, dark: colorScheme == .dark).field))
            .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous).strokeBorder(.black.opacity(0.08)))
            .frame(height: 380)
    }
}

/// "Your journal" (design TKL-1163): search, this year's Sundays, the Scripture lens, a year ago, and the journal.
private struct JournalSection: View {
    let summary: LordsDayJournalSummary
    let yearAgo: ReelSermon?
    let calendar: Calendar
    let onSearch: () -> Void
    let onScripture: () -> Void
    let onOpenSermon: (UUID) -> Void
    let onJournal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onSearch) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                    Text("Search every word you've captured").font(.system(size: 15))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.ccInk3)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color.ccFill, in: RoundedRectangle(cornerRadius: ChapelRadius.control, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lordsDay.journalSearch")
            year.padding(.top, 14)
            HStack(alignment: .top, spacing: 8) {
                scriptureTile
                if let yearAgo { YearAgoTile(sermon: yearAgo) { onOpenSermon(yearAgo.id) } }
            }
            .padding(.top, 14)
            Button(action: onJournal) {
                HStack {
                    Text("Open the journal")
                    Spacer()
                    Text("→").accessibilityHidden(true)
                }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.ccChapel)
                .padding(.top, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) { Rectangle().fill(Color.ccLine).frame(height: 1) }
            .padding(.top, 12)
            .accessibilityIdentifier("lordsDay.openJournal")
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous).strokeBorder(Color.ccLine))
    }

    private var year: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(summary.year)).font(.ccDisplay(14, semibold: true)).foregroundStyle(.ccInk)
                Spacer()
                Text("\(summary.keptThisYear) of \(summary.sundaysSoFar) Sundays").font(.system(size: 12)).foregroundStyle(.ccInk3)
            }
            .padding(.bottom, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 27), spacing: 2) {
                ForEach(Array(summary.cells.enumerated()), id: \.offset) { i, cell in sundayCell(cell, at: i) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sundays of \(String(summary.year))")
            .accessibilityIdentifier("lordsDay.journalGrid")
            HStack {
                ForEach(["Jan", "Apr", "Jul", "Oct", "Dec"], id: \.self) { m in
                    Text(m)
                    if m != "Dec" { Spacer(minLength: 0) }
                }
            }
            .font(.ccDisplay(9.5)).tracking(9.5 * 0.06).foregroundStyle(.ccInk3)
            .padding(.top, 5)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func sundayCell(_ cell: LordsDayJournalSummary.Cell, at i: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        let isNow = i == summary.thisWeek
        let date = calendar.date(byAdding: .day, value: 7 * i, to: summary.firstSunday) ?? summary.firstSunday
        let label = date.formatted(.dateTime.month(.abbreviated).day())
        let base = Color.clear
            .aspectRatio(1 / 1.5, contentMode: .fit)
            .background {
                switch cell {
                case .kept: shape.fill(Color.ccChapel)
                case .missed: shape.fill(isNow ? Color.clear : Color.ccFill)
                case .future: shape.strokeBorder(Color.ccLine, lineWidth: 1)
                }
            }
            .overlay { if isNow { shape.strokeBorder(Color.ccGilt, lineWidth: 1.5) } }
        if let id = cell.sermonID {
            Button { onOpenSermon(id) } label: { base }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), kept")
                .accessibilityIdentifier("lordsDay.journalSunday.\(i)")
        } else {
            base.accessibilityLabel(isNow ? "\(label), this week" : label)
        }
    }

    private var scriptureTile: some View {
        let books = summary.booksPreached
        let tallest = max(summary.bookBars.max() ?? 1, 1)
        return Button(action: onScripture) {
            VStack(alignment: .leading, spacing: 0) {
                Text("SCRIPTURE").font(.ccDisplay(9.5)).tracking(9.5 * 0.18).foregroundStyle(.ccGilt)
                Spacer(minLength: 10)
                Text("\(books) book\(books == 1 ? "" : "s") preached").font(.ccDisplay(14, semibold: true)).foregroundStyle(.ccInk)
                    .multilineTextAlignment(.leading)
                if !summary.bookBars.isEmpty {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array(summary.bookBars.enumerated()), id: \.offset) { _, n in
                            RoundedRectangle(cornerRadius: 1).fill(Color.ccChapel.opacity(0.85))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(3, 22 * CGFloat(n) / CGFloat(tallest)))
                        }
                    }
                    .frame(height: 22, alignment: .bottom)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(Color.ccFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lordsDay.journalScripture")
    }
}

/// This week a year ago, in that sermon's colour.
private struct YearAgoTile: View {
    let sermon: ReelSermon
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = LordsDayFeed.palette(sermon.coverPalette, dark: colorScheme == .dark)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text("A YEAR AGO").font(.ccDisplay(9.5)).tracking(9.5 * 0.18).foregroundStyle(Color(hex: p.accent))
                Spacer(minLength: 10)
                Text(sermon.title).font(.ccDisplay(14, semibold: true)).foregroundStyle(Color(hex: p.ink))
                    .lineLimit(3).multilineTextAlignment(.leading)
                if let passage = sermon.passage, passage != sermon.title {
                    Text(passage).font(.ccBody(12.5)).foregroundStyle(Color(hex: p.muted)).lineLimit(1).padding(.top, 2)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(Color(hex: p.field), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("A year ago: \(sermon.title)")
        .accessibilityIdentifier("lordsDay.yearAgo")
    }
}

/// Three blank cards fanned, the top one captioned: the empty stack.
private struct EmptyStackArt: View {
    let top: String
    let title: String
    let line: String

    var body: some View {
        ZStack(alignment: .top) {
            blank.rotationEffect(.degrees(-7)).offset(x: -34, y: 18)
            blank.rotationEffect(.degrees(6)).offset(x: 34, y: 18)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text(top).font(.ccDisplay(10)).tracking(10 * 0.2).foregroundStyle(.ccGilt)
                Text(title).font(.ccDisplay(17, semibold: true)).foregroundStyle(.ccInk).padding(.top, 6)
                Text(line).font(.ccBody(13)).foregroundStyle(.ccInk3).padding(.top, 4)
            }
            .padding(16)
            .frame(width: 170, height: 220, alignment: .leading)
            .background(card)
            .offset(y: 6)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 250)
        .padding(.top, 6).padding(.bottom, 4)
        .accessibilityHidden(true)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ccSurface)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.ccLine))
            .shadow(color: .ccShadow, radius: 9, y: 6)
    }

    private var blank: some View { card.frame(width: 170, height: 220) }
}

private struct NotePanel: View {
    let icon: String
    let text: () -> Text

    init(icon: String, @ViewBuilder text: @escaping () -> Text) { self.icon = icon; self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(.ccInk3).padding(.top, 1)
            text().font(.system(size: 14)).foregroundStyle(.ccInk2).lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .panel()
    }
}

private struct PageThumbs: View {
    let count: Int
    let done: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<max(count, 1), id: \.self) { k in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.ccFill)
                    .overlay {
                        VStack(spacing: 8) { ForEach(0..<6, id: \.self) { _ in Rectangle().fill(Color.ccLine).frame(height: 1) } }
                            .padding(.horizontal, 6)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.ccLine))
                    .frame(width: 54, height: 70)
                    .overlay(alignment: .topTrailing) {
                        if k < done {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.ccOnGilt)
                                .frame(width: 18, height: 18).background(Color.ccGilt, in: Circle()).offset(x: 6, y: -6)
                        }
                    }
            }
        }
        .padding(.bottom, 12)
    }
}

private struct ProgressTrack: View {
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.ccFill)
                Capsule().fill(Color.ccGilt).frame(width: geo.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 4)
        .animation(.easeOut(duration: 0.6), value: value)
    }
}

private struct Shimmer: View {
    let widthFraction: CGFloat
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(LinearGradient(colors: [.ccFill, .ccLine, .ccFill], startPoint: UnitPoint(x: phase, y: 0.5),
                                     endPoint: UnitPoint(x: phase + 1, y: 0.5)))
                .frame(width: geo.size.width * widthFraction)
        }
        .frame(height: 14)
        .padding(.vertical, 8)
        .onAppear { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 } }
    }
}

private extension View {
    func panel() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous).strokeBorder(Color.ccLine))
    }
}

#if DEBUG

/// Screenshot hook (TKL-1063): `-LordsDayLandingFixture week|sunday|drafting|review|none|first|offline|error|keptPlusEmpty`
/// (`keptPlusEmpty`, TKL-1103: this week's kept sermon plus a second note whose review drafted nothing;
/// its state comes from the store through `LordsDayLanding.kind`, as on the tab)
/// draws the landing page in that state from an in-memory store (this week's sermon is the
/// Revelation 2:8-11 note; earlier ones are samples, with one a year ago for the journal section). `-LordsDayStackPage 4` puts the stack on that
/// page; `-LordsDayStackSermon 2` starts the stack swiped to sermon 2 (TKL-1096); `-LordsDayReelAt 0:4` opens the reel at sermon 0, page 4; `-LordsDayReelBubble YES`
/// shows the scrub bubble as if the rail were being dragged; `-LordsDayReelCards 22` pads this week's sermon to 22 cards;
/// `-LordsDayLandingScroll bottom` opens scrolled down to the journal section (TKL-1164).
struct LordsDayLandingFixture: View {
    let scene: String
    @State private var reel = LordsDayReel(testSermonPageCounts: [])
    @State private var today = Date()
    @State private var opening: ReelPosition?
    @State private var path = NavigationPath()
    @State private var computedKind: LordsDayLanding.Kind?
    @State private var emptyReviewWaiting = false

    private var defaults: UserDefaults { .standard }

    var body: some View {
        let calendar = Calendar.current
        let isSunday = calendar.component(.weekday, from: today) == 1
        let sceneKind: LordsDayLanding.Kind = switch scene {
        case "sunday": .sundayBeforeNotes
        case "drafting": .readingNotes
        case "review": .reviewPending
        case "none": .noSermon
        case "first": .firstSunday
        case "error": .readFailed
        case "waiting": .waitingForNetwork
        default: .week
        }
        let kind = computedKind ?? sceneKind
        NavigationStack(path: $path) {
            LordsDayLandingView(
                reel: reel, kind: kind, today: today, isSunday: isSunday, offline: scene == "offline" || scene == "waiting",
                memory: Self.memory(reel, page: defaults.object(forKey: "LordsDayStackPage") == nil ? 4 : defaults.integer(forKey: "LordsDayStackPage")),
                startSermon: defaults.object(forKey: "LordsDayStackSermon") == nil ? nil : defaults.integer(forKey: "LordsDayStackSermon"),
                draft: Self.draft(scene), emptyReviewWaiting: emptyReviewWaiting, onOpenReel: { opening = $0 },
                onOpenSermon: { id in opening = reel.index(of: id).map { ReelPosition(sermon: $0, page: 0) } },
                startsAtBottom: defaults.string(forKey: "LordsDayLandingScroll") == "bottom"
            )
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations(path: $path)
        }
        .overlay { FloatingTabBarView(selected: .constant(.lordsDay)) }
        .fullScreenCover(item: Binding(get: { opening.map(FixtureOpening.init) }, set: { opening = $0?.position })) { o in
            LordsDayReelView(reel: reel, start: o.position, allowsNetwork: false, onClose: { opening = nil })
        }
        .task {
            let (reel, today) = Self.make(scene)
            self.reel = reel
            self.today = today
            if scene == "keptPlusEmpty" {
                let computed = Self.keptPlusEmptyKind(today: today)
                computedKind = computed.kind
                emptyReviewWaiting = computed.emptyReviewWaiting
            }
            if let spec = defaults.string(forKey: "LordsDayReelAt") {
                let parts = spec.split(separator: ":").compactMap { Int($0) }
                if parts.count == 2 { opening = ReelPosition(sermon: parts[0], page: parts[1]) }
            }
        }
    }

    private struct FixtureOpening: Identifiable {
        let position: ReelPosition
        var id: ReelPosition { position }
    }

    /// The newest sermon's stack on `page`; the next one on its second card, so a swipe shows each keeps its own.
    static func memory(_ reel: LordsDayReel, page: Int) -> LordsDayStackMemory {
        var memory = LordsDayStackMemory()
        if let first = reel.sermons.first { memory.remember(page: page, for: first.id) }
        if reel.sermons.count > 1 { memory.remember(page: 1, for: reel.sermons[1].id) }
        return memory
    }

    static func draft(_ scene: String) -> LandingDraft? {
        let sunday = lastSunday(onOrBefore: Date())
        let caps = sunday.formatted(.dateTime.month(.abbreviated).day()).uppercased()
        switch scene {
        case "drafting":
            return LandingDraft(title: "To the Church at Smyrna", passage: "Revelation 2:8–11", preacher: nil, dateCaps: caps,
                                pageCount: 2, pagesRead: 1, progress: 0.55,
                                arrived: ["“Do not fear”: Christ walks among his lampstands.", "I see Christ wrestling there. — Margaret Wilson"],
                                cardCount: 2)
        case "review":
            return LandingDraft(title: "To the Church at Smyrna", passage: "Revelation 2:8–11", preacher: "Rev. [Preacher]",
                                dateCaps: caps, pageCount: 2, pagesRead: 2, progress: 1, arrived: [], cardCount: 7)
        case "error":
            return LandingDraft(title: "To the Church at Smyrna", passage: "Revelation 2:8–11", preacher: "Rev. [Preacher]",
                                dateCaps: caps, pageCount: 2, pagesRead: 1, progress: 1, arrived: [], cardCount: 4, failedPage: 1)
        case "waiting":
            return LandingDraft(title: nil, passage: nil, preacher: nil, dateCaps: caps,
                                pageCount: 1, pagesRead: 0, progress: 0, arrived: [], cardCount: 0)
        default: return nil
        }
    }

    /// This week's kept sermon, then a second, untitled note of the same Sunday whose one page drafted
    /// nothing: the landing state the tab computes from the same store and saved review (TKL-1103).
    @MainActor static func keptPlusEmptyKind(today: Date) -> (kind: LordsDayLanding.Kind, emptyReviewWaiting: Bool) {
        let calendar = Calendar.current
        let container = try! ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("landing-fixture-\(UUID().uuidString)", isDirectory: true)
        let sunday = lastSunday(onOrBefore: today, calendar: calendar)
        let kept = LordsDayNote(serviceDate: sunday, passageRef: "Revelation 2:8-11", sermonTitle: "To the Church at Smyrna")
        try! store.save(kept)
        try! store.appendCard(to: kept, kind: .keyPoint, body: "The hatred of the world is part of our heritage with Christ.")
        let empty = LordsDayNote(serviceDate: sunday)
        try! store.save(empty)
        try! CaptureDraft(noteId: empty.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        var review = LordsDayReview(noteId: empty.id, pageCount: 1)
        _ = review.begin()
        review.apply(.page(0, cardCount: 0))
        review.apply(.done(failedPages: []))
        try! review.save(root: root)
        let pending = (try? store.pendingReviewNotes(root: root)) ?? []
        let first = pending.first.flatMap { try? LordsDayReview.load(noteId: $0.id, root: root) }
        let reel = (try? LordsDayReel(store: store, today: today, calendar: calendar)) ?? LordsDayReel(testSermonPageCounts: [])
        let isEmpty = first?.hasNothingToKeep ?? false
        let kind = LordsDayLanding.kind(isSunday: calendar.component(.weekday, from: today) == 1,
                                        hasThisWeeksSermon: reel.thisWeek(today: today, calendar: calendar) != nil,
                                        hasAnyKeptSermon: !reel.sermons.isEmpty, isReadingNotes: false, readFailed: false,
                                        hasPendingReview: !pending.isEmpty, pendingReviewIsEmpty: isEmpty)
        return (kind, LordsDayLanding.showsEmptyReviewNote(kind: kind, hasPendingReview: !pending.isEmpty, pendingReviewIsEmpty: isEmpty))
    }

    @MainActor static func make(_ scene: String) -> (LordsDayReel, Date) {
        let calendar = Calendar.current
        let container = try! ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let thisSunday = lastSunday(onOrBefore: Date(), calendar: calendar)
        // The kept Smyrna sermon is "this week" except where the state needs it gone or a week back.
        let smyrnaWeek: Int? = switch scene {
        case "first", "none": nil
        case "sunday", "drafting", "review", "error": -1
        default: 0
        }
        let today: Date = switch scene {
        case "sunday", "drafting", "review", "error": thisSunday
        default: calendar.date(byAdding: .day, value: 4, to: thisSunday)!
        }
        func sunday(_ weeks: Int) -> Date { calendar.date(byAdding: .day, value: 7 * weeks, to: thisSunday)! }
        guard scene != "first" else { return (LordsDayReel(testSermonPageCounts: []), today) }
        if let week = smyrnaWeek {
            let note = LordsDayNote(serviceDate: sunday(week), passageRef: "Revelation 2:8-11", sermonTitle: "To the Church at Smyrna",
                                    preacher: "Rev. [Preacher]", church: "[Church]")
            try! store.save(note)
            try! store.appendCard(to: note, kind: .keyPoint, body: "The hatred of the world is part of our heritage with Christ.")
            try! store.appendCard(to: note, kind: .verse, body: "", verseRef: "Revelation 2:10")
            try! store.appendCard(to: note, kind: .keyPoint, body: "True union with Christ is a matter of the heart, by the Spirit.")
            let quote = try! store.appendCard(to: note, kind: .quote, body: "I see Christ wrestling there.")
            quote.attribution = "Margaret Wilson"
            try! store.appendCard(to: note, kind: .keyPoint, body: "“Do not fear”: Christ walks among his lampstands; he is with us in his Church.")
            try! store.appendCard(to: note, kind: .verse, body: "", verseRef: "Matthew 16:24")
            // `-LordsDayReelCards 22` pads the sermon to that many cards (a 23-page reel, TKL-1122), among
            // them a Scripture quote that names its own reference and an unattributed one under the preacher.
            let target = UserDefaults.standard.integer(forKey: "LordsDayReelCards")
            for k in 6..<max(target, 6) {
                switch k % 4 {
                case 0: try! store.appendCard(to: note, kind: .quote, body: "Take up your cross, and follow me.", verseRef: "Matthew 16:24")
                case 1: try! store.appendCard(to: note, kind: .quote, body: "A little faith is still faith in a great Christ.")
                case 2: try! store.appendCard(to: note, kind: .keyPoint, body: "Christ knows our tribulation and our poverty, and calls us rich.")
                default: try! store.appendCard(to: note, kind: .verse, body: "", verseRef: "Revelation 2:10")
                }
            }
        }
        let earlier: [(String, String)] = [
            ("Grace upon Grace", "John 1:14-18"), ("The Golden Chain", "Romans 8:28-30"),
            ("Kept by His Power", "1 Peter 1:3-5"), ("The Bread of Life", "John 6:35-40"),
        ]
        let offset = smyrnaWeek == -1 ? -2 : -1
        for (k, item) in earlier.enumerated() {
            let note = LordsDayNote(serviceDate: sunday(offset - k), passageRef: item.1, sermonTitle: item.0, preacher: "Rev. [Preacher]")
            try! store.save(note)
            try! store.appendCard(to: note, kind: .keyPoint, body: "God's purpose, not my circumstances, decides what is good.")
            try! store.appendCard(to: note, kind: .quote, body: "Your worst day is not outside his purpose.")
            try! store.appendCard(to: note, kind: .keyPoint, body: "Union with Christ is the root of every benefit.")
        }
        // A year ago this week, for the journal section's tile (TKL-1164).
        do {
            let ago = calendar.date(byAdding: .year, value: -1, to: today)!
            let note = LordsDayNote(serviceDate: lastSunday(onOrBefore: ago, calendar: calendar), passageRef: "Acts 2:42-47",
                                    sermonTitle: "The Means of Grace", preacher: "Rev. [Preacher]")
            try! store.save(note)
            for body in ["The Word preached is a means of grace.", "Prayer is the chief exercise of faith."] {
                try! store.appendCard(to: note, kind: .keyPoint, body: body)
            }
        }
        return ((try? LordsDayReel(store: store, today: today, calendar: calendar)) ?? LordsDayReel(testSermonPageCounts: []), today)
    }
}
#endif
