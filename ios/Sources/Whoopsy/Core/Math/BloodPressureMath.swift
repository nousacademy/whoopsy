import Foundation

/// The model behind the Health tab's **Blood Pressure Insights** estimate.
///
/// **It is a calibration, not a population formula.** WHOOP's MG feature is a server-side estimate
/// built on overnight PPG and a controlled mechanical perturbation, anchored to cuff readings; this
/// app decodes neither the waveform nor the R20 optical record (the 5.0's flash banks only layouts 18
/// and 26), so there is no pulse-transit or morphology input to reproduce it. What this app *can*
/// have is the owner's own cuff: three morning readings, each paired with that morning's stored
/// resting heart rate, define a personal line — `BP = mean(cuff BP) + β (RHR − mean RHR)` — and the
/// estimate is that line read at today's resting rate.
///
/// **Three points cannot support a free line**, so the slope is ridge-shrunk toward zero by
/// `priorPseudoObservations` pseudo-observations at the mean: `λ = k · Sxx / (n − 1)`, hence
/// `β = Sxy / (Sxx + λ)`. Three pairs keep a third of their fitted slope, seven keep 0.6, and the
/// prior fades as pairs accumulate.
///
/// **The error bar is floored, not modelled.** `1.96 × residual standard deviation` is a nominal 95%
/// band on the scatter around the line, and with three pairs that standard deviation has a single
/// degree of freedom — so it is never allowed below `10 / 6 mmHg`, the mean absolute error the
/// uncalibrated cuffless literature reports (Zhang et al. 2021). The floor is the honest claim: a
/// personal fit of three mornings is not a validated instrument.
///
/// Everything here is pure and has no database behind it; `BloodPressureEstimateUseCase` does the
/// pairing and `BloodPressureViewModel` does the drawing. Nothing in this type writes a row.
public enum BloodPressureMath {

    // MARK: - Inputs and outputs

    /// One calibration morning: a cuff reading and the resting rate that night's `recoveries` row
    /// stored. The two are the same morning's — the pairing rule lives in the use case, which is the
    /// only place that can read the recovery row.
    public struct Pair: Equatable, Sendable {
        public let restingHeartRate: Int
        public let systolic: Int
        public let diastolic: Int

        public init(restingHeartRate: Int, systolic: Int, diastolic: Int) {
            self.restingHeartRate = restingHeartRate
            self.systolic = systolic
            self.diastolic = diastolic
        }
    }

    /// A fitted line, for systolic and diastolic separately — the two do not share a slope.
    public struct Calibration: Equatable, Sendable {
        public let pairCount: Int
        public let meanRestingHeartRate: Double
        public let meanSystolic: Double
        public let meanDiastolic: Double
        /// mmHg per bpm, after the ridge prior. Near zero when the pairs carry no usable slope.
        public let systolicSlope: Double
        public let diastolicSlope: Double
        /// The scatter around the fitted line, in mmHg, over `pairCount − 2` degrees of freedom.
        public let systolicResidualStandardDeviation: Double
        public let diastolicResidualStandardDeviation: Double
    }

    /// The estimate and its two half-widths, already rounded for display.
    public struct Estimate: Equatable, Sendable {
        public let systolic: Int
        public let diastolic: Int
        public let systolicError: Int
        public let diastolicError: Int

        public init(systolic: Int, diastolic: Int, systolicError: Int, diastolicError: Int) {
            self.systolic = systolic
            self.diastolic = diastolic
            self.systolicError = systolicError
            self.diastolicError = diastolicError
        }
    }

    /// Why the model refused, in the words the card needs. Each case is a different sentence on the
    /// glass, which is the reason this is a type rather than a `nil`.
    public enum Refusal: Error, Equatable, Sendable {
        /// Fewer than `requiredPairs` mornings have both a cuff reading and a measured recovery row.
        case tooFewPairs(required: Int)
        /// The paired resting rates are all identical, so there is no slope to learn. Drawing the
        /// mean every day would be a constant wearing a model's name.
        case noRestingHeartRateVariance
        /// Today has no measured `recoveries` row, so there is no rate to read the line at.
        case noOvernightReading
        /// The line, read at today's rate, left the plausible band. Refused rather than clamped: a
        /// clamped reading is a made-up number with a measurement's shape.
        case estimateOutsidePlausibleRange
    }

    // MARK: - Constants

    /// Three paired mornings is the floor. Three readings in one sitting are **one** pair — the model
    /// needs nights, not cuff noise averaged away.
    public static let requiredPairs = 3

    /// The ridge prior's strength, in pseudo-observations at the mean. See the type's doc comment.
    public static let priorPseudoObservations = 4.0

    /// The uncalibrated cuffless floor for systolic, and its diastolic sibling — see the type's doc
    /// comment and `docs/ALGORITHMS.md`.
    public static let systolicErrorFloor = 10.0
    public static let diastolicErrorFloor = 6.0

    /// A calibration read against a morning more than this many days older is stale. WHOOP refreshes
    /// its own estimate about monthly; the card keeps drawing the line and asks for a new reading.
    public static let staleAfterDays = 30

    /// The plausible band a stored reading and an estimate must both fall inside.
    public static let plausibleSystolic = 70...200
    public static let plausibleDiastolic = 40...130

    /// A reading is refused by the entry sheet outside these bands, so the model is never handed a
    /// value it would have to reject — the two share the constants above on purpose.
    public static func isPlausible(systolic: Int, diastolic: Int) -> Bool {
        plausibleSystolic.contains(systolic)
            && plausibleDiastolic.contains(diastolic)
            && systolic > diastolic
    }

    // MARK: - The fit

    public static func calibration(from pairs: [Pair]) -> Result<Calibration, Refusal> {
        let n = pairs.count
        guard n >= requiredPairs else { return .failure(.tooFewPairs(required: requiredPairs)) }

        let meanHeartRate = pairs.map { Double($0.restingHeartRate) }.reduce(0, +) / Double(n)
        let meanSystolic = pairs.map { Double($0.systolic) }.reduce(0, +) / Double(n)
        let meanDiastolic = pairs.map { Double($0.diastolic) }.reduce(0, +) / Double(n)

        var sxx = 0.0
        var sxySystolic = 0.0
        var sxyDiastolic = 0.0
        for pair in pairs {
            let dx = Double(pair.restingHeartRate) - meanHeartRate
            sxx += dx * dx
            sxySystolic += dx * (Double(pair.systolic) - meanSystolic)
            sxyDiastolic += dx * (Double(pair.diastolic) - meanDiastolic)
        }
        // Identical rates leave the slope undefined, and a mean drawn as an estimate would be a
        // constant the model cannot stand behind. `Sxx > 0` is exact rather than epsilon-based
        // because the inputs are integer beats per minute.
        guard sxx > 0 else { return .failure(.noRestingHeartRateVariance) }

        let lambda = priorPseudoObservations * sxx / Double(n - 1)
        let systolicSlope = sxySystolic / (sxx + lambda)
        let diastolicSlope = sxyDiastolic / (sxx + lambda)

        // Residual scatter around the fitted line. `n >= 3` here, so the denominator is at least one.
        var residualSystolic = 0.0
        var residualDiastolic = 0.0
        for pair in pairs {
            let dx = Double(pair.restingHeartRate) - meanHeartRate
            let systolicResidual = Double(pair.systolic) - (meanSystolic + systolicSlope * dx)
            let diastolicResidual = Double(pair.diastolic) - (meanDiastolic + diastolicSlope * dx)
            residualSystolic += systolicResidual * systolicResidual
            residualDiastolic += diastolicResidual * diastolicResidual
        }
        let degreesOfFreedom = Double(n - 2)

        return .success(
            Calibration(
                pairCount: n,
                meanRestingHeartRate: meanHeartRate,
                meanSystolic: meanSystolic,
                meanDiastolic: meanDiastolic,
                systolicSlope: systolicSlope,
                diastolicSlope: diastolicSlope,
                systolicResidualStandardDeviation: (residualSystolic / degreesOfFreedom).squareRoot(),
                diastolicResidualStandardDeviation: (residualDiastolic / degreesOfFreedom).squareRoot()))
    }

    // MARK: - The estimate

    public static func estimate(
        _ calibration: Calibration,
        restingHeartRate: Int
    ) -> Result<Estimate, Refusal> {
        guard restingHeartRate > 0 else { return .failure(.noOvernightReading) }

        let dx = Double(restingHeartRate) - calibration.meanRestingHeartRate
        let systolic = Int((calibration.meanSystolic + calibration.systolicSlope * dx).rounded())
        let diastolic = Int((calibration.meanDiastolic + calibration.diastolicSlope * dx).rounded())

        guard isPlausible(systolic: systolic, diastolic: diastolic) else {
            return .failure(.estimateOutsidePlausibleRange)
        }

        // Rounded **up**, so a displayed `±10` is never a rounded-down `9.6`. The floor applies
        // before the rounding, and to each number separately — SBP's floor is not DBP's.
        let systolicError = Int(
            ceil(max(1.96 * calibration.systolicResidualStandardDeviation, systolicErrorFloor)))
        let diastolicError = Int(
            ceil(max(1.96 * calibration.diastolicResidualStandardDeviation, diastolicErrorFloor)))

        return .success(
            Estimate(
                systolic: systolic,
                diastolic: diastolic,
                systolicError: systolicError,
                diastolicError: diastolicError))
    }

    // MARK: - Staleness

    /// Whether the newest calibration morning is more than `staleAfterDays` calendar days before
    /// `today`. Calendar days rather than elapsed seconds, because a calibration taken one morning
    /// and read the next is one day old across a daylight-saving change too.
    public static func isStale(
        lastCalibrationDay: Date,
        today: Date,
        calendar: Calendar = .current
    ) -> Bool {
        let from = calendar.startOfDay(for: lastCalibrationDay)
        let to = calendar.startOfDay(for: today)
        guard let days = calendar.dateComponents([.day], from: from, to: to).day else { return true }
        return days > staleAfterDays
    }
}
