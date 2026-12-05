import Foundation

// The 33 chapter heads of the Westminster Confession of Faith (TKL-1058),
// matching `WCF_CHAPTERS` in src/lib/lordsDay/journalSchema.ts. Used by the
// journal's Topic lens, summary tags, Recurring themes and Wrapped.

public struct WCFChapter: Identifiable, Equatable, Hashable, Sendable {
    /// 1-based chapter number, 1...33.
    public let chapter: Int
    public let roman: String
    public let title: String
    public let shortTitle: String
    public var id: Int { chapter }
    /// The Library entry id for the chapter's first section (`WCoF-<n>-1`).
    public var libraryEntryId: String { "WCoF-\(chapter)-1" }

    public static let all: [WCFChapter] = titles.enumerated().map { index, title in
        let number = index + 1
        return WCFChapter(
            chapter: number,
            roman: roman(number),
            title: title,
            shortTitle: makeShortTitle(title)
        )
    }

    public static func chapter(_ number: Int) -> WCFChapter? {
        guard (1...all.count).contains(number) else { return nil }
        return all[number - 1]
    }

    public static func roman(_ number: Int) -> String {
        guard number > 0 else { return "" }
        let table: [(Int, String)] = [(10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var remaining = number
        var out = ""
        for (value, symbol) in table {
            while remaining >= value {
                out += symbol
                remaining -= value
            }
        }
        return out
    }

    /// Valid, unique 1-based chapter numbers (1...33), preserving order.
    public static func sanitize(_ chapters: [Int]) -> [Int] {
        var out: [Int] = []
        for n in chapters where (1...all.count).contains(n) && !out.contains(n) {
            out.append(n)
        }
        return out
    }

    public static func parseCSV(_ csv: String?) -> [Int] {
        guard let csv = normalizedNoteField(csv) else { return [] }
        return sanitize(csv.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    public static func formatCSV(_ chapters: [Int]) -> String? {
        let clean = sanitize(chapters)
        return clean.isEmpty ? nil : clean.map(String.init).joined(separator: ",")
    }

    private static func makeShortTitle(_ title: String) -> String {
        var stripped = title
        if stripped.hasPrefix("Of the ") {
            stripped = String(stripped.dropFirst("Of the ".count))
        } else if stripped.hasPrefix("Of ") {
            stripped = String(stripped.dropFirst("Of ".count))
        }
        return stripped.split(separator: ",", maxSplits: 1).first.map(String.init) ?? stripped
    }

    private static let titles: [String] = [
        "Of the Holy Scripture",
        "Of God, and of the Holy Trinity",
        "Of God's Eternal Decree",
        "Of Creation",
        "Of Providence",
        "Of the Fall of Man, of Sin, and of the Punishment Thereof",
        "Of God's Covenant with Man",
        "Of Christ the Mediator",
        "Of Free Will",
        "Of Effectual Calling",
        "Of Justification",
        "Of Adoption",
        "Of Sanctification",
        "Of Saving Faith",
        "Of Repentance unto Life",
        "Of Good Works",
        "Of the Perseverance of the Saints",
        "Of the Assurance of Grace and Salvation",
        "Of the Law of God",
        "Of Christian Liberty, and Liberty of Conscience",
        "Of Religious Worship and the Sabbath Day",
        "Of Lawful Oaths and Vows",
        "Of the Civil Magistrate",
        "Of Marriage and Divorce",
        "Of the Church",
        "Of the Communion of Saints",
        "Of the Sacraments",
        "Of Baptism",
        "Of the Lord's Supper",
        "Of Church Censures",
        "Of Synods and Councils",
        "Of the State of Men after Death, and of the Resurrection of the Dead",
        "Of the Last Judgment",
    ]
}
