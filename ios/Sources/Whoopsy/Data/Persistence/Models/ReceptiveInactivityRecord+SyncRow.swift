import Foundation

/// The two conversions between a stored entry and the shape a sync moves.
///
/// **The one row in this family whose id is a `String` on both sides**, which is what makes this file
/// the shortest of the four: a session's id crosses a `UUID`/`String` boundary and takes a policy with
/// it (`WorkoutSyncStore`'s drop-the-parent/keep-the-child rule), while a strain's identity is its day
/// and is a `Date` everywhere. Here the record's `id` is already a `String` and the wire's is
/// `ReceptiveInactivityIdSchema`, so the copy is exact and there is no policy to state.
///
/// **The two energy tags are the one pair this file deliberately does not copy from the wire.** They
/// are local-only columns (`v43`), so the row type has no fields for them and a row arriving from a
/// sync cannot carry them. **But an upsert must not erase them either**: `save` is INSERT-or-REPLACE,
/// so the record built from a sync row carries NULLs for both, and writing it as-is would take back a
/// tag this phone is the only holder of. `preservingLocalFieldsOf` is that guard — the caller passes
/// the row already on disk, and the two local columns are carried over while every wire field is the
/// arriving row's. See `docs/GOTCHAS.md`, *"A sync upsert can erase a local-only user field"*.
///
/// **Hand-written and not reflective**, on its siblings' argument. The stakes are a little different
/// here and worth saying: this table is the one the *import* writes through a derived UUIDv5
/// (`InactivityParser.identifier(date:type:note:)`), so a copy that dropped `note` would not merely
/// lose a field — it would change the identity a later re-import computes, and every pass would append
/// instead of rewriting.
extension ReceptiveInactivityRecord {

    /// The row a sync sends for this record.
    var syncRow: ReceptiveInactivitySyncRow {
        ReceptiveInactivitySyncRow(
            id: id,
            date: date,
            name: name,
            note: note,
            startedAt: startedAt,
            pulseHz: pulseHz
        )
    }

    /// The record a row arriving from a sync is stored as.
    ///
    /// Nothing is defaulted: an entry that arrives with no note and no time stores two NULLs, which is
    /// this schema's word for *nobody supplied one* and a different answer from an empty string. The
    /// date is left as the mapper handed it over and `LocalDatabaseManager.saveSyncReceptiveInactivityRows`
    /// snaps it again on the way in, for the reason every other writer in this app snaps it there.
    ///
    /// `existing` is the row already on disk with this id, when there is one. Its two local-only
    /// energy columns are carried into the replacement; a row the phone has never seen inserts with
    /// both NULL, which is the honest answer for a sync that cannot carry them.
    init(
        _ row: ReceptiveInactivitySyncRow,
        preservingLocalFieldsOf existing: ReceptiveInactivityRecord? = nil
    ) {
        self.init(
            id: row.id,
            date: row.date,
            name: row.name,
            note: row.note,
            startedAt: row.startedAt,
            pulseHz: row.pulseHz,
            energyPoint: existing?.energyPoint,
            energyDirection: existing?.energyDirection
        )
    }
}
