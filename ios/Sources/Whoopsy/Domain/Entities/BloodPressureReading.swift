import Foundation

/// One morning's cuff reading — **the only measured input the Blood Pressure Insights estimate has**.
///
/// The strap does not carry a blood-pressure value on this link: the decoded records have none, the
/// 5.0's flash banks only layouts 18 and 26 (no R20 optical record), and WHOOP does not write its own
/// estimate to Apple Health. So the owner enters the number their cuff printed, and the app stores it
/// here. Every other figure on the card is this app's model reading the night's resting rate through
/// a line fitted to these rows.
///
/// `id` is a `String`, the id-keyed shape `SleepNap` and `ReceptiveInactivity` already use, so a row
/// can be corrected or removed by identity — which is the app's only way to fix a mistyped
/// calibration, since the day purge deliberately leaves this table alone.
public struct BloodPressureReading: Identifiable, Equatable, Sendable {
    public let id: String
    /// The instant the cuff was read. Its **morning** is `startOfDay(measuredAt)`, which is the day
    /// the reading pairs with — the night that ended that morning, stored in `recoveries`.
    public let measuredAt: Date
    public let systolic: Int
    public let diastolic: Int
    /// The cuff's own pulse, when it showed one. Optional because the model does not read it.
    public let pulse: Int?
    /// Where the number came from. `manual` today; a future import names itself rather than being
    /// assumed. The column exists for the same reason `naps.source` does.
    public let source: String

    public static let manualSource = "manual"

    public init(
        id: String,
        measuredAt: Date,
        systolic: Int,
        diastolic: Int,
        pulse: Int? = nil,
        source: String = BloodPressureReading.manualSource
    ) {
        self.id = id
        self.measuredAt = measuredAt
        self.systolic = systolic
        self.diastolic = diastolic
        self.pulse = pulse
        self.source = source
    }

    /// The morning this reading pairs with — the day key of the `recoveries` row it is fitted
    /// against.
    public func morning(calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: measuredAt)
    }
}
