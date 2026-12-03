// The Lord's Day widget's rail as a button (TKL-1186, design approved 2026-12-01, option A): a tap
// moves the widget one card on without opening the app. The offset lives in the App Group with the
// sermon and week it belongs to (DomainKit's LordsDayWidgetCardOffset), and LordsDayWidgetTimeline
// adds it to the schedule. In the extension only (the faces draw the button under WIDGET_EXTENSION;
// an intent compiled into the app too left its metadata unresolvable in the widget, so taps fell
// through to widgetURL).
import AppIntents
import SwiftData
import WidgetKit
import DomainKit

struct NextLordsDayCardIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Card"
    static let description = IntentDescription("Show the next card from this Lord’s Day’s sermon.")
    static let openAppWhenRun = false
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { Self.advance(now: Date()) }
        WidgetCenter.shared.reloadTimelines(ofKind: "LordsDayWidget")
        return .result()
    }

    /// Moves the shown sermon's offset one card on, against the same timeline the widget draws.
    @MainActor static func advance(now: Date) {
        guard let defaults = UserDefaults(suiteName: sharedAppGroupID) else { return }
        let stored = LordsDayWidgetCardOffset.load(from: defaults)
        let store = LordsDayStore(context: ModelContext(makeSharedModelContainer()))
        // The sermon the pill picked (TKL-1211), so the rail moves on the sermon on show.
        let choice = LordsDayWidgetSermonChoice.load(from: defaults)
        guard let timeline = try? LordsDayWidgetTimeline(store: store, pendingReview: nil, cardOffset: stored,
                                                         sermonChoice: choice, now: now),
              let sermonId = timeline.sermonId, let weekStart = timeline.weekStart else { return }
        LordsDayWidgetCardOffset.advanced(stored, sermonId: sermonId, weekStart: weekStart, count: timeline.cardCount)
            .save(to: defaults)
    }
}
