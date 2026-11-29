// The per-card editor (TKL-863, shared in TKL-1114): kind chips, then the card's
// words (plus who said it for a quote) or a verse's reference with Pick in Bible.
// The review edits a draft in place with it; the reel edits a kept card with it
// in `KeptCardEditSheet`. One editor, so a card edits the same before and after Keep.
import SwiftUI
import DomainKit

struct CardEditorColors {
    let field: Color, ink: Color, accent: Color, muted: Color, frame: Color

    init(_ palette: QuoteCardPalette) {
        field = Color(hex: palette.field); ink = Color(hex: palette.ink); accent = Color(hex: palette.accent)
        muted = Color(hex: palette.muted); frame = Color(hex: palette.frame)
    }
}

struct CardEditorFields: View {
    @Binding var kind: CardKind
    @Binding var words: String
    @Binding var attribution: String
    @Binding var verseRef: String
    var focused: FocusState<Bool>.Binding
    let colors: CardEditorColors
    let onPickVerse: () -> Void

    private var ink: Color { colors.ink }
    private var field: Color { colors.field }
    private var muted: Color { colors.muted }
    private var frame: Color { colors.frame }
    private var accent: Color { colors.accent }

    /// A verse needs a reference that parses; other cards need words.
    nonisolated static func canSave(kind: CardKind, words: String, verseRef: String) -> Bool {
        if kind == .verse {
            if case .valid = validateSermonPassage(verseRef) { return true }
            return false
        }
        return !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var verseEditError: String? {
        guard kind == .verse else { return nil }
        let trimmed = verseRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if case .invalid(let msg) = validateSermonPassage(trimmed) { return msg }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(CardKind.allCases, id: \.self) { option in
                    Button {
                        kind = option
                    } label: {
                        Text(option.label)
                            .font(.ccUI(12, weight: kind == option ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(kind == option ? ink : ink.opacity(0.10), in: Capsule())
                            .foregroundStyle(kind == option ? field : ink)
                    }
                    .buttonStyle(.plain)
                }
            }

            if kind == .verse {
                Text("Reference")
                    .font(.ccUI(11.5, weight: .medium))
                    .foregroundStyle(muted)
                TextField("e.g. Revelation 2:10", text: $verseRef)
                    .font(.ccUI(16))
                    .foregroundStyle(ink)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused(focused)
                    .padding(10)
                    .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(frame, lineWidth: 1))
                    .accessibilityIdentifier("review.edit.verseRef")
                if let verseEditError {
                    Text(verseEditError)
                        .font(.ccUI(12))
                        .foregroundStyle(.ccDanger)
                }
                Button(action: onPickVerse) {
                    Label("Pick in Bible", systemImage: "book")
                        .font(.ccUI(13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            } else {
                Text("Text")
                    .font(.ccUI(11.5, weight: .medium))
                    .foregroundStyle(muted)
                TextField("Card words", text: $words, axis: .vertical)
                    .font(.ccBody(17))
                    .lineSpacing(3)
                    .lineLimit(3...6)
                    .foregroundStyle(ink)
                    .focused(focused)
                    .padding(10)
                    .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(frame, lineWidth: 1))
                    .accessibilityIdentifier("review.edit.words")

                if kind == .quote {
                    Text("Who said it")
                        .font(.ccUI(11.5, weight: .medium))
                        .foregroundStyle(muted)
                    TextField("Preacher or author", text: $attribution)
                        .font(.ccUI(15))
                        .foregroundStyle(ink)
                        .textInputAutocapitalization(.words)
                        .padding(10)
                        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(frame, lineWidth: 1))
                        .accessibilityIdentifier("review.edit.attribution")
                }
            }
        }
    }
}

/// What the reel's editor starts from and saves: a kept card's fields as the editor shows them.
struct KeptCardEdit: Identifiable {
    let id: UUID
    let palette: QuoteCardPalette
    var kind: CardKind
    var words: String
    var attribution: String
    var verseRef: String
    /// What the card says now: nil names the preacher. Kept unless the name is changed.
    private let originalAttribution: String?
    private let initialAttribution: String
    /// The sermon's passage, where Pick in Bible opens for a card with no verse yet.
    let passage: String?

    init(card: NoteCard, palette: QuoteCardPalette, preacher: String?, passage: String?) {
        id = card.id
        self.palette = palette
        kind = card.kind
        words = card.body
        attribution = card.attribution ?? preacher ?? ""
        originalAttribution = card.attribution
        initialAttribution = attribution
        if let ref = card.verseRef {
            verseRef = ReaderChapter.chapterOSIS(for: ref) != nil ? parseOsisBibleReference(ref) : ref
        } else {
            verseRef = ""
        }
        self.passage = passage
    }

    /// The card to save, or nil while it can't be saved.
    var kept: KeptCard? {
        guard CardEditorFields.canSave(kind: kind, words: words, verseRef: verseRef) else { return nil }
        if kind == .verse {
            guard case .valid(_, let osis) = validateSermonPassage(verseRef) else { return nil }
            return KeptCard(kind: .verse, body: "", verseRef: osis, attribution: nil, editedByUser: true)
        }
        return KeptCard(kind: kind, body: words.trimmingCharacters(in: .whitespacesAndNewlines), verseRef: nil,
                        attribution: kind == .quote ? quoteAttribution : nil, editedByUser: true)
    }

    /// Blank names no one, not even the preacher (as in the review).
    private var quoteAttribution: String? {
        attribution == initialAttribution ? originalAttribution : (normalizedNoteField(attribution) ?? "")
    }
}

/// Editing a kept card from the reel (TKL-1114): the review's editor on the card's own colours.
struct KeptCardEditSheet: View {
    @State var edit: KeptCardEdit
    let onSave: (KeptCard) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @State private var pickingVerse = false
    @State private var failed = false

    private var palette: QuoteCardPalette { LordsDayFeed.palette(edit.palette, dark: colorScheme == .dark) }

    var body: some View {
        NavigationStack {
            ScrollView {
                CardEditorFields(kind: $edit.kind, words: $edit.words, attribution: $edit.attribution, verseRef: $edit.verseRef,
                                 focused: $focused, colors: CardEditorColors(palette), onPickVerse: { pickingVerse = true })
                    .padding(18)
                    .background(Color(hex: palette.field), in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .continuous))
                    .padding(ChapelSpace.gutter)
            }
            .background(Color.ccPaper)
            .navigationTitle("Edit card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("reel.edit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let kept = edit.kept else { return }
                        do { try onSave(kept); dismiss() } catch { failed = true }
                    }
                    .disabled(edit.kept == nil)
                    .accessibilityIdentifier("reel.edit.save")
                }
            }
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focused = true } }
            .sheet(isPresented: $pickingVerse) {
                let startOsis = edit.verseRef.isEmpty
                    ? edit.passage.flatMap(citationToOsis)
                    : (ReaderChapter.chapterOSIS(for: edit.verseRef) != nil ? edit.verseRef : citationToOsis(edit.verseRef))
                VersePickerView(startOsis: startOsis) { osis in
                    edit.verseRef = parseOsisBibleReference(osis)
                    edit.kind = .verse
                }
            }
            .alert("Couldn't save the card", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Please try again.")
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Shimmer placeholder inside a card while it redrafts; sibling cards stay interactive.
struct RedraftShimmerBody: View {
    let kindLabel: String
    let ink: Color
    let accent: Color
    let muted: Color
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            Text(kindLabel)
                .font(.ccDisplay(10.5))
                .tracking(10.5 * 0.22)
                .textCase(.uppercase)
                .foregroundStyle(accent)
            ForEach([0.90, 0.75, 0.55], id: \.self) { fraction in
                GeometryReader { geo in
                    Capsule()
                        .fill(ink.opacity(pulse ? 0.18 : 0.08))
                        .frame(width: geo.size.width * fraction)
                }
                .frame(height: 15)
            }
            Text("Redrafting from your notes…")
                .font(.ccUI(13))
                .foregroundStyle(muted)
                .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

