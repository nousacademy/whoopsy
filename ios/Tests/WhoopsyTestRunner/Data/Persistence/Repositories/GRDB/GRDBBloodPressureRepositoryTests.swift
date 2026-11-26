import Foundation
import Whoopsy

// MARK: - The cuff-reading table

/// The repository round trip, on an in-memory database. The point is the row's identity and its
/// instant: a reading is **not** day-snapped, because the morning key is derived on read.
enum GRDBBloodPressureRepositoryTests {
    static func run() async throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = utc.date(from: DateComponents(year: 2026, month: 11, day: 10))!
        let morning = day.addingTimeInterval(7 * 3600 + 12 * 60)

        let db = LocalDatabaseManager(inMemory: true)
        let repository = GRDBBloodPressureRepository(db: db)

        let first = BloodPressureReading(
            id: "first", measuredAt: morning, systolic: 122, diastolic: 78, pulse: 61)
        try await repository.save(first)

        let stored = try await repository.readings(from: .distantPast, to: .distantFuture)
        assertTest(stored.count == 1, "One reading round-trips (got \(stored.count))")
        assertTest(
            stored.first?.measuredAt == morning,
            "The reading keeps its exact instant — no day snap, because the morning key is derived")
        assertTest(
            stored.first?.pulse == 61 && stored.first?.source == BloodPressureReading.manualSource,
            "Pulse and provenance survive the round trip")

        // GRDB's `save` is INSERT-or-UPDATE by primary key, so re-saving an id corrects the row
        // rather than adding one.
        try await repository.save(
            BloodPressureReading(id: "first", measuredAt: morning, systolic: 124, diastolic: 80))
        let corrected = try await repository.readings(from: .distantPast, to: .distantFuture)
        assertTest(
            corrected.count == 1 && corrected.first?.systolic == 124,
            "Re-saving one identity updates in place (rows: \(corrected.count))")

        // A second reading on the same morning is a second row — the estimate decides which one
        // pairs, the table does not silently drop either.
        try await repository.save(
            BloodPressureReading(
                id: "second", measuredAt: morning.addingTimeInterval(3600),
                systolic: 130, diastolic: 85))
        let sameMorning = try await repository.readings(from: .distantPast, to: .distantFuture)
        assertTest(
            sameMorning.count == 2,
            "Two readings on one morning are two stored rows (got \(sameMorning.count))")

        // The window is inclusive at both ends and measures `measured_at`, not a day key.
        let atFirstInstant = try await repository.readings(from: morning, to: morning)
        assertTest(
            atFirstInstant.count == 1 && atFirstInstant.first?.id == "first",
            "An inclusive window on one instant returns the row at that instant (got \(atFirstInstant.count))")

        let bothInstants = try await repository.readings(
            from: morning, to: morning.addingTimeInterval(3600))
        assertTest(
            bothInstants.count == 2,
            "…and both ends are included when the window spans them (got \(bothInstants.count))")

        let later = try await repository.readings(
            from: morning.addingTimeInterval(1), to: .distantFuture)
        assertTest(
            later.count == 1 && later.first?.id == "second",
            "A lower bound past the first instant excludes it and keeps the later row")

        try await repository.delete(id: "second")
        let afterDelete = try await repository.readings(from: .distantPast, to: .distantFuture)
        assertTest(
            afterDelete.count == 1 && afterDelete.first?.id == "first",
            "Deleting by identity removes exactly one row")
        // A second delete is an ordinary no-op, not a throw: the row is already gone.
        try await repository.delete(id: "second")
        assertTest(
            try await repository.readings(from: .distantPast, to: .distantFuture).count == 1,
            "Deleting an absent identity changes nothing")
    }
}
