// TKL-1117: each child is on their own catechism (the Shorter Catechism by
// default, or the Catechism for Young Children, or any other program), chosen
// when they are added and changeable later without losing either track; the
// Catechism for Young Children is in the Library.
import Foundation
import Testing
import SwiftData
@testable import DomainKit

@Suite("Child catechism (TKL-1117)")
struct ChildCatechismTests {
    // MARK: Library

    @Test func libraryListsTheCatechismForYoungChildren() throws {
        let doc = try #require(getLibraryDocument("catechism-for-young-children"))
        #expect(doc.name == "Catechism for Young Children")
        #expect(doc.documentId == "CfYC")
        #expect(!doc.blurb.isEmpty)
        #expect(LIBRARY_DOCUMENTS.firstIndex(of: doc) == 1, "listed next to the Shorter Catechism")
        #expect(getOrderedLeafEntries(doc.slug).count == 145)
        let page = try #require(getEntryPage(doc.slug, entryId: "CfYC-12"))
        #expect(page.label == "Q. 12")
        #expect(page.documentTitle == "Catechism for Young Children")
        #expect(page.prevEntry?.entryId == "CfYC-11")
    }

    @Test func itsTableOfContentsStartsASession() throws {
        let program = try #require(programForContentId("CfYC"))
        #expect(program.slug == "catechism-for-young-children")
        #expect(questionNumber(program, entryId: "CfYC-12") == 12)
        #expect(programForContentId("WSC")?.slug == "catechizing-shorter-catechism")
        #expect(programForContentId("WCoF") == nil)
    }

    @Test func itsLinksGoToItsLibraryPages() {
        #expect(slugByDocumentId["CfYC"] == "catechism-for-young-children")
        #expect(generateDocumentLink("CFYC", itemNumber: 3) == "/library/catechism-for-young-children/3")
    }

    @Test func eachProgramFindsItsLibraryDocument() {
        for program in PROGRAMS {
            #expect(ChildCatechism.libraryDocument(for: program) != nil, "no Library document for \(program.slug)")
        }
        #expect(ChildCatechism.libraryDocument(for: getProgram("catechism-for-young-children")!)?.slug
                == "catechism-for-young-children")
    }

    // MARK: Add a child

    @Test func choicesAreEveryProgramWithTheShorterCatechismFirst() {
        #expect(ChildCatechism.choices.map(\.slug) == PROGRAMS.map(\.slug))
        #expect(ChildCatechism.defaultChoice.contentId == .wsc)
        #expect(ChildCatechism.choices.contains { $0.contentId == .cfyc })
    }

    @Test func footerFollowsTheChoice() {
        #expect(ChildCatechism.addSubtitle(PROGRAMS[0], startingQuestion: 1)
                == "Starts at Q. 1 of the Shorter Catechism. Only a first name, kept on this iPhone.")
        #expect(ChildCatechism.addSubtitle(getProgram("catechism-for-young-children")!, startingQuestion: 12)
                == "Starts at Q. 12 of the Catechism for Young Children. Only a first name, kept on this iPhone.")
    }

    @Test func choiceRowsSayHowLongAndForWhom() {
        #expect(ChildCatechism.choiceDetail(PROGRAMS[0]) == "107 questions · ages 8\u{2013}12")
        #expect(ChildCatechism.choiceDetail(getProgram("catechism-for-young-children")!) == "145 questions · ages 4\u{2013}8")
    }

    @Test func onlySomeCatechismsHaveProofTexts() {
        #expect(ChildCatechism.hasProofTexts(PROGRAMS[0]))
        #expect(!ChildCatechism.hasProofTexts(getProgram("catechism-for-young-children")!))
    }

    @Test func startingQuestionsSpanTheCatechism() {
        let cfyc = getProgram("catechism-for-young-children")!
        #expect(ChildCatechism.clampedStart(0, in: cfyc) == 1)
        #expect(ChildCatechism.clampedStart(200, in: cfyc) == 145)
        #expect(ChildCatechism.clampedStart(12, in: cfyc) == 12)
    }

    @Test func seedSpecTakesACatechism() {
        let seeds = ChildCatechism.parseSeed("Samuel:9:WSC,Thomas:4:CfYC,Ruth:2,Anna")
        #expect(seeds.map(\.name) == ["Samuel", "Thomas", "Ruth", "Anna"])
        #expect(seeds.map(\.question) == [9, 4, 2, 1])
        #expect(seeds.map(\.program.contentId) == [.wsc, .cfyc, .wsc, .wsc])
    }

    // MARK: The store

    @Test("a child added on the Catechism for Young Children shows it everywhere")
    @MainActor
    func addsAChildOnAChosenCatechism() throws {
        let container = try ModelContainer(
            for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)]
        )
        let store = LocalProgressStore(context: container.mainContext)
        try store.addChild(name: "Samuel", catechismId: "WSC", startingQuestion: 9)
        try store.addChild(name: "Thomas", catechismId: "CFYC", startingQuestion: 12)
        let children = store.todayChildren()
        #expect(children.map(\.programShortTitle) == ["Shorter Catechism", "Catechism for Young Children"])
        #expect(children.map(\.programTitle) == ["Westminster Shorter Catechism", "Catechism for Young Children"])
        #expect(children.map(\.questionNumber) == [9, 12])
        #expect(children.map(\.totalQuestions) == [107, 145])
        #expect(children[1].catechismId == "CFYC")
        #expect(children[1].programSlug == "catechism-for-young-children")
        #expect(children[1].question == "Does God know all things?")
    }

    @Test("switching catechisms keeps each track, and switching back resumes")
    @MainActor
    func switchingKeepsEachTrack() throws {
        let container = try ModelContainer(
            for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)]
        )
        let store = LocalProgressStore(context: container.mainContext)
        let child = try store.addChild(name: "Thomas", catechismId: "CFYC", startingQuestion: 4)
        store.advanceQuestion(childId: child.id, catechismId: "CFYC", totalQuestions: 145)
        #expect(store.todayChildren().first?.questionNumber == 5)

        store.switchCatechism(childId: child.id, catechismId: "WSC")
        #expect(store.todayChildren().first?.catechismId == "WSC")
        #expect(store.todayChildren().first?.questionNumber == 1)
        store.advanceQuestion(childId: child.id, catechismId: "WSC", totalQuestions: 107)

        store.switchCatechism(childId: child.id, catechismId: "CFYC")
        let back = try #require(store.todayChildren().first)
        #expect(back.catechismId == "CFYC")
        #expect(back.questionNumber == 5)
        #expect(back.learned == 4)
        #expect(store.place(childId: child.id, catechismId: "CFYC") == "Q. 5")
        #expect(store.place(childId: child.id, catechismId: "WSC") == "Q. 2")
        #expect(store.place(childId: child.id, catechismId: "HC") == nil)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ChildCatechismTrack>()) == 2)
        #expect(store.activeTrack(childId: child.id)?.milestones["4"] != nil)
    }

    @Test("switching queues the child's active catechism for sync")
    @MainActor
    func switchingSyncsTheActiveCatechism() throws {
        let container = try ModelContainer(
            for: progressSchema, configurations: [ModelConfiguration(schema: progressSchema, isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let store = LocalProgressStore(context: context, syncSubject: "sub-1")
        let child = try store.addChild(name: "Thomas", catechismId: "WSC", startingQuestion: 1)
        store.switchCatechism(childId: child.id, catechismId: "CFYC")
        let childRows = try context.fetch(FetchDescriptor<SyncOutboxEntry>())
            .filter { $0.table == SyncTable.children }
            .sorted { $0.sequence < $1.sequence }
        let last = try #require(childRows.last?.payload)
        let payload = try JSONDecoder().decode(ChildSyncPayload.self, from: last)
        #expect(payload.active_catechism_id == "CFYC")
        let assignments = try context.fetch(FetchDescriptor<SyncOutboxEntry>())
            .filter { $0.table == SyncTable.catechismAssignments }
            .compactMap { $0.payload.flatMap { try? JSONDecoder().decode(CatechismAssignmentSyncPayload.self, from: $0) } }
        #expect(Set(assignments.map(\.catechism_slug)) == ["catechizing-shorter-catechism", "catechism-for-young-children"])
    }

    // MARK: Reminders

    @Test func remindersNameTheCatechism() {
        #expect(ReminderPlanner.catechismBody([]) == "Continue today's catechism session.")
        #expect(ReminderPlanner.catechismBody(["Shorter Catechism", "Shorter Catechism"])
                == "Continue today's Shorter Catechism session.")
        #expect(ReminderPlanner.catechismBody(["Shorter Catechism", "Catechism for Young Children"])
                == "Continue today's Shorter Catechism and Catechism for Young Children sessions.")
        #expect(ReminderPlanner.catechismBody(["Shorter Catechism", "Catechism for Young Children", "Heidelberg Catechism"])
                == "Continue today's Shorter Catechism, Catechism for Young Children and Heidelberg Catechism sessions.")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 1))!
        let plan = ReminderPlanner.plan(
            settings: ReminderSettings(catechism: .init(hour: 17)), now: now, calendar: calendar, entries: [],
            days: 1, catechismTitles: ["Catechism for Young Children"]
        )
        #expect(plan.map(\.body) == ["Continue today's Catechism for Young Children session."])
    }
}
