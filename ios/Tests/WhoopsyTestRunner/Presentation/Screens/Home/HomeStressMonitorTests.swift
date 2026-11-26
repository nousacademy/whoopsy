import Foundation
import SwiftUI
import Whoopsy

// MARK: - 14. The Stress Monitor — contract, series and use case

/// A file of §14's body, cut at the section's own `// ---- Title ----` boundary and
/// moved verbatim. `HomeSourceTests.run()` calls it, in the order the section ran it in.

enum HomeStressMonitorTests {
    static func run() async throws {
        // Re-declared per file rather than threaded: `Calendar.current` is a pure value,
        // so a fresh one here is the same value the section's other files hold.
        let calendar = Calendar.current

        // ---- Stress: the pure contract ----

        assertTest(StressMath.band(forScore: 0.0) == .low, "0.0 is the low band")
        assertTest(StressMath.band(forScore: 1.0) == .medium, "1.0 is the low/medium edge, in medium")
        assertTest(StressMath.band(forScore: 2.0) == .high, "2.0 is the medium/high edge, in high")
        assertTest(StressMath.band(forScore: 3.0) == .high, "3.0 is the top of the scale")

        assertTest(StressMath.score(fromActivation: -99) == 0.0, "A far-below-baseline window clamps to 0")
        assertTest(StressMath.score(fromActivation: 99) == 3.0, "A far-above-baseline window clamps to 3")
        assertTest(
            StressMath.score(fromActivation: 0) == StressMath.activationOffset,
            "Sitting exactly on the personal baseline lands on the low/medium edge")

        assertTest(
            StressMath.isResting(motionMagnitude: 1.0)
                && !StressMath.isResting(motionMagnitude: 2.0),
            "Motion separates a still window from a moving one at \(StressMath.motionCeiling) G")

        // **An unmeasured window is not a resting one, and this is the assertion that says so.** The
        // tempting reading of a missing accelerometer is "no evidence of movement, so score it" — which
        // is what the entity's old `0.0` default produced, and why a window the strap never measured
        // motion for used to pass the model's only exertion filter. `false` is the answer that costs a
        // reading instead of filing a workout as stress.
        assertTest(
            !StressMath.isResting(motionMagnitude: nil),
            "A window with no accelerometer reading is **refused**, not assumed still — the gate exists "
                + "to assert stillness and an unmeasured window has none to assert")
        assertTest(
            !StressMath.isResting(magnitudes: []),
            "…and a window holding no samples at all is refused for the same reason: nothing was "
                + "measured, so nothing was shown to be still")
        assertTest(
            !StressMath.isResting(magnitudes: [nil, nil, nil]),
            "…including a window whose samples are all present and none of which carries a magnitude")
        assertTest(
            StressMath.isResting(magnitudes: [1.0, 1.0, nil])
                && !StressMath.isResting(magnitudes: [1.0, 2.0, nil]),
            "…and the mean is taken over the samples that did measure motion, so a partial reading "
                + "neither dilutes a still window toward zero nor drags a moving one toward it")

        // The same input must score the same. Nothing here is derived from `Date()` or from a sample
        // order that the caller could vary.
        let baseline = BaselineStatisticsMath.baseline(
            [44, 47, 50, 53, 56], fallbackMean: 0, fallbackStdDev: 0)
        let heartRateBaseline = BaselineStatisticsMath.baseline(
            [58, 59, 60, 61, 62], fallbackMean: 0, fallbackStdDev: 0)
        let activated = StressMath.activation(
            rmssdMs: 30, meanHeartRate: 68,
            rmssdBaseline: baseline, heartRateBaseline: heartRateBaseline)
        let calm = StressMath.activation(
            rmssdMs: 56, meanHeartRate: 58,
            rmssdBaseline: baseline, heartRateBaseline: heartRateBaseline)
        assertTest(
            StressMath.activation(
                rmssdMs: 30, meanHeartRate: 68,
                rmssdBaseline: baseline, heartRateBaseline: heartRateBaseline) == activated,
            "The same window scores identically on every call")
        assertTest(
            activated > calm,
            "HRV below baseline with heart rate above it scores higher than the reverse — the sign "
                + "convention that makes this a stress model and not a re-skin of Strain "
                + "(\(String(format: "%.2f", activated)) vs \(String(format: "%.2f", calm)))")

        // The load-bearing guard. `calculateRMSSD` answers 0.0 for a window it cannot measure, and 0 ms
        // is not "no reading" — it is a perfectly metronomic heart, which scores as maximum stress. If
        // `AnalyzeStressUseCase` ever stops checking `minimumRRIntervals` before scoring, this is the
        // failure it would ship, and this pair of assertions is what documents it.
        assertTest(
            HeartRateVariabilityMath.calculateRMSSD(from: [800]) == 0.0,
            "RMSSD of a single interval is 0.0 — the sentinel, not a measurement")
        assertTest(
            StressMath.score(fromActivation: StressMath.activation(
                rmssdMs: 0, meanHeartRate: 60,
                rmssdBaseline: baseline, heartRateBaseline: heartRateBaseline)) == 3.0,
            "…and scoring that 0.0 reads as maximum stress, which is why a window must clear "
                + "\(StressMath.minimumRRIntervals) R-R intervals before it reaches the scorer")

        // ---- Stress: a day's series and its aggregate come out of one initialiser ----
        //
        // `StressDay` takes the windows and *derives* the figure, rather than taking both. There is no
        // parameter into which a caller could put a score belonging to another day's series — which is the
        // whole reason the Home tile's number and the Home chart's line cannot come to disagree.
        do {
            let dayStart = Date().startOfDay
            let built = StressDay(
                date: dayStart,
                windows: [
                    StressWindow(start: dayStart.addingTimeInterval(9 * 3600), score: 0.4),
                    StressWindow(start: dayStart.addingTimeInterval(10 * 3600), score: 1.8),
                    StressWindow(start: dayStart.addingTimeInterval(11 * 3600), score: 2.6),
                ])

            assertTest(
                built.score.windowCount == built.windows.count,
                "A day's window count *is* the length of its series, not a second field to keep in step")
            assertTest(
                abs(built.score.averageScore - 1.6) < 0.0000001,
                "…and its average is their mean, computed here rather than handed in "
                    + "(\(built.score.averageScore.formattedOneDecimal()))")
            assertTest(built.score.peakScore == 2.6, "…and its peak is their maximum")
            assertTest(built.score.date == dayStart, "…and it describes the day it was given")
            assertTest(
                built.windows.map(\.band) == [.low, .medium, .high],
                "…and each window bands on its own score: 0.4 low, 1.8 medium, 2.6 high — the same "
                    + "scale the chart's colour gradient is stopped on")
        }

        // ---- Stress: the use case, end to end ----

        do {
            let empty = AnalyzeStressUseCase(biometricRepository: EmptyBiometricStore())
            let none = try await empty.execute(for: Date())
            assertTest(
                none == nil,
                "A day with no samples has no score — `nil`, because `StressScore`'s zero would read as "
                    + "perfectly calm, and this app cannot tell that from having measured nothing")

            // `AnalyzeStressUseCase` bounds its windows to waking hours in local time and keys days on
            // `Calendar.current`, so the fixture is built in the same calendar rather than in UTC. The
            // imported export's UTC-vs-device-zone hazard does not apply here: nothing is stored, so
            // there is no day key to split.
            // One five-minute window's worth of samples: 40 beats at one-second spacing, which is one
            // `StressMath.windowSeconds` bucket and therefore one scored window. `hour` is what lets a
            // fixture put several windows in one day — windows an hour apart land in different buckets,
            // windows minutes apart would not.
            func window(on offset: Int, atHour hour: Int = 9, rmssd: Double, heartRate: Int) -> [BiometricSample] {
                let day = calendar.date(byAdding: .day, value: offset, to: Date().startOfDay)!
                guard let start = calendar.date(byAdding: .hour, value: hour, to: day) else { return [] }
                // Alternating around 800 ms so the successive differences — and therefore the RMSSD —
                // are this window's `rmssd` exactly, while staying inside the 20% ectopic filter.
                let low = 800 - rmssd / 2
                let high = 800 + rmssd / 2
                return (0..<40).map { index in
                    BiometricSample(
                        timestamp: start.addingTimeInterval(Double(index)),
                        heartRate: heartRate,
                        rrIntervalMs: index.isMultiple(of: 2) ? low : high,
                        // The whole triplet: a partial one leaves the magnitude `nil` and the window is
                        // refused as unmeasured, which would make every assertion below about the motion
                        // gate instead of about the model. `Z` alone carries the gravity shell.
                        accelerometerX: 0, accelerometerY: 0, accelerometerZ: 1.0)
                }
            }

            // Five baseline days with a real spread, so the standard deviation is not zero.
            var samples: [BiometricSample] = []
            for (offset, rmssd) in [(-5, 44.0), (-4, 47.0), (-3, 50.0), (-2, 53.0), (-1, 56.0)] {
                samples += window(on: offset, rmssd: rmssd, heartRate: 60)
            }

            let activatedStore = DaytimeBiometricStore(
                samples: samples + window(on: 0, rmssd: 30.0, heartRate: 68))
            let activatedDay = try await AnalyzeStressUseCase(biometricRepository: activatedStore)
                .execute(for: Date())

            assertTest(activatedDay != nil, "A day with enough history and a still window produces a score")
            assertTest(
                activatedDay?.band == .high,
                "…and a day whose HRV fell 20 ms below baseline with heart rate 8 bpm above it is high "
                    + "(\(activatedDay.map { $0.averageScore.formattedOneDecimal() } ?? "nil"))")
            assertTest(
                (activatedDay?.windowCount ?? 0) > 0,
                "…with the number of windows that stood behind it recorded")

            // The same day, but with the day's own window removed and only the history left. The
            // baseline is still there; there is simply nothing today to score.
            let historyOnly = DaytimeBiometricStore(samples: samples)
            let noWindow = try await AnalyzeStressUseCase(biometricRepository: historyOnly)
                .execute(for: Date())
            assertTest(
                noWindow == nil,
                "A day whose samples hold no still window scores nothing, even with a full baseline")

            // ── The same day, with no accelerometer on any sample ────────────────────────────────────
            //
            // This is the live `0x2A37` path's permanent shape: the BLE layer decodes a heart rate and
            // its R-R series and no motion payload at all, so `accelerationMagnitude` is `nil` on every
            // sample a real strap produces today. The model's one exertion filter cannot be satisfied by
            // a window nothing measured, so **the day scores nothing** — the tile renders `—`, and the
            // chart draws no series.
            //
            // That is a visible consequence and it is the honest one: without motion the model cannot
            // separate a raised heart rate from work, so a number produced anyway would be a reading
            // missing its only discriminating input. Note it is the **opposite** answer to the one the
            // sleep classifier gives the same absence, and deliberately so — there the missing motion
            // test sits beside a heart-rate band that can decide alone, here the gate *is* the decision.
            func motionlessWindow(on offset: Int, atHour hour: Int = 9, rmssd: Double, heartRate: Int)
                -> [BiometricSample]
            {
                let day = calendar.date(byAdding: .day, value: offset, to: Date().startOfDay)!
                guard let start = calendar.date(byAdding: .hour, value: hour, to: day) else { return [] }
                let low = 800 - rmssd / 2
                let high = 800 + rmssd / 2
                return (0..<40).map { index in
                    BiometricSample(
                        timestamp: start.addingTimeInterval(Double(index)),
                        heartRate: heartRate,
                        rrIntervalMs: index.isMultiple(of: 2) ? low : high)
                }
            }

            var motionlessSamples: [BiometricSample] = []
            for (offset, rmssd) in [(-5, 44.0), (-4, 47.0), (-3, 50.0), (-2, 53.0), (-1, 56.0)] {
                motionlessSamples += motionlessWindow(on: offset, rmssd: rmssd, heartRate: 60)
            }
            assertTest(
                motionlessSamples.allSatisfy { $0.accelerationMagnitude == nil },
                "The fixture really carries no accelerometer on any sample, so the assertion below is "
                    + "about the absence rather than about a window that happens to be still")

            let motionlessDay = try await AnalyzeStressUseCase(
                biometricRepository: DaytimeBiometricStore(
                    samples: motionlessSamples + motionlessWindow(on: 0, rmssd: 30.0, heartRate: 68))
            ).execute(for: Date())
            assertTest(
                motionlessDay == nil,
                "…and a day that would otherwise score high produces **nothing** — no eligible window, no "
                    + "series, no chart — because the motion gate cannot be passed by a window nothing "
                    + "measured (got \(motionlessDay.map { $0.averageScore.formattedOneDecimal() } ?? "nil"))")

            // Three baseline days is the floor; two must not produce a score. Read from a day far enough
            // back that only part of the fixture's history falls inside the 14-day baseline window.
            var twoDays: [BiometricSample] = []
            for (offset, rmssd) in [(-2, 50.0), (-1, 53.0)] {
                twoDays += window(on: offset, rmssd: rmssd, heartRate: 60)
            }
            let shortHistory = DaytimeBiometricStore(
                samples: twoDays + window(on: 0, rmssd: 30.0, heartRate: 68))
            let belowFloor = try await AnalyzeStressUseCase(biometricRepository: shortHistory)
                .execute(for: Date())
            assertTest(
                belowFloor == nil,
                "Two days of history and one window today still produce no score — not because the "
                    + "personal baseline needs \(StressMath.minimumBaselineDays) days, but because "
                    + "the recent reference needs \(StressMath.minimumRecentWindows) windows before "
                    + "it and today has one")

            // ---- Stress: a day with no history at all ----
            //
            // **The personal baseline is no longer a gate on the day.** A live monitor showing
            // nothing until three days of daytime stillness existed was reporting the absence of
            // *history* as an absence of stress; the afternoon in front of the reader is a perfectly
            // good measurement. So a day with no personal baseline is scored against its own
            // preceding hours — one reference per window, from the windows inside
            // `StressMath.recentBaselineSpan` before it — and the day is absent only when that
            // reference cannot be built either.
            do {
                func afternoon(_ count: Int) -> [BiometricSample] {
                    let day = Date().startOfDay
                    guard let start = calendar.date(byAdding: .hour, value: 9, to: day) else {
                        return []
                    }
                    // One window every five minutes, alternating around 800 ms so each window's
                    // successive differences are its own `rmssd`.
                    return (0..<count).flatMap { slot -> [BiometricSample] in
                        let slotStart = start.addingTimeInterval(
                            Double(slot) * StressMath.windowSeconds)
                        // A wobble in the RMSSD across slots, so the reference has a real spread
                        // rather than the coefficient-of-variation floor doing all the work.
                        let rmssd = 40.0 + Double(slot % 5) * 2.0
                        let low = 800 - rmssd / 2
                        let high = 800 + rmssd / 2
                        return (0..<40).map { index in
                            BiometricSample(
                                timestamp: slotStart.addingTimeInterval(Double(index)),
                                heartRate: 60 + slot % 4,
                                rrIntervalMs: index.isMultiple(of: 2) ? low : high,
                                accelerometerX: 0,
                                accelerometerY: 0,
                                accelerometerZ: 1.0)
                        }
                    }
                }

                let freshInstall = try await AnalyzeStressUseCase(
                    biometricRepository: DaytimeBiometricStore(samples: afternoon(14))
                ).executeDay(for: Date())

                assertTest(
                    freshInstall != nil,
                    "Fourteen still windows with **no prior day at all** produce a day — the live "
                        + "monitor works on the first afternoon the strap is worn")
                assertTest(
                    freshInstall?.baseline == nil,
                    "…and it carries no personal baseline, because there is none: the day was scored "
                        + "relative to its own preceding hours, so a live tick rebuilds each window's "
                        + "reference from the windows' features rather than from a value here")
                assertTest(
                    freshInstall?.windows.count == 14 - StressMath.minimumRecentWindows,
                    "…only the windows with enough priors behind them are scored — the first "
                        + "\(StressMath.minimumRecentWindows) cannot be, which is what makes the "
                        + "reference a description of the hours before the window rather than of the "
                        + "window itself (\(freshInstall?.windows.count ?? -1) scored)")
                assertTest(
                    freshInstall?.windows.allSatisfy {
                        $0.score >= 0 && $0.score <= StressMath.maximumScore
                    } ?? false,
                    "…on the same 0–\(StressMath.maximumScore) scale the personal path produces")
                assertTest(
                    freshInstall?.windows.allSatisfy { $0.features != nil } ?? false,
                    "…and every scored window carries the features it was made from, because they "
                        + "are the next window's priors")

                let exactlyTwelve = try await AnalyzeStressUseCase(
                    biometricRepository: DaytimeBiometricStore(
                        samples: afternoon(StressMath.minimumRecentWindows))
                ).executeDay(for: Date())
                assertTest(
                    exactlyTwelve == nil,
                    "\(StressMath.minimumRecentWindows) windows with nothing before them score "
                        + "nothing: the last one has "
                        + "\(StressMath.minimumRecentWindows - 1) priors, one short of the floor")
            }

            // ---- Stress: the series behind the number, which is what the Home chart draws ----
            //
            // The tile and the chart are one evaluation or they are two claims about one day, so what is
            // asserted here is the *pairing*: the aggregate is the mean of exactly the windows returned
            // beside it, and a day with no windows has neither. Nothing in this section can prove the
            // chart's drawing — that is a `Shape`, and the runner has no renderer — so what it proves is
            // the series the drawing is made of.

            let threeWindowStore = DaytimeBiometricStore(
                samples: samples
                    + window(on: 0, atHour: 9, rmssd: 30.0, heartRate: 68)
                    + window(on: 0, atHour: 10, rmssd: 40.0, heartRate: 62)
                    + window(on: 0, atHour: 11, rmssd: 52.0, heartRate: 58))
            let stressUseCase = AnalyzeStressUseCase(biometricRepository: threeWindowStore)
            let stressDay = try await stressUseCase.executeDay(for: Date())

            assertTest(
                (stressDay?.windows.count ?? 0) > 1,
                "A day with three separated still windows reports a series, not one number "
                    + "(\(stressDay?.windows.count ?? 0) windows)")

            if let stressDay {
                // The invariant `StressDay` exists to make structural: its initialiser builds the
                // aggregate *from* the windows, so the count cannot be a second opinion. A chart that drew
                // `windows` beside a `windowCount` from anywhere else is the drift this asserts against.
                assertTest(
                    stressDay.windows.count == stressDay.score.windowCount,
                    "The series and the aggregate count the same windows "
                        + "(\(stressDay.windows.count) plotted, \(stressDay.score.windowCount) counted)")

                assertTest(
                    stressDay.windows.map(\.start) == stressDay.windows.map(\.start).sorted(),
                    "…earliest first, so the line is drawn left to right")

                assertTest(
                    stressDay.windows.allSatisfy { $0.score >= 0 && $0.score <= StressMath.maximumScore },
                    "…every window inside the 0–\(StressMath.maximumScore) scale, which is the chart's "
                        + "fixed y-axis and the reason it cannot auto-scale")

                assertTest(
                    stressDay.windows.allSatisfy { $0.band == StressMath.band(forScore: $0.score) },
                    "…each window banded by the one definition, which is what colours the fill under it")

                let scores = stressDay.windows.map(\.score)
                let mean = scores.reduce(0, +) / Double(scores.count)
                assertTest(
                    abs(stressDay.score.averageScore - mean) < 0.0000001,
                    "The tile's average is the mean of the plotted windows "
                        + "(\(stressDay.score.averageScore.formattedOneDecimal()) vs "
                        + "\(mean.formattedOneDecimal()))")
                assertTest(
                    stressDay.score.peakScore == scores.max(),
                    "…and its peak is their maximum, so the caption cannot describe another day's line")
                assertTest(
                    stressDay.score.peakScore >= stressDay.score.averageScore,
                    "…and the peak is never below the average")

                // The waking window is a *domain* rule the chart has to know about, because it is what
                // decides which hours of a full-day axis can carry a line at all. Read from
                // `StressMath` rather than restated here.
                if let waking = StressMath.wakingWindow(on: Date().startOfDay) {
                    assertTest(
                        stressDay.windows.allSatisfy { waking.contains($0.start) },
                        "…and every window lands inside the waking hours this model scores, which are the "
                            + "hours the chart does not shade")
                } else {
                    assertTest(false, "The waking window could not be built for today")
                }
            } else {
                assertTest(false, "A day with three still windows produced no series")
            }

            // `execute(for:)` is a forwarder to `executeDay(for:)`, and this is the assertion that fails
            // if anyone re-implements the aggregate separately: the same fixture, read both ways, has to
            // produce the identical figure. Compared as whole `StressScore` values rather than by score,
            // so `windowCount` and `date` are covered too.
            let aggregate = try await stressUseCase.execute(for: Date())
            assertTest(
                stressDay?.score == aggregate,
                "`execute(for:)` returns exactly the aggregate of the series `executeDay(for:)` returns — "
                    + "one evaluation, two entry points")

            // A single window is the degenerate case the chart has to survive: a polyline through one
            // point draws nothing, so it is drawn as a dot, and the day's peak and average are the same
            // number by arithmetic rather than by coincidence.
            let singleDay = try await AnalyzeStressUseCase(biometricRepository: activatedStore)
                .executeDay(for: Date())
            assertTest(singleDay?.windows.count == 1, "A one-window day has a series of one")
            assertTest(
                singleDay.map { $0.score.peakScore == $0.score.averageScore } ?? false,
                "…whose peak and average are the same number, because there is only one window to "
                    + "average")

            // The anti-flat-line assertion. A day whose samples hold no eligible window must produce no
            // series at all, not an empty one — a chart handed `[]` draws nothing, but a chart handed a
            // `StressDay` with a `0.0` average would draw a flat line at zero, which is the strongest
            // possible claim of calm and the one thing this model must never say about an unmeasured day.
            let noWindowDay = try await AnalyzeStressUseCase(biometricRepository: historyOnly)
                .executeDay(for: Date())
            assertTest(
                noWindowDay == nil && noWindow == nil,
                "A day with a full baseline and no eligible window has no series *and* no score — neither "
                    + "entry point can produce a flat line at zero")
            let nothingAtAll = try await AnalyzeStressUseCase(biometricRepository: EmptyBiometricStore())
                .executeDay(for: Date())
            assertTest(
                nothingAtAll == nil,
                "…and a day with no samples at all is the same answer, which is every imported day")
        } catch {
            assertTest(false, "The stress use case threw: \(error)")
        }

        // ── The detail page's band time ───────────────────────────────────────────────────────────
        //
        // `StressDetailView`'s sentence is a count of five-minute windows, not a difference between
        // two instants: the windows need not be contiguous, and a gap belongs to no band. The
        // formatter is pinned too, because "2 hr 44 min" is the kind of string a `%02d` quietly
        // turns into "2 hr 44" on one platform and "02 hr 44 min" on another.
        do {
            let dayStart = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000))
            func window(_ offset: Int, _ score: Double) -> StressWindow {
                StressWindow(
                    start: dayStart.addingTimeInterval(Double(offset) * StressMath.windowSeconds),
                    score: score)
            }
            // Two high (2.4, 2.7), one low (0.4), one medium (1.5) — and a gap between windows,
            // which changes nothing because the duration is the windows' own spans.
            let stressDay = StressDay(
                date: dayStart,
                windows: [window(0, 0.4), window(3, 1.5), window(7, 2.4), window(8, 2.7)])

            assertTest(
                stressDay.seconds(in: .high) == 2 * StressMath.windowSeconds,
                "Time in a band is its windows' own five minutes each — two high windows are ten "
                    + "minutes, whatever the gaps between them (\(stressDay.seconds(in: .high)) s)")
            assertTest(
                stressDay.seconds(in: .low) == StressMath.windowSeconds
                    && stressDay.seconds(in: .medium) == StressMath.windowSeconds,
                "…and each band is counted from the one mapping a score becomes a band through, so "
                    + "the three totals cannot overlap or omit a window")
            assertTest(
                StressDetailView.duration(2 * 3_600 + 44 * 60) == "2 hr 44 min"
                    && StressDetailView.duration(0) == "0 min"
                    && StressDetailView.duration(60 * 60) == "1 hr 0 min",
                "The sentence's duration prints hours and minutes, and a day with no high window is "
                    + "`0 min` rather than an absence")

            // ---- Stress: the page's closing paragraph follows the day's own band ----
            //
            // The page's copy is asserted rather than left to the screenshot, because a screenshot
            // only ever shows the band the day happened to be in. The failure this pins is specific:
            // the paragraph once said "you spent X in the high stress zone" on **every** day, which
            // on a calm day is a sentence about a band the day never reached — and a low day is the
            // common one.
            do {
                let dayStart = Date().startOfDay
                /// A day of `count` windows, all with the same score.
                func day(_ score: Double, count: Int) -> StressDay {
                    StressDay(
                        date: dayStart,
                        windows: (0..<count).map {
                            StressWindow(
                                start: dayStart.addingTimeInterval(9 * 3600 + Double($0) * 300),
                                score: score)
                        })
                }

                let calm = StressDetailView.message(
                    for: day(0.3, count: 12), scope: .personal)
                assertTest(
                    calm.contains("a low day"),
                    "A day averaging 0.3 is called a low day in words, not just given its number")
                assertTest(
                    calm.contains("No window reached the high band."),
                    "…and its paragraph says no window reached the high band rather than printing "
                        + "`0 min in the high band`, which reads as a measurement of zero")
                assertTest(
                    !calm.contains("You spent"),
                    "…so the high-band sentence is absent entirely on a calm day")

                let elevated = StressDetailView.message(
                    for: day(2.4, count: 4), scope: .personal)
                assertTest(
                    elevated.contains("a high day"),
                    "A day averaging 2.4 is called a high day")
                assertTest(
                    elevated.contains("You spent 20 min in the high band."),
                    "…and names the time four windows spent there "
                        + "\(elevated.prefix(80))")

                let middling = StressDetailView.message(
                    for: day(1.4, count: 3), scope: .personal)
                assertTest(
                    middling.contains("a medium day"),
                    "A day averaging 1.4 is called a medium day — the third variant, which a "
                        + "screenshot of either of the other two cannot check")

                // The reference sentence is the one thing the paragraph cannot omit: the same number
                // means two different things against a fortnight and against six hours.
                assertTest(
                    StressDetailView.message(for: day(1.4, count: 3), scope: .recent(span: 6 * 3600))
                        .contains("previous 6 hours of this day"),
                    "A recent-relative day says which hours it was scored against")
                assertTest(
                    StressDetailView.message(for: day(1.4, count: 3), scope: .personal)
                        .contains("previous fortnight"),
                    "…and a personal day says its own, so the two references never share a sentence")

                // Every variant carries the same coverage sentence, because it is about the data
                // rather than about the score.
                for message in [calm, middling, elevated] {
                    assertTest(
                        message.contains("a missing bar is a window the model could not read"),
                        "Every variant explains the gaps in the same words")
                }
            }
        }

        // ---- The live monitor starts on a day with no stored window ----
        //
        // The page ticked only when Home's `StressDay` already held a window to anchor on, so the
        // day the monitor exists for — a fresh one — could never start capturing. The analyzer
        // anchors its grid on the first sample it reads, and the live half now establishes that same
        // anchor itself. One tick is driven at a fixed instant, so nothing here depends on the wall
        // clock being inside the waking window.
        do {
            let date = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
            guard let waking = StressMath.wakingWindow(on: date, calendar: calendar) else {
                assertTest(false, "The waking window must exist for the live-monitor fixture")
                return
            }
            // Thirteen five-minute buckets. Each sample carries an R-R interval and a gravity
            // shell, so the gate's three tests — enough beats, a still wrist, a heart rate — all
            // pass without a motion record. Twelve buckets become the recent baseline's priors; the
            // thirteenth is the first window it can score.
            let bucketCount = 13
            var samples: [BiometricSample] = []
            for bucket in 0..<bucketCount {
                let start = waking.lowerBound
                    .addingTimeInterval(Double(bucket) * StressMath.windowSeconds)
                for index in 0..<30 {
                    samples.append(
                        BiometricSample(
                            timestamp: start.addingTimeInterval(Double(index) * 10),
                            heartRate: 60,
                            rrIntervalMs: 1_000,
                            accelerometerX: 1,
                            accelerometerY: 0,
                            accelerometerZ: 0))
                }
            }
            let fixedNow = waking.lowerBound.addingTimeInterval(
                Double(bucketCount) * StressMath.windowSeconds + 30)
            let monitor = await MainActor.run {
                StressLiveViewModel(
                    biometricRepository: OvernightBiometricStore(samples: samples),
                    motionEpochRepository: FixtureMotionEpochRepository(),
                    calendar: calendar,
                    now: { fixedNow })
            }

            await MainActor.run { monitor.prepare(day: nil, date: date) }
            await monitor.scoreOnce()

            let scored = await MainActor.run { monitor.windows }
            assertTest(
                scored.count == 1,
                "A day with **no stored window** still scores live: the grid is anchored on the "
                    + "first sample, and the thirteenth bucket is the first the recent baseline can "
                    + "score (got \(scored.count) window(s))")
            assertTest(
                scored.first?.start == waking.lowerBound.addingTimeInterval(
                    12 * StressMath.windowSeconds),
                "…and it is the thirteenth bucket's own start rather than the first — the recent "
                    + "reference needs twelve priors, which is the model's hour and not a startup "
                    + "failure (got \(scored.first.map { "\($0.start.timeIntervalSince(waking.lowerBound))" } ?? "nil") s in)")
            let scope = await MainActor.run { monitor.baselineScope }
            assertTest(
                scope == .recent(span: StressMath.recentBaselineSpan),
                "…scored against the trailing span of the same day, the reference a fresh day has")
        }

        // ---- What an empty live chart says, and the two inputs it can be missing ----
        //
        // A heart rate with no R-R intervals and a heart rate with no motion are different
        // problems: the first needs the stored history, the second needs the IMU. Both read as "no
        // stress" on a blank chart, so the page names the one its gate refused.
        assertTest(
            StressDetailView.emptyMessage(isTicking: true, awaitingSamples: true, lastRefusal: nil)
                .contains("Waiting for the strap"),
            "A live page with no samples says it is waiting for the link rather than reciting a "
                + "requirement the model no longer has")
        assertTest(
            StressDetailView.emptyMessage(
                isTicking: true, awaitingSamples: false, lastRefusal: .shortOfIntervals)
                .contains("beat intervals"),
            "…and a refused window names the missing input: a heart rate with no R-R intervals")
        assertTest(
            StressDetailView.emptyMessage(
                isTicking: true, awaitingSamples: false, lastRefusal: .notResting)
                .contains("No motion"),
            "…while a still-window refusal says the motion signal is absent, not that the wrist moved")
        assertTest(
            StressDetailView.emptyMessage(isTicking: false, awaitingSamples: false, lastRefusal: nil)
                .contains("No measured daytime stress"),
            "A past day with no windows is the one state that is a measurement's absence rather "
                + "than a wait")
    }
}
