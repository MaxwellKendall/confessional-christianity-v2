// The catechism widget's configuration (TKL-1158): which child it shows. With
// none picked it follows the active child (DomainKit's catechismWidgetChild).
import AppIntents
import SwiftData
import DomainKit

struct ChildEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Child"
    static let defaultQuery = ChildQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ChildQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [ChildEntity] {
        await Self.all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ChildEntity] {
        await Self.all()
    }

    @MainActor
    private static func all() -> [ChildEntity] {
        LocalProgressStore(context: ModelContext(makeSharedModelContainer()))
            .todayChildren()
            .map { ChildEntity(id: $0.id, name: $0.name) }
    }
}

struct SelectChildIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a Child"
    static let description = IntentDescription("Show this child’s next question.")

    @Parameter(title: "Child")
    var child: ChildEntity?
}
