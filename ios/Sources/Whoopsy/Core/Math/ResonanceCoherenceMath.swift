import Foundation

/// How much of a heart-rate trace sits at the resonance frequency — the number the breathing pacer
/// shows while a session runs.
///
/// ## What it measures, and what it deliberately does not
///
/// The protocol this pacer follows aims at six breaths a minute, which is **0.1 Hz**, and the visible
/// effect of breathing at that rate is respiratory sinus arrhythmia: heart rate rises on the inhale and
/// falls on the exhale, in step with the breath. So the quantity here is the share of the heart-rate
/// trace's power that lies in a narrow band around 0.1 Hz, against everything else in the band a few
/// minutes of resting beats can resolve.
///
/// **It is not LF/HF power, and it is not HRV.** Both of those are spectra of the *R-R series*, and
/// this app's live link does not deliver one: the strap sends at most four intervals per notification
/// and usually one — 22,264 of 22,572 notifications on a measured night carried exactly one — so a
/// live spectral split over R-R would be built from a handful of pairs. Heart rate, by contrast, is
/// dense at roughly one value a second, and the oscillation the protocol chases is visible in it. The
/// nightly HRV figures are still the place to read RMSSD, LF and HF; this type exists because the
/// pacer needs a number *while* the session runs.
///
/// ## Why a ratio rather than a power
///
/// Absolute power depends on the person, the posture and the sensor, so a raw number could not be a
/// gauge. The ratio of the band around 0.1 Hz to the whole 0.04–0.40 Hz band is scale-free: it says
/// *how much of what this trace varies at all is happening at the breathing rate*, which is the
/// question "am I in coherence" put in a form that is stable across people.
public enum ResonanceCoherenceMath {

    /// The frequency the pacer breathes at: six cycles a minute.
    public static let targetHz: Double = 0.1

    /// The band counted as *at the resonance frequency*. Wide enough for a slower or faster intake
    /// without letting an ordinary resting rhythm qualify.
    public static let peakBand: ClosedRange<Double> = 0.08...0.12

    /// The band the ratio is taken over. Below 0.04 Hz a three-minute window cannot resolve a cycle;
    /// above 0.40 Hz resting heart rate carries almost nothing that is not beat noise.
    public static let fullBand: ClosedRange<Double> = 0.04...0.40

    /// The shortest window a coherence figure can be computed from.
    ///
    /// **Two minutes, and it is resolution rather than taste**: a 0.1 Hz oscillation needs several
    /// cycles to stand clear of the trend, and a one-minute window cannot separate 0.1 Hz from 0.08 Hz
    /// at all. The pacer therefore shows *building* until it has this much, and says so.
    public static let minimumWindowSeconds: TimeInterval = 120

    /// The band counted as *at the breathing rate*, centred on the rate the session is actually
    /// breathing at.
    ///
    /// **The centre moves with the session, and the default is the protocol's 0.1 Hz.** A voice-guided
    /// cycle is longer than the pattern's arithmetic — the cue is spoken before each hold — so breathing
    /// settles below six a minute. Measuring that against a fixed 0.1 Hz band would report a *lower*
    /// coherence the calmer the breathing got, which is backwards; the gauge's own caption says *"at the
    /// breathing frequency"*, and this is the function that makes that true.
    public static func peakBand(around targetHz: Double) -> ClosedRange<Double> {
        let halfWidth = 0.02
        return max(0.02, targetHz - halfWidth)...max(0.04, targetHz + halfWidth)
    }

    /// The band the ratio is taken over, widened when the target sits below the fixed band's foot.
    public static func fullBand(around targetHz: Double) -> ClosedRange<Double> {
        min(fullBand.lowerBound, targetHz - 0.03)...max(fullBand.upperBound, targetHz + 0.03)
    }

    /// The share of the trace's power in the breathing band, as a fraction of the surrounding band.
    ///
    /// - Parameter samples: `(time, heart rate)` in seconds and beats per minute, in the order they
    ///   arrived. Gaps are interpolated across rather than dropped: a missed second is not a slower
    ///   heart, and deleting it would smear the frequency axis the ratio is read off.
    /// - Parameter targetHz: the rate the session is breathing at. `targetHz` — the protocol's 0.1 Hz —
    ///   unless the caller is watching a slower cycle and has measured it, as the voice-guided pacer
    ///   does.
    /// - Returns: `0...1`, or `nil` when there is not enough of a trace to answer — fewer than two
    ///   minutes, or a trace with no variation at all (a perfectly constant rate has no spectrum, and
    ///   reporting `0` would say "not coherent" about a trace that said nothing).
    public static func coherence(
        samples: [(time: TimeInterval, value: Double)],
        targetHz: Double = ResonanceCoherenceMath.targetHz
    ) -> Double? {
        guard let first = samples.first?.time, let last = samples.last?.time else { return nil }
        let span = last - first
        guard span >= minimumWindowSeconds, samples.count >= 2 else { return nil }

        // A one-second grid over the covered span. Heart rate arrives at about that rate already, so
        // this is a resampling of jitter rather than an interpolation over a hole.
        let count = Int(span.rounded()) + 1
        guard count >= Int(minimumWindowSeconds) + 1 else { return nil }
        var series = [Double](repeating: .nan, count: count)
        for sample in samples {
            let index = Int((sample.time - first).rounded())
            guard index >= 0, index < count else { continue }
            series[index] = sample.value
        }
        // Fill any second that arrived no sample with its nearest neighbour before it.
        var lastValue: Double?
        for index in 0..<count where series[index].isNaN {
            if let lastValue { series[index] = lastValue }
        }
        guard let firstReal = series.firstIndex(where: { !$0.isNaN }) else { return nil }
        for index in 0..<firstReal { series[index] = series[firstReal] }

        // Remove the mean — a constant offset carries no power and would swamp the ratio's denominator
        // with a DC term the DFT at these frequencies does not even read.
        let mean = series.reduce(0, +) / Double(series.count)
        let centred = series.map { $0 - mean }
        let variance = centred.reduce(0) { $0 + $1 * $1 }
        guard variance > 0 else { return nil }

        func bandPower(in band: ClosedRange<Double>) -> Double {
            var total = 0.0
            var frequency = band.lowerBound
            while frequency <= band.upperBound {
                total += power(atHz: frequency, series: centred)
                frequency += 0.01
            }
            return total
        }

        let peak = bandPower(in: peakBand(around: targetHz))
        let full = bandPower(in: fullBand(around: targetHz))
        guard full > 0 else { return nil }
        return min(max(peak / full, 0), 1)
    }

    /// One frequency's power by a plain DFT bin — the trace is a few hundred points, so a transform
    /// need not be clever, and a direct sum is a rule a reader can check rather than a library call.
    private static func power(atHz frequency: Double, series: [Double]) -> Double {
        var real = 0.0
        var imaginary = 0.0
        let count = Double(series.count)
        for (index, value) in series.enumerated() {
            let angle = 2 * Double.pi * frequency * Double(index)
            real += value * cos(angle)
            imaginary += value * sin(angle)
        }
        return (real * real + imaginary * imaginary) / (count * count)
    }

    /// The band above which the pacer says the state has been reached.
    ///
    /// A calibration rather than a published threshold — see `docs/PATENTS.md` on what a protocol
    /// describes versus what it discloses as a number — chosen so that a trace merely *containing*
    /// some 0.1 Hz activity does not light it, while a rhythm the breathing is clearly driving does.
    public static let reachedThreshold: Double = 0.55
}
