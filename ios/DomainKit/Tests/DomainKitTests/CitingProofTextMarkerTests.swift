// The reader's "Read the clause" opens the library entry page with the clause
// citing the reader's verse already active (TKL-1169).
import Testing
@testable import DomainKit

@Suite struct CitingProofTextMarkerTests {
    private func wcf(_ id: String) -> ConfessionEntry {
        loadConfessionContent("westminster-confession-of-faith")!.contentById[id]!
    }

    @Test func verseInsideACitedRangePicksThatGroup() {
        // WCoF 20.4 cites Rev.2.14-Rev.2.15 under footnote [b].
        #expect(citingProofTextMarker(wcf("WCoF-20-4"), verse: "Rev.2.14") == "b")
    }

    @Test func exactReferencePicksThatGroup() {
        #expect(citingProofTextMarker(wcf("WCoF-20-4"), verse: "Rev.2.20") == "b")
    }

    @Test func verseNoGroupCitesIsNil() {
        #expect(citingProofTextMarker(wcf("WCoF-20-4"), verse: "Gen.1.1") == nil)
    }

    @Test func everyCitingEntryForAVerseHasAMarker() {
        for citing in citingEntries(forVerse: "Rev.2.14") {
            let entry = loadConfessionContent(citing.documentSlug)!.contentById[citing.entryId]!
            #expect(citingProofTextMarker(entry, verse: "Rev.2.14") != nil, "\(citing.entryId)")
        }
        #expect(citingEntries(forVerse: "Rev.2.14").map(\.entryId).contains("WCoF-20-4"))
    }
}
