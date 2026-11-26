import Foundation

/// The owner's cuff readings. **Local-only, and not one of the seven synced resources** — the Worker
/// contract has no blood-pressure table, and this app's estimate is not WHOOP's server figure. The
/// `napRepository` is the precedent for a plain repository with no cloud decorator.
///
/// The day purge deliberately leaves this table alone: a reading is what the owner measured and the
/// estimate's calibration input, not something a scorer can re-derive. Removing one is the entry
/// sheet's delete and nothing else.
public protocol BloodPressureRepository: Sendable {
    /// Every reading between two instants, **inclusive at both ends**, earliest first. The estimate
    /// asks for `.distantPast` to `.distantFuture`; the bounds exist so a future screen can ask about
    /// a span without a second query.
    func readings(from start: Date, to end: Date) async throws -> [BloodPressureReading]

    /// Save or replace a reading by `id` — GRDB's `save` is INSERT-or-UPDATE by primary key.
    func save(_ reading: BloodPressureReading) async throws

    /// Remove a reading by identity. The sheet uses this to fix a mistyped calibration.
    func delete(id: String) async throws
}
