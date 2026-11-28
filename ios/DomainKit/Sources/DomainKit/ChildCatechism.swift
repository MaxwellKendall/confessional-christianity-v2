// Which catechism each child learns (TKL-1117). A child is on one catechism
// at a time (`LocalChild.activeCatechismId`, synced), chosen when they are
// added (the Shorter Catechism by default) and changeable from Edit. Every
// catechism keeps its own `ChildCatechismTrack`, so switching away and back
// resumes where the child was.
import Foundation
import SwiftData

public enum ChildCatechism {
    /// What Add a child and Edit offer: every program, the Shorter Catechism first.
    public static var choices: [ProgramDefinition] { PROGRAMS }

    public static var defaultChoice: ProgramDefinition { PROGRAMS[0] }

    /// Add a child's subtitle, following the chosen catechism and question.
    public static func addSubtitle(_ program: ProgramDefinition, startingQuestion: Int) -> String {
        "Starts at Q. \(clampedStart(startingQuestion, in: program)) of the \(program.shortTitle). Only a first name, kept on this iPhone."
    }

    public static func clampedStart(_ question: Int, in program: ProgramDefinition) -> Int {
        min(max(question, 1), program.totalQuestions)
    }

    /// The Library document a program walks ("Jump to a question" opens it).
    public static func libraryDocument(for program: ProgramDefinition) -> LibraryDocument? {
        LIBRARY_DOCUMENTS.first { $0.documentId.uppercased() == program.contentId.rawValue.uppercased() }
    }

    public struct Seed: Equatable, Sendable {
        public let name: String
        public let question: Int
        public let program: ProgramDefinition
    }

    /// The `-SeedChildren "Samuel:9:WSC,Thomas:4:CfYC"` screenshot spec: a
    /// name, an optional question (default 1) and an optional catechism id
    /// (default the Shorter Catechism), case-insensitive.
    public static func parseSeed(_ spec: String) -> [Seed] {
        spec.split(separator: ",").compactMap { part in
            let bits = part.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = bits.first, !name.isEmpty else { return nil }
            let question = bits.count > 1 ? Int(bits[1]) ?? 1 : 1
            let program = bits.count > 2 ? programForContentId(bits[2]) ?? defaultChoice : defaultChoice
            return Seed(name: name, question: clampedStart(question, in: program), program: program)
        }
    }
}

extension LocalProgressStore {
    /// Adds a child already on `catechismId` at `startingQuestion`.
    @discardableResult
    public func addChild(
        name: String, age: Int? = nil, catechismId: String, startingQuestion: Int, now: Date = Date()
    ) throws -> LocalChild {
        let child = try addChild(name: name, age: age, now: now)
        startTrack(childId: child.id, catechismId: catechismId, startingQuestion: startingQuestion, now: now)
        return child
    }

    /// Puts the child on another catechism, resuming its track if they have
    /// one (else Q. 1). The other catechism's track is kept as it was.
    @discardableResult
    public func switchCatechism(childId: UUID, catechismId: String, now: Date = Date()) -> ChildCatechismTrack? {
        resumeOrStartTrack(childId: childId, catechismId: catechismId, now: now)
    }
}

extension ChildCatechism {
    /// Whether the catechism's questions come with proof texts (the Catechism
    /// for Young Children's don't).
    public static func hasProofTexts(_ program: ProgramDefinition) -> Bool {
        listQuestions(program).contains { getQuestion(program, $0.number)?.proofTexts.isEmpty == false }
    }

    /// A choice row's detail: "145 questions · ages 4–8".
    public static func choiceDetail(_ program: ProgramDefinition) -> String {
        let ages = getCatechismById(program.contentId.rawValue)?.ageRange
            .replacingOccurrences(of: "-", with: "\u{2013}")
        return ["\(program.totalQuestions) questions", ages.map { "ages \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }
}

extension LocalProgressStore {
    /// Where the child is in a catechism they have started ("Q. 12"), or nil.
    public func place(childId: UUID, catechismId: String) -> String? {
        let predicate = #Predicate<ChildCatechismTrack> { $0.childId == childId && $0.catechismId == catechismId }
        guard let track = try? context.fetch(FetchDescriptor(predicate: predicate)).first else { return nil }
        let total = programForContentId(catechismId)?.totalQuestions ?? track.currentQuestion
        return track.currentQuestion > total ? "Finished" : "Q. \(max(track.currentQuestion, 1))"
    }
}
