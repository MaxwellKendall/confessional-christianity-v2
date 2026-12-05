// One sermon in the journal (TKL-944, pass 2 TKL-1058): the summary face
// (date, passage, title, key lines, WCF topic tags, cited references, card strip)
// and the swiped Fair copy face (the handwritten notes set in type, or an
// unavailable state for Lord's Days kept before pass 2). Previous and next walk
// the list as filtered when it was opened, so you never lose your place.
import SwiftUI
import SwiftData
import DomainKit

enum JournalSermonFace: String, CaseIterable {
    case summary
    case fairCopy

    var label: String { self == .summary ? "Summary card" : "Fair copy" }
}

struct JournalSermonView: View {
    let journal: LordsDayJournal
    /// Newest first: the journal's filtered list when the sermon was opened.
    let list: [UUID]
    let whereLabel: String
    let query: String
    @State var current: UUID
    var initialFace: JournalSermonFace = .summary
    /// DEBUG hook to preview the unavailable state for pre-pass-2 sermons.
    var hideFairCopyForPreview = false
    /// Opens the reel at this sermon (TKL-1085 pass 2).
    var onOpenReel: (UUID) -> Void = { _ in }
    /// Opens the reel on the notes page for this sermon (TKL-1231).
    var onOpenNotes: (UUID, String) -> Void = { _, _ in }
    /// Closes the sermon and filters the journal to that WCF chapter (TKL-1058).
    var onSelectTopic: (Int) -> Void = { _ in }
    var onDetailsUpdated: () -> Void = {}
    var onDeleted: (UUID) -> Void = { _ in }

    @State private var face: JournalSermonFace
    @State private var deletion: SermonDeletion?
    @State private var editingNote: LordsDayNote?
    @Environment(\.modelContext) private var context
    @Environment(SyncService.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(
        journal: LordsDayJournal,
        list: [UUID],
        whereLabel: String,
        query: String,
        current: UUID,
        initialFace: JournalSermonFace = .summary,
        hideFairCopyForPreview: Bool = false,
        onOpenReel: @escaping (UUID) -> Void = { _ in },
        onOpenNotes: @escaping (UUID, String) -> Void = { _, _ in },
        onSelectTopic: @escaping (Int) -> Void = { _ in },
        onDetailsUpdated: @escaping () -> Void = {},
        onDeleted: @escaping (UUID) -> Void = { _ in }
    ) {
        self.journal = journal
        self.list = list
        self.whereLabel = whereLabel
        self.query = query
        _current = State(initialValue: current)
        self.initialFace = initialFace
        self.hideFairCopyForPreview = hideFairCopyForPreview
        self.onOpenReel = onOpenReel
        self.onOpenNotes = onOpenNotes
        self.onSelectTopic = onSelectTopic
        self.onDetailsUpdated = onDetailsUpdated
        self.onDeleted = onDeleted
        _face = State(initialValue: initialFace)
    }

    private var entries: [JournalEntry] { list.compactMap(journal.entry(id:)) }

    var body: some View {
        let entries = entries
        let index = entries.firstIndex { $0.id == current } ?? 0
        VStack(spacing: 0) {
            topBar(position: index + 1, of: entries.count, entry: entries.indices.contains(index) ? entries[index] : nil)
            faceSwitcher
            if entries.indices.contains(index) {
                let entry = entries[index]
                TabView(selection: $face) {
                    ScrollView {
                        summaryPage(entry)
                            .padding(.horizontal, ChapelSpace.gutter)
                            .padding(.top, 10)
                            .padding(.bottom, 24)
                    }
                    .tag(JournalSermonFace.summary)

                    ScrollView {
                        fairCopyPage(entry)
                            .padding(.horizontal, ChapelSpace.gutter)
                            .padding(.top, 10)
                            .padding(.bottom, 24)
                    }
                    .tag(JournalSermonFace.fairCopy)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .id(current)
                bottomBar(entries: entries, index: index)
            }
        }
        .background(Color.ccPaper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .modifier(ConfirmSermonDeletion(target: $deletion) { id in
            onDeleted(id)
            dismiss()
        })
        .sheet(item: $editingNote) { note in
            EditSermonDetailsSheet(initial: SermonDetailsEdit(note: note)) { edit in
                try sync.lordsDayStore(in: context).updateDetails(edit, for: note)
                onDetailsUpdated()
            }
        }
    }

    private var faceSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(JournalSermonFace.allCases, id: \.self) { option in
                Button {
                    withAnimation(.snappy) { face = option }
                } label: {
                    Text(option.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(face == option ? Color.ccInk : Color.ccInk2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if face == option {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.ccSurface)
                                    .shadow(color: .ccShadow, radius: 1.5, y: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("journal.sermon.face.\(option.rawValue)")
            }
        }
        .padding(3)
        .background(Color.ccFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.bottom, 2)
    }

    private func topBar(position: Int, of count: Int, entry: JournalEntry?) -> some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    Text("Journal").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color.ccChapel)
            }
            .accessibilityIdentifier("journal.sermon.back")
            Text("\(whereLabel) · \(position) of \(count)")
                .font(.system(size: 12))
                .foregroundStyle(Color.ccInk3)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("journal.sermon.where")
            Button {
                if let note = try? sync.lordsDayStore(in: context).note(id: current) {
                    editingNote = note
                }
            } label: {
                Text("Edit")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.ccChapel)
            }
            .frame(minWidth: 44, alignment: .trailing)
            .accessibilityLabel("Edit sermon details")
            .accessibilityIdentifier("journal.sermon.editDetails")
            if let entry {
                Menu {
                    Button("Delete sermon", systemImage: "trash", role: .destructive) {
                        let title = SermonHeading(title: entry.title, passage: entry.passage, preacher: entry.preacher,
                                                  date: "Sermon").headline
                        deletion = SermonDeletion(id: entry.id, title: title, date: entry.serviceDate, cardCount: entry.cards.count)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.ccChapel)
                        .frame(minWidth: 32, minHeight: 44)
                }
                .accessibilityLabel("Sermon actions")
                .accessibilityIdentifier("journal.sermon.actions")
            }
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: Face 0 — Summary card

    @ViewBuilder private func summaryPage(_ entry: JournalEntry) -> some View {
        summary(entry)
        Button { onOpenReel(entry.id) } label: {
            HStack(spacing: 7) {
                Image(systemName: "rectangle.stack").font(.system(size: 14, weight: .semibold))
                Text("Read the cards").font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(Color.ccPaper)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Color.ccChapel, in: RoundedRectangle(cornerRadius: ChapelRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .accessibilityIdentifier("journal.sermon.readCards")
        Text("\(entry.cards.count) card\(entry.cards.count == 1 ? "" : "s") from this Lord's Day")
            .chapelCaps()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 16).padding(.bottom, 8)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(entry.cards.enumerated()), id: \.offset) { i, card in
                    Button { onOpenReel(entry.id) } label: {
                        JournalMiniCard(card: card, palette: LordsDayFeed.palette(card.palette(at: i), dark: scheme == .dark), passage: entry.passage)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, ChapelSpace.gutter)
        }
        .padding(.horizontal, -ChapelSpace.gutter)
        .accessibilityIdentifier("journal.sermon.strip")
        let again = journal.entries.filter { $0.id != entry.id && $0.bookIndex != nil && $0.bookIndex == entry.bookIndex && $0.chapter == entry.chapter }
        ForEach(again.prefix(2)) { other in
            Button { current = other.id } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also preached").font(.ccDisplay(9.5)).tracking(1.3).textCase(.uppercase).foregroundStyle(Color.ccGilt)
                    Text("\(other.passage ?? "") on \(other.serviceDate.journalDate)\(other.title.map { ": \($0)" } ?? "")")
                        .font(.system(size: 13.5)).foregroundStyle(Color.ccInk).multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 13).padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ccFill, in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .disabled(!list.contains(other.id) && !journal.entries.contains { $0.id == other.id })
        }
    }

    private func summary(_ entry: JournalEntry) -> some View {
        let band = LordsDayFeed.palette(entry.cards.first?.palette(at: 0) ?? LordsDayFeed.rotation[0], dark: scheme == .dark)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(entry.serviceDate.journalDate) · The Lord's Day").chapelCaps()
                if entry.isSample { SampleTag() }
            }
            // Named by the sermon (TKL-1061): title, else passage, else the date.
            let heading = SermonHeading(title: entry.title, passage: entry.passage, preacher: entry.preacher, date: entry.serviceDate.journalDate)
            Text(heading.headline).font(.ccDisplay(21, semibold: true)).foregroundStyle(Color.ccInk).padding(.top, 6)
                .accessibilityIdentifier("journal.sermon.passage")
            if let byline = heading.byline {
                Text(byline).font(.ccBody(17)).foregroundStyle(Color.ccInk2).padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entry.keyLines.enumerated()), id: \.offset) { i, line in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(i + 1)").font(.ccDisplay(12)).foregroundStyle(Color.ccGilt).frame(width: 24, alignment: .leading)
                        Text(highlighted(line)).font(.ccBody(14.5)).lineSpacing(3).foregroundStyle(Color.ccInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(Color.ccLine).frame(height: 1) }
                }
            }
            .padding(.top, 14)
            if let verse = entry.keyVerse {
                let text = verse.verseText()
                VStack(alignment: .leading, spacing: 6) {
                    Text(text ?? verse.readableReference ?? "").font(.ccBody(16)).lineSpacing(3).foregroundStyle(Color.ccInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if text != nil, let ref = verse.readableReference { Text(ref).chapelCaps() }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ccFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 14)
            }
            if !entry.topics.isEmpty {
                TopicTagFlow(chapters: entry.topics) { chapter in
                    dismiss()
                    onSelectTopic(chapter)
                }
                .padding(.top, 12)
            }
            if !entry.references.isEmpty {
                Text(entry.references.joined(separator: " · "))
                    .font(.system(size: 12.5)).foregroundStyle(Color.ccChapel)
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, 18).padding(.top, 25).padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ccSurface)
        .overlay(alignment: .top) { Rectangle().fill(Color(hex: band.field)).frame(height: 5) }
        .clipShape(RoundedRectangle(cornerRadius: ChapelRadius.sheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChapelRadius.sheet, style: .continuous).strokeBorder(Color.ccLine))
        .accessibilityIdentifier("journal.sermon.summary")
    }

    // MARK: Face 1 — Fair copy

    @ViewBuilder private func fairCopyPage(_ entry: JournalEntry) -> some View {
        let copy = hideFairCopyForPreview ? nil : entry.fairCopy
        let heading = SermonHeading(title: entry.title, passage: entry.passage, preacher: entry.preacher, date: entry.serviceDate.journalDate)

        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 3) {
                Text(entry.serviceDate.journalDate).chapelCaps()
                Text(entry.passage ?? heading.headline)
                    .font(.ccDisplay(19, semibold: true))
                    .foregroundStyle(Color.ccInk)
                    .multilineTextAlignment(.center)
                if let title = entry.title, title != (entry.passage ?? heading.headline) {
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.ccInk2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)

            if let copy {
                let blocks = FairCopyParser.parse(copy)
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    fairCopyBlock(block)
                }
            } else {
                VStack(alignment: .center, spacing: 10) {
                    Text("Fair copy unavailable")
                        .font(.ccDisplay(15, semibold: true))
                        .foregroundStyle(Color.ccInk)
                    Text("This Lord's Day was kept before fair copies were added. New notes are set in type automatically when captured.")
                        .font(.ccBody(14.5))
                        .lineSpacing(3)
                        .foregroundStyle(Color.ccInk2)
                        .multilineTextAlignment(.center)
                    if entry.transcript != nil {
                        Button { onOpenNotes(entry.id, query) } label: {
                            Text("Read your saved notes")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.ccChapel)
                                .padding(.horizontal, 16)
                                .frame(height: 38)
                                .background(Color.ccFill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .accessibilityIdentifier("journal.sermon.fairCopy.unavailable")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ccSurface, in: RoundedRectangle(cornerRadius: ChapelRadius.sheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChapelRadius.sheet, style: .continuous).strokeBorder(Color.ccLine))
        .accessibilityIdentifier("journal.sermon.fairCopy")

        if copy != nil {
            Text("Set in type from your notes.")
                .font(.system(size: 12))
                .foregroundStyle(Color.ccInk3)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 10)
        }
    }

    @ViewBuilder private func fairCopyBlock(_ block: FairCopyBlock) -> some View {
        switch block {
        case .heading(let text):
            Text(fairCopyStyled(text))
                .font(.ccDisplay(15, semibold: true))
                .tracking(0.6)
                .foregroundStyle(Color.ccInk)
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        case .quote(let text):
            let parts = splitQuoteAttribution(text)
            VStack(alignment: .leading, spacing: 4) {
                Text(fairCopyStyled(parts.quote))
                    .font(.ccBody(17))
                    .lineSpacing(4)
                    .foregroundStyle(Color.ccInk)
                    .fixedSize(horizontal: false, vertical: true)
                if let cite = parts.attribution {
                    Text(cite)
                        .font(.ccDisplay(10))
                        .tracking(1.2)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.ccInk3)
                }
            }
            .padding(.leading, 14)
            .padding(.vertical, 2)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.ccGilt).frame(width: 2)
            }
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").font(.ccBody(16.5)).foregroundStyle(Color.ccGilt)
                Text(fairCopyStyled(text))
                    .font(.ccBody(16.5))
                    .lineSpacing(4.5)
                    .foregroundStyle(Color.ccInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .paragraph(let text):
            Text(fairCopyStyled(text))
                .font(.ccBody(16.5))
                .lineSpacing(4.5)
                .foregroundStyle(Color.ccInk)
                .fixedSize(horizontal: false, vertical: true)
        case .pageBreak:
            Rectangle()
                .fill(Color.ccLine)
                .frame(height: 1)
                .padding(.vertical, 6)
        }
    }

    private func splitQuoteAttribution(_ text: String) -> (quote: String, attribution: String?) {
        guard let range = text.range(of: " — ", options: .backwards) else {
            return (text, nil)
        }
        let body = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        let cite = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty, !cite.isEmpty else { return (text, nil) }
        return (body, cite)
    }

    // MARK: Bottom nav

    private func bottomBar(entries: [JournalEntry], index: Int) -> some View {
        let earlier = entries.indices.contains(index + 1) ? entries[index + 1] : nil
        let later = index > 0 ? entries[index - 1] : nil
        return HStack(spacing: 8) {
            navButton("‹ \(earlier?.serviceDate.journalDate ?? "Earlier")", target: earlier, id: "earlier")
            navButton("\(later?.serviceDate.journalDate ?? "Later") ›", target: later, id: "later")
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.top, 10).padding(.bottom, 10)
        .background(Color.ccPaper)
        .overlay(alignment: .top) { Rectangle().fill(Color.ccLine).frame(height: 1) }
    }

    private func navButton(_ label: String, target: JournalEntry?, id: String) -> some View {
        Button { if let target { current = target.id } } label: {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.ccInk)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(Color.ccFill, in: RoundedRectangle(cornerRadius: ChapelRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .opacity(target == nil ? 0.35 : 1)
        .accessibilityIdentifier("journal.sermon.\(id)")
    }

    private func highlighted(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for word in query.split(whereSeparator: \.isWhitespace) {
            var start = out.startIndex
            while start < out.endIndex, let range = out[start...].range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive]) {
                out[range].backgroundColor = Color.ccGilt.opacity(0.25)
                start = range.upperBound
            }
        }
        return out
    }

    private static let referencePattern: NSRegularExpression = {
        var names = Set<String>(["Psalm", "Jn"])
        for (abbr, full) in bibleBookByAbbreviation where abbr != "New" {
            names.insert(full)
            names.insert(abbr)
            if let first = abbr.first, first.isNumber {
                names.insert("\(first) \(abbr.dropFirst())")
            }
        }
        let escaped = names.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return try! NSRegularExpression(pattern: #"\b(?:"# + escaped + #")\.?\s+\d+(?::\d+(?:[-–]\d+)?(?:,\s*\d+)*)?"#)
    }()

    /// Styles inline Scripture citations in Chapel green + subtle underline, plus search highlights.
    private func fairCopyStyled(_ text: String) -> AttributedString {
        var out = highlighted(text)
        let nsRange = NSRange(text.startIndex..., in: text)
        for match in Self.referencePattern.matches(in: text, range: nsRange) {
            guard let swiftRange = Range(match.range, in: text),
                  let attrRange = Range(swiftRange, in: out) else { continue }
            out[attrRange].foregroundColor = Color.ccChapel
            out[attrRange].underlineStyle = .single
            out[attrRange].underlineColor = UIColor(Color.ccChapel).withAlphaComponent(0.4)
        }
        return out
    }
}

/// Wrapping flow of WCF topic pills on the sermon summary card.
private struct TopicTagFlow: View {
    let chapters: [Int]
    let onTap: (Int) -> Void

    var body: some View {
        TopicFlowLayout(spacing: 6) {
            ForEach(chapters, id: \.self) { number in
                if let info = WCFChapter.chapter(number) {
                    Button { onTap(number) } label: {
                        Text("WCF \(info.roman) · \(info.shortTitle)")
                            .font(.ccDisplay(9.5))
                            .tracking(0.9)
                            .textCase(.uppercase)
                            .foregroundStyle(Color.ccInk2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.ccFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("journal.sermon.topic.\(number)")
                }
            }
        }
    }
}

private struct TopicFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            lineHeight = max(lineHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: min(maxWidth, x), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            lineHeight = max(lineHeight, size.height)
            x += size.width + spacing
        }
    }
}

/// A kept card in miniature: the feed's palette, a drop cap, its source.
private struct JournalMiniCard: View {
    let card: JournalCard
    let palette: QuoteCardPalette
    let passage: String?

    var body: some View {
        let text = card.kind == .verse ? (card.verseText() ?? card.readableReference ?? "") : card.body
        let label = card.kind == .verse ? (card.readableReference ?? "") : card.kind == .quote ? (card.attribution ?? passage ?? "") : (passage ?? "")
        VStack(alignment: .leading, spacing: 8) {
            (Text(String(text.prefix(1))).font(.ccDisplay(17)) + Text(String(text.dropFirst())).font(.ccBody(10.5)))
                .lineSpacing(1)
                .lineLimit(7)
            Text(label).font(.ccDisplay(6.5)).tracking(0.9).textCase(.uppercase).lineLimit(1)
        }
        .foregroundStyle(Color(hex: palette.ink))
        .padding(.horizontal, 10).padding(.vertical, 12)
        .frame(width: 118, height: 147.5, alignment: .leading)
        .background(Color(hex: palette.field), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color(hex: palette.ink).opacity(0.2)).padding(4))
        .accessibilityElement(children: .combine)
    }
}
