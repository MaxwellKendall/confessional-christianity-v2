// The catechism widget: one child's current question (TKL-1158 names the child and lets
// Edit Widget pick them; TKL-1159 matches the approved TKL-1157 design and adds the Lock
// Screen). Read straight from the shared App Group SwiftData store (see DomainKit's
// makeSharedModelContainer) and DomainKit's bundled question text, so it renders with no
// network and no dependency on the app being foregrounded. Faces: WidgetFaceViews.swift.
import WidgetKit
import SwiftUI
import SwiftData
import DomainKit

struct CatechismEntry: TimelineEntry {
    let date: Date
    /// The child's question; nil with no children yet.
    let face: CatechismWidgetFace?
    /// Where a tap goes: that child's card, else Add a child.
    let link: WidgetLink

    /// WidgetKit's `placeholder(in:)` must return at once with no store access: WSC Q. 1.
    static let placeholder = CatechismEntry(
        date: Date(),
        face: CatechismWidgetFace(childName: "Samuel", program: PROGRAMS[0], questionNumber: 1),
        link: .addChild
    )
}

// An AppIntent configuration (TKL-1158) picks the child; with none picked it
// shows the active child.
struct CatechismProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CatechismEntry {
        .placeholder
    }

    func snapshot(for configuration: SelectChildIntent, in context: Context) async -> CatechismEntry {
        let picked = configuration.child?.id
        return await MainActor.run { Self.loadEntry(picked: picked) }
    }

    func timeline(for configuration: SelectChildIntent, in context: Context) async -> Timeline<CatechismEntry> {
        let picked = configuration.child?.id
        let entry = await MainActor.run { Self.loadEntry(picked: picked) }
        // Progress only changes from inside a session, which isn't running while this widget
        // is visible, so an hourly refresh is plenty to catch up after the next session.
        let nextRefresh = Date().addingTimeInterval(60 * 60)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    @MainActor
    private static func loadEntry(picked: UUID?) -> CatechismEntry {
        let context = ModelContext(makeSharedModelContainer())
        let store = LocalProgressStore(context: context)
        guard let child = catechismWidgetChild(store.todayChildren(), picked: picked, activeChildId: store.activeChildId) else {
            return CatechismEntry(date: Date(), face: nil, link: .addChild)
        }
        let track = store.activeTrack(childId: child.id)
        let program = track.flatMap { t in PROGRAMS.first { $0.contentId.rawValue == t.catechismId } } ?? PROGRAMS[0]
        return CatechismEntry(
            date: Date(),
            face: CatechismWidgetFace(childName: child.name, program: program, questionNumber: track?.currentQuestion ?? 1),
            link: .catechismChild(childId: child.id)
        )
    }
}

struct CatechismWidget: Widget {
    let kind = "CatechismWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectChildIntent.self, provider: CatechismProvider()) { entry in
            CatechismWidgetView(entry: entry)
        }
        .configurationDisplayName("Continue Your Catechism")
        .description("See your current question and pick up where you left off — fully offline.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

struct CatechismWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: CatechismEntry

    var body: some View {
        let tinted = renderingMode != .fullColor
        CatechismFaceView(face: entry.face, size: WidgetFaceSize(family), tinted: tinted)
            .containerBackground(for: .widget) { tinted ? Color.clear : Color.ccSurface }
            .widgetURL(entry.link.url)
    }
}
