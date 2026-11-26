import Foundation

public protocol BiometricRepository: Sendable {
    /// Save a batch of biometric samples locally
    func saveSamples(_ samples: [BiometricSample]) async throws

    /// Retrieve raw biometric samples for a given time range
    func getSamples(from startDate: Date, to endDate: Date) async throws -> [BiometricSample]

    /// The R-R series in a window, **one array per notification**, in arrival order.
    ///
    /// **A narrow read for a figure that needs only the beats.** `getSamples` rebuilds every channel
    /// on every row; a full night is around 28,800 rows, and the Heart Screener's fallback asks for
    /// the intervals on the Health tab and on every foreground. The GRDB store selects the two
    /// interval columns and the timestamp alone. The default below goes through `getSamples`, which
    /// is the correct-but-broad shape for a fixture with a handful of rows.
    func getRRRuns(from startDate: Date, to endDate: Date) async throws -> [[Double]]

    /// Fetch the most recent sample
    func getLatestSample() async throws -> BiometricSample?

    /// The instant of the newest sample whose timestamp falls in `[from, to)`, or `nil`.
    ///
    /// **A watermark read, not a data read.** `RefreshStrainUseCase` asks this every few minutes to
    /// decide whether a day has anything new to score, and reading the day back to answer it would cost
    /// a full recomputation's worth of rows — around 86,000 on a worn strap — to avoid a recomputation.
    /// The GRDB implementation is one indexed `ORDER BY … DESC LIMIT 1`; the default below is the
    /// correct-but-slow shape for a fixture with a handful of samples.
    func getLatestSampleTimestamp(from: Date, to: Date) async throws -> Date?

    /// Delete all local biometric data (user privacy action)
    func clearAllBiometricData() async throws
}

extension BiometricRepository {
    /// The broad default: read the samples and keep their intervals. Correct for a fixture, and
    /// deliberately not the shape a night's worth of rows should take — see the requirement above.
    public func getRRRuns(from startDate: Date, to endDate: Date) async throws -> [[Double]] {
        try await getSamples(from: startDate, to: endDate)
            .sorted { $0.timestamp < $1.timestamp }
            .compactMap { $0.rrIntervalsMs ?? $0.rrIntervalMs.map { [$0] } }
            .filter { !$0.isEmpty }
    }

    public func getLatestSampleTimestamp(from startDate: Date, to endDate: Date) async throws -> Date? {
        try await getSamples(from: startDate, to: endDate).last?.timestamp
    }
}
