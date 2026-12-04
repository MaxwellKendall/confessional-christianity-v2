// One page of a sermon's stack (TKL-1063, design TKL-1062): a binding row
// naming the sermon with "N of M", the cover or a card's words, and a footer
// row inside the card with Read (verse cards) and Share. The same view draws
// the landing page's stack (compact) and each page of the reel (large).
import SwiftUI
import DomainKit
import UniformTypeIdentifiers

struct SermonCardBinding {
    /// Nil on the cover, which reads "THE LORD'S DAY".
    var title: String?
    var meta: String?
    var count: String
    /// Caps in place of the title: "FROM AN EARLIER SUNDAY" on a resurfaced line (TKL-1073).
    var eyebrow: String?
}

/// Under a resurfaced line: its sermon's title, then "date · preacher · passage".
struct SermonFromLine {
    var title: String
    var meta: String
}

struct SermonCover {
    var dateCaps: String
    var title: String
    var passage: String?
    var who: String?

    init(dateCaps: String, title: String, passage: String?, who: String?) {
        self.dateCaps = dateCaps; self.title = title; self.passage = passage; self.who = who
    }

    init(sermon: ReelSermon) {
        dateCaps = "SUNDAY · \(sermon.dateCaps)"
        title = sermon.title
        // The passage under the title, unless it already is the title.
        passage = sermon.title == sermon.passage ? nil : sermon.passage
        let who = [sermon.preacher, sermon.church].compactMap { $0 }
        self.who = who.isEmpty ? nil : who.joined(separator: " · ")
    }
}

enum SermonPage {
    case cover(SermonCover)
    case card(LordsDayFeedCard)
    /// A notes page after the cards (TKL-1231): the notes as read, or as typed.
    case notes(SermonNotesPage)
}

struct SermonCardView<Footer: View>: View {
    let page: SermonPage
    let binding: SermonCardBinding
    /// The light palette; dark mode swaps it here.
    let palette: QuoteCardPalette
    var large = false
    /// False drops the binding row and the rules around the body: the reel's top bar already names the sermon (TKL-1154).
    var showsBinding = true
    /// The first-Sunday sample sermon wears SAMPLE (TKL-1167): in the binding row, or top-right without one.
    var isSample = false
    var hint: String?
    var allowsNetwork = false
    var readerSource: ReaderSource?
    /// The kept sermon whose ordered card images the cover shares (TKL-1150).
    var coverShareSermon: ReelSermon?
    /// Opens the focused details sheet for a kept sermon's cover card (TKL-1085).
    var onEditDetails: (() -> Void)?
    var onDeleteSermon: (() -> Void)?
    /// A kept card's own actions in the reel (TKL-1114): Edit, Redraft (nil when it can't) and Remove.
    var cardActions: KeptCardActions?
    /// Replaces Read and Share (the draft cover's Review button).
    let footerOverride: Footer?
    /// A resurfaced line's sermon, under its words (TKL-1073).
    var from: SermonFromLine?
    /// "The whole sermon": a resurfaced line's way to its sermon's cover.
    var onWholeSermon: (() -> Void)?
    /// A journal search's words, highlighted on a notes page opened from it (TKL-1231).
    var notesHighlight: String?
    /// Tapping a `[?]` explains it for a moment.
    @State private var unclearTip = false
    @State private var unclearTipHide: Task<Void, Never>?
    @State private var verseTextState: VerseCardTextState
    @State private var shareImage: SermonShareImage?
    @Environment(\.colorScheme) private var colorScheme

    init(page: SermonPage, binding: SermonCardBinding, palette: QuoteCardPalette, large: Bool = false, hint: String? = nil,
         allowsNetwork: Bool = false, readerSource: ReaderSource? = nil, coverShareSermon: ReelSermon? = nil,
         onEditDetails: (() -> Void)? = nil, onDeleteSermon: (() -> Void)? = nil, cardActions: KeptCardActions? = nil,
         @ViewBuilder footer: () -> Footer) {
        self.page = page; self.binding = binding; self.palette = palette; self.large = large; self.hint = hint
        self.allowsNetwork = allowsNetwork; self.readerSource = readerSource; self.coverShareSermon = coverShareSermon
        self.onEditDetails = onEditDetails
        self.onDeleteSermon = onDeleteSermon
        self.cardActions = cardActions
        self.footerOverride = footer()
        if case .card(let card) = page {
            // A kept card's saved text first (TKL-1184), so it shows offline and needs no fetch.
            _verseTextState = State(initialValue: VerseCardTextState(osis: card.verseOsis))
        } else {
            _verseTextState = State(initialValue: VerseCardTextState(osis: nil))
        }
    }

    private func localVerseText(for osis: String) -> String? {
        isSample ? bundledEsvText(for: osis) : storedOrBundledVerseText(for: osis)
    }

    private var verseText: String? {
        verseTextState.text(for: card?.verseOsis, lookup: localVerseText(for:))
    }

    private var p: QuoteCardPalette { LordsDayFeed.palette(palette, dark: colorScheme == .dark) }
    private var field: Color { Color(hex: p.field) }
    private var ink: Color { Color(hex: p.ink) }
    private var accent: Color { Color(hex: p.accent) }
    private var muted: Color { Color(hex: p.muted) }
    private var frame: Color { Color(hex: p.frame) }
    private var card: LordsDayFeedCard? { if case .card(let c) = page { c } else { nil } }

    var body: some View {
        VStack(spacing: 0) {
            if showsBinding {
                bindingRow
                Rectangle().fill(frame).frame(height: 1)
            }
            bodyBlock
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, showsBinding ? 18 : 22)
                .padding(.bottom, 18)
            // Without the binding the card is one field: no rule boxes the footer either (TKL-1154).
            if showsBinding { Rectangle().fill(frame).frame(height: 1) }
            footerRow
        }
        .foregroundStyle(ink)
        .background(field)
        .overlay(alignment: .topTrailing) {
            if isSample && !showsBinding { sampleTag.padding(.top, 12).padding(.trailing, 14) }
        }
        .overlay(alignment: .bottom) { unclearTipView }
        .clipShape(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
        .task(id: VerseRequest(osis: card?.verseOsis, active: allowsNetwork)) {
            verseTextState.sync(to: card?.verseOsis, lookup: localVerseText(for:))
            guard verseTextState.text == nil, let osis = card?.verseOsis else { return }
            // The sample's verses are bundled; it never calls the network (TKL-1167).
            guard allowsNetwork, FirstSundaySampleContent.fetchesVerseLive(isSample: isSample) else { return }
            let text = Self.nonEmpty(await EsvClient.shared.text(for: osis))
            guard !Task.isCancelled else { return }
            verseTextState.applyFetched(text, for: osis)
            if let text { KeptVerseTexts.save(text, for: osis) }
        }
        .task(id: ShareRequest(card: card, verseText: verseText, dark: colorScheme == .dark)) {
            guard let card else { return }
            let verseText = verseText, dark = colorScheme == .dark
            let image = await Task.detached(priority: .userInitiated) { () -> SermonShareImage? in
                guard let png = card.sharePNG(verseText: verseText, dark: dark), let preview = UIImage(data: png) else { return nil }
                return SermonShareImage(png: png, preview: preview)
            }.value
            guard !Task.isCancelled else { return }
            shareImage = image
        }
    }

    private struct VerseRequest: Equatable { let osis: String?; let active: Bool }
    private struct ShareRequest: Equatable { let card: LordsDayFeedCard?; let verseText: String?; let dark: Bool }

    // MARK: binding

    private var sampleTag: some View { SampleTag(ink: muted, line: frame) }

    private var bindingRow: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                if let eyebrow = binding.eyebrow {
                    Text(eyebrow).font(.ccDisplay(12)).tracking(12 * 0.16).lineLimit(1)
                } else if let title = binding.title {
                    Text(title).font(.ccDisplay(15, semibold: true)).lineLimit(1)
                    if let meta = binding.meta {
                        Text(meta).font(.system(size: 12)).foregroundStyle(muted).lineLimit(1)
                    }
                } else {
                    Text("THE LORD'S DAY").font(.ccDisplay(12)).tracking(12 * 0.16).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isSample { sampleTag }
            if !binding.count.isEmpty {
                Text(binding.count).font(.system(size: 12)).foregroundStyle(muted).lineLimit(1)
                    .accessibilityIdentifier("lordsDay.cardCount")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
    }

    // MARK: body

    @ViewBuilder private var bodyBlock: some View {
        switch page {
        case .cover(let cover):
            VStack(alignment: .leading, spacing: 0) {
                Text(cover.dateCaps).font(.ccDisplay(11)).tracking(11 * 0.2).foregroundStyle(accent)
                Text(cover.title)
                    .font(.ccDisplay(large ? 34 : 30, semibold: true))
                    .lineLimit(4).minimumScaleFactor(0.6)
                    .padding(.top, 10).padding(.bottom, 12)
                if let passage = cover.passage { Text(passage).font(.ccBody(18)) }
                if let who = cover.who { Text(who).font(.system(size: 13)).foregroundStyle(muted).padding(.top, 6) }
            }
        case .card(let card):
            if cardActions?.isRedrafting == true {
                RedraftShimmerBody(kindLabel: card.kind.label, ink: ink, accent: accent, muted: muted)
                    .accessibilityIdentifier("lordsDay.card.redrafting")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    kindLabel(card.kind).padding(.bottom, 16)
                    content(card)
                    if let from {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(from.title).font(.ccDisplay(12)).tracking(12 * 0.14).textCase(.uppercase).foregroundStyle(accent)
                            Text(from.meta).font(.ccUI(13)).foregroundStyle(muted)
                        }
                        .padding(.top, 18)
                        .accessibilityIdentifier("lordsDay.resurfaced.from")
                    }
                }
            }
        case .notes(let notes):
            notesBody(notes)
        }
    }

    // MARK: notes pages (TKL-1231, design TKL-1230)

    private func notesBody(_ notes: SermonNotesPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Rectangle().fill(accent).frame(width: 22, height: 1)
                Text(notes.label).font(.ccDisplay(11)).tracking(11 * 0.2).textCase(.uppercase).foregroundStyle(accent)
            }
            .accessibilityIdentifier("lordsDay.notes.label")
            Text(notes.subLine).font(.system(size: 12.5)).foregroundStyle(muted).lineSpacing(2)
                .padding(.top, 8).padding(.bottom, 14)
                .accessibilityIdentifier("lordsDay.notes.sub")
            // A long page scrolls inside its card; one that fits leaves the swipe to the reel.
            ScrollView(.vertical, showsIndicators: false) {
                Text(notesText(notes))
                    .font(.ccBody(17))
                    .lineSpacing(17 * 0.55 - 6)
                    .tint(accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 28)
                    .accessibilityIdentifier("lordsDay.notes.text")
            }
            .scrollBounceBehavior(.basedOnSize)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .environment(\.openURL, OpenURLAction { url in
                if url == Self.unclearURL { showUnclearTip() }
                return .handled
            })
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    static var unclearURL: URL { URL(string: "confessionalchristianity://notes/unclear")! }

    /// The page as written: `[?]` a dotted gap with "?" in the accent, a search's words highlighted.
    private func notesText(_ notes: SermonNotesPage) -> AttributedString {
        var out = AttributedString()
        for run in notes.runs(highlighting: notesHighlight) {
            switch run {
            case .text(let text):
                out += AttributedString(text)
            case .match(let text):
                var match = AttributedString(text)
                match.backgroundColor = accent.opacity(0.22)
                out += match
            case .unclear:
                var gap = unclearGap(size: 13)
                gap.link = Self.unclearURL
                out += gap
            }
        }
        return out
    }

    /// `[?]`: a dotted gap with "?" in the accent, never a guess.
    private func unclearGap(size: CGFloat) -> AttributedString {
        var gap = AttributedString("\u{2003}?\u{2003}")
        gap.font = .ccDisplay(size)
        gap.foregroundColor = accent
        gap.underlineStyle = Text.LineStyle(pattern: .dot, color: accent)
        return gap
    }

    private func showUnclearTip() {
        unclearTipHide?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { unclearTip = true }
        unclearTipHide = Task {
            try? await Task.sleep(for: .milliseconds(2600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { unclearTip = false }
        }
    }

    @ViewBuilder private var unclearTipView: some View {
        if unclearTip {
            Text(SermonNotes.unclearExplanation)
                .font(.system(size: 13)).lineSpacing(2)
                .foregroundStyle(field)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ink, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 22).padding(.bottom, 70)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .allowsHitTesting(false)
                .accessibilityIdentifier("lordsDay.notes.tip")
        }
    }

    /// The footer's legend for `[?]`, or where the photos are.
    @ViewBuilder private func notesFooter(_ notes: SermonNotesPage) -> some View {
        if notes.hasUnclearWord, let line = notes.footerNote {
            HStack(spacing: 6) {
                Text(unclearGap(size: 12))
                Text(line).font(.system(size: 12)).foregroundStyle(muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lordsDay.notes.legend")
        } else if let line = notes.footerNote {
            Text(line).font(.system(size: 12)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityIdentifier("lordsDay.notes.footer")
        }
    }

    private func kindLabel(_ kind: CardKind) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(accent).frame(width: 22, height: 1)
            Text(kind.label).font(.ccDisplay(11)).tracking(11 * 0.24).textCase(.uppercase).foregroundStyle(accent)
            Rectangle().fill(accent).frame(width: 22, height: 1)
        }
    }

    private var textSize: CGFloat { large ? 28 : 25 }

    @ViewBuilder private func content(_ card: LordsDayFeedCard) -> some View {
        switch card.kind {
        case .keyPoint:
            words(card.body)
            attribution(card.attributionLine)
        case .quote:
            Text("\u{201C}").font(.ccBody(42)).foregroundStyle(accent).frame(height: 22, alignment: .top)
            words(card.body)
            attribution(card.attributionLine)
        case .verse:
            if let verseText {
                let parts = verseLead(verseText)
                (Text(parts.lead.isEmpty ? "" : parts.lead + " ").font(.ccDisplay(textSize * 0.92)).foregroundColor(accent)
                    + Text(parts.rest).font(.ccBody(textSize)))
                    .lineSpacing(textSize * 0.32 - 6)
                    .lineLimit(large ? 12 : 7).minimumScaleFactor(0.5)
                if let ref = card.reference {
                    Text(ref).font(.ccDisplay(12)).tracking(12 * 0.14).textCase(.uppercase).foregroundStyle(accent).padding(.top, 14)
                }
            } else {
                // No text yet (offline, or a reference that doesn't parse): the reference carries the card.
                words(card.reference ?? "")
                Text(card.verseOsis == nil ? "Open it in your Bible." : "The verse appears when you're online.")
                    .font(.system(size: 13)).foregroundStyle(muted).padding(.top, 14)
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.ccBody(textSize)).lineSpacing(textSize * 0.32 - 6)
            .lineLimit(large ? 14 : 8).minimumScaleFactor(0.5)
    }

    @ViewBuilder private func attribution(_ line: String?) -> some View {
        if let line { Text(line).font(.system(size: 13)).foregroundStyle(muted).padding(.top, 14).lineLimit(2) }
    }

    // MARK: footer

    private var footerRow: some View {
        HStack(spacing: 10) {
            if let onWholeSermon {
                Button(action: onWholeSermon) { SermonPill(title: "The whole sermon", systemImage: "arrow.up.to.line", ink: ink) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lordsDay.resurfaced.wholeSermon")
            }
            if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.8) }
            if case .notes(let notes) = page { notesFooter(notes) }
            Spacer(minLength: 0)
            if let footerOverride, !(footerOverride is EmptyView) {
                footerOverride
            } else {
                HStack(spacing: 6) {
                    if let readerSource {
                        NavigationLink(value: ScriptureRoute.reader(readerSource)) { pill("Read", systemImage: "book") }
                            .accessibilityIdentifier("lordsDay.read")
                    }
                    if card == nil, let onEditDetails {
                        Button(action: onEditDetails) { pill("Edit details", systemImage: "pencil") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit sermon details")
                            .accessibilityIdentifier("lordsDay.cover.editDetails")
                    }
                    if card == nil, let onDeleteSermon {
                        Menu {
                            Button("Delete sermon", systemImage: "trash", role: .destructive, action: onDeleteSermon)
                        } label: {
                            pill("", systemImage: "ellipsis")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Sermon actions")
                        .accessibilityIdentifier("lordsDay.reel.sermonActions")
                    }
                    if card != nil, let cardActions, !cardActions.isRedrafting {
                        // A resurfaced card also shows "The whole sermon": Edit joins the menu so Share keeps its label.
                        if onWholeSermon == nil {
                            Button(action: cardActions.edit) { pill("Edit", systemImage: "pencil") }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit this card")
                                .accessibilityIdentifier("lordsDay.card.edit")
                        }
                        Menu {
                            if onWholeSermon != nil {
                                Button("Edit", systemImage: "pencil", action: cardActions.edit)
                            }
                            if let redraft = cardActions.redraft {
                                Button("Redraft", systemImage: "arrow.triangle.2.circlepath", action: redraft)
                            }
                            Button("Remove card", systemImage: "trash", role: .destructive, action: cardActions.remove)
                        } label: {
                            pill("", systemImage: "ellipsis")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Card actions")
                        .accessibilityIdentifier("lordsDay.card.actions")
                    }
                    shareButton.accessibilityLabel(card == nil ? "Share this sermon" : "Share this card")
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 12, trailing: 12))
        // A notes page has no pills: keep the footer the height of a card's.
        .frame(minHeight: 56)
    }

    func pill(_ title: String, systemImage: String) -> some View {
        SermonPill(title: title, systemImage: systemImage, ink: ink)
    }

    @ViewBuilder private var shareButton: some View {
        if let card {
            let text = card.shareText(verseText: verseText)
            Group {
                if let shareImage {
                    ShareLink(item: shareImage, message: Text(text),
                              preview: SharePreview(card.kind.label, image: Image(uiImage: shareImage.preview))) {
                        pill("Share", systemImage: "square.and.arrow.up")
                    }
                } else {
                    ShareLink(item: text) { pill("Share", systemImage: "square.and.arrow.up") }
                }
            }
            // Sharing the sample is never counted (TKL-1167).
            .simultaneousGesture(TapGesture().onEnded { if !isSample { LoopCounter.record(.cardShared(kind: card.kind)) } })
        } else if let sermon = coverShareSermon, !sermon.cards.isEmpty {
            let shareImages = sermon.shareImages(dark: colorScheme == .dark,
                                                verseText: StoredVerseTexts.shared?.lookup() ?? bundledEsvText)
            let renderer = SermonCardExport.renderer(for: shareImages)
            let images = shareImages.map { SermonCardExport(image: $0, renderer: renderer) }
            ShareLink(items: images, preview: { item in
                SharePreview("Sermon card \(item.image.position) of \(images.count)", image: item)
            }) {
                pill("Share", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("lordsDay.cover.share")
        }
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

extension SermonCardView where Footer == EmptyView {
    init(page: SermonPage, binding: SermonCardBinding, palette: QuoteCardPalette, large: Bool = false, hint: String? = nil,
         allowsNetwork: Bool = false, readerSource: ReaderSource? = nil, coverShareSermon: ReelSermon? = nil,
         onEditDetails: (() -> Void)? = nil, onDeleteSermon: (() -> Void)? = nil, cardActions: KeptCardActions? = nil) {
        self.init(page: page, binding: binding, palette: palette, large: large, hint: hint, allowsNetwork: allowsNetwork,
                  readerSource: readerSource, coverShareSermon: coverShareSermon, onEditDetails: onEditDetails,
                  onDeleteSermon: onDeleteSermon, cardActions: cardActions) { EmptyView() }
    }
}

extension SermonCardView where Footer == EmptyView {
    /// Page `page` of a kept sermon.
    /// `showsBinding` false drops the binding row: the reel's top bar already names the sermon, its date,
    /// passage and "N OF M" (TKL-1154).
    init(sermon: ReelSermon, page: Int, large: Bool = false, resurfaced: Bool = false, showsBinding: Bool = true,
         onWholeSermon: (() -> Void)? = nil, hint: String? = nil, allowsNetwork: Bool = false,
         onEditDetails: (() -> Void)? = nil, onDeleteSermon: (() -> Void)? = nil, cardActions: KeptCardActions? = nil,
         notesHighlight: String? = nil) {
        let card = sermon.card(atPage: page)
        let resurfaced = resurfaced && card != nil
        self.init(
            page: card.map(SermonPage.card) ?? sermon.notesPage(atPage: page).map(SermonPage.notes) ?? .cover(SermonCover(sermon: sermon)),
            binding: SermonCardBinding(title: page == 0 ? nil : sermon.title, meta: sermon.meta, count: sermon.countLabel(atPage: page),
                                       eyebrow: resurfaced ? "FROM AN EARLIER SUNDAY" : nil),
            palette: sermon.palette(atPage: page), large: large, hint: hint, allowsNetwork: allowsNetwork,
            readerSource: card.flatMap(sermon.readerSource(for:)),
            coverShareSermon: page == 0 ? sermon : nil,
            onEditDetails: page == 0 ? onEditDetails : nil,
            onDeleteSermon: page == 0 ? onDeleteSermon : nil,
            cardActions: page == 0 ? nil : cardActions
        )
        self.showsBinding = showsBinding
        self.isSample = sermon.isSample
        self.notesHighlight = notesHighlight
        #if DEBUG
        // Screenshot hook: `-LordsDayNotesTip YES` shows the [?] explanation on a notes page that has one.
        if sermon.notesPage(atPage: page)?.hasUnclearWord == true, UserDefaults.standard.bool(forKey: "LordsDayNotesTip") {
            _unclearTip = State(initialValue: true)
        }
        #endif
        if resurfaced {
            // "November 8 · preacher · passage", the preacher left out when unknown.
            let date = sermon.longDate.components(separatedBy: ", ").last ?? sermon.shortDate
            from = SermonFromLine(title: sermon.title,
                                  meta: [date, sermon.preacher, sermon.title == sermon.passage ? nil : sermon.passage]
                                      .compactMap { $0 }.joined(separator: " · "))
            self.onWholeSermon = onWholeSermon
        }
    }
}

/// What a kept card's Edit, Redraft and Remove do (TKL-1114).
struct KeptCardActions {
    var isRedrafting = false
    let edit: () -> Void
    /// Nil hides Redraft.
    let redraft: (() -> Void)?
    let remove: () -> Void
}

struct SermonPill: View {
    let title: String
    let systemImage: String
    let ink: Color
    var solid = false
    var field: Color = .clear

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).font(.system(size: 13, weight: .semibold))
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(solid ? field : ink)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(solid ? ink : ink.opacity(0.10), in: Capsule())
        .contentShape(Capsule())
    }
}

/// The card's PNG for the share sheet (TKL-1060).
struct SermonShareImage: Transferable {
    let png: Data
    let preview: UIImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName("Confessional Christianity.png")
    }
}

/// The system requests each PNG only when it needs that share item. A verse whose text
/// isn't bundled is fetched then (cached, like the card on screen); offline it shows its reference.
/// The sheet asks for every item at once and the receiving app keeps them in arrival order, so the
/// shared renderer lets card N's PNG arrive only after cards 1...N-1 have, a beat apart.
private struct SermonCardExport: Transferable {
    let image: ReelSermon.ShareImage
    let renderer: InOrderRenderer<Data?>

    static func renderer(for images: [ReelSermon.ShareImage]) -> InOrderRenderer<Data?> {
        InOrderRenderer(count: images.count, spacing: .milliseconds(40)) { index in
            let image = images[index]
            var fetched: String?
            if let osis = image.missingVerseOsis { fetched = await EsvClient.shared.text(for: osis) }
            return image.png(fetchedVerseText: fetched)
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            guard let png = await item.renderer.output(at: item.image.position - 1) else { throw CocoaError(.fileWriteUnknown) }
            return png
        }
        .suggestedFileName { item in String(format: "Sermon card %03d.png", item.image.position) }
    }
}

/// SAMPLE, on the first-Sunday sample sermon wherever it shows (TKL-1167): its cards, the reel, the journal.
struct SampleTag: View {
    var ink: Color = .ccInk3
    var line: Color = .ccLine

    var body: some View {
        Text("SAMPLE").font(.system(size: 9.5, weight: .medium)).tracking(9.5 * 0.12).foregroundStyle(ink)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(line, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("Sample sermon")
            .accessibilityIdentifier("lordsDay.sampleTag")
    }
}

