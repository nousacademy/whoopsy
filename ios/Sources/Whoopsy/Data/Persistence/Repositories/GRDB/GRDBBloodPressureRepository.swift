import Foundation

public final class GRDBBloodPressureRepository: BloodPressureRepository, Sendable {
    private let db: LocalDatabaseManager

    public init(db: LocalDatabaseManager = .shared) {
        self.db = db
    }

    public func readings(from start: Date, to end: Date) async throws -> [BloodPressureReading] {
        try await db.getBloodPressureReadings(from: start, to: end).map(Self.makeReading)
    }

    public func save(_ reading: BloodPressureReading) async throws {
        try await db.saveBloodPressureReading(
            BloodPressureReadingRecord(
                id: reading.id,
                measuredAt: reading.measuredAt,
                systolic: reading.systolic,
                diastolic: reading.diastolic,
                pulse: reading.pulse,
                source: reading.source))
    }

    public func delete(id: String) async throws {
        try await db.deleteBloodPressureReading(id: id)
    }

    private static func makeReading(
        from record: BloodPressureReadingRecord
    ) -> BloodPressureReading {
        BloodPressureReading(
            id: record.id,
            measuredAt: record.measuredAt,
            systolic: record.systolic,
            diastolic: record.diastolic,
            pulse: record.pulse,
            source: record.source)
    }
}
