// The Lord's Day tab before a first real Sunday (TKL-1167, design TKL-1166): instead of
// an empty stack, it teaches by doing. A sample sermon to swipe, each card captioned;
// "Photograph notes", "Try it with a sample page" and "Type them instead"; the How it
// works checklist, read from the store (DomainKit's FirstSundayProgress); and the
// journal's empty grid with this week outlined. "Try it" runs the real review on a
// bundled page, replaying recorded drafts (FixtureCardsGenerator.firstSunday): no
// network, no model. Keeping it saves a sample note: local only, labelled SAMPLE,
// left out of analytics, and replaced by the first real sermon kept.
import SwiftUI
import SwiftData
import DomainKit

enum FirstSundaySample {
    static let title = "To the Church at Smyrna"
    static let passage = "Revelation 2:8–11"
    /// What the sample page says, as the drafting "read" it.
    static let pageText = "Rev 2:8–11 — Smyrna. Union with Christ is of the heart (Rom 2:28f). “Be thou faithful unto death.” Christ among the lampstands — do not fear!"

    /// One coach line per screen, shown once (TKL-1166).
    static let draftingCoach = (lead: "This is a ", bold: "sample page", rest: ". Yours will be read the same way, a card at a time. You can leave; the cards wait for you.")

    /// One page of the sample deck, with what it shows.
    struct DeckPage: Identifiable {
        let id: Int
        let page: SermonPage
        let binding: SermonCardBinding
        let palette: QuoteCardPalette
        let captionLead: String
        let caption: String
    }

    static func deck(sunday: Date) -> [DeckPage] {
        let caps = sunday.formatted(.dateTime.month(.abbreviated).day()).uppercased()
        let cards: [(LordsDayFeedCard, String, String)] = [
            (LordsDayFeedCard(sample: .keyPoint, body: "The hatred of the world is part of our heritage with Christ.",
                              palette: .vellum, attributionLine: "John 15:18–25"),
             "Key points", ": what the preacher pressed home, in a sentence."),
            (LordsDayFeedCard(sample: .verse, reference: "Revelation 2:10", verseOsis: "Rev.2.10", palette: .hymnal),
             "Verses", ": the Scripture he opened, with Read to see it in context."),
            (LordsDayFeedCard(sample: .quote, body: "I see Christ wrestling there.", palette: .vespers, attributionLine: "Margaret Wilson"),
             "Quotes", ": the line you wrote down because it struck you."),
        ]
        let count = cards.count + 1
        let cover = DeckPage(
            id: 0, page: .cover(SermonCover(dateCaps: "SUNDAY · \(caps)", title: title, passage: passage, who: nil)),
            binding: SermonCardBinding(title: nil, meta: nil, count: "\(cards.count) cards"), palette: .psalter,
            captionLead: "The cover", caption: ": the sermon’s title and passage, read from your notes.")
        return [cover] + cards.enumerated().map { i, item in
            DeckPage(id: i + 1, page: .card(item.0),
                     binding: SermonCardBinding(title: title, meta: passage, count: "\(i + 2) of \(count)"),
                     palette: item.0.palette, captionLead: item.1, caption: item.2)
        }
    }

    /// The bundled page "Try it" reads: handwriting on lined paper.
    @MainActor static func pageImage() -> UIImage {
        let page = Text(pageText)
            .font(.custom("Georgia-Italic", size: 21)).lineSpacing(10)
            .foregroundStyle(Color(hex: 0x33302a))
            .padding(.horizontal, 24).padding(.top, 20)
            .frame(width: 330, height: 440, alignment: .topLeading)
            .background(
                VStack(spacing: 0) {
                    ForEach(0..<14, id: \.self) { _ in
                        Color(hex: 0xfbf8ef).frame(height: 30)
                        Color(hex: 0xd9d3c2).frame(height: 1)
                    }
                }
                .frame(width: 330, height: 440, alignment: .top)
                .clipped()
            )
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        return renderer.uiImage ?? UIImage()
    }

    /// Starts (or reopens) the sample's review: a sample note for last Sunday with the bundled
    /// page, drafted by replaying recorded drafts.
    @MainActor static func session(
        context: ModelContext,
        storeProvider: @escaping @MainActor () -> LordsDayStore,
        root: URL = CaptureDraft.defaultRoot
    ) throws -> ReviewModel {
        let store = storeProvider()
        let existing = try context.fetch(FetchDescriptor<LordsDayNote>(predicate: #Predicate { $0.isSample && $0.deletedAt == nil }))
            .first { (try? store.cards(for: $0).isEmpty) ?? false }
        let note: LordsDayNote
        if let existing, CaptureDraft.savedPageCount(noteId: existing.id, root: root) > 0 {
            note = existing
        } else {
            note = LordsDayNote(serviceDate: CaptureModel.lastSunday(onOrBefore: Date()), isSample: true)
            try store.save(note)
            guard let jpeg = CaptureModel.jpegForUpload(pageImage()) else { throw CardsGeneratorError.failed }
            try CaptureDraft(noteId: note.id, root: root).addPage(jpeg)
        }
        return ReviewModel.session(for: note, context: context, storeProvider: storeProvider,
                                   generator: FixtureCardsGenerator.firstSunday, root: root)
    }
}

/// The landing page's first-Sunday state (design TKL-1166).
struct FirstSundayView: View {
    /// The kept sample, once the loop has been run.
    let sample: ReelSermon?
    let progress: FirstSundayProgress
    let today: Date
    var calendar: Calendar = .current
    var onCapture: () -> Void = {}
    var onType: () -> Void = {}
    var onTryIt: () -> Void = {}
    var onOpenReview: () -> Void = {}
    var onOpenSample: (Int) -> Void = { _ in }

    @State private var shown: Int? = 0

    private var done: Bool { sample != nil }
    private var deck: [FirstSundaySample.DeckPage] {
        FirstSundaySample.deck(sunday: CaptureModel.lastSunday(onOrBefore: today, calendar: calendar))
    }
    private var pageCount: Int { sample?.pageCount ?? deck.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if done { doneBanner } else { lead }
            deckSection
            actions
            checklist
            journal
        }
    }

    private func section<Content: View>(top: CGFloat = 18, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, ChapelSpace.gutter)
            .padding(.top, top)
    }

    private func header(_ title: String, trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.ccDisplay(12)).tracking(12 * 0.16).foregroundStyle(.ccInk3)
            Spacer()
            Text(trailing).font(.system(size: 13)).foregroundStyle(.ccInk3)
        }
        .padding(.bottom, 10)
    }

    // MARK: lead

    private var lead: some View {
        section {
            Text("Carry Sunday’s sermon into the week.").font(.ccBody(19)).lineSpacing(4).foregroundStyle(.ccInk)
            Text("Your notes become a stack of cards to read any day. Swipe through a sample to see what you’ll get.")
                .font(.system(size: 13)).lineSpacing(2).foregroundStyle(.ccInk3).padding(.top, 8)
        }
    }

    private var doneBanner: some View {
        section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.ccOnChapel)
                    .frame(width: 30, height: 30).background(Color.ccChapel, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("That’s the whole loop.").font(.system(size: 15, weight: .semibold)).foregroundStyle(.ccInk)
                    Text("Your sample sermon is in your stack and journal. Photograph next Sunday’s notes and it’s replaced by your own.")
                        .font(.system(size: 13)).lineSpacing(2).foregroundStyle(.ccInk3)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous).strokeBorder(Color.ccLine))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("firstSunday.done")
        }
    }

    // MARK: the sample deck

    private var deckSection: some View {
        section(top: 12) {
            header(done ? "YOUR SAMPLE SERMON" : "A SAMPLE SERMON", trailing: "\(min((shown ?? 0) + 1, pageCount)) of \(pageCount)")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(0..<pageCount, id: \.self) { i in
                        slot(i).frame(width: 300).id(i)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, ChapelSpace.gutter)
                .padding(.top, 4).padding(.bottom, 10)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $shown)
            .padding(.horizontal, -ChapelSpace.gutter)
            .accessibilityIdentifier("firstSunday.deck")
            HStack(spacing: 5) {
                ForEach(0..<pageCount, id: \.self) { i in
                    Capsule().fill(i == (shown ?? 0) ? Color.ccChapel : Color.ccLine)
                        .frame(width: i == (shown ?? 0) ? 16 : 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .animation(.easeOut(duration: 0.2), value: shown)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func slot(_ i: Int) -> some View {
        if let sample {
            SermonCardView(sermon: sample, page: i)
                .frame(height: 300)
                .shadow(color: .ccShadow, radius: 15, y: 10)
                .contentShape(Rectangle())
                .onTapGesture { onOpenSample(i) }
                .accessibilityAddTraits(.isButton)
        } else {
            let page = deck[i]
            VStack(alignment: .leading, spacing: 8) {
                sampleCard(page)
                    .frame(height: 300)
                    .shadow(color: .ccShadow, radius: 15, y: 10)
                (Text(page.captionLead).fontWeight(.semibold).foregroundColor(.ccInk) + Text(page.caption))
                    .font(.system(size: 12.5)).lineSpacing(2).foregroundStyle(.ccInk2)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sampleCard(_ page: FirstSundaySample.DeckPage) -> some View {
        var card = SermonCardView(page: page.page, binding: page.binding, palette: page.palette)
        card.isSample = true
        return card
    }

    // MARK: actions

    private var actions: some View {
        section {
            Button(action: onCapture) { Label("Photograph notes", systemImage: "camera") }
                .buttonStyle(ChapelPrimaryButtonStyle())
                .accessibilityIdentifier("lordsDay.photograph")
            if !done {
                Button(action: onTryIt) { Label("Try it with a sample page", systemImage: "doc.text") }
                    .buttonStyle(ChapelQuietButtonStyle())
                    .padding(.top, 8)
                    .accessibilityIdentifier("firstSunday.tryIt")
            }
            Button("Type them instead", action: onType)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.ccChapel)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .accessibilityIdentifier("lordsDay.type")
        }
    }

    // MARK: how it works

    private static let steps = [
        ("Photograph Sunday’s notes", "After church, one photo per page"),
        ("Review the cards it drafts", "Keep, edit or remove each one"),
        ("Carry them through the week", "A card a day, and every Sunday in your journal"),
    ]

    private var checklist: some View {
        section {
            header("HOW IT WORKS", trailing: "\(progress.doneCount) of 3 done")
            VStack(spacing: 0) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, step in
                    if i > 0 { Rectangle().fill(Color.ccLine).frame(height: 1) }
                    Button { tap(step: i) } label: { stepRow(i, title: step.0, detail: step.1) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("firstSunday.step.\(i)")
                        .accessibilityValue(progress.steps[i] ? "Done" : "Not done")
                }
            }
            .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous).strokeBorder(Color.ccLine))
        }
    }

    private func stepRow(_ i: Int, title: String, detail: String) -> some View {
        let isDone = progress.steps[i]
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(isDone ? Color.ccChapel : Color.ccFill)
                if isDone {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.ccOnChapel)
                } else {
                    Text("\(i + 1)").font(.ccDisplay(13, semibold: true)).foregroundStyle(.ccInk2)
                }
            }
            .frame(width: 28, height: 28)
            .overlay(Circle().strokeBorder(Color.ccGilt, lineWidth: progress.current == i ? 2 : 0).padding(-2))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(isDone ? .ccInk2 : .ccInk)
                Text(detail).font(.system(size: 12.5)).foregroundStyle(.ccInk3)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.ccInk3)
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.3), value: isDone)
    }

    private func tap(step: Int) {
        switch step {
        case 0: onCapture()
        case 1 where progress.drafted && !progress.kept: onOpenReview()
        default: if done { onOpenSample(step == 2 ? 1 : 0) } else { onTryIt() }
        }
    }

    // MARK: your journal, empty

    private var journal: some View {
        section {
            header("YOUR JOURNAL", trailing: done ? "1 Lord’s Day kept" : "Empty for now")
            VStack(alignment: .leading, spacing: 8) {
                Text(done ? "Your first square is lit. Every Sunday you keep fills one in, by year, by Scripture, and in search."
                          : "Every Sunday you keep lights a square here, and stays searchable for years.")
                    .font(.system(size: 13)).lineSpacing(2).foregroundStyle(.ccInk3)
                    .fixedSize(horizontal: false, vertical: true)
                EmptyJournalGrid(today: today, kept: sample?.serviceDate, calendar: calendar)
            }
            .padding(14)
            .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous).strokeBorder(Color.ccLine))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("firstSunday.journal")
        }
    }
}

/// This year's Sundays as a grid: the past filled, this week outlined in gilt, the rest to come;
/// a kept Sunday (the sample) lit.
private struct EmptyJournalGrid: View {
    let today: Date
    let kept: Date?
    let calendar: Calendar

    private func week(_ date: Date) -> Int {
        let year = calendar.component(.year, from: date)
        let jan1 = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? date
        let days = calendar.dateComponents([.day], from: jan1, to: calendar.startOfDay(for: date)).day ?? 0
        return min(max(days / 7, 0), 52)
    }

    var body: some View {
        let now = week(today)
        let lit = kept.map(week)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 27), spacing: 2) {
            ForEach(0..<53, id: \.self) { i in
                let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
                Group {
                    if i == lit && i != now {
                        shape.fill(Color.ccChapel)
                    } else if i == now {
                        ZStack {
                            if i == lit { shape.fill(Color.ccChapel) }
                            shape.strokeBorder(Color.ccGilt, lineWidth: 1.5)
                        }
                    } else if i > now {
                        shape.strokeBorder(Color.ccLine, lineWidth: 1)
                    } else {
                        shape.fill(Color.ccFill)
                    }
                }
                .aspectRatio(1 / 1.5, contentMode: .fit)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A screen's one coach line, the first time it's seen (TKL-1166).
struct CoachLine: View {
    let text: Text

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("✦").font(.ccDisplay(14)).foregroundStyle(.ccGilt)
            text.font(.system(size: 12.5)).lineSpacing(2).foregroundStyle(.ccInk2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.ccLine))
        .accessibilityIdentifier("firstSunday.coach")
    }
}
