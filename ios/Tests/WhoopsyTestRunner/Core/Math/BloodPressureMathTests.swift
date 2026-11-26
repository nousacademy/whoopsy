import Foundation
import Whoopsy

// MARK: - The blood-pressure model

/// `BloodPressureMath`'s own arithmetic — the ridge prior, the residual floor, the refusal gates and
/// the staleness boundary. Pure, so every claim here is about numbers rather than about a database.
enum BloodPressureMathTests {
    static func run() async throws {
        // **The ridge prior is the thing that makes three points survivable.** These three pairs fit
        // an unshrunk SBP slope of 3.0 and a DBP slope of 2.5 mmHg/bpm; with `λ = 4·Sxx/(n−1)` the
        // slopes are exactly a third of that (n = 3 keeps 1/(1 + 4/2) = 1/3).
        let noisy = [
            BloodPressureMath.Pair(restingHeartRate: 50, systolic: 110, diastolic: 70),
            BloodPressureMath.Pair(restingHeartRate: 55, systolic: 120, diastolic: 80),
            BloodPressureMath.Pair(restingHeartRate: 60, systolic: 140, diastolic: 95),
        ]
        if case let .success(calibration) = BloodPressureMath.calibration(from: noisy) {
            assertTest(calibration.pairCount == 3, "The calibration carries the three paired mornings")
            assertTest(
                abs(calibration.systolicSlope - 1.0) < 1e-9,
                "SBP slope is one third of the OLS slope (got \(calibration.systolicSlope))")
            assertTest(
                abs(calibration.diastolicSlope - 5.0 / 6.0) < 1e-9,
                "DBP slope is one third of the OLS slope (got \(calibration.diastolicSlope))")
            assertTest(
                abs(calibration.meanRestingHeartRate - 55) < 1e-9,
                "…and the mean resting rate is the anchor (got \(calibration.meanRestingHeartRate))")

            // At 65 bpm: SBP 123.333 + 1.0 × 10 = 133.333 → 133; DBP 81.667 + 0.833 × 10 = 90.
            if case let .success(estimate) = BloodPressureMath.estimate(
                calibration, restingHeartRate: 65) {
                assertTest(
                    estimate.systolic == 133 && estimate.diastolic == 90,
                    "The estimate rounds the line to whole mmHg (got \(estimate.systolic)/\(estimate.diastolic))")
                // Residual SDs: 14.72 and 11.96 → 1.96× → 28.85 and 23.44, rounded up.
                assertTest(
                    estimate.systolicError == 29 && estimate.diastolicError == 24,
                    "The error bar follows the residual scatter above the floor (got ±\(estimate.systolicError)/\(estimate.diastolicError))")
            } else {
                assertTest(false, "A plausible calibration at 65 bpm produced an estimate")
            }
        } else {
            assertTest(false, "Three noisy pairs fitted a calibration")
        }

        // Seven pairs keep 6/10 of the OLS slope, which is what "the prior fades" means. The line is
        // y = 2x for SBP and y = x + 30 for DBP, so OLS is 2 and 1 exactly.
        let seven = (0..<7).map { index in
            let heartRate = 50 + index
            return BloodPressureMath.Pair(
                restingHeartRate: heartRate,
                systolic: heartRate * 2,
                diastolic: heartRate + 30)
        }
        if case let .success(calibration) = BloodPressureMath.calibration(from: seven) {
            assertTest(
                abs(calibration.systolicSlope - 1.2) < 1e-9,
                "Seven pairs keep 0.6 of a SBP slope of 2.0 (got \(calibration.systolicSlope))")
            assertTest(
                abs(calibration.diastolicSlope - 0.6) < 1e-9,
                "…and 0.6 of a DBP slope of 1.0 (got \(calibration.diastolicSlope))")
        } else {
            assertTest(false, "Seven pairs fitted a calibration")
        }

        // **Zero residual scatter still gets the literature floor.** A perfectly flat line has an SD
        // of 0, and a displayed ±0 would claim an accuracy no three-morning fit has.
        let flat = [
            BloodPressureMath.Pair(restingHeartRate: 50, systolic: 120, diastolic: 80),
            BloodPressureMath.Pair(restingHeartRate: 55, systolic: 120, diastolic: 80),
            BloodPressureMath.Pair(restingHeartRate: 60, systolic: 120, diastolic: 80),
        ]
        if case let .success(calibration) = BloodPressureMath.calibration(from: flat),
           case let .success(estimate) = BloodPressureMath.estimate(
               calibration, restingHeartRate: 60) {
            assertTest(
                estimate.systolic == 120 && estimate.diastolic == 80,
                "A flat calibration estimates its own mean")
            assertTest(
                estimate.systolicError == 10 && estimate.diastolicError == 6,
                "A zero residual SD is floored at ±10/6, never ±0 (got ±\(estimate.systolicError)/\(estimate.diastolicError))")
        } else {
            assertTest(false, "A flat three-point calibration fitted and estimated")
        }

        // **The refusals are refusals, not clamps.** Fewer than three mornings, identical resting
        // rates, and an estimate outside the plausible band each return a failure a card can explain.
        switch BloodPressureMath.calibration(from: Array(noisy.prefix(2))) {
        case let .failure(.tooFewPairs(required)):
            assertTest(required == 3, "Two pairs refuse with the required count")
        default:
            assertTest(false, "Two pairs must refuse as too few")
        }

        let identicalRates = (0..<3).map {
            BloodPressureMath.Pair(
                restingHeartRate: 52, systolic: 120 + $0, diastolic: 80 + $0)
        }
        switch BloodPressureMath.calibration(from: identicalRates) {
        case .failure(.noRestingHeartRateVariance):
            assertTest(true, "Identical calibration rates have no slope to learn")
        default:
            assertTest(false, "Identical calibration rates must refuse rather than draw a mean")
        }

        let steep = [
            BloodPressureMath.Pair(restingHeartRate: 50, systolic: 180, diastolic: 80),
            BloodPressureMath.Pair(restingHeartRate: 51, systolic: 181, diastolic: 80),
            BloodPressureMath.Pair(restingHeartRate: 52, systolic: 182, diastolic: 80),
        ]
        if case let .success(calibration) = BloodPressureMath.calibration(from: steep) {
            switch BloodPressureMath.estimate(calibration, restingHeartRate: 120) {
            case .failure(.estimateOutsidePlausibleRange):
                assertTest(true, "An estimate above 200 mmHg is refused, not clamped to 200")
            default:
                assertTest(false, "A 204 mmHg estimate must refuse")
            }
            // …and a zero rate is not a reading, so it refuses before any arithmetic.
            switch BloodPressureMath.estimate(calibration, restingHeartRate: 0) {
            case .failure(.noOvernightReading):
                assertTest(true, "A zero resting rate is an absent reading, not a valid input")
            default:
                assertTest(false, "A zero resting rate must refuse")
            }
        } else {
            assertTest(false, "The steep calibration fitted")
        }

        // The entry sheet and the estimator share these bands on purpose.
        assertTest(
            BloodPressureMath.isPlausible(systolic: 70, diastolic: 40)
                && BloodPressureMath.isPlausible(systolic: 200, diastolic: 130),
            "The plausible band includes its own edges")
        assertTest(
            !BloodPressureMath.isPlausible(systolic: 69, diastolic: 80)
                && !BloodPressureMath.isPlausible(systolic: 201, diastolic: 80)
                && !BloodPressureMath.isPlausible(systolic: 120, diastolic: 39)
                && !BloodPressureMath.isPlausible(systolic: 120, diastolic: 131)
                && !BloodPressureMath.isPlausible(systolic: 120, diastolic: 120),
            "…and refuses one outside it, including systolic at or below diastolic")

        // Staleness is a boundary, so both sides of it are pinned against a fixed calendar rather
        // than the machine's.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let calibrationDay = utc.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let dayAt29 = utc.date(byAdding: .day, value: 29, to: calibrationDay)!
        let dayAt30 = utc.date(byAdding: .day, value: 30, to: calibrationDay)!
        let dayAt31 = utc.date(byAdding: .day, value: 31, to: calibrationDay)!
        assertTest(
            !BloodPressureMath.isStale(
                lastCalibrationDay: calibrationDay, today: dayAt30, calendar: utc),
            "A calibration exactly 30 days old is still current")
        assertTest(
            BloodPressureMath.isStale(
                lastCalibrationDay: calibrationDay, today: dayAt31, calendar: utc),
            "A calibration 31 days old is stale")
        assertTest(
            !BloodPressureMath.isStale(
                lastCalibrationDay: calibrationDay, today: dayAt29, calendar: utc),
            "…and 29 days old is not")
    }
}
