import Foundation
import GRDB

/// The two interval columns and the timestamp — **the narrow row the rhythm check reads**.
///
/// `BiometricSampleRecord` carries every channel the strap reports; reconstructing one for each of a
/// night's ~28,800 rows to read four interval statistics is the cost this type removes. GRDB decodes
/// only the selected columns, so a query over this struct never materialises a heart rate, an
/// accelerometer triplet or an SpO₂ candidate.
///
/// The two interval columns are reconciled here exactly as they are on the full record — the series
/// wins, the scalar is the pre-`v8` fallback — so a row written by any build answers the same beats.
public struct RRSeriesRow: FetchableRecord, TableRecord, Decodable, Sendable {
    /// The table the narrow query reads — the same one the full record is written to.
    public static let databaseTableName = "biometric_samples"

    public let timestamp: Date
    public let rrIntervalsMs: [Double]?
    public let rrIntervalMs: Double?

    public var rrSeries: [Double] {
        rrIntervalsMs ?? rrIntervalMs.map { [$0] } ?? []
    }
}
