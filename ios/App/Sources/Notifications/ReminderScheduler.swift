import DomainKit
import Foundation
import SwiftData
import UserNotifications

struct ReminderRoute: Equatable, Sendable {
    let id = UUID()
    let kind: PlannedReminder.Kind
    let sermonID: UUID?
    let page: Int?

    init?(_ payload: [AnyHashable: Any]) {
        guard let value = payload["reminderKind"] as? String, let kind = PlannedReminder.Kind(rawValue: value) else {
            return nil
        }
        self.kind = kind
        sermonID = (payload["sermonID"] as? String).flatMap(UUID.init(uuidString:))
        page = payload["page"] as? Int
    }
}

/// The permission ask after the first kept sermon week (TKL-1073): shown
/// before iOS's own prompt, once.
struct ReminderAsk: Identifiable, Equatable {
    let id = UUID()
    let cardCount: Int
}

/// Which reminder a switch on the Reminders screen controls.
enum ReminderSlot: CaseIterable {
    case weekday, saturday, catechism

    var keyPath: WritableKeyPath<ReminderSettings, Bool> {
        switch self {
        case .weekday: \.weekdayOn
        case .saturday: \.saturdayOn
        case .catechism: \.catechismOn
        }
    }

    var timeKeyPath: WritableKeyPath<ReminderSettings, ReminderTime> {
        switch self {
        case .weekday: \.weekdayTime
        case .saturday: \.saturdayTime
        case .catechism: \.catechismTime
        }
    }
}

@MainActor @Observable
final class ReminderScheduler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderScheduler()

    private static let settingsKey = "ReminderSettings"
    private static let offeredKey = "SermonReminderPermissionOffered"
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private var context: ModelContext?
    private var needsPlan = false
    private var needsPermissionOffer = false
    private(set) var isReady = false
    /// True while a re-plan runs; the status panel shimmers, the switches don't wait.
    private(set) var planning = false
    /// The last re-plan couldn't add a request; choices are saved and the next foreground tries again.
    private(set) var failed = false
    private(set) var settings = ReminderSettings()
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var status: ReminderStatusLine?
    /// The children the catechism reminder is for ("Samuel and Thomas").
    private(set) var childNames: [String] = []
    /// Whether any sermon has been kept, so the sermon reminders can say they start after the first Sunday.
    private(set) var hasKeptSermon = false
    var ask: ReminderAsk?
    var route: ReminderRoute?

    var isDenied: Bool { authorization == .denied }
    private var isAllowed: Bool {
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    func install() {
        center.delegate = self
        loadSettings()
        #if DEBUG
        applyFixture()
        #endif
    }

    func update(_ settings: ReminderSettings) {
        self.settings = settings
        failed = false
        saveSettings()
        refresh()
    }

    /// Turning a reminder on before iOS has been asked asks now: the user chose it.
    func set(_ slot: ReminderSlot, on: Bool) {
        guard !on || slot == .catechism || hasKeptSermon else { return }
        var next = settings
        next[keyPath: slot.keyPath] = on
        guard on, authorization == .notDetermined, !isFixture else { return update(next) }
        Task {
            _ = try? await center.requestAuthorization(options: [.alert])
            authorization = await center.notificationSettings().authorizationStatus
            update(isAllowed ? next : settings)
        }
    }

    func set(_ slot: ReminderSlot, time: ReminderTime) {
        var next = settings
        next[keyPath: slot.timeKeyPath] = time
        update(next)
    }

    /// "Remind me" on the ask: iOS's prompt, then weekday and Saturday on at the chosen times.
    func acceptAsk(weekday: ReminderTime, saturday: ReminderTime) {
        ask = nil
        Task {
            if authorization == .notDetermined, !isFixture {
                _ = try? await center.requestAuthorization(options: [.alert])
                authorization = await center.notificationSettings().authorizationStatus
            }
            guard isAllowed else { return refresh() }
            var next = settings
            next.weekday = weekday
            next.saturday = saturday
            update(next)
        }
    }

    /// "Not now": no iOS prompt, and the ask never comes back (Settings can turn reminders on).
    func declineAsk() { ask = nil }

    func refresh(in context: ModelContext? = nil, keptSermon: Bool = false) {
        if let context { self.context = context }
        #if DEBUG
        if isFixture { return planFixture() }
        #endif
        needsPlan = true
        needsPermissionOffer = needsPermissionOffer || keptSermon
        guard !planning else { return }
        planning = true
        Task {
            while needsPlan {
                needsPlan = false
                await replan()
            }
            planning = false
        }
    }

    private func loadSettings() {
        if let data = defaults.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(ReminderSettings.self, from: data) {
            settings = saved
        }
    }

    private func replan() async {
        let pending = await center.pendingNotificationRequests()
        if defaults.data(forKey: Self.settingsKey) != nil {
            loadSettings()
        } else {
            let legacy = pending.first { $0.identifier == ReminderSync.legacyID }?.trigger as? UNCalendarNotificationTrigger
            if let hour = legacy?.dateComponents.hour {
                settings.catechism = ReminderTime(hour: hour, minute: legacy?.dateComponents.minute ?? 0)
            }
            saveSettings()
        }

        authorization = await center.notificationSettings().authorizationStatus
        isReady = true
        let calendar = Calendar.current
        let journal = context.flatMap { try? LordsDayJournal(store: LordsDayStore(context: $0), calendar: calendar) }
        // The first-Sunday sample is not a kept sermon (TKL-1176).
        let entries = journal?.withoutSample.entries ?? []
        hasKeptSermon = !entries.isEmpty
        let children = context.map { LocalProgressStore(context: $0).todayChildren() } ?? []
        childNames = children.map(\.name)

        if needsPermissionOffer {
            needsPermissionOffer = false
            if !defaults.bool(forKey: Self.offeredKey), !defaults.bool(forKey: "SkipNotificationOffer"),
               hasKeptSermon, !isDenied, !settings.anySermonOn {
                defaults.set(true, forKey: Self.offeredKey)
                ask = ReminderAsk(cardCount: entries.first?.cards.count ?? 0)
            }
        }

        // A failed read should leave enabled sermon reminders intact.
        let unreadable = journal == nil && settings.anySermonOn
        let plan = ReminderPlanner.plan(settings: settings, now: Date(), calendar: calendar, entries: entries,
                                        catechismTitles: children.map(\.programShortTitle), authorized: isAllowed)
        status = ReminderStatusLine.make(settings: settings, plan: plan, entries: entries, now: Date(), calendar: calendar)
        let requests = plan.map { Self.request(for: $0, calendar: calendar) }
        let keeping: Set<PlannedReminder.Kind> = unreadable && isAllowed
            ? Set([settings.weekdayOn ? .weekday : nil, settings.saturdayOn ? .saturday : nil].compactMap { $0 }) : []
        center.removePendingNotificationRequests(withIdentifiers:
            ReminderSync.obsolete(pending: pending.map(\.identifier), planned: plan, keeping: keeping))
        var failures = 0
        for request in requests {
            do {
                try await center.add(request)
            } catch {
                failures += 1
                NSLog("Could not schedule reminder: %@", error.localizedDescription)
            }
        }
        failed = failures > 0
    }

    private func saveSettings() {
        #if DEBUG
        if isFixture { return }
        #endif
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
    }

    private var isFixture: Bool {
        #if DEBUG
        fixture != nil
        #else
        false
        #endif
    }

    /// Quiet, as the prototype asks: no sound, no badge.
    private static func request(for reminder: PlannedReminder, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.subtitle = reminder.attribution ?? ""
        content.body = reminder.body
        content.sound = nil
        content.interruptionLevel = .passive
        var payload: [String: Any] = ["reminderKind": reminder.kind.rawValue]
        payload["sermonID"] = reminder.sermonID?.uuidString
        payload["page"] = reminder.page
        content.userInfo = payload
        // Pin the resolved instant, including which occurrence of an hour was
        // selected on a fall-back day. Foreground and time changes re-plan it.
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = utc.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: reminder.date)
        components.calendar = utc
        components.timeZone = utc.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: ReminderSync.identifier(for: reminder), content: content, trigger: trigger)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let route = ReminderRoute(response.notification.request.content.userInfo)
        await MainActor.run { self.route = route }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    #if DEBUG
    func fire(_ reminder: PlannedReminder, calendar: Calendar) {
        route = ReminderRoute(Self.request(for: reminder, calendar: calendar).content.userInfo)
    }

    /// Screenshot hook: `-ReminderFixture full|first|off|denied|nonotes|loading|error` shows
    /// Settings and Reminders in that state from the prototype's sample week
    /// (TKL-1074), never touching saved settings or pending requests.
    /// `-ReminderAsk YES` opens the permission ask.
    private var fixture: String? { UserDefaults.standard.string(forKey: "ReminderFixture") }

    private func applyFixture() {
        if UserDefaults.standard.bool(forKey: "ReminderAsk") { ask = ReminderAsk(cardCount: 7) }
        guard let fixture else { return }
        let on = ReminderSettings(weekday: ReminderSettings.defaultWeekday, saturday: ReminderSettings.defaultSaturday,
                                  catechism: ReminderSettings.defaultCatechism)
        settings = ["off", "first", "denied"].contains(fixture) ? ReminderSettings() : on
        authorization = fixture == "denied" ? .denied : fixture == "first" ? .notDetermined : .authorized
        failed = fixture == "error"
        childNames = ["Samuel", "Thomas"]
        isReady = true
        planFixture()
    }

    private func planFixture() {
        let calendar = Calendar.current
        let sunday = lastSunday(onOrBefore: Date(), calendar: calendar)
        let fixture = fixture ?? "full"
        hasKeptSermon = fixture != "first"
        // The real Rev 2:8-11 note as this week, or as last week for a week with no notes.
        let kept = fixture == "nonotes" ? calendar.date(byAdding: .day, value: -7, to: sunday)! : sunday
        let entries = hasKeptSermon ? [SampleSermonWeek.journalEntry(serviceDate: kept, calendar: calendar)] : []
        let plan = ReminderPlanner.plan(settings: settings, now: Date(), calendar: calendar, entries: entries,
                                        authorized: isAllowed)
        status = ReminderStatusLine.make(settings: settings, plan: plan, entries: entries, now: Date(), calendar: calendar)
        planning = fixture == "loading"
    }
    #endif
}
