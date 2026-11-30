import Foundation
import Testing
@testable import DomainKit

/// Sharing a whole sermon hands the share sheet one lazily rendered PNG per card. The sheet asks for them
/// all at once, and receiving apps keep them in the order they arrive, so a verse card waiting on its
/// text must not let a later card finish first.
@Suite struct InOrderRendererTests {
    actor Log {
        var finished: [Int] = []
        func append(_ i: Int) { finished.append(i) }
    }

    @Test func outputsFinishInPositionOrderWhateverEachTakes() async {
        // The first cards are the slowest, as a verse card fetching its text would be.
        let delays: [UInt64] = [80, 60, 0, 40, 0, 20]
        let renderer = InOrderRenderer(count: delays.count, spacing: .milliseconds(25)) { index -> Int in
            try? await Task.sleep(nanoseconds: delays[index] * 1_000_000)
            return index * 10
        }
        let log = Log()
        await withTaskGroup(of: Void.self) { group in
            // The share sheet may ask in any order.
            for index in delays.indices.reversed() {
                group.addTask {
                    let output = await renderer.output(at: index)
                    #expect(output == index * 10)
                    await log.append(index)
                }
            }
        }
        #expect(await log.finished == Array(delays.indices))
    }

    @Test func eachPositionRendersOnceAndInParallel() async {
        actor Counter {
            var calls: [Int] = []
            var inFlight = 0, mostInFlight = 0
            func start(_ i: Int) { calls.append(i); inFlight += 1; mostInFlight = max(mostInFlight, inFlight) }
            func end() { inFlight -= 1 }
        }
        let counter = Counter()
        let renderer = InOrderRenderer(count: 4) { index -> Int in
            await counter.start(index)
            try? await Task.sleep(nanoseconds: 200_000_000)
            await counter.end()
            return index
        }
        // Asking for the last waits for every earlier one, but they render side by side.
        #expect(await renderer.output(at: 3) == 3)
        #expect(await counter.mostInFlight > 1)
        for index in 0..<4 { #expect(await renderer.output(at: index) == index) }
        #expect(await counter.calls.sorted() == [0, 1, 2, 3])
    }
}
