import Foundation

// MARK: - The Blood Pressure Insights card

/// The card's five blocks, in the order they fail cheapest first: the model, the draft, the table,
/// the morning pairing, then the states the view draws. Called from §14 rather than given a section
/// of its own, because it is a Health-tab surface and §14 is where the tab's sources live.
enum BloodPressureTests {
    static func run() async throws {
        try await BloodPressureMathTests.run()
        try await BloodPressureDraftTests.run()
        try await GRDBBloodPressureRepositoryTests.run()
        try await BloodPressureEstimateUseCaseTests.run()
        try await BloodPressureViewModelTests.run()
    }
}
