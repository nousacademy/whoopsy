import Foundation

/// Summarises the strap's own beats for the Heart Screener card — the fallback when Apple Health
/// holds no ECG. It reads `biometric_samples` and `sleeps` and writes nothing.
///
/// **The window is a bounded strip at the end of the newest stored night, and the last half hour
/// only when there is none.** A night is the right window for a rhythm check — the wrist is still,
/// the rate is low, and the beats are the strap's own record rather than the day's activity — but the
/// **whole** night is ~28,800 rows, and this card loads on the Health tab and on every foreground to
/// produce four interval statistics. Thirty minutes is about 1,800 beats, far more than the
/// 60-interval floor needs, and the card prints the strip's length beside the count. The 24-hour
/// fallback is bounded the same way, and it is already honest about being a day rather than a night.
public final class AnalyzeRhythmUseCase: Sendable {
    private let biometricRepository: any BiometricRepository
    private let sleepRepository: any SleepRepository

    /// How far back a night still counts as the check's window. A week is the bound: past it the
    /// night no longer describes the present, and the 30-minute fallback is the more honest read.
    public static let nightLookbackDays = 7

    /// The longest strip the check reads from either window. See the type's doc comment for why it
    /// is bounded.
    public static let maximumWindowSeconds: TimeInterval = 30 * 60

    public init(
        biometricRepository: any BiometricRepository,
        sleepRepository: any SleepRepository
    ) {
        self.biometricRepository = biometricRepository
        self.sleepRepository = sleepRepository
    }

    /// The most recent usable beat-interval check, or `nil` when neither window has enough beats.
    ///
    /// The night is tried first; if it cannot support a check (too few beats, or no stored R-R) the
    /// last 24 hours is tried and the result says so. `nil` is an absence, never a zeroed check.
    public func execute(now: Date = Date()) async throws -> RhythmCheck? {
        if let night = try await latestNight(before: now) {
            let start = max(
                night.startTime,
                night.endTime.addingTimeInterval(-Self.maximumWindowSeconds))
            let runs = try await biometricRepository.getRRRuns(
                from: start, to: night.endTime)
            if let result = RhythmCheckMath.check(runs: runs) {
                return RhythmCheck(
                    windowStart: start,
                    windowEnd: night.endTime,
                    isFromSleep: true,
                    result: result)
            }
        }

        let start = now.addingTimeInterval(-Self.maximumWindowSeconds)
        let runs = try await biometricRepository.getRRRuns(from: start, to: now)
        guard let result = RhythmCheckMath.check(runs: runs) else { return nil }
        return RhythmCheck(
            windowStart: start, windowEnd: now, isFromSleep: false, result: result)
    }

    private func latestNight(before now: Date) async throws -> SleepSession? {
        let nights = try await sleepRepository.getSleepHistory(
            days: Self.nightLookbackDays, endingOn: now)
        return nights.last { $0.endTime <= now && $0.endTime > $0.startTime }
    }
}
