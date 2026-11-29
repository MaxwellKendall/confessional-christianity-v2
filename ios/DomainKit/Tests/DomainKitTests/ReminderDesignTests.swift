import Foundation
import SwiftData
import Testing
@testable import DomainKit

// The reminders' approved design (TKL-1074, prototype TKL-1073): notification
// copy, settings that remember their times, every state, and re-planning on a
// time change.
struct ReminderDesignTests {
    private func calendar(_ zone: String = "America/New_York") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// 1 March 2026 is a Sunday.
    private func date(_ day: Int, _ hour: Int = 0, _ zone: String = "America/New_York") -> Date {
        calendar(zone).date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func smyrna(_ day: Int = 1, title: String? = "To the Church at Smyrna", preacher: String? = nil) -> JournalEntry {
        JournalEntry(id: UUID(), serviceDate: date(day, 10), passage: "Revelation 2:8-11", title: title, preacher: preacher,
                     transcript: nil, cards: [
                        JournalCard(kind: .keyPoint, body: "The hatred of the world is part of our heritage with Christ."),
                        JournalCard(kind: .verse, body: "", reference: "Revelation 2:10"),
                        JournalCard(kind: .keyPoint, body: "True union with Christ is a matter of the heart."),
                        JournalCard(kind: .quote, body: "I see Christ wrestling there.", attribution: "Margaret Wilson"),
                        JournalCard(kind: .keyPoint, body: "Christ walks among his lampstands."),
                     ], calendar: calendar())
    }

    private let allOn = ReminderSettings(weekday: .init(hour: 8), saturday: .init(hour: 19), catechism: .init(hour: 17))

    // MARK: settings

    @Test func defaultTimesAreThePrototypes() {
        let settings = ReminderSettings()
        #expect(!settings.anyOn)
        #expect(settings.weekdayTime == ReminderTime(hour: 8))
        #expect(settings.saturdayTime == ReminderTime(hour: 19))
        #expect(settings.catechismTime == ReminderTime(hour: 17))
        #expect(ReminderTime(hour: 8).label == "8:00 am")
        #expect(ReminderTime(hour: 19, minute: 5).label == "7:05 pm")
        #expect(ReminderTime(hour: 0, minute: 30).label == "12:30 am")
    }

    @Test func turningAReminderOffKeepsItsTime() {
        var settings = ReminderSettings()
        settings.weekday = ReminderTime(hour: 6, minute: 30)
        settings.weekday = nil
        #expect(settings.weekday == nil)
        #expect(settings.weekdayTime == ReminderTime(hour: 6, minute: 30))
        settings.weekdayOn = true
        #expect(settings.weekday == ReminderTime(hour: 6, minute: 30))
    }

    @Test func settingsSavedByTheSkeletonStillDecode() throws {
        let old = Data(#"{"weekday":{"hour":9,"minute":15},"catechism":{"hour":17,"minute":0}}"#.utf8)
        let settings = try JSONDecoder().decode(ReminderSettings.self, from: old)
        #expect(settings.weekday == ReminderTime(hour: 9, minute: 15))
        #expect(settings.saturday == nil)
        #expect(settings.saturdayTime == ReminderTime(hour: 19))
        #expect(settings.catechism == ReminderTime(hour: 17))
        var off = settings
        off.weekday = nil
        let round = try JSONDecoder().decode(ReminderSettings.self, from: JSONEncoder().encode(off))
        #expect(round == off)
        #expect(round.weekdayTime == ReminderTime(hour: 9, minute: 15))
    }

    // MARK: copy

    @Test func weekdayCopyNamesTheDayAndSermonAndCarriesTheCard() throws {
        let plan = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: [smyrna()])
        let thursday = try #require(plan.first { $0.kind == .weekday && calendar().component(.weekday, from: $0.date) == 5 })
        #expect(thursday.title == "Thursday · To the Church at Smyrna")
        #expect(thursday.body == "“I see Christ wrestling there.” Margaret Wilson")
        #expect(thursday.attribution == nil)
        #expect(thursday.page == 4)
        let monday = try #require(plan.first { $0.kind == .weekday })
        #expect(monday.title == "Monday · To the Church at Smyrna")
        #expect(monday.body == "The hatred of the world is part of our heritage with Christ.")
    }

    @Test func untitledSermonsFallBackToThePassage() throws {
        let plan = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: [smyrna(title: nil)])
        #expect(plan.first { $0.kind == .weekday }?.title == "Monday · Revelation 2:8-11")
        let saturday = try #require(plan.first { $0.kind == .saturday })
        #expect(saturday.body == "Look back over Revelation 2:8-11 and prepare your heart for worship.")
    }

    @Test func saturdayCopy() throws {
        let plan = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: [smyrna()])
        let saturday = try #require(plan.first { $0.kind == .saturday })
        #expect(saturday.title == "Tomorrow is the Lord's Day")
        #expect(saturday.body == "Look back over To the Church at Smyrna and prepare your heart for worship.")
        #expect(saturday.date == date(7, 19))
    }

    @Test func resurfacedCopyAndItOpensTheLineInItsSermon() throws {
        let earlier = smyrna(1, preacher: "Rev. Smith")
        let later = JournalEntry(id: UUID(), serviceDate: date(8), passage: "Romans 8:28", title: "The Golden Chain",
                                 preacher: nil, transcript: nil,
                                 cards: [JournalCard(kind: .keyPoint, body: "God's purpose decides what is good.")],
                                 calendar: calendar())
        let plan = ReminderPlanner.plan(settings: allOn, now: date(8, 12), calendar: calendar(), entries: [earlier, later], seed: 3)
        let line = try #require(plan.first { $0.kind == .resurfaced })
        #expect(line.title == "From an earlier Sunday")
        #expect(line.attribution == "March 1 · Rev. Smith")
        #expect(line.sermonID == earlier.id)
        let index = try #require(line.page).advanced(by: -1)
        #expect(earlier.cards[index].body == line.body)
    }

    @Test func resurfacedAttributionOmitsAnUnknownPreacherAndNamesAnotherYear() throws {
        let old = JournalEntry(id: UUID(), serviceDate: calendar().date(from: DateComponents(year: 2025, month: 11, day: 9))!,
                               passage: nil, title: "Old", preacher: nil, transcript: nil,
                               cards: [JournalCard(kind: .keyPoint, body: "An old line.")], calendar: calendar())
        let plan = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: [old, smyrna()])
        #expect(plan.first { $0.kind == .resurfaced }?.attribution == "November 9, 2025")
    }

    // MARK: states

    @Test func noSermonKeptYetPlansNoLordsDayReminders() {
        let plan = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: [])
        #expect(plan.allSatisfy { $0.kind == .catechism })
        #expect(!plan.isEmpty)
    }

    @Test func aWeekWithNoNotesRemindsFromTheLandingPageWithoutResurfacing() {
        // Kept Mar 1; all six sermon reminders in the week of Mar 8 open the landing page.
        let plan = ReminderPlanner.plan(settings: allOn, now: date(8, 12), calendar: calendar(), entries: [smyrna()], days: 7)
        let lordsDay = plan.filter { $0.kind != .catechism }
        #expect(lordsDay.map(\.kind) == Array(repeating: .weekday, count: 5) + [.saturday])
        #expect(lordsDay.allSatisfy { $0.sermonID == nil && $0.page == nil })
        #expect(lordsDay.last?.body == "Prepare your heart for worship.")
        #expect(lordsDay.last?.sermonID == nil)
        #expect(lordsDay.last?.date == date(14, 19))
    }

    @Test func deniedPermissionPlansNothingAndKeepsTheChoices() {
        let entries = [smyrna()]
        let before = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: entries)
        #expect(ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: entries, authorized: false).isEmpty)
        // Allowed again on the next foreground: the same choices give the same plan.
        #expect(ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: entries) == before)
    }

    // MARK: time zone and DST (significantTimeChange re-plans)

    @Test func aTimeZoneChangeReplansEveryRequestAtTheNewLocalTime() {
        let now = date(1, 12)
        let entries = [smyrna()]
        let east = ReminderPlanner.plan(settings: allOn, now: now, calendar: calendar(), entries: entries)
        let west = ReminderPlanner.plan(settings: allOn, now: now, calendar: calendar("America/Los_Angeles"), entries: entries)
        #expect(west.count == east.count)
        #expect(west.filter { $0.kind == .weekday }.allSatisfy { calendar("America/Los_Angeles").component(.hour, from: $0.date) == 8 })
        let eastIDs = east.map(ReminderSync.identifier(for:))
        let obsolete = ReminderSync.obsolete(pending: eastIDs + ["someone-else"], planned: west)
        #expect(Set(obsolete) == Set(eastIDs))
        #expect(ReminderSync.obsolete(pending: eastIDs, planned: east).isEmpty)
    }

    @Test func springForwardKeepsTheLocalTime() {
        // DST starts 8 March 2026 in New York; Monday 9 March at 8:00 is still 8:00 local.
        let plan = ReminderPlanner.plan(settings: allOn, now: date(1, 12), calendar: calendar(), entries: [smyrna(), smyrna(8)])
        let monday = plan.first { calendar().isDate($0.date, inSameDayAs: date(9)) && $0.kind == .weekday }
        #expect(monday.map { calendar().component(.hour, from: $0.date) } == 8)
        #expect(monday.map { $0.date.timeIntervalSince(date(2, 8)) } == TimeInterval(7 * 86_400 - 3_600))
    }

    @Test func obsoleteKeepsSlotsWhoseSermonsCouldNotBeRead() {
        let ids = ["local-reminder.weekday.1", "local-reminder.saturday.2", "local-reminder.catechism.3", "daily-practice-reminder"]
        #expect(ReminderSync.obsolete(pending: ids, planned: [], keeping: [.weekday]) ==
                ["local-reminder.saturday.2", "local-reminder.catechism.3", "daily-practice-reminder"])
    }

    // MARK: the status panel

    @Test func statusLineForEachState() {
        let cal = calendar()
        func line(_ settings: ReminderSettings, _ entries: [JournalEntry], now: Date = date(5, 12)) -> ReminderStatusLine? {
            let plan = ReminderPlanner.plan(settings: settings, now: now, calendar: cal, entries: entries)
            return ReminderStatusLine.make(settings: settings, plan: plan, entries: entries, now: now, calendar: cal)
        }
        #expect(line(ReminderSettings(), [smyrna()]) ==
                ReminderStatusLine(lead: "No reminders are set.", rest: "Nothing will arrive until you turn one on."))
        #expect(line(allOn, []) == ReminderStatusLine(
            lead: "Starts after your first Sunday.",
            rest: "Keep a sermon's notes and each weekday brings back that day's card. Catechism practice: today at 5:00 pm."))
        #expect(line(allOn, [smyrna()], now: date(10, 12)) == ReminderStatusLine(
            lead: "No sermon notes this week.",
            rest: "Your Lord's Day reminders still arrive at the times below and open the Lord's Day tab. Catechism practice: today at 5:00 pm."))
        // Thursday at noon: next is Friday's key point.
        #expect(line(ReminderSettings(weekday: .init(hour: 8)), [smyrna()]) == ReminderStatusLine(
            lead: "Next: tomorrow at 8:00 am.", rest: "Friday's key point from To the Church at Smyrna."))
        #expect(line(ReminderSettings(saturday: .init(hour: 19)), [smyrna()]) == ReminderStatusLine(
            lead: "Next: Saturday at 7:00 pm.", rest: "Preparing for the Lord's Day."))
        #expect(line(ReminderSettings(catechism: .init(hour: 17)), [smyrna()]) == ReminderStatusLine(
            lead: "Next: today at 5:00 pm.", rest: "Catechism practice."))
    }

    // MARK: off and on again loses nothing

    @MainActor @Test func turningEveryReminderOffAndOnLosesNoNotesCardsOrSettings() throws {
        let container = try ModelContainer(for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)])
        let store = LordsDayStore(context: ModelContext(container))
        let note = LordsDayNote(serviceDate: date(1, 10), passageRef: "Revelation 2:8-11", sermonTitle: "To the Church at Smyrna")
        try store.save(note)
        try store.keepCards([
            KeptCard(kind: .keyPoint, body: "One", verseRef: nil, attribution: nil, editedByUser: false),
            KeptCard(kind: .quote, body: "Two", verseRef: nil, attribution: "Someone", editedByUser: false),
        ], for: note)
        let cal = calendar()
        let before = try LordsDayJournal(store: store, calendar: cal).entries
        var settings = ReminderSettings(weekday: .init(hour: 6, minute: 30), saturday: .init(hour: 20), catechism: .init(hour: 16))
        let original = settings
        let planOn = ReminderPlanner.plan(settings: settings, now: date(1, 12), calendar: cal, entries: before)

        settings.weekdayOn = false; settings.saturdayOn = false; settings.catechismOn = false
        let planOff = ReminderPlanner.plan(settings: settings, now: date(1, 12), calendar: cal,
                                           entries: try LordsDayJournal(store: store, calendar: cal).entries)
        #expect(planOff.isEmpty)
        settings.weekdayOn = true; settings.saturdayOn = true; settings.catechismOn = true

        let after = try LordsDayJournal(store: store, calendar: cal).entries
        #expect(after == before)
        #expect(try store.cards(for: note).map(\.body) == ["One", "Two"])
        #expect(settings == original)
        #expect(ReminderPlanner.plan(settings: settings, now: date(1, 12), calendar: cal, entries: after) == planOn)
    }
}
