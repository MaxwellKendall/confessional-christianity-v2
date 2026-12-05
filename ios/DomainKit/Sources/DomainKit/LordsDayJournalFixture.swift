import Foundation

/// Synthetic Lord's Days for the journal's DEBUG fixture and scale tests
/// (TKL-944, TKL-1058): one per Sunday going back from `endingOn`, preached in
/// series through books the way a pulpit does. Deterministic, so screenshots repeat.
/// The newest is always the real Revelation 2 note from the approved prototype.
public enum JournalFixture {
    public static func synthetic(count: Int, endingOn end: Date, calendar: Calendar = .current) -> [JournalEntry] {
        guard count > 0 else { return [] }
        var rng = Lcg(seed: 951)
        let weekday = calendar.component(.weekday, from: end)
        var sunday = calendar.date(byAdding: .day, value: -(weekday - 1), to: calendar.startOfDay(for: end))!
        sunday = calendar.date(bySettingHour: 10, minute: 30, second: 0, of: sunday) ?? sunday
        var out = [real(on: sunday, calendar: calendar)]
        var series: (book: Int, chapter: Int, left: Int)?
        var used = 0
        var did2024Romans = false
        while out.count < count {
            sunday = calendar.date(byAdding: .day, value: -7, to: sunday)!
            if rng.next() < 0.045 { continue } // away, ill, or the notebook left at home
            let year = calendar.component(.year, from: sunday)
            if series == nil || series!.left == 0 {
                let osis: String
                if year == 2024 && !did2024Romans {
                    osis = "Rom"
                    did2024Romans = true
                } else {
                    osis = pulpit[(used * 7 + Int(rng.next() * 3)) % pulpit.count]
                    used += 1
                }
                let book = BIBLE_BOOKS.firstIndex { $0.osis == osis }!
                let chapters = BIBLE_BOOKS[book].chapters
                let startChapter = osis == "Rom" ? 1 : (chapters > 20 ? 1 + Int(rng.next() * Double(chapters - 12)) : 1)
                let length = osis == "Rom" ? 16 : min(chapters, 4 + Int(rng.next() * 10))
                series = (book, startChapter, length)
            }
            let s = series!
            series = (s.book, min(s.chapter + 1, BIBLE_BOOKS[s.book].chapters), s.left - 1)
            let v1 = 1 + Int(rng.next() * 18), v2 = v1 + 3 + Int(rng.next() * 10)
            let bookName = BIBLE_BOOKS[s.book].name
            let passage = "\(bookName) \(s.chapter):\(v1)-\(v2)"
            let topics = pickTopics(bookOsis: BIBLE_BOOKS[s.book].osis, chapter: s.chapter, rng: &rng)

            var cards: [JournalCard] = []
            for _ in 0..<(3 + Int(rng.next() * 3)) {
                cards.append(JournalCard(kind: .keyPoint, body: points[Int(rng.next() * Double(points.count))]))
            }
            let verseCount = 2 + Int(rng.next() * 2)
            for _ in 0..<verseCount {
                cards.append(JournalCard(kind: .verse, body: "", reference: verses[Int(rng.next() * Double(verses.count))]))
            }
            let quote = quotes[Int(rng.next() * Double(quotes.count))]
            cards.append(JournalCard(kind: .quote, body: quote))
            let title = titles[Int(rng.next() * Double(titles.count))]
            let topicTitle = WCFChapter.chapter(topics[0])?.shortTitle.lowercased() ?? "doctrine"
            let primaryPoint = points[Int(rng.next() * Double(points.count))]
            let fairCopy = """
            # \(title) (\(passage))
            - \(primaryPoint)
            - Tied to \(topicTitle), rooted in \(passage).
            > \(quote)
            The application for the Lord's Day: rest in Christ and walk in his promises.
            """
            out.append(JournalEntry(
                id: Lcg.uuid(&rng), serviceDate: sunday, passage: passage, title: title,
                preacher: nil, transcript: "[Sample notes on \(passage).] " + primaryPoint,
                cards: cards, topics: topics, fairCopy: fairCopy, calendar: calendar
            ))
        }
        return out
    }

    private static func pickTopics(bookOsis: String, chapter: Int, rng: inout Lcg) -> [Int] {
        var out: [Int] = chapterTopics["\(bookOsis).\(chapter)"] ?? []
        let pool = bookTopics[bookOsis] ?? [1, 14]
        while out.count < 2 {
            let pick = pool[Int(rng.next() * Double(pool.count))]
            if !out.contains(pick) { out.append(pick) }
            else if out.count >= pool.count { break }
        }
        if rng.next() < 0.35 {
            let extra = 1 + Int(rng.next() * 33)
            if !out.contains(extra) { out.append(extra) }
        }
        return Array(out.prefix(3))
    }

    private static func real(on date: Date, calendar: Calendar) -> JournalEntry {
        JournalEntry(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000951")!, serviceDate: date,
            passage: "Revelation 2:8-11", title: "To the Church at Smyrna", preacher: nil,
            transcript: "The hatred of the world is part of our heritage with Christ. Do not fear is a constant refrain in the Bible. Be faithful unto death, and I will give you the crown of life. The crown is our participation in the victory of Christ over sin, death, hell, and the Devil.",
            cards: [
                JournalCard(kind: .keyPoint, body: "The hatred of the world is part of our heritage with Christ (John 15:18-25)."),
                JournalCard(kind: .keyPoint, body: "True union with Christ is a matter of the heart, by the Spirit (Rom 2:28-29)."),
                JournalCard(kind: .keyPoint, body: "“Do not fear”: Christ walks among his lampstands; he is with us in his Church (Rev 1:20)."),
                JournalCard(kind: .keyPoint, body: "God is behind the testing; the Devil's rage is to be endured (Dan 1:11; 3:16-18; 1 Pet 1:3-8)."),
                JournalCard(kind: .quote, body: "I see Christ wrestling there.", attribution: "Margaret Wilson"),
                JournalCard(kind: .verse, body: "", reference: "Revelation 2:10"),
                JournalCard(kind: .verse, body: "", reference: "Matthew 16:24"),
                JournalCard(kind: .verse, body: "", reference: "John 15:18"),
                JournalCard(kind: .verse, body: "", reference: "Romans 2:28"),
                JournalCard(kind: .verse, body: "", reference: "1 Peter 1:7"),
                JournalCard(kind: .verse, body: "", reference: "James 1:2"),
                JournalCard(kind: .verse, body: "", reference: "Isaiah 41:4"),
            ],
            topics: [17, 5, 8],
            fairCopy: """
            > I see Christ wrestling there. — Margaret Wilson, 17th-century Scottish martyr
            “Take up your cross, and follow me.” The hatred of the world is part of our heritage with Christ (John 15:18-25).
            Romans 2:28-29: true union with Christ is not “outward and physical,” but it is a “matter of the heart, by the Spirit” (Rev 2:9).
            # The Smyrna Church Tested (Rev 2:10)
            - “Do not fear” is a constant refrain in the Bible. Jesus is “walking in the midst of his lampstands” (Rev 1:20); he is with us in his Church. Daniel 1:11 illustrates the ten days of testing, for only eating vegetables.
            - The Devil is behind these fiery persecutions, but we are called to endure his rage. Daniel 3:16-18: Jesus tests our faith. In 1 Peter 1:3-8 we are told of the testing of faith. God is behind the testing.
            > Be faithful unto death, and I will give you the crown of life. — Revelation 2:10
            The crown is our participation in the victory of Christ over sin, death, hell, and the Devil. James 1:2-4 also mentions the crown of life after testing.
            Rev 2:8, 11 bring great comfort. Isaiah 41:4: we are comforted by the supreme place of Christ as both First and Last. Christ has already experienced “perseverance unto death.” Faithfulness unto death entails going to Christ by faith.
            """,
            calendar: calendar
        )
    }

    // 1-based WCF chapter tendencies mirroring the TKL-951 prototype.
    private static let bookTopics: [String: [Int]] = [
        "Gen": [4, 5, 7, 8], "Exod": [19, 8, 21], "Ps": [21, 2, 18, 5], "Isa": [8, 3, 33],
        "Dan": [5, 23, 33], "Ruth": [5, 7], "Jonah": [5, 15], "Matt": [8, 25, 16],
        "Mark": [8, 14], "Luke": [8, 15, 16], "John": [8, 10, 14, 2], "Acts": [25, 28, 10],
        "Rom": [11, 6, 13, 17, 3], "1Cor": [25, 29, 32, 26], "Gal": [11, 20, 7],
        "Eph": [3, 10, 25, 24], "Phil": [17, 13], "Col": [8, 13], "Heb": [8, 7, 14, 17],
        "Jas": [16, 14], "1Pet": [17, 13, 5], "1John": [18, 14], "Rev": [33, 17, 5, 21],
    ]
    private static let chapterTopics: [String: [Int]] = [
        "Gen.1": [4], "Gen.3": [6], "Gen.15": [11, 7], "Exod.20": [19, 21],
        "Ps.1": [1], "Ps.19": [1, 19], "Ps.23": [5, 17], "Ps.51": [15], "Ps.119": [1, 19],
        "Isa.53": [8], "Matt.5": [19], "Matt.6": [21], "Matt.16": [25], "Matt.28": [28, 27],
        "John.1": [2, 8], "John.3": [10, 14], "John.6": [10, 17, 29], "John.10": [17, 10],
        "Acts.2": [25, 28], "Rom.3": [11], "Rom.4": [11, 14], "Rom.5": [11, 6],
        "Rom.6": [13, 28], "Rom.8": [17, 12, 5], "Rom.9": [3], "Rom.13": [23],
        "1Cor.11": [29], "1Cor.15": [32], "Eph.1": [3, 12], "Eph.2": [10, 11],
        "Phil.2": [8], "Heb.11": [14], "Heb.12": [12], "Jas.2": [16, 11],
        "1John.5": [18], "Rev.20": [33], "Rev.21": [32, 33],
    ]

    private static let pulpit = ["Rom", "John", "Gen", "Eph", "Gal", "Ps", "Matt", "Heb", "Exod", "Isa", "Acts", "1Cor", "Luke",
                                 "1Pet", "Dan", "Jas", "Phil", "Ruth", "Jonah", "1John", "Col", "Mark", "Rev"]
    private static let titles = ["The Golden Chain", "Thy Word Is Truth", "A Lamp unto My Feet", "Chosen before the Foundation",
                                 "In the Beginning", "He Upholds All Things", "Justified by Faith", "The Lord Is My Shepherd",
                                 "Grace upon Grace", "The Living God", "Adopted as Sons", "Kept by His Power",
                                 "The Bread of Life", "A Better Covenant", "Walk in Love", "The Means of Grace"]
    private static let points = [
        "God's purpose, not my circumstances, decides what is good.",
        "Justification is a once-for-all verdict; sanctification is a lifelong work.",
        "We are saved by grace alone, through faith alone, in Christ alone.",
        "The Lord's Day is a gift: a day of rest and of worship.",
        "Prayer is the chief exercise of faith.",
        "Christ intercedes for his people even now.",
        "Adoption gives us the Father's name and his care.",
        "The Word preached is a means of grace.",
        "Repentance is turning from sin to God, with grief and hatred of sin.",
        "Assurance grows as we use the ordinary means.",
        "The law shows us our sin and our need of a Saviour.",
        "Union with Christ is the root of every benefit.",
    ]
    private static let verses = ["Romans 8:28", "Romans 5:1", "Psalm 23:1", "John 3:16", "Ephesians 2:8", "Hebrews 4:16",
                                 "Isaiah 53:5", "Psalm 119:105", "Genesis 1:1", "Philippians 4:6", "1 Peter 1:3", "Matthew 11:28"]
    private static let quotes = [
        "Your worst day is not outside his purpose.",
        "The golden chain has no weak link, because God forged every one.",
        "A little faith is still faith in a great Christ.",
        "Grace is not a reward for the good but a gift to the guilty.",
        "We do not keep the Sabbath; it keeps us.",
    ]
}

/// A tiny seeded generator, the prototype's linear congruential one.
private struct Lcg {
    var state: UInt32
    init(seed: UInt32) { state = seed }
    mutating func next() -> Double {
        state = state &* 1_664_525 &+ 1_013_904_223
        return Double(state) / 4_294_967_296
    }
    static func uuid(_ rng: inout Lcg) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { bytes[i] = UInt8(rng.next() * 256) }
        bytes[6] = (bytes[6] & 0x0F) | 0x40; bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
