import Foundation
import SwiftUI

/// The Health tab's Blood Pressure Insights card: the owner's cuff readings, the calibration fitted
/// from them, and today's estimate — or the reason there is none.
///
/// **It reads and writes; it computes nothing.** The fit and the morning pairing are
/// `BloodPressureMath`'s and `BloodPressureEstimateUseCase`'s, so the card cannot disagree with the
/// suite about what a calibration is. What lives here is the six-state mapping the view draws, kept
/// on the model rather than in a `body` because the runner has no renderer and a state that is only
/// computed inside a view is a state nothing can assert.
///
/// **Page-scoped like every other view model**, built in `MainContainerView` and held by
/// `HealthTabView` in `@State` — it is a tab, so there is no push and no second instance.
@MainActor @Observable public final class BloodPressureViewModel {

    /// What the card draws. One case per honest answer, because "no number" has five different
    /// causes and a dash alone cannot tell them apart.
    public enum CardState: Equatable, Sendable {
        /// No cuff reading has been entered yet.
        case notCalibrated(paired: Int, required: Int)
        /// Readings exist, but fewer than `required` mornings have paired with a measured night.
        case calibrating(latest: BloodPressureReading, paired: Int, required: Int)
        /// The estimate, with a calibration inside the staleness window.
        case estimated(BloodPressureEstimate)
        /// The estimate, with a calibration older than the window — still drawn, marked.
        case stale(BloodPressureEstimate)
        /// The fit is ready but today's night has no measured resting rate to read it at.
        case noOvernight(BloodPressureEstimate)
        /// The fit itself refused — identical calibration rates, or an implausible estimate.
        case refused(reason: BloodPressureMath.Refusal, estimate: BloodPressureEstimate)
        /// The local read failed. Distinct from "no readings": claiming zero would be a false
        /// statement about the owner's data.
        case unavailable
    }

    public private(set) var estimate: BloodPressureEstimate?
    /// Every stored reading, newest first — the entry sheet's list.
    public private(set) var readings: [BloodPressureReading] = []
    public private(set) var isLoading = false

    private let repository: any BloodPressureRepository
    private let estimateUseCase: BloodPressureEstimateUseCase

    public init(
        repository: any BloodPressureRepository,
        estimateUseCase: BloodPressureEstimateUseCase
    ) {
        self.repository = repository
        self.estimateUseCase = estimateUseCase
    }

    public var state: CardState {
        Self.cardState(for: estimate)
    }

    /// The mapping the view switches on. `static` and pure so §14 can pin all six states from
    /// constructed estimates without a database or a renderer.
    public nonisolated static func cardState(for estimate: BloodPressureEstimate?) -> CardState {
        guard let estimate else { return .unavailable }

        if estimate.estimate != nil {
            return estimate.isStale ? .stale(estimate) : .estimated(estimate)
        }

        // Below the floor the card's sentence is calibration progress, whatever else is true.
        if estimate.calibrationPairCount < estimate.requiredPairCount {
            if let latest = estimate.latestMeasured {
                return .calibrating(
                    latest: latest,
                    paired: estimate.calibrationPairCount,
                    required: estimate.requiredPairCount)
            }
            return .notCalibrated(
                paired: estimate.calibrationPairCount, required: estimate.requiredPairCount)
        }

        switch estimate.refusal {
        case .noOvernightReading:
            return .noOvernight(estimate)
        case let .some(reason):
            return .refused(reason: reason, estimate: estimate)
        case .none:
            // A fit at or above the floor with neither a value nor a reason cannot come out of the
            // use case; drawing "unavailable" is the only honest fallback for a state that should
            // not exist.
            return .unavailable
        }
    }

    /// Re-reads the readings and re-fits. Called on appearance and on foreground, because today's
    /// `recoveries` row is what the estimate stands on and it lands after the tab first appears.
    public func load(today: Date = Date()) async {
        isLoading = true
        defer { isLoading = false }
        do {
            estimate = try await estimateUseCase.execute(today: today)
            readings = try await loadReadings()
        } catch {
            estimate = nil
            readings = []
        }
    }

    /// Saves one reading and reloads, so the card never draws a calibration the row has not changed.
    /// Returns whether the write landed; the sheet stays up when it did not.
    @discardableResult
    public func save(_ reading: BloodPressureReading) async -> Bool {
        // The sheet refuses these already; this is the second gate on the side of the write, on the
        // app's own rule that a validity check exists where the row is stored as well as where it is
        // entered. An impossible reading is not a calibration input.
        guard BloodPressureMath.isPlausible(
            systolic: reading.systolic, diastolic: reading.diastolic) else { return false }
        do {
            try await repository.save(reading)
            await load()
            return true
        } catch {
            return false
        }
    }

    /// Removes one reading and reloads — the app's only way to fix a mistyped calibration, since the
    /// day purge deliberately leaves this table alone.
    @discardableResult
    public func delete(id: String) async -> Bool {
        do {
            try await repository.delete(id: id)
            await load()
            return true
        } catch {
            return false
        }
    }

    private func loadReadings() async throws -> [BloodPressureReading] {
        try await repository.readings(from: .distantPast, to: .distantFuture)
            .sorted { $0.measuredAt > $1.measuredAt }
    }
}
