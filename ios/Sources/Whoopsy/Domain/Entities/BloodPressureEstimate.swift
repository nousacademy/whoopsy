import Foundation

/// What the Health tab's Blood Pressure Insights card draws: the owner's measured readings, the
/// calibration fitted from them, and today's estimate — or the reason there is none.
///
/// **Every field is derived on read and stored nowhere.** The readings are rows; the pairing, the
/// fit and the staleness are computed each time the page loads, so a reading entered before its
/// morning's `recoveries` row existed starts counting as soon as the row lands, with no repair pass.
public struct BloodPressureEstimate: Equatable, Sendable {

    /// The most recent measured cuff reading, or `nil` when none has been entered. This is a real
    /// measurement and is shown from the first row, before any calibration exists.
    public let latestMeasured: BloodPressureReading?

    /// How many **distinct mornings** paired a reading with a measured recovery row — the number the
    /// fit actually used, and the number the card prints.
    public let calibrationPairCount: Int

    public let requiredPairCount: Int

    /// The newest paired morning. `nil` when nothing paired.
    public let lastCalibrationDay: Date?

    /// Every paired morning the fit used, oldest first. Carried so a reader — the card, or a test —
    /// can say which mornings the estimate stands on without reading the database again.
    public let calibration: [BloodPressureMath.Pair]

    /// The day the estimate was computed for, so a card cannot print a figure from another day
    /// without saying so.
    public let today: Date

    /// Today's estimate, when the fit and the morning's resting rate both allow one.
    public let estimate: BloodPressureMath.Estimate?

    /// Why `estimate` is `nil`. `nil` exactly when `estimate` is non-`nil` — the two are one
    /// answer in two shapes, not independent fields.
    public let refusal: BloodPressureMath.Refusal?

    /// Whether the newest calibration morning is more than `BloodPressureMath.staleAfterDays` days
    /// old. A stale estimate is still drawn, marked; it is not hidden.
    public let isStale: Bool

    public init(
        latestMeasured: BloodPressureReading?,
        calibrationPairCount: Int,
        requiredPairCount: Int,
        lastCalibrationDay: Date?,
        calibration: [BloodPressureMath.Pair],
        today: Date,
        estimate: BloodPressureMath.Estimate?,
        refusal: BloodPressureMath.Refusal?,
        isStale: Bool
    ) {
        self.latestMeasured = latestMeasured
        self.calibrationPairCount = calibrationPairCount
        self.requiredPairCount = requiredPairCount
        self.lastCalibrationDay = lastCalibrationDay
        self.calibration = calibration
        self.today = today
        self.estimate = estimate
        self.refusal = refusal
        self.isStale = isStale
    }
}
