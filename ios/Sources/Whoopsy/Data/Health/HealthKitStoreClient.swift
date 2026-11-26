import Foundation
@preconcurrency import HealthKit

/// Reads from a real `HKHealthStore`.
///
/// Not gated on `#if canImport(HealthKit)` for the production path: HealthKit is present in the
/// **macOS** SDK as well as iOS, so `canImport` is true on the host and guards nothing. The real
/// gate is the runtime `HKHealthStore.isHealthDataAvailable()`, which is false on macOS. This type
/// therefore compiles everywhere and reports itself unavailable where it cannot work.
public actor HealthKitStoreClient: HealthStoreClient {

    private let store = HKHealthStore()

    public init() {}

    /// `nonisolated` because the protocol requirement is synchronous and callers ask before any
    /// work starts. `isHealthDataAvailable()` is a class method and touches no actor state.
    public nonisolated var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    public nonisolated var unavailableReason: String? {
        HKHealthStore.isHealthDataAvailable()
            ? nil
            : "Health data is not available on this device. On macOS the HealthKit framework links, "
                + "but no health store exists — run the app on an iPhone to import."
    }

    // MARK: - Types

    /// The quantity types this client will read.
    ///
    /// **One case per metric that has a reader, and no more.** A scope is asked for because
    /// something reads it, not because something might one day: a consent prompt that requests a
    /// quantity the app never queries asks the user to hand over health data this app has no use
    /// for, and the prompt is the only place that cost is visible. `respiratoryRate`,
    /// `oxygenSaturation` and `sleepingWristTemperature` were once authorized here under the
    /// "so a later importer does not need a second consent screen" argument and were removed when
    /// it turned out nothing queried any of them — the strap path's respiratory rate comes from
    /// `RespiratoryRateMath` off the R-R series, not from HealthKit.
    private static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [
            HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!,
            // The Heart Screener card's real source. A scope is asked for because a reader exists:
            // `HealthKitElectrocardiogramRepository` reads the latest record, and the ECG's own
            // classification is Apple's, not this app's.
            HKObjectType.electrocardiogramType(),
        ]
        for metric in HealthQuantityMetric.allCases {
            if let type = quantityType(for: metric) { types.insert(type) }
        }
        return types
    }

    private static func quantityType(for metric: HealthQuantityMetric) -> HKQuantityType? {
        switch metric {
        case .heartRateVariabilitySDNN:
            return HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN)
        case .restingHeartRate:
            return HKObjectType.quantityType(forIdentifier: .restingHeartRate)
        }
    }

    /// HealthKit stores every quantity in a canonical unit and converts on read. Getting this wrong
    /// does not fail loudly — it silently rescales every value.
    private static func unit(for metric: HealthQuantityMetric) -> HKUnit? {
        switch metric {
        case .heartRateVariabilitySDNN:
            return HKUnit.secondUnit(with: .milli)
        case .restingHeartRate:
            return HKUnit.count().unitDivided(by: .minute())
        }
    }

    // MARK: - Authorization

    public func requestReadAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            // `true` here means the prompt completed. The user may still have denied every read
            // scope and HealthKit will not say so.
            return true
        } catch {
            return false
        }
    }

    // MARK: - Queries

    public func quantitySamples(
        _ metric: HealthQuantityMetric, from start: Date, to end: Date
    ) async throws -> [HealthQuantitySample] {
        guard isAvailable else {
            throw HealthStoreUnavailableError(reason: unavailableReason ?? "Health data unavailable.")
        }
        guard let type = Self.quantityType(for: metric), let unit = Self.unit(for: metric) else {
            throw HealthStoreUnavailableError(
                reason: "This device does not support \(metric.rawValue).")
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: start, end: end, options: [.strictStartDate])
        let descriptor = NSSortDescriptor(
            key: HKSampleSortIdentifierStartDate, ascending: true)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                sortDescriptors: [descriptor]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                // Flatten to plain Doubles inside the callback. `HKQuantitySample` is not Sendable,
                // so it must not be what the continuation carries across.
                let values: [HealthQuantitySample] =
                    (samples as? [HKQuantitySample])?.map { sample in
                        HealthQuantitySample(
                            value: sample.quantity.doubleValue(for: unit),
                            start: sample.startDate,
                            end: sample.endDate)
                    } ?? []
                continuation.resume(returning: values)
            }
            store.execute(query)
        }
    }

    /// The newest ECG record, if one exists and the app may read it.
    ///
    /// **No predicate and a limit of one**, sorted by end date: an ECG is a record rather than a
    /// window, and the card draws the most recent one. `nil` covers both "no ECG on this phone" and
    /// "the ECG read scope was not granted" — HealthKit does not distinguish them.
    public func latestElectrocardiogram() async throws -> HealthElectrocardiogram? {
        guard isAvailable else { return nil }
        let descriptor = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.electrocardiogramType(),
                predicate: nil,
                limit: 1,
                sortDescriptors: [descriptor]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                // Flattened inside the callback: `HKElectrocardiogram` is not `Sendable`.
                guard let ecg = (samples as? [HKElectrocardiogram])?.first else {
                    continuation.resume(returning: nil)
                    return
                }
                let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
                continuation.resume(
                    returning: HealthElectrocardiogram(
                        classification: Self.domainClassification(ecg.classification),
                        averageHeartRate: ecg.averageHeartRate?.doubleValue(for: beatsPerMinute),
                        start: ecg.startDate,
                        end: ecg.endDate))
            }
            store.execute(query)
        }
    }

    /// Apple's classification, mapped onto the app's own enum.
    ///
    /// `public` so the suite can pin every arm — including the `@unknown default`, which a future
    /// Apple classification would reach and which must not be silently read as normal.
    public static func domainClassification(
        _ classification: HKElectrocardiogram.Classification
    ) -> ElectrocardiogramReading.Classification {
        switch classification {
        case .sinusRhythm: return .sinusRhythm
        case .atrialFibrillation: return .atrialFibrillation
        case .inconclusiveLowHeartRate: return .inconclusiveLowHeartRate
        case .inconclusiveHighHeartRate: return .inconclusiveHighHeartRate
        case .inconclusivePoorReading: return .inconclusivePoorReading
        case .inconclusiveOther: return .inconclusiveOther
        case .unrecognized: return .unrecognized
        case .notSet: return .notSet
        @unknown default: return .unrecognized
        }
    }

    public func sleepSegments(from start: Date, to end: Date) async throws -> [HealthSleepSegment] {        guard isAvailable else {
            throw HealthStoreUnavailableError(reason: unavailableReason ?? "Health data unavailable.")
        }
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            throw HealthStoreUnavailableError(reason: "Sleep analysis is unavailable on this device.")
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: start, end: end, options: [.strictStartDate])
        let descriptor = NSSortDescriptor(
            key: HKSampleSortIdentifierStartDate, ascending: true)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                sortDescriptors: [descriptor]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let segments: [HealthSleepSegment] =
                    (samples as? [HKCategorySample])?.compactMap { sample in
                        guard
                            let value = HKCategoryValueSleepAnalysis(
                                rawValue: sample.value)
                        else { return nil }
                        return HealthSleepSegment(
                            stage: Self.stage(for: value),
                            start: sample.startDate,
                            end: sample.endDate)
                    } ?? []
                continuation.resume(returning: segments)
            }
            store.execute(query)
        }
    }

    /// Maps Apple's AASM-derived stages onto the four this app models.
    ///
    /// `asleepUnspecified` and `asleepCore` both become `light`: Core is the bulk of NREM and is
    /// what the app's "light" bucket has always meant. `.asleep` is the deprecated pre-iOS-16
    /// spelling and maps the same way.
    private static func stage(for value: HKCategoryValueSleepAnalysis) -> HealthSleepStage {
        switch value {
        case .inBed: return .inBed
        case .awake: return .awake
        case .asleepDeep: return .deep
        case .asleepREM: return .rem
        case .asleepCore, .asleepUnspecified, .asleep: return .light
        @unknown default: return .light
        }
    }
}
