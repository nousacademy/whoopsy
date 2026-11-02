import Foundation
import Whoopsy

// MARK: - 28. The cool-down session's decay and its index

/// §28's body: the two halves of the Receptive Index.
///
/// **The live half is synthetic and the night half is not**, which is the split the type itself is
/// built on: heart rate is dense enough to hand a rule a trace, and lnRMSSD is a stored nightly figure
/// whose only arithmetic here is a log and a mean.
enum CoolDownMathTests {
    static func run() async throws {
        /// Sixty seconds at `start`, then a linear fall to `low` over `landing` seconds, held to `end`.
        func trace(
            start: Double, low: Double, landing: TimeInterval, end: TimeInterval
        ) -> [(time: TimeInterval, value: Double)] {
            var samples: [(time: TimeInterval, value: Double)] = []
            var t = 0.0
            while t <= end {
                let value: Double
                if t < 60 { value = start }
                else if t < 60 + landing {
                    value = start - (start - low) * ((t - 60) / landing)
                } else { value = low }
                samples.append((t, value))
                t += 1
            }
            return samples
        }

        // A session that starts at 70, lands at 58 after four minutes and holds for the rest.
        let decay = CoolDownMath.decay(samples: trace(start: 70, low: 58, landing: 180, end: 600))
        assertTest(
            decay.map { abs($0.startRate - 70) < 0.5 && abs($0.lowRate - 58) < 0.5 } ?? false,
            "The decay reads its start from the first minute and its low from the last "
                + "(\(String(describing: decay)))")
        assertTest(
            decay.map { abs($0.drop - 12) < 0.5 } ?? false,
            "…and the drop is one minus the other (\(String(describing: decay?.drop)))")
        // The settled instant is where the trace comes within `settledToleranceBpm` of the low and
        // stays there — not where it first touches it, and not the end of the session.
        assertTest(
            decay.map { $0.settledAt >= 209 && $0.settledAt <= 211 } ?? false,
            "…while the settled instant is the first second inside the tolerance that never leaves "
                + "it, not the first dip (\(String(describing: decay?.settledAt)))")

        // The floor is a session length, not a sample count: a decay needs a start, a low and a hold.
        assertTest(
            CoolDownMath.decay(samples: trace(start: 70, low: 58, landing: 60, end: 240)) == nil,
            "A trace shorter than five minutes yields no decay rather than a confident one")

        // A trace that never falls is not a failure — it is a session with no drop, and the score for
        // that is zero rather than a refusal.
        let flat = CoolDownMath.decay(samples: trace(start: 62, low: 62, landing: 1, end: 600))
        assertTest(
            flat.map { $0.drop == 0 && CoolDownMath.depthScore(drop: $0.drop) == 0 } ?? false,
            "A flat trace reads a zero drop and a zero depth share")

        assertTest(
            CoolDownMath.depthScore(drop: 15) == 1
                && CoolDownMath.depthScore(drop: 30) == 1
                && CoolDownMath.depthScore(drop: 7.5) == 0.5,
            "Depth saturates at the named ceiling and is linear below it")

        assertTest(
            CoolDownMath.speedScore(settledAt: 0.4 * 600, duration: 600) == 1
                && CoolDownMath.speedScore(settledAt: 600, duration: 600) == 0
                && abs(CoolDownMath.speedScore(settledAt: 0.7 * 600, duration: 600) - 0.5) < 1e-9,
            "Speed is full marks at two-fifths of the session and falls linearly to nothing at the end")

        // ---- The night's half ----

        assertTest(
            abs((CoolDownMath.lnRMSSD(milliseconds: 60) ?? 0) - log(60)) < 1e-12,
            "lnRMSSD is the log of the stored millisecond figure")
        assertTest(
            CoolDownMath.lnRMSSD(milliseconds: 0) == nil
                && CoolDownMath.lnRMSSD(milliseconds: nil) == nil,
            "…and an absent or non-positive reading has no logarithm rather than a substituted one")

        assertTest(
            CoolDownMath.baseline([4.0, 4.1]) == nil,
            "Two nights have a mean and are not a baseline, so they are refused")
        let baseline = CoolDownMath.baseline([4.0, 4.1, 4.2, 4.3])
        assertTest(
            baseline.map { abs($0.mean - 4.15) < 1e-9 } ?? false,
            "…while four nights answer with their mean (\(String(describing: baseline?.mean)))")
        // A window whose nights agree would make every later night an enormous z without the floor.
        let tight = CoolDownMath.baseline([4.0, 4.0, 4.0])
        assertTest(
            tight.map { $0.stdDev > 0 } ?? false,
            "…and a window with no spread gets a floored one rather than a division by zero "
                + "(\(String(describing: tight?.stdDev)))")

        let mean: (mean: Double, stdDev: Double) = (4.0, 0.2)
        assertTest(
            abs((CoolDownMath.parasympatheticScore(lnRMSSD: 4.0, baseline: mean) ?? -1) - 0.5) < 1e-9,
            "A night at the baseline sits at the middle of the share")
        let high = CoolDownMath.parasympatheticScore(lnRMSSD: 4.4, baseline: mean) ?? -1
        let low = CoolDownMath.parasympatheticScore(lnRMSSD: 3.6, baseline: mean) ?? -1
        assertTest(
            abs(high - 1) < 1e-9 && abs(low) < 1e-9,
            "…a z of +2 fills it and −2 empties it, and nothing beyond those is allowed to overshoot")
        assertTest(
            CoolDownMath.parasympatheticScore(lnRMSSD: 4.0, baseline: nil) == nil,
            "…and no baseline is no share rather than a neutral one")

        // ---- The index ----

        let index = CoolDownMath.index(decay: decay, duration: 600, parasympathetic: 0.6)
        assertTest(
            index.map { $0 > 0 && $0 <= 100 } ?? false,
            "Both halves present produce an index in range (\(String(describing: index)))")
        assertTest(
            CoolDownMath.index(decay: decay, duration: 600, parasympathetic: nil) == nil
                && CoolDownMath.index(decay: nil, duration: 600, parasympathetic: 0.6) == nil,
            "…and either half missing produces none, because an index built from one half is a "
                + "different metric wearing the same name")
    }
}
