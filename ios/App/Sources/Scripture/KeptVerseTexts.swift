// Saves a kept verse card's text where the widget reads it (TKL-1184): the App Group's
// StoredVerseTexts. At keep time, and whenever a kept card's live fetch fills one in.
// The widget never fetches; it redraws from what is saved here.
import Foundation
import WidgetKit
import DomainKit

enum KeptVerseTexts {
    /// Fetches and saves the text of every kept verse card the bundle doesn't hold, then
    /// redraws the Lord's Day widget. Offline, nothing is saved; the card view saves it later.
    static func save(for kept: [KeptCard]) async {
        await save(osisList: StoredVerseTexts.osisToSave(for: kept))
    }

    /// Fetches and saves any unbundled verse texts for a kept sermon's feed cards (e.g. after sync, TKL-1209).
    static func save(for cards: [LordsDayFeedCard]) async {
        await save(osisList: StoredVerseTexts.osisToSave(for: cards))
    }

    private static func save(osisList: [String]) async {
        guard let store = StoredVerseTexts.shared, !osisList.isEmpty else { return }
        var saved = false
        for osis in osisList where store.text(for: osis) == nil {
            guard let text = await EsvClient.shared.text(for: osis) else { continue }
            store.save(text, for: osis)
            saved = true
        }
        if saved { WidgetCenter.shared.reloadTimelines(ofKind: "LordsDayWidget") }
    }

    /// A kept card's live fetch: saves its text when it's new, and redraws the widget.
    static func save(_ text: String, for osis: String) {
        guard let store = StoredVerseTexts.shared, bundledEsvText(for: osis) == nil,
              store.text(for: osis) != text.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        store.save(text, for: osis)
        WidgetCenter.shared.reloadTimelines(ofKind: "LordsDayWidget")
    }
}
