// TKL-1214: the Catechism tab opens a child's Edit from their card. Removing
// the child whose card is showing must leave the tab on a card that exists:
// the next child's, the one before when it was the last, or none (the empty
// state) when no child is left. A card that is still there stays put.
import Foundation
import Testing
@testable import DomainKit

@Suite("Catechism card after a change")
struct CatechismCardAfterRemovalTests {
    let s = UUID(), t = UUID(), a = UUID()

    @Test("the shown card is still there: it stays")
    func stays() {
        #expect(catechismCardToShow(visible: t, before: [s, t, a], after: [s, t]) == t)
    }

    @Test("removing a middle child shows the next child")
    func next() {
        #expect(catechismCardToShow(visible: t, before: [s, t, a], after: [s, a]) == a)
    }

    @Test("removing the last child in the row shows the one before")
    func previous() {
        #expect(catechismCardToShow(visible: a, before: [s, t, a], after: [s, t]) == t)
    }

    @Test("removing the first child shows the new first")
    func first() {
        #expect(catechismCardToShow(visible: s, before: [s, t, a], after: [t, a]) == t)
    }

    @Test("removing the only child leaves no card (the empty state)")
    func none() {
        #expect(catechismCardToShow(visible: s, before: [s], after: []) == nil)
    }

    @Test("nothing shown yet: the first card")
    func nothingVisible() {
        #expect(catechismCardToShow(visible: nil, before: [s, t], after: [s, t]) == s)
    }

    @Test("a card that was never a child's (the Add card) is kept")
    func addCard() {
        let add = UUID()
        #expect(catechismCardToShow(visible: add, before: [s, t], after: [s]) == add)
    }
}
