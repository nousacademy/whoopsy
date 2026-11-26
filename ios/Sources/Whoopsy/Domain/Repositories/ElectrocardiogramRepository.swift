import Foundation

/// The most recent ECG recorded elsewhere and available through Apple Health.
///
/// **A read-through, not a store.** The app keeps no ECG table: the record lives in HealthKit, the
/// card reads it on open, and there is no copy here that could disagree with it. That also means the
/// repository answers `nil` on a device with no Apple Watch ECG and on one where read access was never
/// granted — HealthKit does not disclose which.
public protocol ElectrocardiogramRepository: Sendable {
    /// The newest ECG HealthKit holds, or `nil`. Never a placeholder: an absent ECG is absent.
    func latest() async throws -> ElectrocardiogramReading?
}
