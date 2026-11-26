import Foundation
import SwiftUI

/// The Health tab's Heart Screener card: an ECG read from Apple Health when one exists, and the
/// strap's own beat-interval check when it does not.
///
/// **The two are different claims and the card never merges them.** An Apple ECG is a real ECG with
/// Apple's classification and an exact date; the beat-interval check is a description of the strap's
/// intervals, not an ECG, and it says so. The ECG is preferred because it is the stronger source; the
/// fallback exists so the card is populated for an MG owner with no Apple Watch, and it is a wellness
/// trend rather than a rhythm verdict.
///
/// Page-scoped like every other view model: built in `MainContainerView`, held by `HealthTabView` in
/// `@State`, loaded by the tab's `.task` and on foreground.
@MainActor @Observable public final class HeartScreenerViewModel {

    public enum State: Equatable, Sendable {
        case electrocardiogram(ElectrocardiogramReading)
        case rhythm(RhythmCheck)
        /// Neither source has anything: no Apple ECG and no stored beats.
        case unavailable
    }

    public private(set) var state: State = .unavailable
    public private(set) var isLoading = false

    private let electrocardiograms: any ElectrocardiogramRepository
    private let rhythm: AnalyzeRhythmUseCase

    public init(
        electrocardiograms: any ElectrocardiogramRepository,
        rhythm: AnalyzeRhythmUseCase
    ) {
        self.electrocardiograms = electrocardiograms
        self.rhythm = rhythm
    }

    /// Reads the ECG first, then the beat-interval check. A failure in either is an absence for that
    /// source rather than a card that refuses to draw the other.
    public func load(now: Date = Date()) async {
        isLoading = true
        defer { isLoading = false }

        if let ecg = try? await electrocardiograms.latest() {
            state = .electrocardiogram(ecg)
            return
        }
        if let check = try? await rhythm.execute(now: now) {
            state = .rhythm(check)
            return
        }
        state = .unavailable
    }
}
