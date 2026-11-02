import Foundation

/// The Cool-Down session's two measured halves and the index that combines them.
///
/// ## What each half is, and why it comes from where it does
///
/// **Heart rate, live.** The session watches the heart rate fall as the body lets go: the rate it
/// started at, the lowest it settled to, how far that is from the start, and how long it took to get
/// there. This is the one dense stream the link carries — about one value a second — so all four
/// numbers are measurements rather than estimates.
///
/// **lnRMSSD, from the night.** The protocol's HRV half is not a live quantity and this type does not
/// pretend otherwise. The app measures RMSSD once a night from the last deep-sleep run, and the natural
/// log of it is the number a day-to-day comparison should use: RMSSD is bounded below by zero and
/// right-skewed, so its logs are roughly normal and a mean over them is not dragged by one high night.
/// The index compares last night's lnRMSSD against the mean of the recent nights that have one, which
/// is the personal-baseline rule the recovery model uses and the one the protocol describes.
///
/// **No LF/HF and no live RMSSD**, for the reason `ResonanceCoherenceMath` records: both are spectra of
/// the R-R series, and the live link carries one interval in most notifications.
///
/// ## The index
///
/// Three shares, each in `0...1`, weighted and scaled to `0...100`:
///
/// - **depth** — the fall from the session's opening rate to its settled low, saturating at
///   `maximumDropBpm`;
/// - **speed** — how early in the session that low arrived, one for the first two-fifths of the time
///   and zero for arriving only at the end;
/// - **parasympathetic** — last night's lnRMSSD against its rolling mean, mapped from a z of −2…+2.
///
/// **A calibration rather than a published formula**, and it is the app's own: the protocol describes
/// what to observe and publishes no arithmetic for combining it. `docs/PATENTS.md` carries the same
/// distinction for every other model here.
public enum CoolDownMath {

    /// The drop that counts as a full depth score. Fifteen beats is a large but ordinary parasympathetic
    /// response to a quiet ten minutes, and making it the ceiling keeps a long session from outscoring a
    /// short one merely by lasting.
    public static let maximumDropBpm: Double = 15

    /// The window whose mean is the session's *starting* rate. A minute, because the first beats of a
    /// session are the least settled and a single high reading would make every drop look larger.
    public static let startWindowSeconds: TimeInterval = 60

    /// How close to the settled low a rate counts as *there*. Two beats: a beat of noise either way is
    /// what a wrist optical sensor gives at rest.
    public static let settledToleranceBpm: Double = 2

    /// The shortest trace an index can be computed from. The decay needs a start, a low and a settled
    /// stretch, which a few minutes cannot supply.
    public static let minimumSessionSeconds: TimeInterval = 300

    /// The nights whose lnRMSSD form the comparison baseline.
    public static let baselineNights = 14

    /// The fewest nights a baseline may be taken over — the recovery model's own floor, for its reason:
    /// two nights have a mean, and calling it a baseline is the judgement rather than the arithmetic.
    public static let minimumBaselineNights = 3

    /// The night's figures the session needs, so the view model can hand them over as one value.
    public struct Facts: Equatable, Sendable {
        public let latestLnRMSSD: Double?
        public let baselineMean: Double?
        public let baselineStdDev: Double?
        public let nightsCounted: Int

        public init(latestLnRMSSD: Double?, baselineMean: Double?, baselineStdDev: Double?, nightsCounted: Int) {
            self.latestLnRMSSD = latestLnRMSSD
            self.baselineMean = baselineMean
            self.baselineStdDev = baselineStdDev
            self.nightsCounted = nightsCounted
        }

        public static let none = Facts(
            latestLnRMSSD: nil, baselineMean: nil, baselineStdDev: nil, nightsCounted: 0)

        var baseline: (mean: Double, stdDev: Double)? {
            guard let baselineMean, let baselineStdDev else { return nil }
            return (baselineMean, baselineStdDev)
        }
    }

    // MARK: - The live half

    /// What a session's heart-rate trace says about the decay.
    public struct Decay: Equatable, Sendable {
        /// The mean of the first minute, in beats per minute.
        public let startRate: Double
        /// The mean of the settled stretch at the end — the session's lowest resting rate.
        public let lowRate: Double
        /// `startRate - lowRate`, never below zero.
        public var drop: Double { max(0, startRate - lowRate) }
        /// Seconds from the session's start until the trace first came within `settledToleranceBpm` of
        /// the low and stayed there.
        public let settledAt: TimeInterval
    }

    /// The decay a trace describes, or `nil` when it is too short or carries too little.
    ///
    /// **The settled low is the mean of the last minute, not the single lowest reading.** One beat of
    /// noise at a session's end would otherwise set a low nothing else agrees with, and the index would
    /// reward a sensor artefact.
    public static func decay(samples: [(time: TimeInterval, value: Double)]) -> Decay? {
        guard let last = samples.last?.time, last >= minimumSessionSeconds else { return nil }
        let start = samples.prefix { $0.time < startWindowSeconds }.map(\.value)
        let end = samples.filter { $0.time >= last - startWindowSeconds }.map(\.value)
        guard !start.isEmpty, !end.isEmpty else { return nil }
        let startRate = start.reduce(0, +) / Double(start.count)
        let lowRate = end.reduce(0, +) / Double(end.count)
        guard drop(start: startRate, low: lowRate) > 0 else {
            return Decay(startRate: startRate, lowRate: lowRate, settledAt: last)
        }
        // The first instant the rate is within tolerance of the settled low *and stays there* — the
        // trace is walked backwards from the end so a dip that recovers does not count as arriving.
        var settledAt = last
        for sample in samples.reversed() {
            guard abs(sample.value - lowRate) <= settledToleranceBpm else { break }
            settledAt = sample.time
        }
        return Decay(startRate: startRate, lowRate: lowRate, settledAt: settledAt)
    }

    private static func drop(start: Double, low: Double) -> Double { max(0, start - low) }

    /// The depth share, `0...1`, saturating at `maximumDropBpm`.
    public static func depthScore(drop: Double) -> Double {
        min(max(drop / maximumDropBpm, 0), 1)
    }

    /// The speed share, `0...1`: one when the low arrived in the first two-fifths of the session, falling
    /// linearly to zero when it arrived only at the end.
    public static func speedScore(settledAt: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        let fraction = settledAt / duration
        return min(max(1 - (fraction - 0.4) / 0.6, 0), 1)
    }

    // MARK: - The night's half

    /// lnRMSSD for a stored millisecond figure, or `nil` for an absent or non-positive one.
    public static func lnRMSSD(milliseconds: Double?) -> Double? {
        guard let milliseconds, milliseconds > 0 else { return nil }
        return log(milliseconds)
    }

    /// The mean and spread of a run of nightly lnRMSSD values, or `nil` below the floor.
    ///
    /// The spread is floored at a small fraction of the mean for `BaselineStatisticsMath`'s reason: a
    /// window whose nights happen to agree would otherwise make every later night an enormous z.
    public static func baseline(_ values: [Double]) -> (mean: Double, stdDev: Double)? {
        guard values.count >= minimumBaselineNights else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
        let floor = abs(mean) * 0.02
        return (mean, max(sqrt(variance), floor))
    }

    /// The parasympathetic share, `0...1`: last night's lnRMSSD against its baseline, a z of −2…+2
    /// mapped onto the whole range and clamped there.
    public static func parasympatheticScore(
        lnRMSSD: Double?, baseline: (mean: Double, stdDev: Double)?
    ) -> Double? {
        guard let lnRMSSD, let baseline, baseline.stdDev > 0 else { return nil }
        let z = (lnRMSSD - baseline.mean) / baseline.stdDev
        return min(max((z + 2) / 4, 0), 1)
    }

    // MARK: - The index

    /// The session's Receptive Index, `0...100`, or `nil` when either half is missing.
    ///
    /// **Both halves are required, and the absence is the answer otherwise.** An index built from the
    /// decay alone would silently become a different metric on a night with no stored HRV, and one
    /// built from the night alone would say nothing about the session that just ran.
    public static func index(
        decay: Decay?, duration: TimeInterval, parasympathetic: Double?
    ) -> Int? {
        guard let decay, let parasympathetic, duration > 0 else { return nil }
        let depth = depthScore(drop: decay.drop)
        let speed = speedScore(settledAt: decay.settledAt, duration: duration)
        let raw = 0.4 * depth + 0.3 * speed + 0.3 * parasympathetic
        return Int((raw * 100).rounded())
    }
}
