// The widgets' faces (TKL-1159), laid out to the approved TKL-1157 prototype. Compiled into
// the widget extension and the app: the extension wraps them in WidgetKit, and the app's DEBUG
// gallery (`-WidgetGallery`) draws them at widget size so every state can be screenshotted.
// Colours come from Chapel and the QuoteCard palettes only; DomainKit decides every word.
import SwiftUI
import WidgetKit
import DomainKit

/// Which face to draw: a Home Screen size or a Lock Screen accessory.
enum WidgetFaceSize: String, CaseIterable, Sendable {
    case small, medium, large, lockRectangular, lockInline

    init(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        case .accessoryRectangular: self = .lockRectangular
        case .accessoryInline: self = .lockInline
        default: self = .large
        }
    }
}

/// The colours a face draws with. In tinted and clear Home Screen modes everything is white
/// at the prototype's opacities, and the accent parts sit in `widgetAccentable` groups so the
/// system draws them in the person's tint.
struct WidgetInk {
    var field: Color
    var ink: Color
    var ink2: Color
    var muted: Color
    var accent: Color
    var frame: Color
    var fill: Color
    var chapel: Color
    var onChapel: Color
    var tinted: Bool

    /// Chapel paper: the catechism widget and the waiting and empty faces.
    static let chapel = WidgetInk(field: .ccSurface, ink: .ccInk, ink2: .ccInk2, muted: .ccInk3, accent: .ccGilt,
                                  frame: .ccLine, fill: .ccFill, chapel: .ccChapel, onChapel: .ccOnChapel, tinted: false)

    /// A kept card's QuoteCard palette (already swapped for dark mode).
    static func palette(_ p: QuoteCardPalette) -> WidgetInk {
        WidgetInk(field: Color(hex: p.field), ink: Color(hex: p.ink), ink2: Color(hex: p.ink), muted: Color(hex: p.muted),
                  accent: Color(hex: p.accent), frame: Color(hex: p.frame), fill: Color(hex: p.frame).opacity(0.35),
                  chapel: Color(hex: p.accent), onChapel: Color(hex: p.field), tinted: false)
    }

    /// Tinted and clear modes. `accent` is white in a widget (the system tints it); the
    /// gallery passes a stand-in tint so a screenshot shows which parts are accentable.
    static func tinted(accent: Color = .white) -> WidgetInk {
        WidgetInk(field: .clear, ink: .white.opacity(0.92), ink2: .white.opacity(0.7), muted: .white.opacity(0.55),
                  accent: accent, frame: .white.opacity(0.16), fill: .white.opacity(0.1), chapel: accent,
                  onChapel: accent, tinted: true)
    }
}

// MARK: - Shared pieces

/// The tracked Cinzel kind label with its hairline rules: "— KEY POINT —", or "KEY POINT —" when `leading` is false.
private struct KindLabel: View {
    let text: String
    var size: CGFloat = 9
    var leading = false
    let ink: WidgetInk

    var body: some View {
        HStack(spacing: 7) {
            if leading { rule }
            Text(text).font(.ccDisplay(size)).tracking(size * 0.22).foregroundStyle(ink.accent).lineLimit(1)
            rule
        }
        .widgetAccentable()
    }

    private var rule: some View { Rectangle().fill(ink.accent).frame(width: 14, height: 1) }
}

private struct Pips: View {
    let index: Int
    let count: Int
    let ink: WidgetInk

    var body: some View {
        let pips = widgetPips(index: index, count: count)
        HStack(spacing: 4) {
            ForEach(0..<pips.count, id: \.self) { i in
                if i == pips.current {
                    Capsule().fill(ink.accent).frame(width: 14, height: 5).widgetAccentable()
                } else {
                    Circle().fill(ink.frame).frame(width: 5, height: 5)
                }
            }
        }
    }
}

/// The rail as the next-card button (TKL-1186). It draws exactly the `Pips`; only the hit area
/// grows: the full footer row (32 pt tall) from the rail's leading edge to the widget's trailing
/// edge, by padding inside the button and the same padding taken back outside it, so nothing moves.
/// Everything outside the button still falls through to the face's `widgetURL`.
private struct NextCardRail: View {
    let index: Int
    let count: Int
    let ink: WidgetInk
    /// The face's trailing padding: the distance from the rail's row to the widget's edge.
    let trailingInset: CGFloat
    /// True where the rail sits at the row's leading edge (the small face): the row then runs on to the trailing edge.
    var fillsRow = false

    private static let rowHeight: CGFloat = 32
    private static let pipHeight: CGFloat = 5

    var body: some View {
        let vertical = (Self.rowHeight - Self.pipHeight) / 2
        let rail = Pips(index: index, count: count, ink: ink)
            .frame(maxWidth: fillsRow ? .infinity : nil, alignment: .leading)
            .padding(.vertical, vertical)
            .padding(.trailing, trailingInset)
            .contentShape(Rectangle())
        #if WIDGET_EXTENSION
        Button(intent: NextLordsDayCardIntent()) { rail }
            .buttonStyle(.plain)
            .padding(.vertical, -vertical)
            .padding(.trailing, -trailingInset)
            .accessibilityLabel("Next card")
        #else
        // The app's gallery: the same rail and layout, without the extension's intent.
        rail
            .padding(.vertical, -vertical)
            .padding(.trailing, -trailingInset)
        #endif
    }
}

/// The sermon pill (TKL-1211, design TKL-1217): "2 of 5 ›" at the trailing end of the medium and
/// large faces' title row. A tap shows the next of the newest kept sermons (NextLordsDaySermonIntent).
/// The hit area grows past the outline, as the prototype's does, without moving anything.
private struct WidgetSermonPill: View {
    let label: String
    let ink: WidgetInk

    private static let hit = EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 16)

    var body: some View {
        let pill = HStack(spacing: 5) {
            Image(systemName: "square.on.square").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ink.accent).widgetAccentable()
            Text(label).font(.ccUI(11, weight: .semibold)).foregroundStyle(ink.ink).lineLimit(1)
            Text("\u{203A}").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.accent).widgetAccentable()
        }
        .padding(.leading, 8).padding(.trailing, 9)
        .frame(height: 24)
        .overlay(Capsule().strokeBorder(ink.frame, lineWidth: 1))
        .fixedSize()
        .padding(Self.hit)
        .contentShape(Rectangle())
        #if WIDGET_EXTENSION
        Button(intent: NextLordsDaySermonIntent()) { pill }
            .buttonStyle(.plain)
            .padding(-Self.hit)
            .accessibilityLabel("Next sermon, \(label)")
        #else
        pill.padding(-Self.hit)
        #endif
    }
}

private extension EdgeInsets {
    static prefix func - (e: EdgeInsets) -> EdgeInsets {
        EdgeInsets(top: -e.top, leading: -e.leading, bottom: -e.bottom, trailing: -e.trailing)
    }
}

private struct Rule: View {
    let ink: WidgetInk
    var body: some View { Rectangle().fill(ink.frame).frame(height: 1) }
}

/// A card's words: a verse's lead-in in Cinzel and the accent, then the rest in Marcellus.
@MainActor private func cardWords(_ face: LordsDayWidgetCardFace, size: CGFloat, ink: WidgetInk) -> Text {
    let rest = Text(face.text).font(.ccBody(size)).foregroundStyle(ink.ink)
    guard let lead = face.lead else { return rest }
    return Text(lead).font(.ccDisplay(size * 0.92)).foregroundStyle(ink.accent) + Text(" ") + rest
}

private struct QuoteMark: View {
    var size: CGFloat = 30
    let ink: WidgetInk
    var body: some View {
        Text("\u{201C}").font(.ccBody(size)).foregroundStyle(ink.accent)
            .frame(height: size * 0.47, alignment: .top).clipped().widgetAccentable()
    }
}

/// Under a card: a verse's reference in Cinzel, or a quote's speaker.
@MainActor @ViewBuilder private func footerLine(_ face: LordsDayWidgetCardFace, ink: WidgetInk) -> some View {
    if let reference = face.reference {
        Text(reference).font(.ccDisplay(9.5)).tracking(9.5 * 0.12).foregroundStyle(ink.accent).lineLimit(1).widgetAccentable()
    } else if let attribution = face.attribution {
        Text(attribution).font(.ccUI(10.5)).foregroundStyle(ink.muted).lineLimit(1)
    }
}

/// The medium and large faces' binding: an accent ribbon beside the sermon's title and a meta line.
private struct SermonBinding<Trailing: View>: View {
    let title: String
    let meta: String
    var titleSize: CGFloat = 12.5
    /// "EARLIER SUNDAY" over the title, on the large face (TKL-1211).
    var eyebrow: String? = nil
    let ink: WidgetInk
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(ink.accent).frame(width: 3).widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                if let eyebrow {
                    Text(eyebrow).font(.ccDisplay(8.5)).tracking(8.5 * 0.18).foregroundStyle(ink.accent).lineLimit(1)
                        .widgetAccentable()
                }
                Text(title).font(.ccDisplay(titleSize, semibold: true)).foregroundStyle(ink.ink).lineLimit(1)
                Text(meta).font(.ccUI(10.5)).foregroundStyle(ink.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The rounded tile with a symbol, on the small and large waiting and empty faces.
private struct Glyph: View {
    let symbol: String
    var side: CGFloat = 30
    let ink: WidgetInk

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
            .fill(ink.fill)
            .frame(width: side, height: side)
            .overlay { Image(systemName: symbol).font(.system(size: side * 0.44, weight: .regular)).foregroundStyle(ink.chapel) }
            .widgetAccentable()
    }
}

/// The pill that names where a tap goes. A widget has no buttons: the whole widget is the tap.
/// In tinted mode it's an outline, so its words stay legible in the person's tint.
private struct CallToAction: View {
    let title: String
    var symbol: String? = nil
    let ink: WidgetInk

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
            Text(title).font(.ccUI(12, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(ink.tinted ? ink.accent : ink.onChapel)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background {
            if ink.tinted { Capsule().strokeBorder(ink.accent, lineWidth: 1) } else { Capsule().fill(ink.chapel) }
        }
        .widgetAccentable()
    }
}

/// The waiting face's placeholder lines, standing in for the drafted cards.
private struct DraftLines: View {
    let count: Int
    let ink: WidgetInk
    private static let widths: [CGFloat] = [0.92, 0.78, 0.64, 0.85]

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 7) {
                ForEach(0..<count, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 6).fill(ink.frame).frame(width: geo.size.width * Self.widths[i % 4], height: 9)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Lord's Day

/// Everything the Lord's Day faces need, built from a timeline entry (or the gallery's fixture).
struct LordsDayFace {
    var entry: LordsDayWidgetEntry
    /// The current card's face, with the verse text the entry carried (saved or bundled, TKL-1184).
    var card: LordsDayWidgetCardFace?

    init(entry: LordsDayWidgetEntry, card: LordsDayWidgetCardFace? = nil) {
        self.entry = entry
        self.card = card ?? LordsDayWidgetCardFace(entry: entry)
    }
}

struct LordsDayFaceView: View {
    let face: LordsDayFace
    let size: WidgetFaceSize
    /// Tinted and clear modes, and the Lock Screen.
    let tinted: Bool
    var tint: Color = .white
    @Environment(\.colorScheme) private var colorScheme

    var ink: WidgetInk { Self.ink(face: face, tinted: tinted, tint: tint, dark: colorScheme == .dark) }

    /// A kept card wears its palette; the waiting and empty faces are Chapel paper.
    static func ink(face: LordsDayFace, tinted: Bool, tint: Color = .white, dark: Bool) -> WidgetInk {
        if tinted { return .tinted(accent: tint) }
        if let card = face.card { return .palette(card.palette(dark: dark)) }
        return .chapel
    }

    var body: some View {
        switch size {
        case .lockInline: inline
        case .lockRectangular: rectangular
        default:
            switch face.entry.state {
            case .card: if let card = face.card { CardFace(card: card, entry: face.entry, size: size, ink: ink) }
            case .waiting: WaitingFace(entry: face.entry, size: size, ink: ink)
            case .empty: EmptyLordsDayFace(size: size, ink: ink)
            }
        }
    }

    private var inline: some View {
        Label((face.entry.isSample ? "Sample · " : "") + LordsDayWidgetCopy.inline(card: face.card, passage: face.entry.sermon?.passage),
              systemImage: "book")
    }

    private var rectangular: some View {
        let (symbol, caption, text): (String, String, String) = switch face.entry.state {
        case .card: ("book", face.card?.kindCaps ?? LordsDayWidgetCopy.label,
                     [face.card?.lead, face.card?.text].compactMap { $0 }.joined(separator: " "))
        case .waiting: ("pencil", LordsDayWidgetCopy.label, LordsDayWidgetCopy.lockWaiting(count: face.entry.reviewCount))
        case .empty: ("camera", LordsDayWidgetCopy.label, LordsDayWidgetCopy.lockEmpty)
        }
        return LockRectangular(symbol: symbol, caption: (face.entry.isSample ? "SAMPLE · " : "") + caption, text: text)
    }
}

/// The Lock Screen's rectangular widget: a small caption over two lines. The system draws it vibrant.
struct LockRectangular: View {
    let symbol: String
    let caption: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(caption).font(.system(size: 11, weight: .bold)).tracking(0.66).lineLimit(1)
            }
            .opacity(0.75)
            .widgetAccentable()
            Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct CardFace: View {
    let card: LordsDayWidgetCardFace
    let entry: LordsDayWidgetEntry
    let size: WidgetFaceSize
    let ink: WidgetInk

    var body: some View {
        switch size {
        case .small: small
        case .medium: medium
        default: large
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                KindLabel(text: card.kindCaps, ink: ink)
                if entry.isSample { WidgetSampleTag(ink: ink) }
            }
            if card.isQuote { QuoteMark(ink: ink) }
            cardWords(card, size: 14.5, ink: ink)
                .lineSpacing(14.5 * 0.03)
                .lineLimit(card.isQuote ? 3 : 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            NextCardRail(index: entry.cardIndex, count: entry.cardCount, ink: ink, trailingInset: 13, fillsRow: true)
        }
        .padding(EdgeInsets(top: 13, leading: 13, bottom: 11, trailing: 13))
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            SermonBinding(title: entry.sermon?.title ?? "", meta: entry.sermon?.mediumMeta ?? "", ink: ink) {
                if entry.isSample { WidgetSampleTag(ink: ink) }
                if let pill = entry.sermonPill { WidgetSermonPill(label: pill, ink: ink) }
            }
            Rule(ink: ink)
            VStack(alignment: .leading, spacing: 5) {
                KindLabel(text: card.kindCaps, leading: true, ink: ink)
                cardWords(card, size: 16, ink: ink).lineSpacing(16 * 0.03).lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack {
                footerLine(card, ink: ink)
                Spacer(minLength: 8)
                NextCardRail(index: entry.cardIndex, count: entry.cardCount, ink: ink, trailingInset: 16)
            }
        }
        .padding(EdgeInsets(top: 13, leading: 16, bottom: 12, trailing: 16))
    }

    private var large: some View {
        VStack(spacing: 0) {
            SermonBinding(title: entry.sermon?.title ?? "", meta: entry.sermon?.largeMeta ?? "", titleSize: 14,
                          eyebrow: entry.isEarlierSunday ? "EARLIER SUNDAY" : nil, ink: ink) {
                HStack(spacing: 6) {
                    if entry.isSample { WidgetSampleTag(ink: ink) }
                    // With the pill showing, the card count moves to the footer (TKL-1211).
                    if let pill = entry.sermonPill {
                        WidgetSermonPill(label: pill, ink: ink)
                    } else {
                        Text(entry.positionLine).font(.ccUI(10.5)).foregroundStyle(ink.muted).lineLimit(1)
                    }
                }
            }
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
            Rule(ink: ink)
            VStack(alignment: .leading, spacing: 12) {
                KindLabel(text: card.kindCaps, size: 10, leading: true, ink: ink)
                if card.isQuote { QuoteMark(size: 40, ink: ink) }
                cardWords(card, size: 22, ink: ink).lineSpacing(22 * 0.04).lineLimit(5)
                footerLine(card, ink: ink)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Rule(ink: ink)
            HStack {
                Text(entry.largeFooterLine).font(.ccUI(11)).foregroundStyle(ink.muted).lineLimit(1)
                Spacer(minLength: 8)
                NextCardRail(index: entry.cardIndex, count: entry.cardCount, ink: ink, trailingInset: 16)
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 13, trailing: 16))
        }
    }
}

/// SAMPLE on the first-Sunday sample sermon (TKL-1167), as the app's SampleTag draws it.
private struct WidgetSampleTag: View {
    let ink: WidgetInk

    var body: some View {
        Text("SAMPLE").font(.system(size: 8, weight: .medium)).tracking(8 * 0.12).foregroundStyle(ink.muted)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .overlay(Capsule().strokeBorder(ink.frame, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("Sample sermon")
    }
}

/// A headline in Cinzel and a line in the system font, the waiting and empty faces' words.
@MainActor private func headline(_ text: String, size: CGFloat, ink: WidgetInk) -> some View {
    Text(text).font(.ccDisplay(size, semibold: true)).foregroundStyle(ink.ink).lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
}

@MainActor private func paragraph(_ text: String, size: CGFloat = 12, ink: WidgetInk) -> some View {
    Text(text).font(.ccUI(size)).foregroundStyle(ink.ink2).lineSpacing(size * 0.1)
        .fixedSize(horizontal: false, vertical: true)
}

private struct WaitingFace: View {
    let entry: LordsDayWidgetEntry
    let size: WidgetFaceSize
    let ink: WidgetInk

    var body: some View {
        switch size {
        case .small:
            VStack(alignment: .leading, spacing: 8) {
                Glyph(symbol: "pencil", ink: ink)
                headline(LordsDayWidgetCopy.waitingHeadline, size: 13, ink: ink)
                paragraph(LordsDayWidgetCopy.waitingShort(count: entry.reviewCount), ink: ink)
                    .frame(maxHeight: .infinity, alignment: .top)
                KindLabel(text: LordsDayWidgetCopy.label, ink: ink)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .medium:
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    KindLabel(text: LordsDayWidgetCopy.label, ink: ink)
                    headline(LordsDayWidgetCopy.waitingHeadline, size: 15, ink: ink)
                    paragraph(LordsDayWidgetCopy.waitingMedium(count: entry.reviewCount), ink: ink)
                    Spacer(minLength: 0)
                    CallToAction(title: LordsDayWidgetCopy.reviewCards, ink: ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DraftLines(count: 5, ink: ink).frame(width: 110)
            }
            .padding(16)
        default:
            VStack(alignment: .leading, spacing: 12) {
                KindLabel(text: LordsDayWidgetCopy.label, ink: ink)
                headline(LordsDayWidgetCopy.waitingHeadline, size: 19, ink: ink)
                paragraph(LordsDayWidgetCopy.waitingLarge(count: entry.reviewCount, title: entry.reviewTitle,
                                                          passage: entry.reviewPassage), size: 13, ink: ink)
                DraftLines(count: 6, ink: ink).padding(.vertical, 6)
                CallToAction(title: LordsDayWidgetCopy.reviewCards, ink: ink)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The empty faces of both widgets share one shape: a label, words, a tile and a call to action.
private struct InvitationFace: View {
    let label: String
    let symbol: String
    let smallText: String
    let headlineText: String
    let mediumText: String
    let largeText: String
    let action: String
    var mediumActionSymbol: String? = nil
    let size: WidgetFaceSize
    let ink: WidgetInk

    var body: some View {
        switch size {
        case .small:
            VStack(alignment: .leading, spacing: 8) {
                Glyph(symbol: symbol, ink: ink)
                headline(smallText, size: 13, ink: ink).frame(maxHeight: .infinity, alignment: .top)
                KindLabel(text: label, ink: ink)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .medium:
            VStack(alignment: .leading, spacing: 7) {
                KindLabel(text: label, ink: ink)
                headline(headlineText, size: 15, ink: ink)
                paragraph(mediumText, ink: ink)
                Spacer(minLength: 0)
                CallToAction(title: action, symbol: mediumActionSymbol, ink: ink)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        default:
            VStack(alignment: .leading, spacing: 12) {
                KindLabel(text: label, ink: ink)
                headline(headlineText, size: 19, ink: ink)
                paragraph(largeText, size: 13, ink: ink)
                Glyph(symbol: symbol, side: 64, ink: ink).frame(maxWidth: .infinity, maxHeight: .infinity)
                CallToAction(title: action, ink: ink)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct EmptyLordsDayFace: View {
    let size: WidgetFaceSize
    let ink: WidgetInk

    var body: some View {
        InvitationFace(label: LordsDayWidgetCopy.label, symbol: "camera", smallText: LordsDayWidgetCopy.emptySmall,
                       headlineText: LordsDayWidgetCopy.emptyHeadline, mediumText: LordsDayWidgetCopy.emptyMedium,
                       largeText: LordsDayWidgetCopy.emptyLarge, action: LordsDayWidgetCopy.photographNotes,
                       mediumActionSymbol: "camera", size: size, ink: ink)
    }
}

// MARK: - Catechism

struct CatechismFaceView: View {
    /// Nil with no children yet.
    let face: CatechismWidgetFace?
    let size: WidgetFaceSize
    let tinted: Bool
    var tint: Color = .white

    var ink: WidgetInk { tinted ? .tinted(accent: tint) : .chapel }

    var body: some View {
        if let face {
            switch size {
            case .small: small(face)
            case .medium: medium(face)
            case .large: large(face)
            case .lockRectangular, .lockInline:
                LockRectangular(symbol: "person", caption: face.lockCaption, text: face.question)
            }
        } else {
            switch size {
            case .lockRectangular, .lockInline:
                LockRectangular(symbol: "person", caption: CatechismWidgetFace.label, text: CatechismWidgetFace.addChild)
            default:
                InvitationFace(label: CatechismWidgetFace.label, symbol: "person", smallText: CatechismWidgetFace.emptySmall,
                               headlineText: CatechismWidgetFace.emptyHeadline, mediumText: CatechismWidgetFace.emptyMedium,
                               largeText: CatechismWidgetFace.emptyLarge, action: CatechismWidgetFace.addChild,
                               size: size, ink: ink)
            }
        }
    }

    private func who(_ face: CatechismWidgetFace) -> some View {
        HStack(spacing: 7) {
            Group {
                if ink.tinted {
                    Circle().strokeBorder(ink.accent, lineWidth: 1)
                        .overlay { Text(face.initial).font(.ccDisplay(11, semibold: true)).foregroundStyle(ink.accent) }
                } else {
                    Circle().fill(ink.chapel)
                        .overlay { Text(face.initial).font(.ccDisplay(11, semibold: true)).foregroundStyle(ink.onChapel) }
                }
            }
            .frame(width: 22, height: 22)
            .widgetAccentable()
            Text(face.childName).font(.ccUI(13, weight: .semibold)).foregroundStyle(ink.ink).lineLimit(1)
        }
    }

    private func caps(_ text: String) -> some View {
        Text(text).font(.ccDisplay(9)).tracking(9 * 0.16).foregroundStyle(ink.muted).lineLimit(1)
    }

    private func bar(_ face: CatechismWidgetFace) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.frame)
                Capsule().fill(ink.accent).frame(width: geo.size.width * face.progress).widgetAccentable()
            }
        }
        .frame(height: 3)
    }

    private func small(_ face: CatechismWidgetFace) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            who(face)
            Spacer(minLength: 0)
            Text("Q. \(face.number)").font(.ccDisplay(26, semibold: true)).foregroundStyle(ink.ink)
            caps(face.smallCaption)
            bar(face)
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func medium(_ face: CatechismWidgetFace) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack { who(face); Spacer(minLength: 8); caps(face.mediumCaption) }
            bar(face)
            VStack(alignment: .leading, spacing: 4) {
                Text(face.question).font(.ccDisplay(14, semibold: true)).foregroundStyle(ink.ink).lineLimit(2)
                Text(face.answer).font(.ccBody(12.5)).foregroundStyle(ink.ink2).lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            caps(face.catechismName.uppercased())
        }
        .padding(EdgeInsets(top: 13, leading: 16, bottom: 13, trailing: 16))
    }

    private func large(_ face: CatechismWidgetFace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { who(face); Spacer(minLength: 8); caps(face.shortName) }
            Text(face.largeHeading).font(.ccDisplay(15, semibold: true)).foregroundStyle(ink.ink)
            bar(face)
            VStack(spacing: 10) {
                Text(face.question).font(.ccDisplay(16, semibold: true)).foregroundStyle(ink.ink).lineLimit(3)
                Text(face.answer).font(.ccBody(13.5)).foregroundStyle(ink.ink2).lineLimit(5)
                if let scripture = face.scripture, let ref = face.scriptureRef {
                    VStack(spacing: 3) {
                        KindLabel(text: CatechismWidgetFace.scriptureLabel, size: 8, leading: true, ink: ink)
                        Text(scripture).font(.ccBody(11.5)).italic().foregroundStyle(ink.ink2).lineLimit(3)
                        Text(ref).font(.ccDisplay(9.5)).tracking(9.5 * 0.12).foregroundStyle(ink.accent).widgetAccentable()
                    }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rule(ink: ink)
            HStack {
                Text(face.continueLine).font(.ccDisplay(11.5, semibold: true)).foregroundStyle(ink.ink).lineLimit(1)
                Spacer()
                Text("\u{2192}").font(.ccBody(14)).foregroundStyle(ink.accent).widgetAccentable()
            }
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18))
    }
}
