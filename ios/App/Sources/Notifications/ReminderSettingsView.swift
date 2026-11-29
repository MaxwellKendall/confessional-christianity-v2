// Settings → Reminders (TKL-1074, approved design TKL-1073): one screen for the
// weekday card, Saturday preparation and catechism practice. A panel at the
// top says what comes next in words (never a count of days missed); when iOS
// holds notifications off it says so and opens iOS Settings. Switches answer
// at once from the saved choices; only the panel waits on a re-plan.
import DomainKit
import SwiftUI

struct ReminderSettingsView: View {
    @Environment(\.openURL) private var openURL
    private let scheduler = ReminderScheduler.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                panel.padding(.top, ChapelSpace.s)
                section("The Lord's Day")
                list {
                    row(.weekday, title: "Today's card from Sunday",
                        detail: "Monday to Friday, that day's card from your notes. One weekday in a later week brings back a line from an earlier Sunday instead.")
                    ChapelRowDivider()
                    row(.saturday, title: "Preparing for the Lord's Day", detail: "Saturday, to get ready for tomorrow")
                }
                if !scheduler.hasKeptSermon, !scheduler.isDenied {
                    foot("These start after you keep your first Sunday's notes.")
                        .accessibilityIdentifier("reminders.firstSunday")
                }
                section("Catechism")
                list {
                    row(.catechism, title: "Catechism practice", detail: catechismDetail)
                }
                foot("One quiet notification for each, with no sound and no badge. Nothing counts the days you miss. Turning a reminder off keeps every note and card. Reminders are set on this iPhone and work offline.")
            }
            .padding(.horizontal, ChapelSpace.gutter)
            .padding(.bottom, 36)
        }
        .background(Color.ccSurface)
        .navigationTitle("Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { scheduler.refresh() }
    }

    private var catechismDetail: String {
        let names = scheduler.childNames
        guard !names.isEmpty else { return "Every day" }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        return "Every day, for \(list)"
    }

    // MARK: the panel

    @ViewBuilder private var panel: some View {
        if scheduler.isDenied {
            note(systemImage: "bell.slash", danger: true,
                 lead: "Notifications are off for Confessional Christianity in iOS Settings,",
                 rest: "so no reminder can arrive. Your notes and cards are untouched.",
                 action: ("Open iOS Settings", {
                     if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                 }))
                .accessibilityIdentifier("reminders.denied")
        } else if scheduler.failed {
            note(systemImage: "exclamationmark.triangle", danger: true,
                 lead: "Couldn't set your reminders.",
                 rest: "Your choices are saved; we'll try again next time you open the app.",
                 action: ("Try again now", { scheduler.refresh() }))
                .accessibilityIdentifier("reminders.error")
        } else if scheduler.planning || !scheduler.isReady {
            VStack(alignment: .leading, spacing: ChapelSpace.s) {
                shimmer(0.7)
                shimmer(0.45)
            }
            .padding(ChapelSpace.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chapelCard(fill: .ccPaper)
            .accessibilityLabel("Setting your reminders")
        } else if let status = scheduler.status {
            note(systemImage: "bell", danger: false, lead: status.lead, rest: status.rest, action: nil)
                .accessibilityIdentifier("reminders.status")
        }
    }

    private func note(systemImage: String, danger: Bool, lead: String, rest: String,
                      action: (String, () -> Void)?) -> some View {
        HStack(alignment: .top, spacing: ChapelSpace.m) {
            Image(systemName: systemImage)
                .font(.system(size: 17))
                .foregroundStyle(danger ? Color.ccDanger : Color.ccChapel)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: ChapelSpace.s) {
                (Text(lead).fontWeight(.semibold) + Text(" ") + Text(rest))
                    .font(.ccUI(14))
                    .foregroundStyle(Color.ccInk)
                    .fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(action.0, action: action.1)
                        .font(.ccUI(14, weight: .semibold))
                        .foregroundStyle(danger ? Color.ccDanger : Color.ccChapel)
                        .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(ChapelSpace.l)
        .background(danger ? Color.ccDangerFill : Color.ccPaper,
                    in: RoundedRectangle(cornerRadius: ChapelRadius.card, style: .circular))
        .overlay(RoundedRectangle(cornerRadius: ChapelRadius.card, style: .circular)
            .strokeBorder(danger ? Color.ccDanger.opacity(0.35) : Color.ccLine, lineWidth: 1))
    }

    private func shimmer(_ width: CGFloat) -> some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 4).fill(Color.ccFill).frame(width: geo.size.width * width)
        }
        .frame(height: 12)
    }

    // MARK: rows

    private func row(_ slot: ReminderSlot, title: String, detail: String) -> some View {
        let denied = scheduler.isDenied
        let awaitingFirstSermon = slot != .catechism && (!scheduler.isReady || !scheduler.hasKeptSermon)
        let on = scheduler.settings[keyPath: slot.keyPath] && !denied
        return VStack(spacing: 0) {
            Toggle(isOn: Binding(get: { on }, set: { scheduler.set(slot, on: $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ccUI()).foregroundStyle(Color.ccInk)
                    Text(detail).font(.ccUI(13)).foregroundStyle(Color.ccInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(.ccChapel)
            .disabled(denied || awaitingFirstSermon)
            .opacity(denied || awaitingFirstSermon ? 0.5 : 1)
            .padding(.horizontal, ChapelSpace.l)
            .padding(.vertical, 14)
            if on {
                ChapelRowDivider().padding(.leading, ChapelSpace.l)
                timeRow(slot)
            }
        }
    }

    private func timeRow(_ slot: ReminderSlot) -> some View {
        let time = scheduler.settings[keyPath: slot.timeKeyPath]
        return DatePicker(selection: Binding(
            get: { Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute)) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                if let hour = parts.hour, let minute = parts.minute {
                    scheduler.set(slot, time: ReminderTime(hour: hour, minute: minute))
                }
            }
        ), displayedComponents: .hourAndMinute) {
            Text("Time").font(.ccUI(14)).foregroundStyle(Color.ccInk2)
        }
        .tint(.ccChapel)
        .padding(.leading, ChapelSpace.l + ChapelSpace.m)
        .padding(.trailing, ChapelSpace.l)
        .padding(.vertical, 8)
    }

    // MARK: pieces

    private func section(_ title: String) -> some View {
        Text(title)
            .chapelCaps()
            .padding(.top, ChapelSpace.xl)
            .padding(.bottom, ChapelSpace.s)
            .accessibilityAddTraits(.isHeader)
    }

    private func list<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }.chapelCard(fill: .ccPaper)
    }

    private func foot(_ text: String) -> some View {
        Text(text)
            .font(.ccUI(13))
            .foregroundStyle(Color.ccInk3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, ChapelSpace.s)
            .padding(.horizontal, ChapelSpace.xs)
    }
}

/// The ask after the first kept sermon week (TKL-1073), before iOS's own
/// prompt. "Remind me" shows the prompt and turns on the weekday and Saturday
/// reminders at the times shown; "Not now" closes it and never asks again.
struct ReminderAskSheet: View {
    let ask: ReminderAsk
    @State private var weekday = ReminderSettings.defaultWeekday
    @State private var saturday = ReminderSettings.defaultSaturday
    private let scheduler = ReminderScheduler.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Kept · \(ask.cardCount) \(ask.cardCount == 1 ? "card" : "cards")")
                .chapelCaps(color: .ccGilt)
            Text("Bring Sunday back to mind")
                .font(.ccDisplay(23, semibold: true))
                .foregroundStyle(Color.ccInk)
                .padding(.top, 6).padding(.bottom, 10)
            Text("Each weekday, that day's card from your notes. On Saturday, a word to prepare for the Lord's Day. Now and then, a line you wrote on an earlier Sunday.")
                .chapelReading(size: 16)
                .foregroundStyle(Color.ccInk)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: ChapelSpace.s) {
                chip("Weekdays", $weekday)
                chip("Saturday", $saturday)
            }
            .padding(.top, ChapelSpace.l)
            Text("Tap a time to change it. No sound, no badge, no streaks. Change it any time in Settings.")
                .font(.ccUI(13)).foregroundStyle(Color.ccInk3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6).padding(.bottom, ChapelSpace.l)
            Button("Remind me") { scheduler.acceptAsk(weekday: weekday, saturday: saturday) }
                .buttonStyle(ChapelPrimaryButtonStyle())
                .accessibilityIdentifier("reminders.ask.remind")
            Button { scheduler.declineAsk() } label: {
                Text("Not now")
                    .font(.ccUI(15, weight: .semibold))
                    .foregroundStyle(Color.ccInk2)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
                .buttonStyle(.plain)
                .padding(.top, ChapelSpace.xs)
                .accessibilityIdentifier("reminders.ask.notNow")
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.top, ChapelSpace.xl)
        .padding(.bottom, ChapelSpace.l)
        .presentationDetents([.height(480)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(ChapelRadius.sheet)
        .presentationBackground(.ccSurface)
    }

    private func chip(_ label: String, _ time: Binding<ReminderTime>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.ccUI(12)).foregroundStyle(Color.ccInk3)
            DatePicker(label, selection: Binding(
                get: { Calendar.current.date(from: DateComponents(hour: time.wrappedValue.hour, minute: time.wrappedValue.minute)) ?? Date() },
                set: { date in
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                    time.wrappedValue = ReminderTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
                }
            ), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .tint(.ccChapel)
        }
        .padding(.horizontal, ChapelSpace.m)
        .padding(.vertical, ChapelSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chapelCard(fill: .ccPaper)
    }
}
