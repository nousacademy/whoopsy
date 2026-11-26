import Foundation
import GRDB

/// One cuff reading, in `blood_pressure_readings` (`v44`) — an ordinary domain table the estimate
/// reads on every page load, not a stored figure.
///
/// **The columns are snake_case and the `CodingKeys` below is the only thing that says so.** A
/// missing case is `no such column` at runtime, not a compile error — the trap `NapRecord`'s sibling
/// comment records.
///
/// `measured_at` is deliberately **not** day-snapped. A reading's instant is what the cuff showed and
/// what the list orders by; the morning key is derived in `BloodPressureEstimateUseCase`, never
/// stored, so a timezone or a re-keying rule cannot silently move a calibration to another day.
public struct BloodPressureReadingRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "blood_pressure_readings"

    public let id: String
    public let measuredAt: Date
    public let systolic: Int
    public let diastolic: Int
    public let pulse: Int?
    public let source: String

    public init(
        id: String,
        measuredAt: Date,
        systolic: Int,
        diastolic: Int,
        pulse: Int? = nil,
        source: String
    ) {
        self.id = id
        self.measuredAt = measuredAt
        self.systolic = systolic
        self.diastolic = diastolic
        self.pulse = pulse
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case id
        case measuredAt = "measured_at"
        case systolic
        case diastolic
        case pulse
        case source
    }
}
