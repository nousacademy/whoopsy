import Foundation
import HealthKit
import Whoopsy

// MARK: - Apple's ECG classification

/// `HealthKitStoreClient`'s mapping from Apple's `HKElectrocardiogram.Classification` to this app's
/// enum, and the labels the card prints. **The file is named after the source file it tests**, on the
/// mirrored-tree rule — the mapping lives in `Data/Health/HealthKitStoreClient.swift`, and a file
/// named after the mapping alone would be findable by nothing but a search. The mapping is Apple's
/// data, not an inference — but every arm still has a name, because an unknown default read as
/// "normal" would be the one dangerous mistake here.
enum HealthKitStoreClientTests {
    static func run() async throws {
        let apples: [HKElectrocardiogram.Classification] = [
            .sinusRhythm, .atrialFibrillation, .inconclusiveLowHeartRate,
            .inconclusiveHighHeartRate, .inconclusivePoorReading, .inconclusiveOther,
            .unrecognized, .notSet,
        ]
        let expected: [ElectrocardiogramReading.Classification] = [
            .sinusRhythm, .atrialFibrillation, .inconclusiveLowHeartRate,
            .inconclusiveHighHeartRate, .inconclusivePoorReading, .inconclusiveOther,
            .unrecognized, .notSet,
        ]

        for (apple, domain) in zip(apples, expected) {
            assertTest(
                HealthKitStoreClient.domainClassification(apple) == domain,
                "\(apple) maps to \(domain.rawValue) and not to a neighbour"
            )
        }

        // A future Apple classification must not read as normal. The `@unknown default` is
        // unreachable from a test, which is why the mapping is asserted for every current arm and the
        // source names `unrecognized` as the default rather than `sinusRhythm`.
        assertTest(
            ElectrocardiogramReading.Classification.atrialFibrillation.title
                == "ATRIAL FIBRILLATION",
            "Atrial fibrillation prints its own name")
        assertTest(
            ElectrocardiogramReading.Classification.sinusRhythm.title == "SINUS RHYTHM",
            "Sinus rhythm prints its own name")
        assertTest(
            ElectrocardiogramReading.Classification.inconclusiveLowHeartRate.isInconclusive
                && ElectrocardiogramReading.Classification.inconclusiveHighHeartRate.isInconclusive
                && ElectrocardiogramReading.Classification.inconclusivePoorReading.isInconclusive
                && ElectrocardiogramReading.Classification.inconclusiveOther.isInconclusive,
            "The four inconclusive arms are distinguishable from a classified result")
        assertTest(
            !ElectrocardiogramReading.Classification.sinusRhythm.isInconclusive
                && !ElectrocardiogramReading.Classification.atrialFibrillation.isInconclusive,
            "…while a classified rhythm is not called inconclusive")
        assertTest(
            ElectrocardiogramReading.Classification.notSet.title == "NOT CLASSIFIED",
            "An unclassified record says so rather than borrowing a result")
    }
}
