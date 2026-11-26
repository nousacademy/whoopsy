import Foundation
import Whoopsy

// MARK: - The morning pairing and the estimate's states

/// `BloodPressureEstimateUseCase` against a real in-memory database: the pairing rule, the two
/// absence states, and the staleness flag. The math itself is `BloodPressureMathTests`' subject.
enum BloodPressureEstimateUseCaseTests {
    static func run() async throws {
        // The day key is the app's own local one (`Date.startOfDay`, which `recoveries.date` is
        // stored through), so the fixtures use the same calendar rather than a UTC one that would
        // group readings by a boundary the table does not snap them to.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        func morning(_ offset: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            return calendar.date(byAdding: .hour, value: 7, to: day)!
        }

        // MARK: No readings

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: GRDBBloodPressureRepository(db: db),
                recoveryRepository: GRDBRecoveryRepository(db: db))
            let report = try await useCase.execute(today: today)
            assertTest(report.latestMeasured == nil, "No readings means no measured value")
            assertTest(report.calibrationPairCount == 0, "…and no paired morning")
            assertTest(report.estimate == nil, "…and no estimate")
            switch report.refusal {
            case .tooFewPairs(required: 3):
                assertTest(true, "…and the refusal names the three mornings still needed")
            default:
                assertTest(false, "An empty table must refuse as too few pairs")
            }
        }

        // MARK: Three paired mornings, today measured

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            for (offset, rate) in [(-3, 50), (-2, 55), (-1, 60)] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: rate))
                try await readings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }
            // Today's row is the estimate's input, not a calibration pair unless a reading exists.
            try await recoveries.saveRecovery(
                RecoveryMetric(
                    date: morning(0), score: 70, hrvValueMs: 60, restingHeartRate: 58))

            let report = try await useCase.execute(today: today)
            assertTest(report.calibrationPairCount == 3, "Three mornings paired")
            assertTest(
                report.calibration.map(\.restingHeartRate) == [50, 55, 60],
                "Each reading paired with its own morning's rate (got \(report.calibration.map(\.restingHeartRate)))")
            assertTest(report.estimate?.systolic == 120, "A flat calibration estimates its mean")
            assertTest(
                report.estimate?.systolicError == 10 && report.estimate?.diastolicError == 6,
                "…and carries the floored error bar")
            assertTest(!report.isStale, "A calibration one day old is current")
        }

        // MARK: Today has no measured row

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            for (offset, rate) in [(-3, 50), (-2, 55), (-1, 60)] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: rate))
                try await readings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }
            // A reading today with no recovery row: it is measured, but there is no rate to read
            // the line at.
            try await readings.save(
                BloodPressureReading(
                    id: "today", measuredAt: morning(0), systolic: 126, diastolic: 84))

            let report = try await useCase.execute(today: today)
            assertTest(report.calibrationPairCount == 3, "The calibration still reports three")
            assertTest(
                report.latestMeasured?.id == "today",
                "The unpaired reading is still the latest measured one")
            assertTest(report.estimate == nil, "…but there is no estimate without today's rate")
            switch report.refusal {
            case .noOvernightReading:
                assertTest(true, "…and the refusal is the missing overnight row")
            default:
                assertTest(false, "A missing today row must refuse as no overnight reading")
            }
        }

        // MARK: A placeholder or zero-rate row does not pair

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            // The middle morning stores a placeholder (no HRV) — a row an older build could write.
            for (offset, rate, hrv) in [(-3, 50, 60.0), (-2, 55, 0.0), (-1, 60, 60.0)] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 0, hrvValueMs: hrv,
                        restingHeartRate: rate))
                try await readings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }
            let placeholder = try await useCase.execute(today: today)
            assertTest(
                placeholder.calibrationPairCount == 2,
                "A row with no measurement does not contribute a resting rate (paired: \(placeholder.calibrationPairCount))")

            // The same on a zero resting rate, with a measured HRV.
            let second = LocalDatabaseManager(inMemory: true)
            let secondReadings = GRDBBloodPressureRepository(db: second)
            let secondRecoveries = GRDBRecoveryRepository(db: second)
            let secondUseCase = BloodPressureEstimateUseCase(
                readingRepository: secondReadings, recoveryRepository: secondRecoveries)
            for (offset, rate) in [(-3, 50), (-2, 0), (-1, 60)] {
                try await secondRecoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: rate))
                try await secondReadings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }
            let zeroRate = try await secondUseCase.execute(today: today)
            assertTest(
                zeroRate.calibrationPairCount == 2,
                "A zero resting rate is an absent reading, not a calibration point (paired: \(zeroRate.calibrationPairCount))")
        }

        // MARK: A second reading on one morning

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            for (offset, rate) in [(-3, 50), (-2, 55), (-1, 60), (0, 58)] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: rate))
            }
            try await readings.save(
                BloodPressureReading(
                    id: "a", measuredAt: morning(-3), systolic: 120, diastolic: 80))
            // Two readings on the middle morning; the later one is the pair.
            try await readings.save(
                BloodPressureReading(
                    id: "b-early", measuredAt: morning(-2), systolic: 120, diastolic: 80))
            try await readings.save(
                BloodPressureReading(
                    id: "b-late", measuredAt: morning(-2).addingTimeInterval(3600),
                    systolic: 130, diastolic: 90))
            try await readings.save(
                BloodPressureReading(
                    id: "c", measuredAt: morning(-1), systolic: 120, diastolic: 80))

            let report = try await useCase.execute(today: today)
            assertTest(report.calibrationPairCount == 3, "Two readings on one morning are one pair")
            assertTest(
                report.calibration.map(\.systolic) == [120, 130, 120],
                "…and the morning's later reading is the point (got \(report.calibration.map(\.systolic)))")
            assertTest(
                report.estimate?.systolic == 123,
                "The later reading moves the mean (got \(report.estimate.map { String($0.systolic) } ?? "nil"))")
        }

        // MARK: Stale calibration

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            for (offset, rate) in [(-42, 50), (-41, 55), (-40, 60), (0, 58)] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: rate))
            }
            for offset in [-42, -41, -40] {
                try await readings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }

            let report = try await useCase.execute(today: today)
            assertTest(report.calibrationPairCount == 3, "The old calibration still pairs")
            assertTest(
                report.estimate != nil,
                "A stale estimate is still computed — the card marks it rather than hiding it")
            assertTest(report.isStale, "…and is flagged stale past the 30-day window")
        }

        // MARK: Two paired mornings

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            for offset in [-2, -1] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: 50 + offset))
                try await readings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }

            let report = try await useCase.execute(today: today)
            assertTest(report.calibrationPairCount == 2, "Two mornings paired")
            assertTest(report.estimate == nil, "…and no estimate before the third")
            if case .tooFewPairs(required: 3) = report.refusal {
                assertTest(true, "…with the third morning named")
            } else {
                assertTest(false, "Two pairs must refuse as too few")
            }
        }

        // MARK: An impossible stored row

        do {
            let db = LocalDatabaseManager(inMemory: true)
            let readings = GRDBBloodPressureRepository(db: db)
            let recoveries = GRDBRecoveryRepository(db: db)
            let useCase = BloodPressureEstimateUseCase(
                readingRepository: readings, recoveryRepository: recoveries)

            for (offset, rate) in [(-2, 50), (-1, 55), (0, 58)] {
                try await recoveries.saveRecovery(
                    RecoveryMetric(
                        date: morning(offset), score: 70, hrvValueMs: 60,
                        restingHeartRate: rate))
                try await readings.save(
                    BloodPressureReading(
                        id: "day\(offset)", measuredAt: morning(offset),
                        systolic: 120, diastolic: 80))
            }
            // A row no writer produces: the sheet and the view model both refuse it, so this can
            // only be a hand-edited or older database. It is stored, listed for deletion, and
            // **not** drawn as the latest measurement or fitted into the calibration.
            try await readings.save(
                BloodPressureReading(
                    id: "impossible", measuredAt: morning(0).addingTimeInterval(3600),
                    systolic: 300, diastolic: 80))

            let report = try await useCase.execute(today: today)
            assertTest(
                report.latestMeasured?.id == "day0",
                "An impossible row is not drawn as the latest measured value (got \(report.latestMeasured?.id ?? "nil"))")
            assertTest(
                report.calibrationPairCount == 3 && report.calibration.map(\.systolic) == [120, 120, 120],
                "…and does not enter the calibration (got \(report.calibration.map(\.systolic)))")
            assertTest(
                report.estimate?.systolic == 120,
                "…so the estimate stays on the measured line (got \(report.estimate.map { String($0.systolic) } ?? "nil"))")
        }
    }
}
