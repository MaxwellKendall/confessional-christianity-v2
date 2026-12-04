// A kept verse card's text, saved where the widget extension can read it (TKL-1184).
// The bundled ESV map holds only the documents' proof texts; drafted sermon cards cite
// whatever was preached, so the app saves the text it fetched for a kept card here, in the
// App Group, and the widget (a separate process, with no network at render time) and the
// cover share read it back. Keyed by OSIS; a small JSON file, not part of the synced store:
// it is the ESV's words, not the person's, and another phone fetches its own.
import Foundation

public struct StoredVerseTexts: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// The App Group's copy, shared by the app and the widget; nil when the container isn't there.
    public static let shared: StoredVerseTexts? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: sharedAppGroupID)
        .map { StoredVerseTexts(url: $0.appendingPathComponent("VerseTexts.json")) }

    /// Every saved text by OSIS; a missing or unreadable file is empty.
    public func all() -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let texts = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return texts
    }

    public func text(for osis: String) -> String? { all()[osis] }

    /// Saves `text` for `osis`, trimmed. Empty text is ignored, so a failed fetch never erases a saved one.
    public func save(_ text: String, for osis: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var texts = all()
        guard texts[osis] != trimmed else { return }
        texts[osis] = trimmed
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(texts).write(to: url, options: .atomic)
        } catch {
            // Losing the save only costs the widget the verse until the app fetches it again.
        }
    }

    /// Reads the file once: a verse's saved text, else its bundled text, else nil.
    public func lookup() -> @Sendable (String) -> String? {
        let texts = all()
        return { osis in texts[osis] ?? bundledEsvText(for: osis) }
    }

    /// The kept verse cards whose text the bundle doesn't have, as OSIS, once each, in order.
    public static func osisToSave(for kept: [KeptCard]) -> [String] {
        var seen = Set<String>()
        return kept.compactMap { card -> String? in
            guard card.kind == .verse, let ref = normalizedNoteField(card.verseRef),
                  let osis = LordsDayFeed.osis(for: ref), bundledEsvText(for: osis) == nil,
                  seen.insert(osis).inserted else { return nil }
            return osis
        }
    }

    /// The feed cards whose text the bundle doesn't have, as OSIS, once each, in order (TKL-1209).
    public static func osisToSave(for cards: [LordsDayFeedCard]) -> [String] {
        var seen = Set<String>()
        return cards.compactMap { card -> String? in
            guard card.kind == .verse, let osis = card.verseOsis, bundledEsvText(for: osis) == nil,
                  seen.insert(osis).inserted else { return nil }
            return osis
        }
    }
}

/// A verse's text from the App Group's saved texts, else the bundle (TKL-1184).
public func storedOrBundledVerseText(for osis: String) -> String? {
    StoredVerseTexts.shared?.text(for: osis) ?? bundledEsvText(for: osis)
}

/// Tracks a verse card's loaded text alongside the OSIS passage it belongs to,
/// so editing a kept verse card to a new passage never leaves the previous passage's
/// text on screen (TKL-1209).
public struct VerseCardTextState: Equatable, Sendable {
    public private(set) var osis: String?
    public private(set) var text: String?

    public init(osis: String?, lookup: (String) -> String? = storedOrBundledVerseText(for:)) {
        self.osis = osis
        self.text = Self.nonEmpty(osis.flatMap(lookup))
    }

    /// The text to display right now for `currentOsis`. If the card was edited to a new
    /// passage, never returns the previous passage's text; falls back synchronously to
    /// stored/bundled text for `currentOsis` until a live fetch finishes.
    public func text(for currentOsis: String?, lookup: (String) -> String? = storedOrBundledVerseText(for:)) -> String? {
        if currentOsis == osis { return text }
        return Self.nonEmpty(currentOsis.flatMap(lookup))
    }

    /// Whether `currentOsis` still needs a live network fetch.
    public func needsFetch(for currentOsis: String?, lookup: (String) -> String? = storedOrBundledVerseText(for:)) -> Bool {
        guard let currentOsis else { return false }
        return text(for: currentOsis, lookup: lookup) == nil
    }

    /// Brings state in step with `currentOsis` from local storage before deciding to fetch.
    public mutating func sync(to currentOsis: String?, lookup: (String) -> String? = storedOrBundledVerseText(for:)) {
        if osis != currentOsis {
            osis = currentOsis
            text = Self.nonEmpty(currentOsis.flatMap(lookup))
        } else if text == nil {
            text = Self.nonEmpty(currentOsis.flatMap(lookup))
        }
    }

    /// Records the result of a live fetch for `fetchedOsis`.
    public mutating func applyFetched(_ fetched: String?, for fetchedOsis: String) {
        osis = fetchedOsis
        text = Self.nonEmpty(fetched)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

/// What a verse card says under its reference when it has no text to show (TKL-1235):
/// a reference that doesn't parse can't be fetched; one that does appears once online.
public enum VerseCardCopy {
    public static func missingText(osis: String?) -> String {
        osis == nil ? "Open it in your Bible." : "The verse appears when you're online."
    }
}
