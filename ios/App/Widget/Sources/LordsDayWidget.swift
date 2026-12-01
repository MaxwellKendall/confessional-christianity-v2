// "This Lord's Day" (TKL-1158 skeleton; design TKL-1157, matched in TKL-1159): the
// newest kept sermon's cards, one at a time through the week, read from the shared
// App Group store with DomainKit's LordsDayWidgetTimeline. A tap opens the reel on
// the card shown (or the review, or the camera). No buttons inside, by design.
import WidgetKit
import SwiftUI
import SwiftData
import DomainKit

struct LordsDayEntry: TimelineEntry {
    let date: Date
    let model: LordsDayWidgetEntry

    /// The text on the card: a key point's or quote's words, a verse's bundled text else its reference.
    var cardText: String? {
        guard let card = model.card else { return nil }
        if card.kind == .verse {
            return card.verseOsis.flatMap(bundledEsvText(for:)) ?? card.reference
        }
        return card.body
    }

    /// The quiet line under the card: who said it, or the verse's reference.
    var cardLine: String? {
        guard let card = model.card else { return nil }
        if card.kind == .verse { return card.reference }
        return card.attributionLine
    }

    var emptyHeadline: String {
        model.reviewNoteId == nil ? "Photograph this Sunday’s notes" : "Your notes are ready to review"
    }

    static let placeholder = LordsDayEntry(date: Date(), model: .empty(date: Date(), reviewNoteId: nil))
}

struct LordsDayProvider: TimelineProvider {
    func placeholder(in context: Context) -> LordsDayEntry { .placeholder }

    // WidgetKit calls these on the main thread (see CatechismProvider).
    func getSnapshot(in context: Context, completion: @escaping (LordsDayEntry) -> Void) {
        completion(MainActor.assumeIsolated { Self.loadTimeline(now: Date()).entries.first } ?? .placeholder)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LordsDayEntry>) -> Void) {
        let (entries, reload) = MainActor.assumeIsolated { () -> ([LordsDayEntry], Date?) in
            let timeline = Self.loadTimeline(now: Date())
            return (timeline.entries, timeline.reloadAfter)
        }
        // The app reloads this widget whenever notes or cards change; otherwise the week's end.
        completion(Timeline(entries: entries, policy: reload.map { .after($0) } ?? .never))
    }

    @MainActor
    private static func loadTimeline(now: Date) -> (entries: [LordsDayEntry], reloadAfter: Date?) {
        let store = LordsDayStore(context: ModelContext(makeSharedModelContainer()))
        let pending = UserDefaults(suiteName: sharedAppGroupID)?
            .string(forKey: LordsDayWidgetTimeline.pendingReviewKey)
            .flatMap(UUID.init(uuidString:))
        let timeline = (try? LordsDayWidgetTimeline(store: store, pendingReview: pending, now: now))
            ?? LordsDayWidgetTimeline(sermons: [], pendingReview: pending, now: now)
        return (timeline.entries.map { LordsDayEntry(date: $0.date, model: $0) }, timeline.reloadAfter)
    }
}

struct LordsDayWidget: Widget {
    let kind = "LordsDayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LordsDayProvider()) { entry in
            LordsDayWidgetView(entry: entry)
        }
        .configurationDisplayName("This Lord’s Day")
        .description("A card from Sunday’s sermon, a new one through the week.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct LordsDayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LordsDayEntry

    var body: some View {
        content
            .widgetURL(entry.model.link.url)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            Text((entry.model.isSample ? "Sample · " : "") + (entry.cardText ?? entry.emptyHeadline))
                .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text((entry.model.isSample ? "SAMPLE · " : "") + (entry.model.sermonTitle ?? "This Lord’s Day"))
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                    .lineLimit(1)
                Text(entry.cardText ?? entry.emptyHeadline)
                    .font(.caption)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
        default:
            system
                .padding(family == .systemSmall ? 14 : 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .containerBackground(Color.ccCard, for: .widget)
        }
    }

    @ViewBuilder private var system: some View {
        if entry.model.card == nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("This Lord’s Day").labelCaps(size: 8.5, tracking: 0.1)
                Spacer(minLength: 0)
                Text(entry.emptyHeadline)
                    .font(.ccDisplay(family == .systemSmall ? 14 : 16, semibold: true))
                    .foregroundStyle(.ccInk)
                    .lineLimit(3)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text([entry.model.dateCaps, family == .systemSmall ? nil : entry.model.sermonTitle?.uppercased()]
                            .compactMap { $0 }.joined(separator: " · "))
                        .labelCaps(size: 8.5, tracking: 0.1)
                        .lineLimit(1)
                    if entry.model.isSample { WidgetSampleTag() }
                }
                if family == .systemLarge, let meta = entry.model.sermonMeta {
                    Text(meta).font(.ccBody(11)).foregroundStyle(.ccInk3).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(entry.cardText ?? "")
                    .font(.ccBody(family == .systemSmall ? 13 : family == .systemMedium ? 14 : 18))
                    .foregroundStyle(.ccInk)
                    .lineLimit(family == .systemSmall ? 5 : family == .systemMedium ? 4 : 10)
                if family != .systemSmall, let line = entry.cardLine {
                    Text(line).labelCaps(size: 8, tracking: 0.06, color: .ccOchre).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("\(entry.model.cardIndex + 1) of \(entry.model.cardCount)")
                    .labelCaps(size: 8, tracking: 0.1)
            }
        }
    }
}

/// SAMPLE on the first-Sunday sample sermon (TKL-1167), as the app's SampleTag draws it.
private struct WidgetSampleTag: View {
    var body: some View {
        Text("SAMPLE").font(.system(size: 8, weight: .medium)).tracking(8 * 0.12).foregroundStyle(.ccInk3)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .overlay(Capsule().strokeBorder(Color.ccLine, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("Sample sermon")
    }
}
