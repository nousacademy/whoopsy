import Foundation

/// How much space each syncable resource's table occupies on this phone — the figure behind the
/// `STORAGE` pane's tiles.
///
/// A use case with one method and no policy, which is what keeps the pane's `Presentation` layer out of
/// SQLite while leaving the measurement in the one place a reader would look for it. It deliberately
/// does **not** reach the database behind the sync: a tile reports what this phone holds, and a cloud
/// size would be a network round trip on a pane that opens offline.
public struct MeasureSyncResourceSizesUseCase: Sendable {

    private let store: any SyncResourceSizing

    public init(store: any SyncResourceSizing) {
        self.store = store
    }

    public func execute() async throws -> SyncStorageSizes {
        try await store.storageByteSizes()
    }
}
