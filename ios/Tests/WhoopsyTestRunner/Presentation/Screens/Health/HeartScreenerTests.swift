import Foundation

// MARK: - The Heart Screener card

/// The card's four blocks: Apple's classification mapping, the strap's beat-interval arithmetic, the
/// window it reads, and the source preference the view model draws. Called from §14 beside the other
/// Health-tab sources.
enum HeartScreenerTests {
    static func run() async throws {
        try await HealthKitStoreClientTests.run()
        try await RhythmCheckMathTests.run()
        try await AnalyzeRhythmUseCaseTests.run()
        try await HeartScreenerViewModelTests.run()
    }
}
