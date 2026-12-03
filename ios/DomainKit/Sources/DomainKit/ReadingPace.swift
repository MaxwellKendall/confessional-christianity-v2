import Foundation

/// While a page of notes is read the server is quiet until that page is done: the model thinks
/// at a low level, which keeps cards faithful at a third of the cost but sends no thought lines
/// (TKL-1227). So the import screens keep their own clock: the bar eases toward the pages in
/// flight without ever reaching them, and a line names what reading involves.
public enum ReadingPace {
    /// A typical page (eval 2026-12-03, low thinking: median 12.8 s, slow ones 20-35 s).
    public static let secondsPerPage: Double = 14
    /// How much of a page in flight the bar may claim before the page is done.
    static let maxShareOfInFlight: Double = 0.9

    /// `done` pages finished, `inFlight` being read now (in parallel), of `total`; `elapsed`
    /// seconds since the last page finished (or the read started).
    public static func progress(done: Int, inFlight: Int, total: Int, elapsed: Double) -> Double {
        guard total > 0 else { return 0 }
        let creep = maxShareOfInFlight * (1 - exp(-max(0, elapsed) / secondsPerPage))
        return min(1, (Double(done) + Double(inFlight) * creep) / Double(total))
    }

    public static let secondsPerStep: Double = 4
    public static let steps = [
        "Reading the handwriting",
        "Finding the main points",
        "Looking for lines worth keeping",
        "Checking the Bible references",
        "Writing your cards",
    ]

    /// The step line for a page that has been reading `elapsed` seconds.
    public static func step(elapsed: Double) -> String {
        steps[min(steps.count - 1, Int(max(0, elapsed) / secondsPerStep))]
    }
}
