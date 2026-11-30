import Foundation

/// Renders `count` outputs side by side, but lets output N finish only after every earlier one has.
///
/// Sharing a whole sermon hands the share sheet one lazily rendered PNG per card. The sheet asks for
/// them all at once and receiving apps (Photos, Messages) keep them in the order they arrive, so a
/// verse card still fetching its text let later cards overtake it and the images came out shuffled.
/// Each position renders once, however often it is asked for. `spacing` holds each output back that long
/// after the one before it, so outputs finishing together still reach the receiver one after another.
public actor InOrderRenderer<Output: Sendable> {
    private let render: @Sendable (Int) async -> Output
    private let spacing: Duration
    private var tasks: [Int: Task<Output, Never>] = [:]
    public let count: Int

    public init(count: Int, spacing: Duration = .zero, render: @escaping @Sendable (Int) async -> Output) {
        self.count = count
        self.spacing = spacing
        self.render = render
    }

    public func output(at index: Int) async -> Output {
        precondition(index >= 0 && index < count, "position \(index) out of 0..<\(count)")
        // Start every earlier position too, so they render in parallel with this one.
        return await task(at: index).value
    }

    private func task(at index: Int) -> Task<Output, Never> {
        if let existing = tasks[index] { return existing }
        // Built from the first missing position up, so no recursion however long the sermon.
        var previous: Task<Output, Never>? = nil
        for position in 0...index {
            if let existing = tasks[position] { previous = existing; continue }
            let render = self.render, spacing = self.spacing, before = previous
            let task = Task<Output, Never> {
                let output = await render(position)
                if let before {
                    _ = await before.value
                    if spacing > .zero { try? await Task.sleep(for: spacing) }
                }
                return output
            }
            tasks[position] = task
            previous = task
        }
        return previous!
    }
}
