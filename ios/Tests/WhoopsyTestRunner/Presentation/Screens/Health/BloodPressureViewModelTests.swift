import Foundation
import Whoopsy

// MARK: - The blood-pressure card's states

/// The six-state mapping and the reload rules, without a renderer. Each state is constructed from a
/// value rather than reached through a view, because the runner has no view to reach it through.
enum BloodPressureViewModelTests {
    static func run() async throws {
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        let reading = BloodPressureReading(
            id: "latest", measuredAt: today.addingTimeInterval(-3600),
            systolic: 126, diastolic: 84)
        let value = BloodPressureMath.Estimate(
            systolic: 118, diastolic: 76, systolicError: 10, diastolicError: 6)

        func report(
            pairs: Int,
            latest: BloodPressureReading?,
            value: BloodPressureMath.Estimate?,
            refusal: BloodPressureMath.Refusal?,
            isStale: Bool = false
        ) -> BloodPressureEstimate {
            BloodPressureEstimate(
                latestMeasured: latest,
                calibrationPairCount: pairs,
                requiredPairCount: 3,
                lastCalibrationDay: pairs > 0 ? today.addingTimeInterval(-86_400) : nil,
                calibration: [],
                today: today,
                estimate: value,
                refusal: refusal,
                isStale: isStale)
        }

        assertTest(
            BloodPressureViewModel.cardState(for: nil) == .unavailable,
            "A failed read is unavailable, not zero readings")
        assertTest(
            BloodPressureViewModel.cardState(
                for: report(pairs: 0, latest: nil, value: nil, refusal: .tooFewPairs(required: 3)))
                == .notCalibrated(paired: 0, required: 3),
            "No reading draws the zero-of-three state")
        assertTest(
            BloodPressureViewModel.cardState(
                for: report(pairs: 1, latest: reading, value: nil, refusal: .tooFewPairs(required: 3)))
                == .calibrating(latest: reading, paired: 1, required: 3),
            "One reading draws the measured value and the progress, never an estimate")
        assertTest(
            BloodPressureViewModel.cardState(
                for: report(pairs: 3, latest: reading, value: value, refusal: nil))
                == .estimated(report(pairs: 3, latest: reading, value: value, refusal: nil)),
            "A value with a current calibration draws the estimate")
        assertTest(
            BloodPressureViewModel.cardState(
                for: report(pairs: 3, latest: reading, value: value, refusal: nil, isStale: true))
                == .stale(report(pairs: 3, latest: reading, value: value, refusal: nil, isStale: true)),
            "The same value past the window draws it marked stale")

        let noOvernight = report(
            pairs: 3, latest: reading, value: nil, refusal: .noOvernightReading)
        assertTest(
            BloodPressureViewModel.cardState(for: noOvernight) == .noOvernight(noOvernight),
            "A missing today row is its own state, not 'too few mornings'")
        let noVariance = report(
            pairs: 3, latest: reading, value: nil, refusal: .noRestingHeartRateVariance)
        assertTest(
            BloodPressureViewModel.cardState(for: noVariance) == .refused(
                reason: .noRestingHeartRateVariance, estimate: noVariance),
            "A zero-variance fit draws its own reason")
        let implausible = report(
            pairs: 3, latest: reading, value: nil, refusal: .estimateOutsidePlausibleRange)
        assertTest(
            BloodPressureViewModel.cardState(for: implausible) == .refused(
                reason: .estimateOutsidePlausibleRange, estimate: implausible),
            "An implausible estimate is refused on the glass too")
        assertTest(
            BloodPressureViewModel.cardState(
                for: report(pairs: 3, latest: reading, value: nil, refusal: nil))
                == .unavailable,
            "A fit with neither value nor reason falls back to unavailable rather than inventing a state")

        // MARK: The live object: load, save, delete

        let db = LocalDatabaseManager(inMemory: true)
        let repository = GRDBBloodPressureRepository(db: db)
        let useCase = BloodPressureEstimateUseCase(
            readingRepository: repository, recoveryRepository: GRDBRecoveryRepository(db: db))
        let model = await MainActor.run {
            BloodPressureViewModel(repository: repository, estimateUseCase: useCase)
        }

        await model.load()
        let loaded = await MainActor.run { model.state }
        assertTest(
            loaded == .notCalibrated(paired: 0, required: 3),
            "An empty database draws zero of three")
        let loadedReadings = await MainActor.run { model.readings }
        assertTest(loadedReadings.isEmpty, "…with no readings listed")

        let saved = await model.save(
            BloodPressureReading(
                id: "live", measuredAt: Date(), systolic: 120, diastolic: 80))
        assertTest(saved, "A plausible reading saves")
        let afterSave = await MainActor.run {
            (model.state, model.readings.count)
        }
        assertTest(afterSave.1 == 1, "…and the sheet's list reloads (got \(afterSave.1))")
        if case let .calibrating(latest, paired, required) = afterSave.0 {
            assertTest(
                latest.id == "live" && paired == 0 && required == 3,
                "…and the card shows the measured value with no paired morning")
        } else {
            assertTest(false, "A saved reading must draw the calibrating state, got \(afterSave.0)")
        }

        let refused = await model.save(
            BloodPressureReading(
                id: "impossible", measuredAt: Date(), systolic: 300, diastolic: 80))
        assertTest(!refused, "An impossible reading is refused at the write as well as the sheet")
        let afterRefusal = await MainActor.run { model.readings.count }
        assertTest(afterRefusal == 1, "…and nothing was stored (got \(afterRefusal))")

        let deleted = await model.delete(id: "live")
        assertTest(deleted, "Deleting a stored reading reports success")
        let afterDelete = await MainActor.run { (model.state, model.readings.count) }
        assertTest(afterDelete.1 == 0, "…and the list is empty again")
        assertTest(
            afterDelete.0 == .notCalibrated(paired: 0, required: 3),
            "…and the card returns to zero of three")

        // A read failure is its own state — claiming zero would be a false statement about data the
        // app simply could not reach.
        let failing = await MainActor.run {
            BloodPressureViewModel(
                repository: FailingBloodPressureRepository(), estimateUseCase: useCase)
        }
        await failing.load()
        let failedState = await MainActor.run { failing.state }
        assertTest(failedState == .unavailable, "A failed read draws unavailable, never zero of three")
    }
}

/// A repository whose every call throws — the state a corrupt or unreadable database would produce.
private struct FailingBloodPressureRepository: BloodPressureRepository {
    struct Failure: Error {}
    func readings(from start: Date, to end: Date) async throws -> [BloodPressureReading] {
        throw Failure()
    }
    func save(_ reading: BloodPressureReading) async throws { throw Failure() }
    func delete(id: String) async throws { throw Failure() }
}
