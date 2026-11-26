import Foundation

/// The strap's **beat-interval check** — the fallback the Heart Screener card draws when no ECG
/// exists. It is not an ECG and must never be labelled one.
///
/// A single-lead ECG is a waveform of the heart's electrical activity; this is a summary of the
/// beat-to-beat intervals the strap's heart-rate record already carries. From those intervals it can
/// describe how variable and how irregular the rhythm was and whether any interval ran long enough to
/// be called a pause — but it cannot classify a rhythm, name an arrhythmia, or stand in for a
/// clinician's reading. The card says so.
///
/// **Runs are per notification and are never stitched.** A successive difference is only defined
/// between two beats that were actually adjacent; `BiometricSample.rrIntervalsMs` holds one BLE
/// notification's beats, and the gap between notifications is not a beat. `HeartRateVariabilityMath`
/// carries the whole argument; this type pools the same way.
public enum RhythmCheckMath {

    /// Fewest cleaned intervals a check may be built from.
    ///
    /// **A calibration.** Sixty beats is about a minute at a resting rate — the shortest strip on
    /// which an interval summary describes the heart rather than how many beats happened to arrive in
    /// one notification. `HeartRateVariabilityMath.minimumRMSSDDifferences` is the other gate.
    public static let minimumIntervals = 60

    /// What counts as a pause. Two seconds is the conventional screen threshold for a dropped beat;
    /// the interval filter's own upper bound (`maxValidRRMs`) is the same 2,000 ms, so a pause is
    /// counted from the raw intervals before that bound removes it.
    public static let pauseThresholdMs = 2_000.0

    public struct Result: Equatable, Sendable {
        /// Intervals inside the physiological bounds, before the neighbour rule removes any.
        public let boundedIntervalCount: Int
        /// Intervals that survived the neighbour rule — the basis of every figure below.
        public let intervalCount: Int
        public let meanHeartRate: Int
        public let meanIntervalMs: Double
        public let rmssdMs: Double
        public let pnn50Percentage: Double
        /// Share of bounded intervals the neighbour rule rejected. A regularity descriptor, not a
        /// diagnosis: the rule is a 20 % local-median check, not an ectopic-beat classifier.
        public let irregularPercentage: Double
        public let longestIntervalMs: Double
        public let shortestIntervalMs: Double
        /// Intervals longer than `pauseThresholdMs`, counted before the physiological bound.
        public let pauseCount: Int
    }

    /// Summarises the runs, or `nil` when they cannot support a check.
    ///
    /// `nil` is the honest answer below `minimumIntervals` or `minimumRMSSDDifferences`: a figure
    /// computed from a handful of beats is a statement about the notification rate, and `0 ms` would
    /// read as a perfectly metronomic heart.
    public static func check(runs: [[Double]]) -> Result? {
        let boundedRuns = runs.map { run in
            run.filter {
                $0 >= HeartRateVariabilityMath.minValidRRMs
                    && $0 <= HeartRateVariabilityMath.maxValidRRMs
            }
        }
        let boundedIntervalCount = boundedRuns.reduce(0) { $0 + $1.count }
        let pauseCount = runs.reduce(0) { total, run in
            total + run.filter { $0 > pauseThresholdMs }.count
        }

        let cleanedRuns = boundedRuns.map { HeartRateVariabilityMath.filterRRIntervals($0) }
        let cleaned = cleanedRuns.flatMap { $0 }
        guard cleaned.count >= minimumIntervals,
              HeartRateVariabilityMath.differenceCount(fromRuns: runs)
                >= HeartRateVariabilityMath.minimumRMSSDDifferences,
              let meanInterval = mean(cleaned),
              meanInterval > 0 else { return nil }

        // pNN50 is pooled within runs, for the same reason RMSSD is: a difference across a
        // notification seam is not a beat-to-beat difference.
        var differencesOverFifty = 0
        var differenceCount = 0
        for run in cleanedRuns where run.count >= 2 {
            for index in 1..<run.count {
                differenceCount += 1
                if abs(run[index] - run[index - 1]) > 50 { differencesOverFifty += 1 }
            }
        }

        let irregular = boundedIntervalCount > 0
            ? max(0, 1 - Double(cleaned.count) / Double(boundedIntervalCount)) * 100
            : 0

        return Result(
            boundedIntervalCount: boundedIntervalCount,
            intervalCount: cleaned.count,
            meanHeartRate: Int((60_000 / meanInterval).rounded()),
            meanIntervalMs: meanInterval,
            rmssdMs: HeartRateVariabilityMath.calculateRMSSD(fromRuns: runs),
            pnn50Percentage: differenceCount > 0
                ? Double(differencesOverFifty) / Double(differenceCount) * 100
                : 0,
            irregularPercentage: irregular,
            longestIntervalMs: cleaned.max() ?? 0,
            shortestIntervalMs: cleaned.min() ?? 0,
            pauseCount: pauseCount)
    }

    private static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}
