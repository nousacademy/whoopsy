import Foundation
import Whoopsy

// MARK: - 27. The resonance pacer's coherence figure

/// §27's body: the number the breathing pacer shows while a session runs.
///
/// **Synthetic traces, because the rule is a spectral one and a recording of a real session proves
/// nothing about it in isolation** — a trace with a high figure is only evidence that the maths reads
/// the frequency it says it reads when the frequency put in is known. The two negatives below are the
/// point: a clean 0.25 Hz oscillation and a clean 0.05 Hz one both carry *more* variance than the
/// resonance trace, and a rule that answered "how variable" instead of "how much at 0.1 Hz" would
/// score them high.
enum ResonanceCoherenceMathTests {
    static func run() async throws {
        /// One value a second for `seconds`, at `hz`, with a small amount of jitter so the trace is
        /// not a perfect sine the transform could resolve for the wrong reason.
        func trace(
            hz: Double, seconds: Int = 300, amplitude: Double = 5, offset: Double = 60
        ) -> [(time: TimeInterval, value: Double)] {
            (0..<seconds).map { second in
                let t = Double(second)
                // A deterministic wobble rather than a random one: the same fixture must score the
                // same on every run, and `sin` at an irrational frequency is not periodic with it.
                let jitter = 0.8 * sin(t * 1.7) + 0.4 * cos(t * 3.1)
                return (t, offset + amplitude * sin(2 * .pi * hz * t) + jitter)
            }
        }

        let resonance = ResonanceCoherenceMath.coherence(samples: trace(hz: ResonanceCoherenceMath.targetHz))
        assertTest(
            (resonance ?? 0) > 0.8,
            "A trace oscillating at the resonance frequency scores high, which is what makes the gauge "
                + "a reading rather than a decoration (\(resonance.map { String(format: "%.2f", $0) } ?? "nil"))")

        // The frequency is what is being measured, so two traces with the *same variance* must not
        // score alike when their frequency differs. These carry 5 bpm of swing, the same as the
        // resonance trace, and both are wrong by a factor of two from the target.
        let fast = ResonanceCoherenceMath.coherence(samples: trace(hz: 0.25))
        let slow = ResonanceCoherenceMath.coherence(samples: trace(hz: 0.05))
        assertTest(
            (fast ?? 1) < 0.1 && (slow ?? 1) < 0.1,
            "A trace oscillating at 0.25 Hz or 0.05 Hz scores near zero however variable it is — the "
                + "figure is a share of the spectrum at the breathing rate, not a measure of how much "
                + "the heart rate moved (\(fast.map { String(format: "%.2f", $0) } ?? "nil"), "
                + "\(slow.map { String(format: "%.2f", $0) } ?? "nil"))")

        // A constant trace has no spectrum. Answering `0` would claim *not coherent* about a trace that
        // said nothing at all — an absence and a low reading are different sentences on a gauge.
        assertTest(
            ResonanceCoherenceMath.coherence(samples: (0..<300).map { (Double($0), 60) }) == nil,
            "A perfectly constant heart rate yields no figure rather than a zero")

        // The window is a resolution floor rather than a taste: a minute and a half cannot separate
        // 0.1 Hz from its neighbours.
        assertTest(
            ResonanceCoherenceMath.coherence(samples: trace(hz: 0.1, seconds: 90)) == nil,
            "A trace shorter than the two-minute floor is refused rather than scored on too little")
        // 121 samples span 120 seconds: the floor is a **span**, not a sample count, because a gap and
        // a missing second are the same thing to a frequency axis.
        assertTest(
            ResonanceCoherenceMath.coherence(samples: trace(hz: 0.1, seconds: 121)) != nil,
            "…while a trace spanning exactly the floor is enough, so the bound is not off by one")

        // The mean is removed before the transform, so a trace riding on a much higher rate scores the
        // same as one at a lower rate. A DC term the spectrum never reads is not a confound.
        let elevated = ResonanceCoherenceMath.coherence(samples: trace(hz: 0.1, offset: 95))
        assertTest(
            (elevated ?? 0) > 0.8,
            "A trace measured at 95 bpm scores like the same trace at 60 — the mean carries no power at "
                + "these frequencies and is removed before the ratio "
                + "(\(elevated.map { String(format: "%.2f", $0) } ?? "nil"))")

        // The threshold is a calibration, pinned so a change to it is a deliberate one.
        assertTest(
            ResonanceCoherenceMath.reachedThreshold == 0.55,
            "The state's threshold is a named constant rather than a number in the view "
                + "(\(ResonanceCoherenceMath.reachedThreshold))")
        assertTest(
            ResonanceCoherenceMath.peakBand == 0.08...0.12,
            "…and the band counted as *at resonance* is named too, because widening it would let an "
                + "ordinary resting rhythm qualify (\(ResonanceCoherenceMath.peakBand))")
        // The session's spoken cues are strings a reader hears rather than a screen draws, so the one
        // assertion a runner can make is that they exist and are distinct — a phase that spoke the same
        // words as the other would be a guide with no guide in it.
        assertTest(
            SessionVoice.inhaleCue != SessionVoice.exhaleCue
                && !SessionVoice.tenseSuffix.isEmpty
                && !SessionVoice.releaseCue.isEmpty
                && !SessionVoice.restCue.isEmpty
                && !SessionVoice.finishCue.isEmpty,
            "The voice has a distinct cue for every phase it speaks (\(SessionVoice.inhaleCue) / "
                + "\(SessionVoice.exhaleCue) / \(SessionVoice.restCue))")

        assertTest(
            SessionVoice.enabledKey == "org.whoopsy.sessionVoiceEnabled",
            "…and one stored preference is the switch for both sessions, so muting one mutes the voice")

        // **Every cue carries the length of the phase it opens**, because the pattern is what the reader
        // with their eyes closed cannot see: 5-5 and 4-6 are the same words with different holds, so the
        // number has to be in the sentence rather than only on the ring.
        assertTest(
            SessionVoice.breathCue(inhaling: true, seconds: 5) == "Breathe in for 5 seconds"
                && SessionVoice.breathCue(inhaling: false, seconds: 6)
                    == "Breathe out, and hum for 6 seconds",
            "The breath cues state their hold ("
                + "\(SessionVoice.breathCue(inhaling: true, seconds: 5)) / "
                + "\(SessionVoice.breathCue(inhaling: false, seconds: 6)))")
        assertTest(
            SessionVoice.scanReleaseCue(seconds: 10).contains("10 seconds")
                && SessionVoice.scanTenseCue(group: "Feet", instruction: "curl", seconds: 5)
                    .contains("5 seconds"),
            "…and the body scan's two halves do the same")

        // **The band follows the rate the session is actually breathing at.** Once the cue is spoken
        // before each hold, a voice-guided cycle is longer than 5-5's ten seconds, so the breathing
        // settles below 0.1 Hz — and a fixed band would report *less* coherence for a slower, calmer
        // breath. The same 0.07 Hz trace is compared against both centres: the default band must
        // reject it, its own band must accept it.
        let slower = trace(hz: 0.07)
        let atDefault = ResonanceCoherenceMath.coherence(samples: slower)
        let atItsOwn = ResonanceCoherenceMath.coherence(samples: slower, targetHz: 0.07)
        assertTest(
            (atDefault ?? 1) < 0.1 && (atItsOwn ?? 0) > 0.8,
            "A 0.07 Hz breath is rejected by the 0.1 Hz band and accepted by one centred on its own "
                + "rate (default \(atDefault.map { String(format: "%.2f", $0) } ?? "nil"), own "
                + "\(atItsOwn.map { String(format: "%.2f", $0) } ?? "nil"))")

        assertTest(
            ResonanceCoherenceMath.peakBand(around: 0.07).contains(0.07)
                && ResonanceCoherenceMath.fullBand(around: 0.07).lowerBound <= 0.04,
            "…and the bands are built around the target rather than clipped away from it")

    }
}
