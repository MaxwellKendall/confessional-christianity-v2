import Foundation

public struct ReminderTime: Codable, Equatable, Sendable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int = 0) {
        self.hour = hour
        self.minute = minute
    }

    /// "8:00 am", as the prototype (TKL-1073) writes times.
    public var label: String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        return "\(h):\(String(format: "%02d", minute)) \(hour < 12 ? "am" : "pm")"
    }
}

/// Each reminder's switch and time. Turning one off keeps its time, so turning
/// it back on restores the user's choice (TKL-1074).
public struct ReminderSettings: Codable, Equatable, Sendable {
    /// The prototype's defaults: weekdays 8:00 am, Saturday 7:00 pm, catechism 5:00 pm.
    public static let defaultWeekday = ReminderTime(hour: 8)
    public static let defaultSaturday = ReminderTime(hour: 19)
    public static let defaultCatechism = ReminderTime(hour: 17)

    public var weekdayOn = false
    public var saturdayOn = false
    public var catechismOn = false
    public var weekdayTime = ReminderSettings.defaultWeekday
    public var saturdayTime = ReminderSettings.defaultSaturday
    public var catechismTime = ReminderSettings.defaultCatechism

    public init(weekday: ReminderTime? = nil, saturday: ReminderTime? = nil, catechism: ReminderTime? = nil) {
        self.weekday = weekday
        self.saturday = saturday
        self.catechism = catechism
    }

    /// The weekday reminder's time when on. Setting nil turns it off and keeps the time.
    public var weekday: ReminderTime? {
        get { weekdayOn ? weekdayTime : nil }
        set { if let newValue { weekdayTime = newValue }; weekdayOn = newValue != nil }
    }

    public var saturday: ReminderTime? {
        get { saturdayOn ? saturdayTime : nil }
        set { if let newValue { saturdayTime = newValue }; saturdayOn = newValue != nil }
    }

    public var catechism: ReminderTime? {
        get { catechismOn ? catechismTime : nil }
        set { if let newValue { catechismTime = newValue }; catechismOn = newValue != nil }
    }

    public var anyOn: Bool { weekdayOn || saturdayOn || catechismOn }
    public var anySermonOn: Bool { weekdayOn || saturdayOn }

    // `weekday`, `saturday` and `catechism` are what the skeleton (TKL-1072) saved: the time when on.
    private enum CodingKeys: String, CodingKey {
        case weekday, saturday, catechism, weekdayTime, saturdayTime, catechismTime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let weekday = try c.decodeIfPresent(ReminderTime.self, forKey: .weekday)
        let saturday = try c.decodeIfPresent(ReminderTime.self, forKey: .saturday)
        let catechism = try c.decodeIfPresent(ReminderTime.self, forKey: .catechism)
        weekdayTime = try c.decodeIfPresent(ReminderTime.self, forKey: .weekdayTime) ?? weekday ?? Self.defaultWeekday
        saturdayTime = try c.decodeIfPresent(ReminderTime.self, forKey: .saturdayTime) ?? saturday ?? Self.defaultSaturday
        catechismTime = try c.decodeIfPresent(ReminderTime.self, forKey: .catechismTime) ?? catechism ?? Self.defaultCatechism
        weekdayOn = weekday != nil
        saturdayOn = saturday != nil
        catechismOn = catechism != nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(weekday, forKey: .weekday)
        try c.encodeIfPresent(saturday, forKey: .saturday)
        try c.encodeIfPresent(catechism, forKey: .catechism)
        try c.encode(weekdayTime, forKey: .weekdayTime)
        try c.encode(saturdayTime, forKey: .saturdayTime)
        try c.encode(catechismTime, forKey: .catechismTime)
    }
}

public struct PlannedReminder: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case weekday, saturday, resurfaced, catechism
    }

    public let kind: Kind
    public let date: Date
    /// The notification's title, subtitle (`attribution`) and body, as the prototype writes them.
    public let title: String
    public let body: String
    public let sermonID: UUID?
    /// The reel page to open: 1 is the sermon's first card.
    public let page: Int?
    public let attribution: String?
    /// A weekday reminder's card kind, for the status panel ("Friday's key point").
    public let cardKind: CardKind?
}

public enum ReminderPlanner {
    public static let saturdayTitle = "Tomorrow is the Lord's Day"
    public static let resurfacedTitle = "From an earlier Sunday"
    public static let catechismTitle = "Time to catechize"

    /// Every local notification for the next `days` days. Nothing when iOS
    /// doesn't allow notifications, so the user's choices stay saved and the
    /// next foreground after allowing them plans the same reminders again.
    public static func plan(settings: ReminderSettings, now: Date, calendar: Calendar,
                            entries: [JournalEntry], days: Int = 14, seed: UInt64 = 0,
                            catechismTitles: [String] = [], authorized: Bool = true) -> [PlannedReminder] {
        guard authorized, days > 0, settings.anyOn else { return [] }
        let today = calendar.startOfDay(for: now)
        let entries = entries.filter { !$0.cards.isEmpty }.sorted {
            ($0.serviceDate, $0.id.uuidString) > ($1.serviceDate, $1.id.uuidString)
        }
        let weeks = Dictionary(grouping: entries) { lastSunday(onOrBefore: $0.serviceDate, calendar: calendar) }
        let firstSunday = weeks.keys.min()
        let earlierLines = settings.weekday == nil ? [:] : resurfacing(weeks, calendar: calendar, seed: seed)
        let weekdayNames = weekdayFormatter(calendar)

        var requests: [PlannedReminder] = []
        for offset in 0..<days {
            guard requests.count < 60,
                  let day = calendar.date(byAdding: .day, value: offset, to: today) else { break }
            var daily: [PlannedReminder] = []
            if let date = fireDate(on: day, time: settings.catechism, after: now, calendar: calendar) {
                daily.append(PlannedReminder(kind: .catechism, date: date, title: catechismTitle,
                                             body: catechismBody(catechismTitles), sermonID: nil, page: nil,
                                             attribution: nil, cardKind: nil))
            }

            let weekday = calendar.component(.weekday, from: day)
            let sunday = lastSunday(onOrBefore: day, calendar: calendar)
            let time = weekday == 7 ? settings.saturday : settings.weekday
            if weekday != 1, let date = fireDate(on: day, time: time, after: now, calendar: calendar) {
                if let sermon = weeks[sunday]?.first {
                    let title = sermonTitle(sermon)
                    if weekday == 4, let line = earlierLines[sunday] {
                        daily.append(PlannedReminder(kind: .resurfaced, date: date, title: resurfacedTitle, body: line.text,
                                                     sermonID: line.id, page: line.page,
                                                     attribution: attribution(line, firing: date, calendar: calendar),
                                                     cardKind: nil))
                    } else if weekday == 7 {
                        daily.append(PlannedReminder(kind: .saturday, date: date, title: saturdayTitle,
                                                     body: "Look back over \(title) and prepare your heart for worship.",
                                                     sermonID: sermon.id, page: sermon.cards.count, attribution: nil,
                                                     cardKind: nil))
                    } else {
                        let index = min(weekday - 2, sermon.cards.count - 1)
                        let card = sermon.cards[index]
                        daily.append(PlannedReminder(kind: .weekday, date: date,
                                                     title: "\(weekdayNames.string(from: day)) · \(title)",
                                                     body: notificationBody(card) ?? "Return to this week's sermon.",
                                                     sermonID: sermon.id, page: index + 1, attribution: nil,
                                                     cardKind: card.kind))
                    }
                } else if weekday == 7, let firstSunday, firstSunday < sunday {
                    // A week with no notes: only Saturday's, which is about tomorrow (TKL-1073).
                    daily.append(PlannedReminder(kind: .saturday, date: date, title: saturdayTitle,
                                                 body: "Prepare your heart for worship.", sermonID: nil, page: nil,
                                                 attribution: nil, cardKind: nil))
                }
            }
            requests.append(contentsOf: daily.sorted { $0.date < $1.date }.prefix(60 - requests.count))
        }
        return requests
    }

    /// The sermon's title, else its passage.
    static func sermonTitle(_ sermon: JournalEntry) -> String {
        sermon.title ?? sermon.passage ?? "Sunday's sermon"
    }

    /// A card as a notification body: a quote in quotation marks with who said it, a verse's words and reference.
    static func notificationBody(_ card: JournalCard) -> String? {
        switch card.kind {
        case .keyPoint:
            return normalizedNoteField(card.body)
        case .quote:
            guard let words = normalizedNoteField(card.body) else { return nil }
            return ["“\(words)”", normalizedNoteField(card.attribution)].compactMap { $0 }.joined(separator: " ")
        case .verse:
            guard let reference = normalizedNoteField(card.reference) else { return nil }
            let readable = card.verseOsis.map(parseOsisBibleReference) ?? reference
            guard let text = card.bundledVerseText.flatMap(normalizedNoteField) else { return readable }
            return "“\(text)” \(readable)"
        }
    }

    /// The catechism reminder's line, naming each child's catechism once
    /// ("Continue today's Catechism for Young Children session.").
    public static func catechismBody(_ titles: [String]) -> String {
        var seen = Set<String>()
        let unique = titles.filter { seen.insert($0).inserted }
        switch unique.count {
        case 0: return "Continue today's catechism session."
        case 1: return "Continue today's \(unique[0]) session."
        default:
            let list = unique.dropLast().joined(separator: ", ") + " and " + unique[unique.count - 1]
            return "Continue today's \(list) sessions."
        }
    }

    private static func weekdayFormatter(_ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE"
        return formatter
    }

    /// "<date> · <preacher>": "November 8", with the year when it isn't the notification's; no preacher when unknown.
    private static func attribution(_ line: Line, firing: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: line.date) == calendar.component(.year, from: firing)
        formatter.dateFormat = sameYear ? "MMMM d" : "MMMM d, yyyy"
        return [formatter.string(from: line.date), line.preacher].compactMap { $0 }.joined(separator: " · ")
    }

    private static func fireDate(on day: Date, time: ReminderTime?, after now: Date, calendar: Calendar) -> Date? {
        // If spring-forward skips this time, use the first valid local time that day.
        guard let time, (0..<24).contains(time.hour), (0..<60).contains(time.minute),
              let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day,
                                       matchingPolicy: .nextTime),
              calendar.isDate(date, inSameDayAs: day), date > now else { return nil }
        return date
    }

    private struct Line {
        let id: UUID
        let date: Date
        let preacher: String?
        let text: String
        /// The line's reel page in its sermon.
        let page: Int
    }

    /// The summary's lines (key points, then quotes) with their pages.
    private static func lines(of sermon: JournalEntry) -> [Line] {
        let indexed = sermon.cards.enumerated()
        let pick = { (kind: CardKind) in
            indexed.filter { $0.element.kind == kind }.compactMap { item in
                normalizedNoteField(item.element.body).map {
                    Line(id: sermon.id, date: sermon.serviceDate, preacher: sermon.preacher, text: $0, page: item.offset + 1)
                }
            }
        }
        return pick(.keyPoint) + pick(.quote)
    }

    /// Compute a week's choice even when the window starts midweek so refills
    /// keep the same line and can avoid the preceding week's choice.
    private static func resurfacing(_ weeks: [Date: [JournalEntry]], calendar: Calendar, seed: UInt64) -> [Date: Line] {
        var archive: [Line] = []
        var previous: String?
        var result: [Date: Line] = [:]
        for sunday in weeks.keys.sorted() {
            let choices = archive.filter { $0.text != previous }
            let weights = choices.map { line in
                let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: line.date), to: sunday).day ?? 7
                return max(1, 52 / max(1, age / 7))
            }
            let total = weights.reduce(0, +)
            if total > 0 {
                // SplitMix64 mixing keeps the draw reproducible across processes.
                var random = UInt64(bitPattern: Int64(sunday.timeIntervalSince1970)) &+ seed &+ 0x9e3779b97f4a7c15
                random = (random ^ (random >> 30)) &* 0xbf58476d1ce4e5b9
                random = (random ^ (random >> 27)) &* 0x94d049bb133111eb
                var pick = Int((random ^ (random >> 31)) % UInt64(total))
                for (line, weight) in zip(choices, weights) {
                    if pick < weight {
                        result[sunday] = line
                        previous = line.text
                        break
                    }
                    pick -= weight
                }
            }
            for sermon in weeks[sunday] ?? [] {
                archive.append(contentsOf: lines(of: sermon))
            }
        }
        return result
    }
}

/// Which pending notification requests a new plan replaces. Requests are
/// pinned to an instant, so a time-zone or DST change (iOS's
/// `significantTimeChange`) gives new identifiers and the old ones go.
public enum ReminderSync {
    public static let prefix = "local-reminder."
    /// The catechism reminder from before TKL-1072.
    public static let legacyID = "daily-practice-reminder"

    public static func identifier(for reminder: PlannedReminder) -> String {
        // A resurfaced line takes that day's weekday slot.
        let slot = reminder.kind == .resurfaced ? PlannedReminder.Kind.weekday : reminder.kind
        return "\(prefix)\(slot.rawValue).\(Int(reminder.date.timeIntervalSince1970))"
    }

    /// Owned pending requests the plan no longer has. `keeping` names slots
    /// left alone (their sermons couldn't be read, so they stay as they were).
    public static func obsolete(pending: [String], planned: [PlannedReminder],
                                keeping: Set<PlannedReminder.Kind> = []) -> [String] {
        let plannedIDs = Set(planned.map(identifier(for:)))
        return pending.filter { id in
            if keeping.contains(where: { id.hasPrefix(prefix + $0.rawValue + ".") }) { return false }
            return id == legacyID || (id.hasPrefix(prefix) && !plannedIDs.contains(id))
        }
    }
}

/// The Reminders screen's top panel: what comes next, in words, never a
/// count of days missed (TKL-1073).
public struct ReminderStatusLine: Equatable, Sendable {
    public let lead: String
    public let rest: String

    public init(lead: String, rest: String) { self.lead = lead; self.rest = rest }

    public static func make(settings: ReminderSettings, plan: [PlannedReminder], entries: [JournalEntry],
                            now: Date, calendar: Calendar) -> ReminderStatusLine? {
        guard settings.anyOn else {
            return ReminderStatusLine(lead: "No reminders are set.", rest: "Nothing will arrive until you turn one on.")
        }
        let kept = entries.filter { !$0.cards.isEmpty }
        let catechismNext = plan.first { $0.kind == .catechism }.map { " Catechism practice: \(when($0.date, now: now, calendar: calendar)) at \(time($0.date, calendar))." } ?? ""
        if settings.anySermonOn, kept.isEmpty {
            return ReminderStatusLine(lead: "Starts after your first Sunday.",
                                      rest: "Keep a sermon's notes and each weekday brings back that day's card." + catechismNext)
        }
        let sunday = lastSunday(onOrBefore: now, calendar: calendar)
        if settings.anySermonOn, !kept.contains(where: { lastSunday(onOrBefore: $0.serviceDate, calendar: calendar) == sunday }) {
            let saturday = settings.saturday.map { " Saturday at \($0.label) still comes, to prepare for tomorrow." } ?? ""
            return ReminderStatusLine(lead: "No Lord's Day reminders this week:",
                                      rest: "no sermon was kept on Sunday, so nothing from the week, and no earlier line." + saturday)
        }
        guard let next = plan.first else { return nil }
        let lead = "Next: \(when(next.date, now: now, calendar: calendar)) at \(time(next.date, calendar))."
        switch next.kind {
        case .weekday:
            let day = weekdayName(next.date, calendar)
            let kind = next.cardKind?.label.lowercased() ?? "card"
            let title = next.sermonID.flatMap { id in kept.first { $0.id == id } }.map(ReminderPlanner.sermonTitle) ?? "Sunday's sermon"
            return ReminderStatusLine(lead: lead, rest: "\(day)'s \(kind) from \(title).")
        case .saturday: return ReminderStatusLine(lead: lead, rest: "Preparing for the Lord's Day.")
        case .resurfaced: return ReminderStatusLine(lead: lead, rest: "A line from an earlier Sunday.")
        case .catechism: return ReminderStatusLine(lead: lead, rest: "Catechism practice.")
        }
    }

    private static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow"
        }
        return weekdayName(date, calendar)
    }

    private static func weekdayName(_ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }

    private static func time(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return ReminderTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0).label
    }
}
