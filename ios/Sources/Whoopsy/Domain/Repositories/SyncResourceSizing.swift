import Foundation

/// The one question the `STORAGE` pane asks of the local database: **how many bytes does each
/// resource's table take on this phone?**
///
/// **A port rather than the pane reading SQLite itself.** The pane is `Presentation` and imports no
/// GRDB, and every other figure it draws arrives through a use case; a tile's size is no different. It
/// is a page-level read and no rows cross the boundary, which is why this is one small protocol rather
/// than seven methods on the seven `*SyncStore`s: those carry *records*, and loading every row to
/// measure it would read 673 workouts' route arrays to answer a question SQLite already keeps on disk.
///
/// **The figures are this phone's storage and not the database's.** The pane's tiles sit beside a
/// badge naming the destination, and the two answer different questions — the size is what is stored
/// here, the badge is where the next write goes. Nothing here reaches the network.
public protocol SyncResourceSizing: Sendable {

    /// Every table the `STORAGE` pane reports on, in bytes.
    ///
    /// A failure throws rather than answering zero: zero bytes is a fact about a page-less table, and
    /// presenting a failed read as one would be the fabrication class every absence rule forbids.
    func storageByteSizes() async throws -> SyncStorageSizes
}

/// One storage reading for the pane: the seven syncable resources, plus the phone-local table that is
/// deliberately not one of them.
///
/// **`biometricSamples` is a field here and not a `SyncedResource` case, and that is the whole reason
/// this struct exists.** The enum drives the sync engine — adding its eighth resource as a case would
/// put biometric samples on the wire, which is exactly what the app decided not to do — while the pane
/// still has to report how much space they take. A second value beside the dictionary keeps the two
/// facts apart: seven resources that move, one table that does not.
public struct SyncStorageSizes: Equatable, Sendable {

    /// One size in bytes per syncable resource, with every case present.
    public let resources: [SyncedResource: Int64]

    /// The bytes `biometric_samples` occupies — the largest table on a phone that has worn the strap,
    /// and the one the pane shows beside the seven without ever sending it.
    public let biometricSamples: Int64

    public init(resources: [SyncedResource: Int64], biometricSamples: Int64) {
        self.resources = resources
        self.biometricSamples = biometricSamples
    }
}
