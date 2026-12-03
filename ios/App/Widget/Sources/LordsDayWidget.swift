// "This Lord's Day" (TKL-1158 skeleton; TKL-1159 matches the approved TKL-1157 design): the
// newest kept sermon's cards, one at a time through the week, read from the shared App Group
// store with DomainKit's LordsDayWidgetTimeline. A tap opens the reel on the card shown (or the
// review, or the camera). Two buttons: the position rail, which moves on a card (TKL-1186,
// NextLordsDayCardIntent), and on medium and large the sermon pill (TKL-1211, NextLordsDaySermonIntent). The faces are in WidgetFaceViews.swift.
import WidgetKit
import SwiftUI
import SwiftData
import DomainKit

struct LordsDayEntry: TimelineEntry {
    let date: Date
    let model: LordsDayWidgetEntry

    static let placeholder = LordsDayEntry(date: Date(), model: .empty(date: Date(), reviewNoteId: nil))
}

struct LordsDayProvider: TimelineProvider {
    func placeholder(in context: Context) -> LordsDayEntry { .placeholder }

    // WidgetKit calls these on the main thread (see CatechismProvider).
    func getSnapshot(in context: Context, completion: @escaping (LordsDayEntry) -> Void) {
        completion(MainActor.assumeIsolated { Self.loadTimeline(now: Date()).entries.first } ?? .placeholder)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LordsDayEntry>) -> Void) {
        let (entries, reload) = MainActor.assumeIsolated { () -> ([LordsDayEntry], Date?) in
            let timeline = Self.loadTimeline(now: Date())
            return (timeline.entries, timeline.reloadAfter)
        }
        // The app reloads this widget whenever notes or cards change; otherwise the week's end.
        completion(Timeline(entries: entries, policy: reload.map { .after($0) } ?? .never))
    }

    @MainActor
    private static func loadTimeline(now: Date) -> (entries: [LordsDayEntry], reloadAfter: Date?) {
        let store = LordsDayStore(context: ModelContext(makeSharedModelContainer()))
        let defaults = UserDefaults(suiteName: sharedAppGroupID)
        let pending = defaults?.string(forKey: LordsDayWidgetTimeline.pendingReviewKey).flatMap(UUID.init(uuidString:))
        let count = defaults?.object(forKey: LordsDayWidgetTimeline.pendingReviewCountKey) as? Int
        // Verse texts the app saved for kept cards, else the bundle; the widget never fetches (TKL-1184).
        let verseText = StoredVerseTexts.shared?.lookup() ?? bundledEsvText(for:)
        // Cards the rail has been tapped on (TKL-1186); ignored once the sermon or week changes.
        let offset = defaults.flatMap(LordsDayWidgetCardOffset.load(from:))
        // The sermon the pill picked (TKL-1211); the newest once a newer one is kept.
        let choice = defaults.flatMap(LordsDayWidgetSermonChoice.load(from:))
        let timeline = (try? LordsDayWidgetTimeline(store: store, pendingReview: pending, pendingReviewCount: count,
                                                    verseText: verseText, cardOffset: offset, sermonChoice: choice,
                                                    now: now))
            ?? LordsDayWidgetTimeline(sermons: [], pendingReview: pending, pendingReviewCount: count, now: now)
        return (timeline.entries.map { LordsDayEntry(date: $0.date, model: $0) }, timeline.reloadAfter)
    }
}

struct LordsDayWidget: Widget {
    let kind = "LordsDayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LordsDayProvider()) { entry in
            LordsDayWidgetView(entry: entry)
        }
        .configurationDisplayName("This Lord’s Day")
        .description("A card from Sunday’s sermon, a new one through the week.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct LordsDayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    let entry: LordsDayEntry

    var body: some View {
        let face = LordsDayFace(entry: entry.model)
        let tinted = renderingMode != .fullColor
        LordsDayFaceView(face: face, size: WidgetFaceSize(family), tinted: tinted)
            .containerBackground(for: .widget) {
                LordsDayFaceView.ink(face: face, tinted: tinted, dark: colorScheme == .dark).field
            }
            .widgetURL(entry.model.link.url)
    }
}
