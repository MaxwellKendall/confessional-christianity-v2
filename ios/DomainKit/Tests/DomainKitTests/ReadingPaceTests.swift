import Testing
@testable import DomainKit

@Suite("ReadingPace: the import screen moves while a page is read")
struct ReadingPaceTests {
    @Test("the bar starts at the pages already done and creeps toward the pages in flight without reaching them")
    func progressEasesTowardThePagesInFlight() {
        #expect(ReadingPace.progress(done: 0, inFlight: 2, total: 4, elapsed: 0) == 0)
        let early = ReadingPace.progress(done: 0, inFlight: 2, total: 4, elapsed: 3)
        let later = ReadingPace.progress(done: 0, inFlight: 2, total: 4, elapsed: 20)
        let veryLate = ReadingPace.progress(done: 0, inFlight: 2, total: 4, elapsed: 600)
        #expect(early > 0.03)
        #expect(later > early)
        #expect(veryLate > later)
        // never claims a page in flight is finished
        #expect(veryLate < 0.5)
        #expect(ReadingPace.progress(done: 2, inFlight: 2, total: 4, elapsed: 0) == 0.5)
        #expect(ReadingPace.progress(done: 4, inFlight: 0, total: 4, elapsed: 30) == 1)
        #expect(ReadingPace.progress(done: 0, inFlight: 0, total: 0, elapsed: 5) == 0)
    }

    @Test("the line names a step at once, moves on every few seconds, and rests on the last")
    func stepLines() {
        #expect(ReadingPace.step(elapsed: 0) == ReadingPace.steps[0])
        #expect(ReadingPace.step(elapsed: ReadingPace.secondsPerStep + 0.1) == ReadingPace.steps[1])
        #expect(ReadingPace.step(elapsed: 10_000) == ReadingPace.steps.last)
        #expect(ReadingPace.steps.count >= 3)
    }
}
