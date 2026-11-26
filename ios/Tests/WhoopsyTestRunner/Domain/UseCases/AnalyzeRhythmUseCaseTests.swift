import Foundation
import Whoopsy

// MARK: - The rhythm check's window

/// `AnalyzeRhythmUseCase` against a real in-memory database: the newest stored night, the 24-hour
/// fallback, and the absence when neither has enough beats.
enum AnalyzeRhythmUseCaseTests {
    static func run() async throws {
        // A whole-second instant, because GRDB stores `Date` at millisecond precision: a `Date()`
        // carrying sub-millisecond fractions would read back a hair different and make the span
        // assertion below a test of the storage precision rather than of the window rule.
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        func makeCase() -> (
            biometrics: GRDBBiometricRepository,
            sleeps: GRDBSleepRepository,
            useCase: AnalyzeRhythmUseCase
        ) {
            let db = LocalDatabaseManager(inMemory: true)
            let biometrics = GRDBBiometricRepository(db: db)
            let sleeps = GRDBSleepRepository(db: db)
            return (
                biometrics,
                sleeps,
                AnalyzeRhythmUseCase(
                    biometricRepository: biometrics, sleepRepository: sleeps)
            )
        }

        func run(_ count: Int, interval: Double = 900) -> [Double] {
            Array(repeating: interval, count: count)
        }

        // MARK: The night

        do {
            let (biometrics, sleeps, useCase) = makeCase()
            let nightStart = now.addingTimeInterval(-8 * 3600)
            let nightEnd = now.addingTimeInterval(-1 * 3600)
            try await sleeps.saveSleepSession(
                SleepSession(
                    date: now.startOfDay, startTime: nightStart, endTime: nightEnd))
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: nightEnd.addingTimeInterval(-600),
                    heartRate: 60, rrIntervalsMs: run(70))
            ])

            guard let check = try await useCase.execute(now: now) else {
                assertTest(false, "A stored night with 70 beats produces a check")
                return
            }
            assertTest(check.isFromSleep, "The window is the night, not the fallback")
            assertTest(
                check.windowStart == nightEnd.addingTimeInterval(-30 * 60)
                    && check.windowEnd == nightEnd,
                "…and it is the last thirty minutes of the session, not its whole span")
            assertTest(
                check.intervalCount == 70 && check.meanHeartRate == 67,
                "The check carries the strip's intervals and rate")
        }

        // MARK: The 30-minute fallback

        do {
            let (biometrics, _, useCase) = makeCase()
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: now.addingTimeInterval(-600),
                    heartRate: 60, rrIntervalsMs: run(70))
            ])
            guard let check = try await useCase.execute(now: now) else {
                assertTest(false, "Samples with no stored night still produce a check")
                return
            }
            assertTest(!check.isFromSleep, "With no night the window is the last half hour")
            assertTest(
                check.windowEnd == now
                    && check.windowStart == now.addingTimeInterval(-30 * 60),
                "…ending at the instant the check was asked for and starting thirty minutes before it")
        }

        // MARK: A thin night falls through to the day

        do {
            let (biometrics, sleeps, useCase) = makeCase()
            let nightStart = now.addingTimeInterval(-8 * 3600)
            let nightEnd = now.addingTimeInterval(-1 * 3600)
            try await sleeps.saveSleepSession(
                SleepSession(
                    date: now.startOfDay, startTime: nightStart, endTime: nightEnd))
            // Ten intervals early in the night — below the floor, and outside the strip the check
            // reads anyway.
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: nightStart.addingTimeInterval(60),
                    heartRate: 60, rrIntervalsMs: run(10))
            ])
            // Seventy intervals ten minutes ago, the only beats in the day's half-hour strip.
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: now.addingTimeInterval(-10 * 60),
                    heartRate: 60, rrIntervalsMs: run(70))
            ])

            guard let check = try await useCase.execute(now: now) else {
                assertTest(false, "A thin night with a measured day falls through to the day")
                return
            }
            assertTest(
                !check.isFromSleep,
                "A night that cannot support a check does not hide the day that can")
            assertTest(
                check.intervalCount == 70,
                "The fallback reads its own half-hour strip rather than the night's beats "
                    + "(got \(check.intervalCount))")
        }

        // MARK: A long night is read as its last half hour

        do {
            let (biometrics, sleeps, useCase) = makeCase()
            let nightStart = now.addingTimeInterval(-8 * 3600)
            let nightEnd = now.addingTimeInterval(-1 * 3600)
            try await sleeps.saveSleepSession(
                SleepSession(
                    date: now.startOfDay, startTime: nightStart, endTime: nightEnd))
            // A long run an hour in, and a short one ten minutes before wake.
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: nightStart.addingTimeInterval(3_600),
                    heartRate: 60, rrIntervalsMs: run(200)),
                BiometricSample(
                    timestamp: nightEnd.addingTimeInterval(-600),
                    heartRate: 60, rrIntervalsMs: run(70)),
            ])

            guard let check = try await useCase.execute(now: now) else {
                assertTest(false, "The last half hour of a long night produces a check")
                return
            }
            assertTest(
                check.isFromSleep && check.intervalCount == 70,
                "Only the last thirty minutes of a long night are read — the early run is outside "
                    + "the strip (got \(check.intervalCount) of 270 available)")
            assertTest(
                check.windowStart == nightEnd.addingTimeInterval(-30 * 60),
                "…and the window says so rather than claiming the whole night")
        }

        // MARK: Nothing

        do {
            let (_, _, useCase) = makeCase()
            let check = try await useCase.execute(now: now)
            assertTest(check == nil, "No sleep and no beats is an absence, not a zeroed check")
        }
    }
}
