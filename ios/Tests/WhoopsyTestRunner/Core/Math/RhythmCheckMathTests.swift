import Foundation
import Whoopsy

// MARK: - The strap's beat-interval check

/// `RhythmCheckMath`'s arithmetic: the two gates, the pooled pNN50, the pause count and the
/// irregularity share. Pure, so nothing here needs a strap or a database.
enum RhythmCheckMathTests {
    static func run() async throws {
        // A steady run of 70 intervals at 900 ms — 67 bpm, zero variability.
        let steady = Array(repeating: 900.0, count: 70)
        guard let steadyResult = RhythmCheckMath.check(runs: [steady]) else {
            assertTest(false, "Seventy steady intervals produce a check")
            return
        }
        assertTest(
            steadyResult.intervalCount == 70,
            "Every bounded interval survives the neighbour rule (got \(steadyResult.intervalCount))")
        assertTest(
            steadyResult.meanHeartRate == 67,
            "900 ms is 67 bpm (got \(steadyResult.meanHeartRate))")
        assertTest(
            steadyResult.rmssdMs == 0 && steadyResult.pnn50Percentage == 0,
            "A metronomic run has no variability")
        assertTest(
            steadyResult.irregularPercentage == 0,
            "…and no interval falls outside the rule (got \(steadyResult.irregularPercentage))")
        assertTest(steadyResult.pauseCount == 0, "…and no interval is a pause")
        assertTest(
            steadyResult.longestIntervalMs == 900 && steadyResult.shortestIntervalMs == 900,
            "The interval range is the run's own")

        // Below the interval floor the check is absent, not a zeroed summary.
        assertTest(
            RhythmCheckMath.check(runs: [Array(repeating: 900.0, count: 59)]) == nil,
            "Fifty-nine intervals cannot support a check — an absence, not a regular result")

        // A 2.5 s interval is a pause even though the physiological bound then removes it from the
        // metrics: the count is taken from the raw run.
        var paused = Array(repeating: 900.0, count: 70)
        paused[30] = 2_500
        if let pausedResult = RhythmCheckMath.check(runs: [paused]) {
            assertTest(pausedResult.pauseCount == 1, "An interval over 2 s is counted as a pause")
            assertTest(
                pausedResult.longestIntervalMs == 900,
                "…and the pause is excluded from the cleaned interval range")
        } else {
            assertTest(false, "A run with one pause still produces a check")
        }

        // An interval that disagrees with its neighbours is dropped and counted as irregular.
        var irregular = Array(repeating: 900.0, count: 70)
        irregular[30] = 1_200
        if let irregularResult = RhythmCheckMath.check(runs: [irregular]) {
            assertTest(
                irregularResult.intervalCount == 69,
                "A 33 % neighbour disagreement is removed (got \(irregularResult.intervalCount))")
            assertTest(
                irregularResult.irregularPercentage > 0,
                "…and the rejected share is reported (got \(irregularResult.irregularPercentage))")
        } else {
            assertTest(false, "A run with one irregular beat still produces a check")
        }

        // Alternating beats produce a real RMSSD.
        let alternating = (0..<70).map { $0.isMultiple(of: 2) ? 900.0 : 1_000.0 }
        if let alternatingResult = RhythmCheckMath.check(runs: [alternating]) {
            assertTest(
                alternatingResult.rmssdMs > 90 && alternatingResult.rmssdMs < 110,
                "Alternating 900/1000 ms lands near a 100 ms RMSSD (got \(alternatingResult.rmssdMs))")
            assertTest(
                alternatingResult.pnn50Percentage > 0,
                "…and some successive differences exceed 50 ms")
        } else {
            assertTest(false, "An alternating run produces a check")
        }

        // **The seam is not a beat.** Two runs of 40 steady intervals, one at 900 and one at 1,100:
        // stitched, the single 200 ms seam difference would be one of 79 and pNN50 would be 1.27 %.
        // Pooled, there is no difference across the seam and pNN50 is zero.
        let firstRun = Array(repeating: 900.0, count: 40)
        let secondRun = Array(repeating: 1_100.0, count: 40)
        if let pooled = RhythmCheckMath.check(runs: [firstRun, secondRun]) {
            assertTest(
                pooled.pnn50Percentage == 0,
                "pNN50 is pooled within runs and never across a notification seam (got \(pooled.pnn50Percentage))")
            assertTest(
                pooled.intervalCount == 80,
                "…while both runs count toward the interval total (got \(pooled.intervalCount))")
        } else {
            assertTest(false, "Two steady runs produce a check")
        }
    }
}
