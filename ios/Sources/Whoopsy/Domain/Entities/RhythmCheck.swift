import Foundation

/// A summary of the strap's beat-to-beat intervals, with the window they came from.
///
/// **This is not an ECG.** It is the Heart Screener card's fallback when no ECG exists in Apple
/// Health: a description of how variable and how irregular the beats were, whether the interval ran
/// long, and how many beats the check actually saw. It cannot name a rhythm or an arrhythmia, and
/// the card says so on its face.
public struct RhythmCheck: Equatable, Sendable {
    /// The window the beats were read from.
    public let windowStart: Date
    public let windowEnd: Date
    /// Whether the window is a detected night's in-bed span rather than the last 24 hours.
    public let isFromSleep: Bool

    /// What `RhythmCheckMath.Result` carries, in the entity's own terms.
    public let intervalCount: Int
    public let meanHeartRate: Int
    public let meanIntervalMs: Double
    public let rmssdMs: Double
    public let pnn50Percentage: Double
    public let irregularPercentage: Double
    public let longestIntervalMs: Double
    public let shortestIntervalMs: Double
    public let pauseCount: Int

    public init(
        windowStart: Date,
        windowEnd: Date,
        isFromSleep: Bool,
        result: RhythmCheckMath.Result
    ) {
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.isFromSleep = isFromSleep
        self.intervalCount = result.intervalCount
        self.meanHeartRate = result.meanHeartRate
        self.meanIntervalMs = result.meanIntervalMs
        self.rmssdMs = result.rmssdMs
        self.pnn50Percentage = result.pnn50Percentage
        self.irregularPercentage = result.irregularPercentage
        self.longestIntervalMs = result.longestIntervalMs
        self.shortestIntervalMs = result.shortestIntervalMs
        self.pauseCount = result.pauseCount
    }
}
