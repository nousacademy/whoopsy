import Foundation

/// Reads the latest ECG from Apple Health. **No storage and no computation** — the classification is
/// Apple's, the date is the record's, and the card says so.
public final class HealthKitElectrocardiogramRepository: ElectrocardiogramRepository, Sendable {
    private let store: any HealthStoreClient

    public init(store: any HealthStoreClient) {
        self.store = store
    }

    public func latest() async throws -> ElectrocardiogramReading? {
        guard let record = try await store.latestElectrocardiogram() else { return nil }
        return ElectrocardiogramReading(
            classification: record.classification,
            averageHeartRate: record.averageHeartRate.map { Int($0.rounded()) },
            recordedAt: record.end)
    }
}
