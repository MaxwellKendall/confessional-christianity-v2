// The Lord's Day widget's sermon pill as a button (TKL-1211, design TKL-1217 approved 2026-12-02): a
// tap shows the next of the five newest kept sermons without opening the app, starting it at card 1.
// The choice and the card offset live in the App Group (DomainKit's LordsDayWidgetSermonChoice and
// LordsDayWidgetCardOffset), so every Lord's Day widget, small and Lock Screen too, follows it.
// Extension only, like NextLordsDayCardIntent.
import AppIntents
import SwiftData
import WidgetKit
import DomainKit

struct NextLordsDaySermonIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Sermon"
    static let description = IntentDescription("Show a card from the next of your recent sermons.")
    static let openAppWhenRun = false
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { Self.advance(now: Date()) }
        WidgetCenter.shared.reloadTimelines(ofKind: "LordsDayWidget")
        return .result()
    }

    @MainActor static func advance(now: Date) {
        guard let defaults = UserDefaults(suiteName: sharedAppGroupID) else { return }
        let store = LordsDayStore(context: ModelContext(makeSharedModelContainer()))
        guard let next = try? LordsDayWidgetTimeline.nextSermon(
            store: store, choice: LordsDayWidgetSermonChoice.load(from: defaults), now: now) else { return }
        next.choice.save(to: defaults)
        next.offset.save(to: defaults)
    }
}
