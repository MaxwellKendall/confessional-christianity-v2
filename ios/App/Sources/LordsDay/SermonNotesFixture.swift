#if DEBUG
import SwiftUI
import SwiftData
import DomainKit

/// Screenshot hook (TKL-1231): `-LordsDayNotesFixture two|one|typed|unclear|none|search` opens the reel of
/// the approved TKL-1230 prototype's sample sermon (three cards) from an in-memory store, on its notes page:
/// `two` photographed pages (on page 1), `one` photographed page (its photo saved, so it reads "as read"),
/// `typed` notes, `unclear` page 2 with its `[?]` words, `none` a sermon kept before TKL-1229 (no text, so
/// it opens on the last card), `search` page 2 opened from a journal search for "golden chain", highlighted.
/// Add `-LordsDayNotesTip YES` for the `[?]` explanation and `-LordsDayRailHold YES` for the rail.
struct SermonNotesFixture: View {
    let scene: String
    @State private var built: (reel: LordsDayReel, start: ReelPosition, highlight: ReelNotesHighlight?)?

    var body: some View {
        Group {
            if let built {
                LordsDayReelView(reel: built.reel, start: built.start, notesHighlight: built.highlight,
                                 allowsNetwork: false, onClose: {})
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .task { built = Self.make(scene) }
    }

    static let pages = [
        """
        Rom 8:28-30   Called acc. to His purpose
        Rev Hughes — 23 Nov

        "All things" — not all things ARE good
        but all things WORK for good
        → for whom? those who love God
           = those who are called

        v29 foreknew → not just knew ABOUT
           but set His love upon (Amos 3:2)
        predestined to be conformed to image of Son
           — the goal is Christlikeness, not comfort
        """,
        """
        v30 the golden chain:
        foreknew, predestined, called, justified, glorified
        "Every link in the golden chain is forged by God alone"
        not one link is ours — so not one can break

        glorified is PAST tense!  as good as done

        Application
        1. trouble is not proof of His absence
        2. assurance rests on His purpose, not my [?]
        3. pray for [?] this week
        """,
    ]

    static let typed = """
        Romans 8:28-30. All things work together, not all things are good.
        Foreknew = set his love on (Amos 3:2).
        The golden chain: foreknew, predestined, called, justified, glorified. Glorified is already past tense.
        Pray for the Millers this week.
        """

    @MainActor static func make(_ scene: String) -> (LordsDayReel, ReelPosition, ReelNotesHighlight?) {
        let calendar = Calendar.current
        let container = try! ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-fixture-\(UUID().uuidString)", isDirectory: true)
        let text: String? = switch scene {
        case "none": nil
        case "typed": typed
        case "one": pages[0]
        default: SermonNotes.joined(pages)
        }
        let note = LordsDayNote(serviceDate: lastSunday(onOrBefore: Date(), calendar: calendar), passageRef: "Romans 8:28-30",
                                sermonTitle: "Called According to His Purpose", preacher: "Rev. D. Hughes",
                                church: "Grace Presbyterian", extractedText: text)
        try! store.save(note)
        try! store.appendCard(to: note, kind: .verse, body: "", verseRef: "Rom.8.28", palette: QuoteCardPalette.cloister.name)
        try! store.appendCard(to: note, kind: .quote, body: "Every link in the golden chain is forged by God alone.",
                              attribution: "Rev. D. Hughes", palette: QuoteCardPalette.ironstone.name)
        try! store.appendCard(to: note, kind: .keyPoint,
                              body: "Election is not God’s reaction to our faith; our faith is the fruit of his choosing.",
                              palette: QuoteCardPalette.lectern.name)
        // Photographed notes keep their photos on the phone; typed ones have none.
        if scene != "typed", scene != "none" {
            try! CaptureDraft(noteId: note.id, root: root).addPage(Data([0xFF, 0xD8, 0xFF]))
        }
        let reel = try! LordsDayReel(store: store, calendar: calendar, captureRoot: root)
        let sermon = reel.sermons[0]
        let firstNotes = sermon.cards.count + 1
        switch scene {
        case "none":
            return (reel, ReelPosition(sermon: 0, page: sermon.pageCount - 1), nil)
        case "unclear":
            return (reel, ReelPosition(sermon: 0, page: firstNotes + 1), nil)
        case "search":
            let query = "golden chain"
            let page = sermon.notesPageIndex(holding: query) ?? firstNotes
            return (reel, ReelPosition(sermon: 0, page: page), ReelNotesHighlight(sermon: sermon.id, page: page, query: query))
        default:
            return (reel, ReelPosition(sermon: 0, page: firstNotes), nil)
        }
    }
}
#endif
