import Foundation
import Whoopsy

// MARK: - What the Heart Screener card draws

/// `HeartScreenerViewModel`'s source preference and fallback, without a renderer. The card prefers an
/// ECG because it is a real ECG; the strap's beat-interval check exists so the card is populated when
/// there is none, and an ECG read failure must not take the fallback down with it.
enum HeartScreenerViewModelTests {
    static func run() async throws {
        let now = Date()
        let ecg = ElectrocardiogramReading(
            classification: .sinusRhythm,
            averageHeartRate: 62,
            recordedAt: now.addingTimeInterval(-86_400))

        // A store with an ECG answers the card.
        do {
            let db = LocalDatabaseManager(inMemory: true)
            let model = await MainActor.run {
                HeartScreenerViewModel(
                    electrocardiograms: StubElectrocardiograms(reading: ecg),
                    rhythm: AnalyzeRhythmUseCase(
                        biometricRepository: GRDBBiometricRepository(db: db),
                        sleepRepository: GRDBSleepRepository(db: db)))
            }
            await model.load(now: now)
            let state = await MainActor.run { model.state }
            assertTest(
                state == .electrocardiogram(ecg),
                "An ECG in Apple Health is what the card draws")
        }

        // No ECG, but stored beats: the fallback is the night's/day's check.
        do {
            let db = LocalDatabaseManager(inMemory: true)
            let biometrics = GRDBBiometricRepository(db: db)
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: now.addingTimeInterval(-600), heartRate: 60,
                    rrIntervalsMs: Array(repeating: 900.0, count: 70))
            ])
            let model = await MainActor.run {
                HeartScreenerViewModel(
                    electrocardiograms: StubElectrocardiograms(reading: nil),
                    rhythm: AnalyzeRhythmUseCase(
                        biometricRepository: biometrics,
                        sleepRepository: GRDBSleepRepository(db: db)))
            }
            await model.load(now: now)
            let state = await MainActor.run { model.state }
            if case let .rhythm(check) = state {
                assertTest(
                    !check.isFromSleep && check.intervalCount == 70,
                    "With no ECG the card draws the strap's beat-interval check")
            } else {
                assertTest(false, "No ECG with stored beats must draw the rhythm check, got \(state)")
            }
        }

        // A failed ECG read does not take the fallback down.
        do {
            let db = LocalDatabaseManager(inMemory: true)
            let biometrics = GRDBBiometricRepository(db: db)
            try await biometrics.saveSamples([
                BiometricSample(
                    timestamp: now.addingTimeInterval(-600), heartRate: 60,
                    rrIntervalsMs: Array(repeating: 900.0, count: 70))
            ])
            let model = await MainActor.run {
                HeartScreenerViewModel(
                    electrocardiograms: StubElectrocardiograms(
                        reading: nil, shouldFail: true),
                    rhythm: AnalyzeRhythmUseCase(
                        biometricRepository: biometrics,
                        sleepRepository: GRDBSleepRepository(db: db)))
            }
            await model.load(now: now)
            let state = await MainActor.run { model.state }
            if case .rhythm = state {
                assertTest(true, "An ECG read failure falls through to the beat-interval check")
            } else {
                assertTest(false, "A failing ECG read must not blank a card the strap can fill, got \(state)")
            }
        }

        // Neither source.
        do {
            let db = LocalDatabaseManager(inMemory: true)
            let model = await MainActor.run {
                HeartScreenerViewModel(
                    electrocardiograms: StubElectrocardiograms(reading: nil),
                    rhythm: AnalyzeRhythmUseCase(
                        biometricRepository: GRDBBiometricRepository(db: db),
                        sleepRepository: GRDBSleepRepository(db: db)))
            }
            await model.load(now: now)
            let state = await MainActor.run { model.state }
            assertTest(
                state == .unavailable,
                "No ECG and no beats is unavailable, not a zeroed check")
        }
    }
}

private struct StubFailure: Error {}

private struct StubElectrocardiograms: ElectrocardiogramRepository {
    let reading: ElectrocardiogramReading?
    var shouldFail = false

    func latest() async throws -> ElectrocardiogramReading? {
        if shouldFail { throw StubFailure() }
        return reading
    }
}
