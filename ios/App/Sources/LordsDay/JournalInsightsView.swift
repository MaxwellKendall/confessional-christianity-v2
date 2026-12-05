// The sermon journal's fourth swipe page: Insights (TKL-1058, design TKL-951
// revision 2). Computed locally from kept notes: Memories, Wrapped (with its
// full-screen story), Recurring themes, Scripture coverage, Cross-references,
// and Series.
import SwiftUI
import DomainKit

struct JournalInsightsView: View {
    @Bindable var model: JournalModel
    let open: (UUID) -> Void
    @Binding var selectedCard: Int?
    @Binding var showingWrapped: Bool
    @Binding var wrappedSlide: Int

    private let cardCount = 6

    var body: some View {
        let memories = model.memories
        let wrapped = model.wrapped
        let themes = model.recurringThemes
        let coverage = model.scriptureCoverage
        let refs = model.crossReferences
        let series = model.series

        VStack(alignment: .leading, spacing: 0) {
            Text("Worked out from your notes\(model.isFiltered ? ", within your filters" : ""). Swipe.")
                .font(.system(size: 12))
                .foregroundStyle(Color.ccInk3)
                .padding(.horizontal, ChapelSpace.gutter)
                .padding(.bottom, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    memoriesCard(memories).id(0)
                    wrappedCard(wrapped).id(1)
                    recurringThemesCard(themes).id(2)
                    scriptureCoverageCard(coverage).id(3)
                    crossReferencesCard(refs).id(4)
                    seriesCard(series).id(5)
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, ChapelSpace.gutter, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $selectedCard)
            .accessibilityIdentifier("journal.insights.carousel")

            HStack(spacing: 6) {
                ForEach(0..<cardCount, id: \.self) { i in
                    Circle()
                        .fill((selectedCard ?? 0) == i ? Color.ccInk2 : Color.ccLine)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .accessibilityHidden(true)
        }
        .fullScreenCover(isPresented: $showingWrapped) {
            if let wrapped, wrapped.isReady {
                JournalWrappedStoryView(wrapped: wrapped, initialSlide: wrappedSlide) {
                    showingWrapped = false
                }
            }
        }
    }

    // MARK: Card container

    private func insightCard<Content: View>(
        accent: Bool = false,
        id: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, minHeight: 452, alignment: .topLeading)
        .containerRelativeFrame(.horizontal) { width, _ in max(280, width - ChapelSpace.gutter * 2 - 14) }
        .background(accent ? Color.ccChapel : Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.sheet, style: .continuous))
        .overlay {
            if !accent {
                RoundedRectangle(cornerRadius: ChapelRadius.sheet, style: .continuous)
                    .strokeBorder(Color.ccLine)
            }
        }
        .accessibilityIdentifier("journal.insights.\(id)")
    }

    // MARK: 0. Memories

    private func memoriesCard(_ memories: JournalMemories) -> some View {
        insightCard(id: "memories") {
            Text("Memories").chapelCaps()
            Text("This Lord's Day, years past")
                .font(.ccDisplay(17, semibold: true))
                .foregroundStyle(Color.ccInk)

            if memories.yearsPast.isEmpty {
                Text(model.journal.entries.count <= 1
                     ? "A year from now, this Sunday's notes come back here."
                     : "Nothing from this week in past years yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.ccInk2)
            } else {
                ForEach(memories.yearsPast) { item in
                    Button { open(item.entry.id) } label: {
                        memoryTile(
                            eyebrow: "\(item.yearsAgo) year\(item.yearsAgo == 1 ? "" : "s") ago this Lord's Day · \(item.entry.serviceDate.journalDate)",
                            headline: item.entry.passage ?? item.entry.serviceDate.journalDate,
                            subtitle: item.entry.title ?? ""
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if !memories.cameBack.isEmpty {
                Text("Came back").chapelCaps().padding(.top, 6)
                ForEach(memories.cameBack) { item in
                    Button {
                        if let newest = item.entries.last { open(newest.id) }
                    } label: {
                        memoryTile(
                            eyebrow: "The same text, \(item.yearSpan) years apart",
                            headline: item.label,
                            subtitle: item.entries.map { $0.serviceDate.journalDate }.joined(separator: " · ")
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
            Text("Also surfaces in Sunday reminders.")
                .font(.system(size: 12))
                .foregroundStyle(Color.ccInk3)
        }
    }

    private func memoryTile(eyebrow: String, headline: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(eyebrow)
                .font(.ccDisplay(9.5))
                .tracking(1.3)
                .textCase(.uppercase)
                .foregroundStyle(Color.ccGilt)
            Text(headline)
                .font(.ccDisplay(14, semibold: true))
                .foregroundStyle(Color.ccInk)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.ccBody(14))
                    .foregroundStyle(Color.ccInk2)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ccFill, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
    }

    // MARK: 1. Wrapped

    @ViewBuilder private func wrappedCard(_ wrapped: JournalWrapped?) -> some View {
        if let wrapped, wrapped.isReady {
            insightCard(accent: true, id: "wrapped") {
                Text("Wrapped · \(String(wrapped.year))")
                    .font(.ccDisplay(10.5))
                    .tracking(1.6)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.ccOnChapel.opacity(0.75))
                Text("Your \(String(wrapped.year)) in sermons")
                    .font(.ccDisplay(22, semibold: true))
                    .foregroundStyle(Color.ccOnChapel)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 14) {
                    wrappedStat("\(wrapped.sermonCount)", "Lord's Days")
                    wrappedStat("\(wrapped.bookCount)", "books")
                    wrappedStat("\(wrapped.cardCount)", "cards")
                    wrappedStat("\(wrapped.longestRun)", "Sundays in a row")
                }
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 4) {
                    if let topText = wrapped.topText {
                        Text("Most preached: \(topText.label)\(topText.count > 1 ? " (\(topText.count) times)" : "")")
                    }
                    if let topTopic = wrapped.topTopic, let ch = WCFChapter.chapter(topTopic.chapter) {
                        Text("Doctrine of the year: \(ch.title)")
                    }
                }
                .font(.ccBody(15))
                .foregroundStyle(Color.ccOnChapel.opacity(0.9))
                .padding(.top, 6)

                Spacer(minLength: 0)

                Button {
                    wrappedSlide = 0
                    showingWrapped = true
                } label: {
                    Text("Play \(String(wrapped.year))")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Color.ccChapel)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Color.ccOnChapel, in: RoundedRectangle(cornerRadius: ChapelRadius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("journal.insights.playWrapped")
            }
        } else {
            insightCard(id: "wrapped") {
                Text("Wrapped").chapelCaps()
                Text("Your year in sermons")
                    .font(.ccDisplay(17, semibold: true))
                    .foregroundStyle(Color.ccInk)
                Text("Arrives once a year holds \(JournalWrapped.minimumSermons) Lord's Days\(wrapped.map { "; \(String($0.year)) has \($0.sermonCount) so far" } ?? ""). It counts the books you sat under, the text preached most, the line that came back and the doctrine of the year.")
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Color.ccInk2)
                Spacer(minLength: 0)
            }
        }
    }

    private func wrappedStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.ccDisplay(38, semibold: true))
                .foregroundStyle(Color.ccOnChapel)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color.ccOnChapel.opacity(0.75))
        }
    }

    // MARK: 2. Recurring themes

    private func recurringThemesCard(_ themes: JournalRecurringThemes) -> some View {
        insightCard(id: "themes") {
            Text("Recurring themes").chapelCaps()
            Text("What keeps coming up")
                .font(.ccDisplay(17, semibold: true))
                .foregroundStyle(Color.ccInk)

            if themes.topTopics.isEmpty {
                Text("Doctrinal themes fill in as notes with WCF topic tags are kept.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.ccInk2)
            } else {
                VStack(spacing: 3) {
                    ForEach(themes.topTopics) { row in
                        Button {
                            withAnimation(.snappy) {
                                model.pickTopic(row.chapter)
                                model.lens = .topic
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(row.shortTitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.ccInk2)
                                    .lineLimit(1)
                                    .frame(width: 92, alignment: .leading)
                                HStack(spacing: 2) {
                                    ForEach(Array(row.counts.enumerated()), id: \.offset) { _, n in
                                        let alpha = 0.15 + 0.85 * Double(n) / Double(themes.maxTopicCell)
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(n > 0 ? Color.ccChapel.opacity(alpha) : Color.ccFill)
                                            .frame(height: 15)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 4) {
                        Spacer().frame(width: 92)
                        HStack(spacing: 2) {
                            ForEach(themes.years, id: \.self) { year in
                                Text("'\(String(year).suffix(2))")
                                    .font(.ccDisplay(8.5))
                                    .foregroundStyle(Color.ccInk3)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }

            if !themes.topTexts.isEmpty {
                Text("Texts preached or cited most")
                    .chapelCaps()
                    .padding(.top, 6)
                VStack(spacing: 6) {
                    ForEach(themes.topTexts) { text in
                        Button {
                            withAnimation(.snappy) {
                                model.pickBook(text.book)
                                model.pickChapter(text.chapter)
                                model.lens = .scripture
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(text.shortLabel)
                                    .font(.ccDisplay(12, semibold: true))
                                    .foregroundStyle(Color.ccInk)
                                    .frame(width: 72, alignment: .leading)
                                    .lineLimit(1)
                                HStack(spacing: 2) {
                                    ForEach(themes.years, id: \.self) { year in
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(text.yearsPresent.contains(year) ? Color.ccChapel : Color.ccFill)
                                            .frame(height: 8)
                                    }
                                }
                                Text("\(text.totalCount)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.ccInk3)
                                    .frame(width: 24, alignment: .trailing)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: 3. Scripture coverage

    private func scriptureCoverageCard(_ coverage: JournalScriptureCoverage) -> some View {
        insightCard(id: "coverage") {
            Text("Scripture coverage").chapelCaps()
            Text("The canon, lit where preached")
                .font(.ccDisplay(17, semibold: true))
                .foregroundStyle(Color.ccInk)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(coverage.preachedChapters)")
                        .font(.ccDisplay(38, semibold: true))
                        .foregroundStyle(Color.ccInk)
                    Text("of 1,189 chapters")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.ccInk3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(coverage.percent)%")
                        .font(.ccDisplay(38, semibold: true))
                        .foregroundStyle(Color.ccInk)
                    Text("\(coverage.preachedBooks) of 66 books")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.ccInk3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            CanonCoverageBars(books: coverage.books)
                .frame(height: 112)

            HStack {
                Text("Genesis")
                Spacer()
                Text("Malachi | Matthew")
                Spacer()
                Text("Rev")
            }
            .font(.ccDisplay(9.5))
            .tracking(0.6)
            .foregroundStyle(Color.ccInk3)

            Text("Each bar is a book, as tall as it is long, filled by the share of its chapters you've heard preached.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.ccInk2)
                .fixedSize(horizontal: false, vertical: true)

            if !coverage.neverPreachedShortNames.isEmpty && coverage.neverPreachedShortNames.count < 66 {
                Text("Never preached").chapelCaps().padding(.top, 2)
                let shown = coverage.neverPreachedShortNames.prefix(20).joined(separator: ", ")
                let rest = coverage.neverPreachedShortNames.count - 20
                Text(rest > 0 ? "\(shown) and \(rest) more" : shown)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.ccInk2)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)

            Button {
                withAnimation(.snappy) {
                    model.clearScripture()
                    model.lens = .scripture
                }
            } label: {
                Text("Open the canon")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.ccInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.ccFill, in: RoundedRectangle(cornerRadius: ChapelRadius.control, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("journal.insights.openCanon")
        }
    }

    // MARK: 4. Cross-references

    private func crossReferencesCard(_ refs: JournalCrossReferences) -> some View {
        insightCard(id: "arcs") {
            Text("Cross-references").chapelCaps()
            Text("Where your notes reach")
                .font(.ccDisplay(17, semibold: true))
                .foregroundStyle(Color.ccInk)

            CrossReferenceArcsCanvas(arcs: refs.arcs, sermonCount: refs.sermonCount)
                .frame(height: 210)

            HStack {
                Text("Genesis")
                Spacer()
                Text("Matthew")
                Spacer()
                Text("Revelation")
            }
            .font(.ccDisplay(9.5))
            .tracking(0.6)
            .foregroundStyle(Color.ccInk3)

            Text("Each arc joins a sermon's text to a passage its notes cite. \(refs.referenceCount) reference\(refs.referenceCount == 1 ? "" : "s") across \(refs.sermonCount) sermon\(refs.sermonCount == 1 ? "" : "s").")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Color.ccInk2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
    }

    // MARK: 5. Series

    private func seriesCard(_ series: [JournalSermonSeries]) -> some View {
        let years = model.journal.ascendingYears
        return insightCard(id: "series") {
            Text("Series").chapelCaps()
            Text("Books you sat under")
                .font(.ccDisplay(17, semibold: true))
                .foregroundStyle(Color.ccInk)

            if series.isEmpty {
                Text("When three Sundays in a row go through one book, they show here as a series.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.ccInk2)
            } else if let firstY = years.first, let lastY = years.last {
                let cal = Calendar.current
                let t0 = cal.date(from: DateComponents(year: firstY, month: 1, day: 1)) ?? Date()
                let t1 = cal.date(from: DateComponents(year: lastY, month: 12, day: 31)) ?? Date()
                let span = max(t1.timeIntervalSince(t0), 1)

                VStack(spacing: 5) {
                    ForEach(series.prefix(14)) { item in
                        Button {
                            withAnimation(.snappy) {
                                model.pickBook(item.bookIndex)
                                model.lens = .scripture
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.bookName)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.ccInk2)
                                    .lineLimit(1)
                                    .frame(width: 68, alignment: .leading)
                                GeometryReader { geo in
                                    let left = max(0, min(1, item.startDate.timeIntervalSince(t0) / span))
                                    let right = max(left, min(1, item.endDate.timeIntervalSince(t0) / span))
                                    let x = left * geo.size.width
                                    let w = max(4, (right - left) * geo.size.width)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color.ccChapel)
                                        .frame(width: w, height: 10)
                                        .offset(x: x, y: 2)
                                }
                                .frame(height: 14)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Spacer().frame(width: 74)
                    Text(String(firstY))
                    Spacer()
                    Text(String(lastY))
                }
                .font(.ccDisplay(9.5))
                .tracking(0.6)
                .foregroundStyle(Color.ccInk3)

                Text("Consecutive Sundays through one book, found by date and passage.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.ccInk2)
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Canvases

private struct CanonCoverageBars: View {
    let books: [JournalBookCoverage]

    var body: some View {
        Canvas { context, size in
            guard !books.isEmpty else { return }
            let gap: CGFloat = 1
            let barWidth = max(1, (size.width - gap * CGFloat(books.count - 1)) / CGFloat(books.count))
            let maxBarHeight = size.height
            // Prototype formula: 20 + sqrt(chapters) * 8, scaled into available height.
            let maxRaw: CGFloat = 20 + sqrt(150) * 8
            for (i, book) in books.enumerated() {
                let rawH = 20 + sqrt(CGFloat(book.chapterCount)) * 8
                let h = max(6, (rawH / maxRaw) * maxBarHeight)
                let x = CGFloat(i) * (barWidth + gap)
                let bgRect = CGRect(x: x, y: size.height - h, width: barWidth, height: h)
                context.fill(Path(roundedRect: bgRect, cornerRadius: 1), with: .color(.ccFill))
                if book.fraction > 0 {
                    let fillH = max(2, h * CGFloat(book.fraction))
                    let fillRect = CGRect(x: x, y: size.height - fillH, width: barWidth, height: fillH)
                    context.fill(Path(roundedRect: fillRect, cornerRadius: 1), with: .color(.ccChapel))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct CrossReferenceArcsCanvas: View {
    let arcs: [JournalCrossReferenceArc]
    let sermonCount: Int

    var body: some View {
        Canvas { context, size in
            let pad: CGFloat = 8
            let span = max(size.width - pad * 2, 1)
            let base = size.height - 14
            let total = CGFloat(JournalScriptureCoverage.totalChapters)
            func xFor(_ globalChapter: Int) -> CGFloat {
                pad + span * CGFloat(globalChapter) / total
            }
            let alpha: Double = sermonCount > 100 ? 0.1 : sermonCount > 20 ? 0.22 : 0.55
            let strokeColor = Color.ccChapel.opacity(alpha)
            for arc in arcs {
                let a = xFor(arc.fromGlobalChapter)
                let b = xFor(arc.toGlobalChapter)
                let radius = abs(b - a) / 2
                guard radius >= 1 else { continue }
                let center = CGPoint(x: (a + b) / 2, y: base)
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                context.stroke(path, with: .color(strokeColor), lineWidth: 1)
            }
            // Baseline canon bar: OT in Ink3, NT in Ink2.
            for (i, book) in BIBLE_BOOKS.enumerated() {
                let x = xFor(LordsDayJournal.bookChapterOffsets[i])
                let w = max(1, span * CGFloat(book.chapters) / total - 1)
                let rect = CGRect(x: x, y: base + 4, width: w, height: 6)
                context.fill(Path(rect), with: .color(i < 39 ? .ccInk3 : .ccInk2))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Wrapped Story (full screen)

struct JournalWrappedStoryView: View {
    let wrapped: JournalWrapped
    var initialSlide: Int = 0
    let onClose: () -> Void

    @State private var index: Int
    private let slideCount = 6

    init(wrapped: JournalWrapped, initialSlide: Int = 0, onClose: @escaping () -> Void) {
        self.wrapped = wrapped
        self.initialSlide = initialSlide
        self.onClose = onClose
        _index = State(initialValue: min(max(initialSlide, 0), 5))
    }

    var body: some View {
        ZStack {
            Color.ccChapel.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(0..<slideCount, id: \.self) { i in
                        Capsule()
                            .fill(i <= index ? Color.ccOnChapel : Color.ccOnChapel.opacity(0.28))
                            .frame(height: 3)
                    }
                }
                .padding(.top, 12)

                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.ccOnChapel)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Close Wrapped")
                    .accessibilityIdentifier("journal.wrapped.close")
                }
                .padding(.top, 6)

                Spacer()

                slideBody(index)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("journal.wrapped.slide.\(index)")

                Spacer()

                ShareLink(item: shareSummary(index)) {
                    Text("Share")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Color.ccOnChapel)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Color.ccOnChapel.opacity(0.16), in: RoundedRectangle(cornerRadius: ChapelRadius.control, style: .continuous))
                }
                .padding(.bottom, 16)
            }
            .padding(.horizontal, 24)
            .overlay {
                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { step(-1) }
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { step(1) }
                }
                .padding(.top, 64)
                .padding(.bottom, 84)
            }
        }
        .foregroundStyle(Color.ccOnChapel)
    }

    private func step(_ delta: Int) {
        let next = index + delta
        if next < 0 { index = 0 }
        else if next >= slideCount { onClose() }
        else { index = next }
    }

    @ViewBuilder private func slideBody(_ i: Int) -> some View {
        switch i {
        case 0:
            VStack(alignment: .leading, spacing: 12) {
                storyCaps("\(String(wrapped.year)) · Wrapped")
                Text("\(wrapped.sermonCount)").font(.ccDisplay(64, semibold: true))
                Text("Lord's Days in your notes").font(.ccDisplay(28, semibold: true))
                Text("\(wrapped.cardCount) cards came out of them. Your longest run was \(wrapped.longestRun) Sundays in a row.")
                    .font(.ccBody(17)).opacity(0.9)
            }
        case 1:
            VStack(alignment: .leading, spacing: 12) {
                storyCaps("You sat under")
                Text("\(wrapped.bookCount)").font(.ccDisplay(64, semibold: true))
                Text("book\(wrapped.bookCount == 1 ? "" : "s")").font(.ccDisplay(28, semibold: true))
                Text(wrapped.bookNames.joined(separator: ", ") + ".")
                    .font(.ccBody(17)).opacity(0.9)
                    .lineLimit(6)
            }
        case 2:
            VStack(alignment: .leading, spacing: 12) {
                storyCaps("The text preached most")
                Text(wrapped.topText?.label ?? "Your sermons").font(.ccDisplay(30, semibold: true))
                if let top = wrapped.topText {
                    Text(top.count > 1 ? "\(top.count) Lord's Days." : "Every text this year was preached once; this was the first of them.")
                        .font(.ccBody(17)).opacity(0.9)
                }
            }
        case 3:
            VStack(alignment: .leading, spacing: 12) {
                storyCaps("The line that came back")
                if let line = wrapped.topLine {
                    Text("“\(line.text)”").font(.ccBody(23))
                    Text("\(line.reference.map { "\($0), " } ?? "")in your notes \(line.count) times.")
                        .font(.ccBody(17)).opacity(0.9)
                } else {
                    Text("No line came back twice this year.")
                        .font(.ccBody(17)).opacity(0.9)
                }
            }
        case 4:
            VStack(alignment: .leading, spacing: 12) {
                storyCaps("Doctrine of the year")
                if let top = wrapped.topTopic, let ch = WCFChapter.chapter(top.chapter) {
                    Text(ch.title).font(.ccDisplay(28, semibold: true))
                    Text("Westminster Confession, chapter \(ch.roman). \(top.count) sermon\(top.count == 1 ? "" : "s") touched it.")
                        .font(.ccBody(17)).opacity(0.9)
                } else {
                    Text("Topics fill in as new notes are captured.")
                        .font(.ccBody(17)).opacity(0.9)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 12) {
                storyCaps("New ground")
                Text("\(wrapped.newChaptersCount)").font(.ccDisplay(64, semibold: true))
                Text("chapter\(wrapped.newChaptersCount == 1 ? "" : "s") heard for the first time").font(.ccDisplay(26, semibold: true))
                HStack(alignment: .bottom, spacing: 1) {
                    ForEach(Array(wrapped.bookFillFractions.enumerated()), id: \.offset) { _, fraction in
                        GeometryReader { geo in
                            ZStack(alignment: .bottom) {
                                Rectangle().fill(Color.ccOnChapel.opacity(0.22))
                                Rectangle().fill(Color.ccOnChapel).frame(height: geo.size.height * CGFloat(fraction))
                            }
                        }
                    }
                }
                .frame(height: 68)
                .padding(.top, 8)
            }
        }
    }

    private func storyCaps(_ text: String) -> some View {
        Text(text)
            .font(.ccDisplay(10.5))
            .tracking(1.6)
            .textCase(.uppercase)
            .opacity(0.75)
    }

    private func shareSummary(_ i: Int) -> String {
        switch i {
        case 0: "My \(wrapped.year) in sermons: \(wrapped.sermonCount) Lord's Days, \(wrapped.cardCount) cards, \(wrapped.longestRun) Sundays in a row."
        case 1: "In \(wrapped.year) I sat under \(wrapped.bookCount) books of Scripture."
        case 2: "Most preached in \(wrapped.year): \(wrapped.topText?.label ?? "")."
        case 3: wrapped.topLine.map { "“\($0.text)” — in my \(wrapped.year) sermon notes \($0.count) times." } ?? "My \(wrapped.year) in sermons."
        case 4: wrapped.topTopic.flatMap { WCFChapter.chapter($0.chapter) }.map { "Doctrine of \(wrapped.year): \($0.title) (WCF \($0.roman))." } ?? "My \(wrapped.year) in sermons."
        default: "\(wrapped.newChaptersCount) chapters of Scripture heard for the first time in \(wrapped.year)."
        }
    }
}
