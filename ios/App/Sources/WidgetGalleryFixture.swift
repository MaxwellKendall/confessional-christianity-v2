#if DEBUG
// The widgets' faces at widget size, laid out like the approved TKL-1157 prototype's pages, for
// side-by-side screenshots (TKL-1159). The prototype's sample sermon and two children:
//   -WidgetGallery home0|home1|home2|lock   (small + medium, large Lord's Day, large catechism, Lock Screen)
//   -WidgetGalleryLordsDay card|waiting|empty   -WidgetGalleryCatechism full|empty
//   -WidgetGalleryCard N   (which of the six cards, default 0)
//   -WidgetGalleryOutsideVerse YES   (the card is Psalm 71:19, outside the bundled ESV set, drawn
//                                      through the timeline entry's saved verse text, TKL-1184)
//   -WidgetGallerySermon N   (the sermon pill, TKL-1211: the Nth of the prototype's five recent sermons,
//                             0 = newest; 1 is the same Sunday's evening service, 2-4 earlier Sundays)
//   -WidgetGalleryTinted YES   (tinted Home Screen: white faces, accentable parts in a stand-in tint)
// Light and dark follow the simulator: `xcrun simctl ui <dev> appearance light|dark`.
import SwiftUI
import DomainKit

struct WidgetGalleryFixture: View {
    let page: String
    private let defaults = UserDefaults.standard
    @Environment(\.colorScheme) private var colorScheme

    private var ldState: String { defaults.string(forKey: "WidgetGalleryLordsDay") ?? "card" }
    private var catState: String { defaults.string(forKey: "WidgetGalleryCatechism") ?? "full" }
    private var tinted: Bool { defaults.bool(forKey: "WidgetGalleryTinted") }
    private var cardIndex: Int { min(max(defaults.integer(forKey: "WidgetGalleryCard"), 0), Self.cards.count - 1) }
    /// A stand-in for the person's tint, so a screenshot shows which parts are accentable.
    private let tint = Color.ccGilt

    // iPhone 17 Pro widget sizes.
    private let small = CGSize(width: 170, height: 170)
    private let medium = CGSize(width: 364, height: 170)
    private let large = CGSize(width: 364, height: 382)

    static let sermon = LordsDayWidgetSermon(title: "Be Faithful unto Death", passage: "Revelation 2:8–11",
                                             preacher: "Rev. J. Reid", dateLine: "Sun · Nov 30")
    static let cards: [LordsDayWidgetCardFace] = [
        .init(kindCaps: "KEY POINT", lead: nil, text: "The hatred of the world is part of our heritage with Christ.", isQuote: false,
              reference: "John 15:18–25", attribution: nil, palette: .vellum),
        .init(kindCaps: "VERSE", lead: "Be thou faithful", text: "unto death, and I will give thee a crown of life.", isQuote: false,
              reference: "Revelation 2:10", attribution: nil, palette: .hymnal),
        .init(kindCaps: "KEY POINT", lead: nil, text: "True union with Christ is a matter of the heart, by the Spirit.", isQuote: false,
              reference: "Romans 2:28–29", attribution: nil, palette: .ironstone),
        .init(kindCaps: "QUOTE", lead: nil, text: "I see Christ wrestling there.", isQuote: true, reference: nil,
              attribution: "— Margaret Wilson", palette: .vespers),
        .init(kindCaps: "KEY POINT", lead: nil, text: "“Do not fear”: Christ walks among his lampstands; he is with us in his Church.",
              isQuote: false, reference: nil, attribution: nil, palette: .cloister),
        .init(kindCaps: "VERSE", lead: "If any man", text: "will come after me, let him deny himself, and take up his cross, and follow me.",
              isQuote: false, reference: "Matthew 16:24", attribution: nil, palette: .psalter),
    ]

    /// The TKL-1217 prototype's five recent sermons, newest first, for `-WidgetGallerySermon`.
    static let recentSermons: [LordsDayWidgetSermon] = [
        sermon,
        .init(title: "Christ Our Passover", passage: "1 Corinthians 5:6–8", preacher: "Rev. J. Reid", dateLine: "Sun · Nov 30 · Evening"),
        .init(title: "A Lamp unto My Feet", passage: "Psalm 119:105–112", preacher: "Rev. D. Murray", dateLine: "Sun · Nov 23"),
        .init(title: "Rooted and Grounded in Love", passage: "Ephesians 3:14–19", preacher: "Rev. J. Reid", dateLine: "Sun · Nov 16"),
        .init(title: "He Restoreth My Soul", passage: "Psalm 23", preacher: "Rev. D. Murray", dateLine: "Sun · Nov 9"),
    ]

    static let outsideVerseSermon = LordsDayWidgetSermon(title: "Summary of the First Table of the Law", passage: "Exodus 20:1–11",
                                                         preacher: "Rev. J. Reid", dateLine: "Sun · Nov 29")
    static let psalm71v19 = "Your righteousness, O God, reaches the high heavens. You who have done great things, O God, who is like you?"

    private var lordsDay: LordsDayFace {
        switch ldState {
        case "waiting":
            return LordsDayFace(entry: .empty(date: Date(), reviewNoteId: UUID(), reviewCount: 6,
                                              reviewTitle: Self.sermon.title, reviewPassage: Self.sermon.passage))
        case "empty":
            return LordsDayFace(entry: .empty(date: Date(), reviewNoteId: nil))
        case _ where defaults.bool(forKey: "WidgetGalleryOutsideVerse"):
            let card = LordsDayFeedCard(sample: .verse, reference: "Psalms 71:19", verseOsis: "Ps.71.19", palette: .hymnal)
            return LordsDayFace(entry: .fixture(card: card, index: 9, count: 24, sermon: Self.outsideVerseSermon,
                                                verseText: Self.psalm71v19))
        default:
            let face = Self.cards[cardIndex]
            let card = LordsDayFeedCard(sample: .keyPoint, body: face.text, palette: face.palette)
            guard defaults.object(forKey: "WidgetGallerySermon") != nil else {
                return LordsDayFace(entry: .fixture(card: card, index: cardIndex, count: Self.cards.count, sermon: Self.sermon), card: face)
            }
            let n = min(max(defaults.integer(forKey: "WidgetGallerySermon"), 0), Self.recentSermons.count - 1)
            var entry = LordsDayWidgetEntry.fixture(card: card, index: cardIndex, count: Self.cards.count, sermon: Self.recentSermons[n])
            entry.sermonPill = "\(n + 1) of \(Self.recentSermons.count)"
            entry.isEarlierSunday = n >= 2
            return LordsDayFace(entry: entry, card: face)
        }
    }

    /// Samuel at WSC Q. 9. The bundled ESV set doesn't hold Hebrews 11:3, so the gallery supplies the
    /// prototype's proof text to show the Scripture block (the widget omits it when it isn't bundled).
    private var catechism: CatechismWidgetFace? {
        guard catState != "empty" else { return nil }
        let face = CatechismWidgetFace(childName: "Samuel", program: PROGRAMS[0], questionNumber: 9)
        return CatechismWidgetFace(childName: face.childName, catechismName: face.catechismName, shortName: face.shortName,
                                   number: face.number, total: face.total, question: face.question, answer: face.answer,
                                   scripture: face.scripture ?? "By faith we understand that the universe was created by the word of God, so that what is seen was not made out of things that are visible.",
                                   scriptureRef: face.scriptureRef ?? "Hebrews 11:3")
    }

    var body: some View {
        ZStack(alignment: .top) {
            wallpaper.ignoresSafeArea()
            if page == "lock" { lock } else { home }
        }
    }

    private var wallpaper: LinearGradient {
        let colors: [Color] = tinted ? [Color.ccInk3.opacity(0.6), .black] : colorScheme == .dark
            ? [Color.ccChapel.opacity(0.35), .black] : [Color.ccChapel.opacity(0.35), Color.ccChapel]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder private var home: some View {
        VStack(spacing: 22) {
            switch page {
            case "home1": widget(large) { ld(.large) }
            case "home2": widget(large) { cat(.large) }
            default:
                HStack(spacing: 24) {
                    widget(small) { ld(.small) }
                    widget(small) { cat(.small) }
                }
                widget(medium) { ld(.medium) }
                widget(medium) { cat(.medium) }
            }
        }
        .padding(.top, 70)
    }

    private func ld(_ size: WidgetFaceSize) -> some View {
        LordsDayFaceView(face: lordsDay, size: size, tinted: tinted, tint: tint)
            .background(LordsDayFaceView.ink(face: lordsDay, tinted: tinted, dark: colorScheme == .dark).field)
    }

    private func cat(_ size: WidgetFaceSize) -> some View {
        CatechismFaceView(face: catechism, size: size, tinted: tinted, tint: tint)
            .background(tinted ? Color.clear : Color.ccSurface)
    }

    /// A widget's rounded shape; tinted widgets sit on frosted glass, as on the Home Screen.
    private func widget<Face: View>(_ size: CGSize, @ViewBuilder face: () -> Face) -> some View {
        face()
            .frame(width: size.width, height: size.height)
            .background { if tinted { Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark) } }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// The Lock Screen: the inline widget beside the date, the two rectangular widgets under the clock.
    private var lock: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                Text("Mon 1").font(.system(size: 19, weight: .semibold)).opacity(0.9)
                LordsDayFaceView(face: lordsDay, size: .lockInline, tinted: true)
                    .font(.system(size: 17, weight: .semibold)).opacity(0.9)
            }
            .padding(.top, 70)
            Text("9:41").font(.system(size: 92, weight: .bold)).padding(.bottom, 24)
            HStack(spacing: 12) {
                accessory { LordsDayFaceView(face: lordsDay, size: .lockRectangular, tinted: true) }
                accessory { CatechismFaceView(face: catechism, size: .lockRectangular, tinted: true) }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func accessory<Face: View>(@ViewBuilder face: () -> Face) -> some View {
        face()
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(width: 170, height: 72)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
