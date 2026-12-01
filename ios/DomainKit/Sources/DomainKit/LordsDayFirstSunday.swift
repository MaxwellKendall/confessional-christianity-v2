// The first-Sunday onboarding (TKL-1167, design TKL-1166): before a real sermon is kept,
// the Lord's Day tab teaches by running the loop once on a sample. Its "How it works"
// checklist is read from the store each time, never from a flag of its own, so it can't
// drift: a note (the sample or a real one) with drafted cards ticks "Photograph", and a
// kept sermon ticks "Review" and "Carry them through the week".
import Foundation

public struct FirstSundayProgress: Equatable, Sendable {
    /// Some note's cards have been drafted (waiting in a review, or already kept).
    public let drafted: Bool
    /// Some sermon, sample or real, has been kept.
    public let kept: Bool

    public init(drafted: Bool, kept: Bool) {
        self.kept = kept
        self.drafted = drafted || kept
    }

    /// Photograph Sunday's notes · Review the cards it drafts · Carry them through the week.
    public var steps: [Bool] { [drafted, kept, kept] }
    public var doneCount: Int { steps.filter { $0 }.count }
    /// The step to do next (0-based), outlined in gilt; nil once all three are done.
    public var current: Int? { steps.firstIndex(of: false) }

    @MainActor public init(store: LordsDayStore, root: URL = CaptureDraft.defaultRoot) throws {
        let notes = try store.allNotes()
        let kept = try notes.contains { try !store.cards(for: $0).isEmpty }
        let drafted = notes.contains { note in
            ((try? LordsDayReview.load(noteId: note.id, root: root))?.cards.isEmpty == false)
        }
        self.init(drafted: drafted, kept: kept)
    }
}

/// What the bundled sample sermon cites (TKL-1167). Every verse here is in bible-text.json,
/// and the sample's cards never ask the live ESV client, so "Try it" stays offline.
public enum FirstSundaySampleContent {
    public static let verseOsis = ["Rev.2.10"]

    /// Whether a verse card may fall back to the live ESV fetch: never for the sample.
    public static func fetchesVerseLive(isSample: Bool) -> Bool { !isSample }
}

extension LordsDayStore {
    /// Once a real sermon has kept cards (kept here, or synced from another phone), the sample
    /// goes: locally, with its photos, and no tombstone (it was never synced). Returns whether
    /// anything was removed.
    @discardableResult
    public func removeSampleIfRealSermonKept(captureRoot: URL = CaptureDraft.defaultRoot) throws -> Bool {
        let notes = try allNotes()
        guard notes.contains(where: \.isSample),
              try notes.contains(where: { try !$0.isSample && !cards(for: $0).isEmpty }) else { return false }
        return try !removeSamples(captureRoot: captureRoot).isEmpty
    }
}
