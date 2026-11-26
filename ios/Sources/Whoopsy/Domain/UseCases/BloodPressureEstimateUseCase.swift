import Foundation

/// Fits the owner's cuff readings into a personal calibration and reads it at today's resting rate —
/// see `BloodPressureMath` for the model and `BloodPressureEstimate` for what the card draws.
///
/// **The pairing is the only database rule here, and it is a morning rule.** Each reading is paired
/// with the `recoveries` row for `startOfDay(measuredAt)` — the night that ended that morning — not
/// with the day before or after. A row pairs only when it holds a measurement (`hasMeasurement`) and
/// a positive resting rate: the export carries no R-R series, so an imported day is a measurement of
/// other things and must not contribute a resting rate the night did not measure. Pairing is
/// recomputed on every call and stored nowhere, so a reading entered before its morning's row exists
/// starts counting as soon as the row lands.
///
/// **The day key is the app's own `Date.startOfDay`, not an injected calendar.** `recoveries.date` is
/// stored and read through that same local-day snap, so a caller handing this use case a differently
/// configured calendar would group two readings one way and query the table another — the pairing
/// would silently empty. The estimator inherits the database's convention instead.
public final class BloodPressureEstimateUseCase: Sendable {
    private let readingRepository: any BloodPressureRepository
    private let recoveryRepository: any RecoveryRepository

    public init(
        readingRepository: any BloodPressureRepository,
        recoveryRepository: any RecoveryRepository
    ) {
        self.readingRepository = readingRepository
        self.recoveryRepository = recoveryRepository
    }

    /// Everything the card needs, for `today`'s morning.
    ///
    /// `today` is a parameter rather than an assumption of `Date()` so the suite can say "the day
    /// after the third reading" without touching the clock — and so a page that asked about a day
    /// would get that day's answer.
    public func execute(today: Date = Date()) async throws -> BloodPressureEstimate {
        let readings = try await readingRepository.readings(from: .distantPast, to: .distantFuture)

        // **An impossible stored row is not a measurement and must not reach the card or the fit.**
        // The entry sheet and the view model both refuse one, so a row outside the band can only
        // come from a hand-edited or older database — and drawing `300/80` as `LAST CUFF`, or letting
        // it drag the mean, would be a fabrication twice over. It stays in the sheet's list so the
        // owner can delete it.
        let plausible = readings.filter {
            BloodPressureMath.isPlausible(systolic: $0.systolic, diastolic: $0.diastolic)
        }

        let latestMeasured = plausible.max { $0.measuredAt < $1.measuredAt }

        // One reading per morning is what pairs: a second reading taken the same morning is the same
        // night, and counting it twice would let three readings in one sitting masquerade as three
        // calibration mornings. The later reading of the morning wins.
        let mornings = Dictionary(grouping: plausible) { $0.measuredAt.startOfDay }
            .compactMap { _, dayReadings in dayReadings.max { $0.measuredAt < $1.measuredAt } }
            .sorted { $0.measuredAt < $1.measuredAt }

        var pairs: [BloodPressureMath.Pair] = []
        var pairedDays: [Date] = []
        for reading in mornings {
            let morning = reading.measuredAt.startOfDay
            guard let recovery = try await recoveryRepository.getRecovery(for: morning),
                  recovery.hasMeasurement,
                  recovery.restingHeartRate > 0 else { continue }
            pairs.append(
                BloodPressureMath.Pair(
                    restingHeartRate: recovery.restingHeartRate,
                    systolic: reading.systolic,
                    diastolic: reading.diastolic))
            pairedDays.append(morning)
        }

        let lastCalibrationDay = pairedDays.last
        var estimate: BloodPressureMath.Estimate?
        var refusal: BloodPressureMath.Refusal?

        switch BloodPressureMath.calibration(from: pairs) {
        case let .failure(reason):
            refusal = reason
        case let .success(calibration):
            // **Today's row only.** The card is titled `TODAY'S ESTIMATE`, so reading yesterday's
            // resting rate would put a yesterday morning behind today's label. A day with no
            // measurement draws a dash and says so.
            let day = today.startOfDay
            if let recovery = try await recoveryRepository.getRecovery(for: day),
               recovery.hasMeasurement,
               recovery.restingHeartRate > 0 {
                switch BloodPressureMath.estimate(
                    calibration, restingHeartRate: recovery.restingHeartRate)
                {
                case let .success(value): estimate = value
                case let .failure(reason): refusal = reason
                }
            } else {
                refusal = .noOvernightReading
            }
        }

        return BloodPressureEstimate(
            latestMeasured: latestMeasured,
            calibrationPairCount: pairs.count,
            requiredPairCount: BloodPressureMath.requiredPairs,
            lastCalibrationDay: lastCalibrationDay,
            calibration: pairs,
            today: today.startOfDay,
            estimate: estimate,
            refusal: refusal,
            isStale: lastCalibrationDay.map {
                BloodPressureMath.isStale(lastCalibrationDay: $0, today: today)
            } ?? false)
    }
}
