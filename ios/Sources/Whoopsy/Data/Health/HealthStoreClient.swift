import Foundation

/// Which quantities this app may ask HealthKit for.
///
/// Deliberately not `HKQuantityTypeIdentifier`: this file must not import HealthKit, so that the
/// importer and its tests can be compiled and exercised on a machine with no HealthKit store, and
/// so a protocol the Data layer depends on does not leak framework types into its signature.
///
/// **Both cases are scalar readings** — one value per sample, which is what `quantitySamples`
/// returns. `stepCount` used to be the exception and is gone: steps accumulate through the day, so
/// only their sum over a window means anything, and the strap now produces that sum itself off its
/// own motion stream (`TrackStepsUseCase`). Deleting the case also shrank `readTypes`, which is the
/// consent prompt — a scope asked for because something reads it, and nothing here does any more.
public enum HealthQuantityMetric: String, CaseIterable, Sendable {
    /// The only HRV quantity Apple exposes. There is no RMSSD type in HealthKit.
    case heartRateVariabilitySDNN
    case restingHeartRate

    /// The unit this metric is stored in, for documentation and for import conversion.
    public var unitDescription: String {
        switch self {
        case .heartRateVariabilitySDNN: return "ms"
        case .restingHeartRate: return "count/min"
        }
    }
}

/// One scalar reading, flattened out of HealthKit's object graph.
///
/// `HKQuantitySample` is not `Sendable`, so a query result can never be resumed out of a
/// continuation intact. Everything crossing that boundary is reduced to these plain values inside
/// the query callback.
public struct HealthQuantitySample: Sendable, Equatable {
    public let value: Double
    public let start: Date
    public let end: Date

    public init(value: Double, start: Date, end: Date) {
        self.value = value
        self.start = start
        self.end = end
    }
}

/// One ECG record, flattened out of HealthKit's object graph.
///
/// The classification is **Apple's own**, not this app's inference: `HKElectrocardiogram` arrives
/// already classified by the watch that recorded it. This app reads the classification and the date
/// and computes nothing from the waveform — it does not even request the voltage samples.
public struct HealthElectrocardiogram: Sendable, Equatable {
    public let classification: ElectrocardiogramReading.Classification
    public let averageHeartRate: Double?
    public let start: Date
    public let end: Date

    public init(
        classification: ElectrocardiogramReading.Classification,
        averageHeartRate: Double?,
        start: Date,
        end: Date
    ) {
        self.classification = classification
        self.averageHeartRate = averageHeartRate
        self.start = start
        self.end = end
    }
}

/// Sleep stages, mapped down to the four the app models plus the in-bed envelope.
public enum HealthSleepStage: String, Sendable, CaseIterable {
    /// The `inBed` envelope. Overlaps every other stage and must be excluded from stage totals.
    case inBed
    case awake
    case light
    case deep
    case rem
}

public struct HealthSleepSegment: Sendable, Equatable {
    public let stage: HealthSleepStage
    public let start: Date
    public let end: Date

    public init(stage: HealthSleepStage, start: Date, end: Date) {
        self.stage = stage
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Thrown when the importer is invoked somewhere HealthKit cannot serve.
public struct HealthStoreUnavailableError: Error, LocalizedError, Sendable {
    public let reason: String

    public init(reason: String) { self.reason = reason }

    public var errorDescription: String? { reason }
}

/// Read access to a health store, abstracted so the importer is testable without a device.
///
/// Only reads are modelled. The app's HealthKit *export* path is separate and unrelated — see
/// `HealthKitBridge`.
public protocol HealthStoreClient: Sendable {
    /// Whether a usable health store exists right now. A compile-time `canImport` check is not
    /// enough: HealthKit links on macOS but `HKHealthStore.isHealthDataAvailable()` returns false
    /// there, so code guarded only by `canImport` claims availability it cannot honour.
    var isAvailable: Bool { get }

    /// Human-readable explanation when `isAvailable` is false.
    var unavailableReason: String? { get }

    /// Requests **read** access. A `true` result means the prompt completed, not that the user
    /// granted anything: HealthKit never reveals read-permission status, so a denial also reports
    /// success. Treat the import result as the real signal.
    func requestReadAuthorization() async -> Bool

    func quantitySamples(
        _ metric: HealthQuantityMetric, from start: Date, to end: Date
    ) async throws -> [HealthQuantitySample]

    func sleepSegments(from start: Date, to end: Date) async throws -> [HealthSleepSegment]

    /// The newest ECG Apple Health holds, or `nil` when there is none — or when read access for the
    /// ECG type was never granted, which HealthKit does not disclose.
    ///
    /// **A requirement with a default, not an extension-only convenience.** A method declared only in
    /// an extension loses to that default through an existential, which is the trap `CLAUDE.md`
    /// records; declaring it here makes the real client's implementation the witness.
    func latestElectrocardiogram() async throws -> HealthElectrocardiogram?
}

extension HealthStoreClient {
    /// A store that cannot serve ECGs — the preview client, the fixture stores and every spy — says
    /// so with an absence rather than inventing a classification.
    public func latestElectrocardiogram() async throws -> HealthElectrocardiogram? {
        nil
    }
}
