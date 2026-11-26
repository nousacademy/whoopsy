import Foundation
import Whoopsy

// MARK: - 13. Sleep Need — where a strap night begins and ends

/// A file of §13's body, cut at the section's own `── Title` boundary and moved verbatim.
/// `SleepNeedTests.run()` calls it, in the order the section ran it in.
enum SleepOnsetMathTests {
    /// The anchor every fixture in this file starts from: **9 PM the previous evening**, the onset of
    /// the read window `AnalyzeSleepUseCase` reads a night out of.
    ///
    /// **It used to be `morning − 10 h` — 2 PM — because the window itself was `startOfDay − 11 h`,
    /// which is 1 PM.** The fixtures were written to fit the bug, so correcting the window turned
    /// every one of them into samples the read never returned and the use case answered `nil`. A
    /// fixture that only fits a window whose own comment says something else is not evidence about
    /// the window; anchoring on the stated clock time is what makes it evidence.
    private static func nightBase(morning: Date, calendar: Calendar) -> Date {
        let previousEvening = calendar.date(byAdding: .day, value: -1, to: morning) ?? morning
        return calendar.date(bySettingHour: 21, minute: 0, second: 0, of: previousEvening)
            ?? previousEvening
    }

    static func run() async throws {
        // ── Where a strap night begins and ends ──────────────────────────────────────────────────────
        //
        // `AnalyzeSleepUseCase` took a session's boundaries from its first and last sample, which are the
        // edges of the 9 PM → 10 AM **read window** — when the strap might have been worn — and not the
        // night. `SleepOnsetMath` is the detector that replaced it, and these are the assertions that fail
        // if it is removed or bypassed.
        //
        // Every fixture is built so the **untrimmed** answer is a different number, because a rule that is
        // not applied and a rule that trims nothing produce the same session. The edge epochs are made
        // unmistakably awake — a 2.0 G accelerometer magnitude against the classifier's 1.25 threshold —
        // and they are the majority of the window, so a span taken from `samples.first`/`samples.last`
        // would be five hours wider than the night and carry 600 seconds of awake time the trim must
        // delete. A fixture whose awake edges were brief, or whose stages happened to be uniform, would
        // pass whether or not the rule ran.
        //
        // The stage kinds are read off the default profile's 54 bpm resting rate, which puts the
        // classifier's edges at 49.68 (deep), 56.7 (rem) and 67.5 (awake). So 45 bpm with a still strap is
        // deep, and 54 would be *light* — the stage this rule is least able to see, and the reason
        // `SleepOnsetMath` documents quiet wakefulness as a blind spot rather than a rounding error.
        do {
            // Thirty samples to an epoch, `spacing` seconds apart. Note that an epoch is a stride of
            // *samples*, not of seconds: at a minute apart one epoch spans 29 minutes of wall clock. The
            // run is measured in that wall clock and never in epochs, which is what lets the two §13
            // fixtures above — 3,540 s and 1,305 s of sleep in one and two epochs — still classify.
            func night(
                _ kinds: [(heartRate: Int, accel: Double)], from base: Date, spacing: Double
            ) -> [BiometricSample] {
                kinds.enumerated().flatMap { epoch, kind in
                    (0..<30).map { offset in
                        BiometricSample(
                            timestamp: base.addingTimeInterval(Double(epoch * 30 + offset) * spacing),
                            heartRate: kind.heartRate,
                            // The triplet, because the magnitude is `nil` unless all three axes are
                            // present — the strap sends them together and a partial one is not a state
                            // any producer can be in.
                            accelerometerX: kind.accel, accelerometerY: 0, accelerometerZ: 0)
                    }
                }
            }

            // `deep` carries **1.0 G and not 0.0**, which is the assertion this fixture makes about the
            // sensor rather than about the classifier: gravity is inside the magnitude, so a motionless
            // worn strap reads ≈1.0 and a `0.0` is free fall, unreachable on a body. The stage is `deep`
            // either way — both values are below the 1.05 quiet line — so reverting this to `0.0` is
            // invisible in `deepSleepSeconds` and visible only in the two assertions below, which are the
            // one place in the suite that states what a still strap actually reads. Nothing here is
            // day-keyed, so the anchor is any instant.
            let deep = (heartRate: 45, accel: 1.0)
            let awake = (heartRate: 80, accel: 2.0)
            let gravityBase = Date()

            assertTest(
                abs((night([deep], from: gravityBase, spacing: 60).first?.accelerationMagnitude ?? -1) - 1.0)
                    < 0.0001,
                "A still epoch's magnitude is its gravity shell — ≈1.0 G, not the free-fall 0.0 the "
                    + "entity's initialiser used to supply (got "
                    + "\(night([deep], from: gravityBase, spacing: 60).first?.accelerationMagnitude ?? -1))")
            assertTest(
                BiometricSample(timestamp: gravityBase, heartRate: 50).accelerationMagnitude == nil,
                "…and a sample that carried no accelerometer has no magnitude at all, rather than a "
                    + "magnitude of zero — which is a measurement of stillness no sensor made")

            // ── The rule itself, with no classifier in the way ───────────────────────────────────────
            //
            // `sleepPeriod` is pure: epochs in, a span or `nil` out. The boundary case is the one worth
            // pinning, because it is the only one a comparison operator can get wrong — twenty 30-second
            // epochs is 600 seconds exactly and the rule is `>=`.
            do {
                let start = Date()
                func epochs(_ asleep: [Bool], seconds: Double = 30) -> [SleepOnsetMath.Epoch] {
                    asleep.enumerated().map { index, isAsleep in
                        SleepOnsetMath.Epoch(
                            start: start.addingTimeInterval(Double(index) * seconds),
                            end: start.addingTimeInterval(Double(index + 1) * seconds),
                            isAsleep: isAsleep)
                    }
                }

                assertTest(
                    SleepOnsetMath.minimumSleepRunSeconds == 600,
                    "The run a night must sustain is the actigraphy standard ten minutes — `SO10`, the most "
                        + "commonly applied operational definition, which Busa et al. 2022 found moves no "
                        + "sleep variable against PSG. Changing it means deleting this sentence "
                        + "(got \(SleepOnsetMath.minimumSleepRunSeconds)) s")

                let allNight = SleepOnsetMath.sleepPeriod(of: epochs(Array(repeating: true, count: 40)))
                assertTest(
                    allNight?.onset == start && allNight?.wake == start.addingTimeInterval(1200),
                    "A window that is asleep throughout is its own span: the rule must not move a night "
                        + "that has no edge awake in it")

                let trimmed = SleepOnsetMath.sleepPeriod(
                    of: epochs(
                        Array(repeating: false, count: 10)
                            + Array(repeating: true, count: 40)
                            + Array(repeating: false, count: 10)))
                assertTest(
                    trimmed?.onset == start.addingTimeInterval(300)
                        && trimmed?.wake == start.addingTimeInterval(1500),
                    "…and a night inside an awake window is the sleep and only the sleep — ten awake epochs "
                        + "either side come off both ends, which is the trim itself")

                assertTest(
                    SleepOnsetMath.sleepPeriod(of: epochs(Array(repeating: true, count: 19))) == nil,
                    "Nineteen epochs is 570 s of unbroken sleep and is **not** a night, so the threshold "
                        + "bites below it")
                assertTest(
                    SleepOnsetMath.sleepPeriod(of: epochs(Array(repeating: true, count: 20))) != nil,
                    "…and twenty is 600 s exactly, which qualifies: the rule is `>=`, so a run landing on "
                        + "the threshold is a night rather than a near miss")

                assertTest(
                    SleepOnsetMath.sleepPeriod(of: []) == nil,
                    "No epochs is no night, and not an empty span")
                assertTest(
                    SleepOnsetMath.sleepPeriod(of: epochs(Array(repeating: false, count: 40))) == nil,
                    "…and neither is a worn strap that never slept, which is the case the caller turns "
                        + "into an absent row rather than a night of zero")

                let gapped = SleepOnsetMath.sleepPeriod(
                    of: epochs(
                        Array(repeating: true, count: 20)
                            + [false]
                            + Array(repeating: true, count: 20)))
                assertTest(
                    gapped?.onset == start && gapped?.wake == start.addingTimeInterval(1230),
                    "A single awakening in the middle neither splits the night nor ends it early: the span "
                        + "runs from the first run's start to the last run's end, so the gap sits inside it "
                        + "and is counted as wake rather than trimmed")
            }

            // ── The trim, through the real use case ──────────────────────────────────────────────────
            do {
                let calendar = Calendar.current
                let morning = calendar.startOfDay(for: Date())
                let db = LocalDatabaseManager(inMemory: true)
                let sleepRepository = GRDBSleepRepository(db: db)

                // Ten awake epochs, four asleep, ten awake — one minute apart, so the fixture spans
                // twelve hours and the night inside it is two. Epoch k spans samples [30k, 30k+29],
                // which puts the first asleep epoch's start at +18,000 s and the last one's end at
                // +25,140 s; the untrimmed span would have been 0 → +43,140.
                //
                // **`base` is 9 PM the previous evening, and that is not arbitrary.** It used to be
                // `morning − 10 h` — 2 PM — because the read window was `startOfDay − 11 h`, which is
                // 1 PM: the fixture was written to fit the bug. With the window corrected to the
                // 9 PM → 10 AM its own comment always claimed, a 2 PM fixture is outside the read and
                // the use case returns `nil`, which is exactly the failure this block's first
                // assertion reports. Twelve hours from 21:00 ends at 09:00, inside the window's 10 AM
                // close, so every offset below is unchanged.
                let base = Self.nightBase(morning: morning, calendar: calendar)
                let samples = night(
                    Array(repeating: awake, count: 10)
                        + Array(repeating: deep, count: 4)
                        + Array(repeating: awake, count: 10),
                    from: base, spacing: 60)

                let session = try await AnalyzeSleepUseCase(
                    biometricRepository: OvernightBiometricStore(samples: samples),
                    sleepRepository: sleepRepository,
                    strainRepository: GRDBStrainRepository(db: db),
                    userProfileRepository: GRDBUserProfileRepository(db: db),
                    motionRepository: FixtureMotionEpochRepository()
                ).execute(for: morning)

                assertTest(
                    session?.startTime == base.addingTimeInterval(18_000),
                    "A strap night begins where its first sustained run of sleep begins, not where the "
                        + "read window opened — five hours of an awake strap at the front are not part of "
                        + "the night (got \(session.map { "\($0.startTime.timeIntervalSince(base))" } ?? "nil") s in)")
                assertTest(
                    session?.endTime == base.addingTimeInterval(25_170),
                    "…and it ends on the last quiet **window's** own edge — the motion recorder's "
                        + "30-second grid rounds the final sample up to 25,170 rather than stopping at "
                        + "the sample's 25,140 "
                        + "(got \(session.map { "\($0.endTime.timeIntervalSince(base))" } ?? "nil") s in)")
                assertTest(
                    session?.deepSleepSeconds == 3_600,
                    "…and the deep block is counted in the recorder's own 30-second windows: the "
                        + "fixture puts one sample a minute across two hours, so 120 windows are deep "
                        + "and each contributes 30 s — 3,600 s, not the 120 s the old "
                        + "30-samples-is-one-epoch assumption reported for the same two hours "
                        + "(got \(session.map { "\($0.deepSleepSeconds)" } ?? "nil") s)")
                assertTest(
                    session?.awakeSeconds == 0 && session?.disturbanceCount == 0,
                    "…and the twenty awake epochs outside the span contribute **nothing**, to the awake "
                        + "total or to the disturbance count — which is one guard and not two, since a "
                        + "disturbance is a counted awake epoch and one that was never in the night cannot "
                        + "disturb it (got \(session.map { "\($0.awakeSeconds) s, \($0.disturbanceCount ?? -1) events" } ?? "nil"))")
                assertTest(
                    session.map {
                        $0.lightSleepSeconds + $0.deepSleepSeconds + $0.remSleepSeconds + $0.awakeSeconds
                            == 120 * 30
                    } ?? false,
                    "…and the four sums account for exactly the retained 30-second windows, once each — "
                        + "120 windows spanning the fixture's two hours. This is "
                        + "the assertion that fails if the span is trimmed and the sums are not: the "
                        + "`asleep + awake = DURATION` identity the sleep detail screen prints is built on "
                        + "those two moving together")
            } catch {
                assertTest(false, "The onset trim threw: \(error)")
            }

            // ── No motion is no night ────────────────────────────────────────────────────────────
            //
            // **This block used to assert the opposite, and the inversion is the owner's ruling.**
            // It said a night carrying no accelerometer was still detected from heart rate alone. A
            // heart rate cannot tell sleep from lying still awake — the stager's own note says a
            // still, wakeful person classifies as asleep — so that rule turned a night that never
            // happened into a session. Onset now reads the motion recorder's 30-second epochs; a
            // window it never filled, or one whose motion never settles, is an absent night.
            do {
                let calendar = Calendar.current
                let morning = calendar.startOfDay(for: Date())
                let base = Self.nightBase(morning: morning, calendar: calendar)

                // The same ten/four/ten shape, built with no `accelerometer*` argument at all — which
                // is every sample the live `0x2A37` path produces.
                let withoutMotion: [BiometricSample] = [awake, awake, awake, awake, awake, awake, awake,
                    awake, awake, awake, deep, deep, deep, deep, awake, awake, awake, awake, awake, awake,
                    awake, awake, awake, awake]
                    .enumerated()
                    .flatMap { epoch, kind in
                        (0..<30).map { offset in
                            BiometricSample(
                                timestamp: base.addingTimeInterval(
                                    Double(epoch * 30 + offset) * 60),
                                heartRate: kind.heartRate)
                        }
                    }
                assertTest(
                    withoutMotion.allSatisfy { $0.accelerationMagnitude == nil },
                    "The fixture's samples carry no accelerometer, as the live path's do — so the "
                        + "motion signal has to come from the recorder rather than from these rows")

                for (label, repository) in [
                    ("no motion recorded", FixtureMotionEpochRepository(epochs: [])),
                    ("motion never settles", FixtureMotionEpochRepository(magnitude: 1.5)),
                ] {
                    let db = LocalDatabaseManager(inMemory: true)
                    let sleepRepository = GRDBSleepRepository(db: db)
                    let session = try await AnalyzeSleepUseCase(
                        biometricRepository: OvernightBiometricStore(samples: withoutMotion),
                        sleepRepository: sleepRepository,
                        strainRepository: GRDBStrainRepository(db: db),
                        userProfileRepository: GRDBUserProfileRepository(db: db),
                        motionRepository: repository
                    ).execute(for: morning)
                    let stored = try await sleepRepository.getSleepSession(for: morning)
                    assertTest(
                        session == nil && stored == nil,
                        "\(label): a low heart rate is **not a night** — no session is returned and "
                            + "nothing is written, because the one signal that separates sleep from "
                            + "lying still awake is missing or never quiet")
                }
            } catch {
                assertTest(false, "The no-motion fixtures threw: \(error)")
            }

            // ── The night the phone was away for, after an evening it was not ────────────────────────
            //
            // **The overnight failure of 2026-10-26/27, as a fixture.** A phone connected for two
            // evening hours records `R21` epochs and then leaves; the strap banks no `R21` at all, so
            // the rest of the night exists only as `R18` samples. The first version of the sample
            // spine was chosen for the *whole* window — samples only when no motion epoch existed
            // anywhere — so those two evening hours silenced thirteen hours of the only stillness
            // evidence there was, and the night was refused. The three cases below are the rule, its
            // two sources, and the refusal that must survive them.
            do {
                let calendar = Calendar.current
                let morning = calendar.startOfDay(for: Date())
                let base = Self.nightBase(morning: morning, calendar: calendar)          // 21:00
                let bedtime = base.addingTimeInterval(2 * 3_600)                         // 23:00

                // One sample a second, the drain's own rate: moving (HR 80, a wrist that turns every
                // second) until bedtime, then still (HR 45, a wrist that does not) until 07:00.
                let samples: [BiometricSample] = (0..<(10 * 3_600)).map { second in
                    let timestamp = base.addingTimeInterval(Double(second))
                    let asleep = timestamp >= bedtime
                    return BiometricSample(
                        timestamp: timestamp,
                        heartRate: asleep ? 45 : 80,
                        accelerometerX: asleep ? 1.0 : (second.isMultiple(of: 2) ? 2.0 : 2.6),
                        accelerometerY: 0,
                        accelerometerZ: 0)
                }

                // `R21` exists for the two hours the phone was connected, and every epoch in it is
                // awake — which is the trap: presence is not coverage.
                let eveningEpochs = stride(from: 0.0, to: 2 * 3_600.0, by: 30.0).map { offset in
                    MotionEpoch(
                        start: base.addingTimeInterval(offset),
                        end: base.addingTimeInterval(offset + 30),
                        meanMagnitudeG: 1.5,
                        maxMagnitudeG: 1.6,
                        sampleCount: 3_000)
                }

                func classify(
                    motion: FixtureMotionEpochRepository, samples: [BiometricSample]
                ) async throws -> SleepSession? {
                    let db = LocalDatabaseManager(inMemory: true)
                    return try await AnalyzeSleepUseCase(
                        biometricRepository: OvernightBiometricStore(samples: samples),
                        sleepRepository: GRDBSleepRepository(db: db),
                        strainRepository: GRDBStrainRepository(db: db),
                        userProfileRepository: GRDBUserProfileRepository(db: db),
                        motionRepository: motion
                    ).execute(for: morning)
                }

                let eveningOnly = try await classify(
                    motion: FixtureMotionEpochRepository(epochs: eveningEpochs), samples: samples)
                assertTest(
                    eveningOnly != nil,
                    "A night whose phone was connected for two evening hours and away for the rest is "
                        + "**found** — the evening's motion epochs describe the evening, not the night")
                assertTest(
                    abs((eveningOnly?.startTime.timeIntervalSince(bedtime) ?? -1)) < 60,
                    "…and it begins where the wrist actually stopped moving, not at the motion "
                        + "recorder's last epoch "
                        + "(got \(eveningOnly.map { "\($0.startTime.timeIntervalSince(base))" } ?? "nil") s in)")
                assertTest(
                    eveningOnly?.stillnessSpine == .samples,
                    "…and the row records `samples`: the night itself was carried by `R18`, and the "
                        + "evening's `R21` epochs are not part of it "
                        + "(got \(eveningOnly?.stillnessSpine?.rawValue ?? "nil"))")

                // A night that really does straddle both: the phone stayed connected for the first
                // four hours after bedtime, so those windows are `R21` and the rest are `R18`.
                let firstHalf = stride(from: 2 * 3_600.0, to: 6 * 3_600.0, by: 30.0).map { offset in
                    MotionEpoch(
                        start: base.addingTimeInterval(offset),
                        end: base.addingTimeInterval(offset + 30),
                        meanMagnitudeG: 1.0,
                        maxMagnitudeG: 1.1,
                        sampleCount: 3_000)
                }
                let straddled = try await classify(
                    motion: FixtureMotionEpochRepository(epochs: eveningEpochs + firstHalf),
                    samples: samples)
                assertTest(
                    straddled?.stillnessSpine == .merged,
                    "A night with `R21` windows inside it and `R18` windows beside them is `merged`, "
                        + "which is the only spelling that tells a reader both sensors carried it "
                        + "(got \(straddled?.stillnessSpine?.rawValue ?? "nil"))")

                let away = try await classify(
                    motion: FixtureMotionEpochRepository(epochs: []), samples: samples)
                assertTest(
                    away != nil && away?.stillnessSpine == .samples,
                    "The same night with the phone away throughout is `samples`, and is still a night "
                        + "— this is the case the sample spine was written for "
                        + "(got \(away?.stillnessSpine?.rawValue ?? "nil"))")

                // The refusal is unchanged: strip the accelerometer and the evening's motion epochs
                // are all there is, so no run of stillness exists and nothing is written. If this
                // ever returns a session, the merge has become "a heart rate is enough".
                let heartRateOnly = try await classify(
                    motion: FixtureMotionEpochRepository(epochs: eveningEpochs),
                    samples: samples.map {
                        BiometricSample(timestamp: $0.timestamp, heartRate: $0.heartRate)
                    })
                assertTest(
                    heartRateOnly == nil,
                    "…and a heart rate alone is still **not a night**, even when motion records exist "
                        + "for part of the window: the merge adds evidence, it does not replace the rule")
            } catch {
                assertTest(false, "The phone-away fixtures threw: \(error)")
            }

            // ── A window with no sustained run is absent, and writes nothing ─────────────────────────
            //
            // The user's ruling for the strap path: a night the classifier never saw a run in is
            // **stored as nothing**, matching the shape `minimumEpochSamples` already establishes. Both
            // fixtures below are near misses rather than empty windows, so they test the threshold and
            // not the absence of samples — and each gets its own database, because a shared one would let
            // the previous block's row answer the read.
            do {
                let calendar = Calendar.current
                let morning = calendar.startOfDay(for: Date())
                let base = Self.nightBase(morning: morning, calendar: calendar)

                func store(_ samples: [BiometricSample]) async throws -> SleepSession? {
                    let db = LocalDatabaseManager(inMemory: true)
                    let sleepRepository = GRDBSleepRepository(db: db)
                    let session = try await AnalyzeSleepUseCase(
                        biometricRepository: OvernightBiometricStore(samples: samples),
                        sleepRepository: sleepRepository,
                        strainRepository: GRDBStrainRepository(db: db),
                        userProfileRepository: GRDBUserProfileRepository(db: db),
                    motionRepository: FixtureMotionEpochRepository()
                    ).execute(for: morning)
                    // Read back rather than trusting the return value: "wrote nothing" is a claim about
                    // the table, and the optional is only a claim about the call.
                    let stored = try await sleepRepository.getSleepSession(for: morning)
                    assertTest(
                        (session == nil) == (stored == nil),
                        "A refused night's return value and its row agree — no session is returned and "
                            + "nothing is written, so no reader can find a night the classifier denied")
                    return session
                }

                // Three single-epoch doze-offs ten seconds apart, so each spans 290 s against the 600 a
                // run needs. Separated by awake epochs, so none of them chains into a longer run.
                let dozeOffs: [(heartRate: Int, accel: Double)] = [
                    awake, awake, deep, awake, awake, deep, awake, awake, deep, awake, awake, awake,
                ]
                assertTest(
                    try await store(night(dozeOffs, from: base, spacing: 10)) == nil,
                    "A window holding three separate 290-second doze-offs holds no run a night can be "
                        + "built from, so the strap reports no night at all rather than one spanning them")
                assertTest(
                    try await store(night(Array(repeating: awake, count: 12), from: base, spacing: 60))
                        == nil,
                    "…and a strap worn all evening without sleeping is absent for the same reason, which "
                        + "is the case a boundary taken from the samples would have called a twelve-hour "
                        + "night of wake")
            } catch {
                assertTest(false, "The onset absence rule threw: \(error)")
            }
        }

        // ── The data-edge verdict, which is what decides whether a night may still grow ─────────────
        //
        // **The rule is a hole test rather than an "anything after" test**, and the difference is a
        // night frozen at a fragment: a classifier run that overlaps a drain sees a few live epochs
        // past the night's end, and under the old test that was evidence of a wake.
        let nightEnd = Date(timeIntervalSince1970: 1_800_000_000)
        let grace: TimeInterval = SleepReclassification.extensionGraceSeconds

        assertTest(grace == 600,
                   "The grace is the classifier's own onset threshold — data within ten minutes of a "
                       + "night's end is data the night may still be growing into")

        assertTest(
            SleepOnsetMath.endsAtDataEdge(nightEnd: nightEnd, laterEpochStarts: [], grace: grace),
            "Nothing after the night means the evidence ended with it, so the night may still grow")

        assertTest(
            !SleepOnsetMath.endsAtDataEdge(
                nightEnd: nightEnd,
                laterEpochStarts: [nightEnd.addingTimeInterval(60), nightEnd.addingTimeInterval(300)],
                grace: grace),
            "…and evidence that resumes inside the grace is that evidence continuing, so this night "
                + "ended at a wake")

        assertTest(
            SleepOnsetMath.endsAtDataEdge(
                nightEnd: nightEnd,
                laterEpochStarts: [nightEnd.addingTimeInterval(20 * 60)],
                grace: grace),
            "…while evidence that resumes twenty minutes later is a hole, not a wake — the night's "
                + "coverage stopped where it ended and a later drain may fill the gap")

        assertTest(
            !SleepOnsetMath.endsAtDataEdge(
                nightEnd: nightEnd,
                laterEpochStarts: [nightEnd.addingTimeInterval(4 * 3600), nightEnd.addingTimeInterval(60)],
                grace: grace),
            "The **nearest** later epoch decides, not the farthest: a live tail hours away does not "
                + "outvote evidence that resumed a minute after the end, and the input is a set rather "
                + "than a sequence, so its order changes nothing")

        // ── A night too short to be a night is provisional ──────────────────────────────────────────
        //
        // Measured 2026-10-31: an hour of stillness before bed, closed by the movement of getting into
        // it, was stored as the night — and because it was trimmed at a wake the rule made it final,
        // so the seven hours the next drain delivered never re-ran. The floor below is the fix, and
        // these are the assertions that fail if it moves: the same wake verdict and the same input
        // edge must answer differently for a short night than for a long one.
        let midnight = Date(timeIntervalSince1970: 1_790_000_000)
        let shortStart = midnight
        let shortEnd = midnight.addingTimeInterval(61 * 60)
        let longStart = midnight
        let longEnd = midnight.addingTimeInterval(7 * 3600)
        // The watermark is the moment the fragment was written, the edge is the morning drain's input.
        let writtenAt = shortEnd.addingTimeInterval(4 * 3600)
        let laterInput = shortEnd.addingTimeInterval(8 * 3600)

        assertTest(
            SleepReclassification.isOwed(
                watermark: writtenAt, inputEdge: laterInput, nightEnd: shortEnd,
                endedAtDataEdge: false, nightStart: shortStart),
            "A 61-minute night trimmed at a wake is **not final**: input arriving past its grace "
                + "reopens the day, which is what the morning drain that found the real sleep had to "
                + "be able to do")
        assertTest(
            !SleepReclassification.isOwed(
                watermark: writtenAt, inputEdge: laterInput, nightEnd: longEnd,
                endedAtDataEdge: false, nightStart: longStart),
            "…while a seven-hour night with the same verdict and the same later input stays final, so "
                + "the morning churn the watermark rule exists to stop does not come back")
        assertTest(
            SleepReclassification.provisionalNightSeconds == 2 * 3600,
            "The floor is two hours — a night under it is a mis-detection far more often than a short "
                + "night, and the app already has a table for naps")
        assertTest(
            !SleepReclassification.isOwed(
                watermark: laterInput, inputEdge: laterInput, nightEnd: shortEnd,
                endedAtDataEdge: false, nightStart: shortStart),
            "…and a short night with no new input is still not re-run: the provisional rule widens "
                + "*what counts as unfinished*, not *when the analyzer runs*")

        // ── A fragment longer than the floor, classified at the edge of its evidence ────────────────
        //
        // The floor above is a duration, and it leaves a night that is already over two hours old
        // with no way back. That is not a hypothetical shape: `DrainCoordinator` runs a drain from
        // every `.connected` transition and every foreground, and each one classifies the night. A
        // run that happens mid-night records a watermark at its own end, so `endedAtDataEdge` sees a
        // stir within the grace and calls it a wake. The row's watermark is the fact that separates
        // the two: input **stopping** at the end is the edge of the evidence, while input
        // **continuing** past it is a wake the classifier saw.
        let edgeStart = midnight
        let edgeEnd = midnight.addingTimeInterval(3 * 3600)
        let seenAtTheEdge = edgeEnd.addingTimeInterval(30)
        assertTest(
            SleepReclassification.endedAtItsOwnEvidenceEdge(
                watermark: seenAtTheEdge, nightEnd: edgeEnd),
            "A watermark at the night's own end — here one epoch later — is that night's evidence "
                + "edge: the classification ran while the night was still being recorded")
        assertTest(
            !SleepReclassification.endedAtItsOwnEvidenceEdge(
                watermark: edgeEnd.addingTimeInterval(2 * 3600), nightEnd: edgeEnd),
            "…and a watermark two hours after the end is the opposite fact, not an edge: the "
                + "classifier saw awake input past the night and closed it anyway. A one-sided "
                + "comparison would call every later instant an edge")
        assertTest(
            SleepReclassification.isOwed(
                watermark: seenAtTheEdge, inputEdge: edgeEnd.addingTimeInterval(5 * 3600),
                nightEnd: edgeEnd, endedAtDataEdge: false, nightStart: edgeStart),
            "A three-hour fragment — above the two-hour floor, so the floor cannot reopen it — that "
                + "ended at its own evidence edge **is owed** another classification, which is the "
                + "hole the duration floor left")
        assertTest(
            !SleepReclassification.isOwed(
                watermark: edgeEnd.addingTimeInterval(2 * 3600),
                inputEdge: edgeEnd.addingTimeInterval(5 * 3600),
                nightEnd: edgeEnd, endedAtDataEdge: false, nightStart: edgeStart),
            "…while the same fragment whose row saw two further hours of input stays final, so the "
                + "morning churn the watermark rule exists to stop does not come back")
        assertTest(
            SleepReclassification.endedAtItsOwnEvidenceEdge(
                watermark: edgeEnd.addingTimeInterval(SleepReclassification.extensionGraceSeconds),
                nightEnd: edgeEnd),
            "…and the edge is inclusive at the grace itself, the boundary the branch is written on")
        // **The pull-down.** A forced run is the reader saying *recompute this*, so it answers `true`
        // even when the row is current and even when there is no input edge at all — which is the
        // whole difference between swiping down and waiting for a foreground.
        assertTest(
            SleepReclassification.isOwed(
                watermark: laterInput, inputEdge: nil, nightEnd: longEnd,
                endedAtDataEdge: false, nightStart: longStart, force: true),
            "A forced re-classification runs even with no input edge to compare against, which is the "
                + "case a phone with nothing in the window still has a pull-down for")
        assertTest(
            SleepReclassification.isOwed(
                watermark: laterInput, inputEdge: laterInput, nightEnd: longEnd,
                endedAtDataEdge: false, nightStart: longStart, force: true),
            "…and even over a row the freshness rule would call current, which is what the swipe is "
                + "for: the gate answers *has input arrived*, never *is the night right*")
        assertTest(
            !SleepReclassification.isOwed(
                watermark: laterInput, inputEdge: nil, nightEnd: longEnd,
                endedAtDataEdge: false, nightStart: longStart),
            "…while the same row without the force is still not re-run, so the control's effect is the "
                + "control and not a change to the automatic rule")
    }
}
