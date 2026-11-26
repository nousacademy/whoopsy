import Foundation

/// One ECG recorded elsewhere and read from Apple Health — **Apple's measurement and Apple's
/// classification**, not this app's.
///
/// The strap's own ECG path is not implemented: the MG's electrode command family is documented but
/// unverified, the flash drain banks no ECG layout, and no source in this repo's references gives the
/// classifier bytes a meaning. What the card can show is a real ECG the owner's Apple Watch recorded:
/// its own classification (`sinusRhythm`, `atrialFibrillation`, the four inconclusive arms) and its
/// date. That is a measurement with a producer, and the card names the source.
public struct ElectrocardiogramReading: Equatable, Sendable {
    public enum Classification: String, CaseIterable, Sendable {
        case sinusRhythm
        case atrialFibrillation
        case inconclusiveLowHeartRate
        case inconclusiveHighHeartRate
        case inconclusivePoorReading
        case inconclusiveOther
        case unrecognized
        case notSet

        /// The card's line, in the ECG report's own words.
        public var title: String {
            switch self {
            case .sinusRhythm: return "SINUS RHYTHM"
            case .atrialFibrillation: return "ATRIAL FIBRILLATION"
            case .inconclusiveLowHeartRate: return "INCONCLUSIVE · LOW HEART RATE"
            case .inconclusiveHighHeartRate: return "INCONCLUSIVE · HIGH HEART RATE"
            case .inconclusivePoorReading: return "INCONCLUSIVE · POOR READING"
            case .inconclusiveOther: return "INCONCLUSIVE"
            case .unrecognized: return "UNRECOGNIZED"
            case .notSet: return "NOT CLASSIFIED"
            }
        }

        public var isInconclusive: Bool {
            switch self {
            case .inconclusiveLowHeartRate, .inconclusiveHighHeartRate, .inconclusivePoorReading,
                 .inconclusiveOther:
                return true
            case .sinusRhythm, .atrialFibrillation, .unrecognized, .notSet:
                return false
            }
        }
    }

    public let classification: Classification
    /// The ECG's own average heart rate, when Apple recorded one.
    public let averageHeartRate: Int?
    /// The instant the recording ended — its date on the card.
    public let recordedAt: Date
    /// Where it came from. `Apple Health` today; a future source names itself.
    public let source: String

    public static let appleHealthSource = "Apple Health"

    public init(
        classification: Classification,
        averageHeartRate: Int?,
        recordedAt: Date,
        source: String = ElectrocardiogramReading.appleHealthSource
    ) {
        self.classification = classification
        self.averageHeartRate = averageHeartRate
        self.recordedAt = recordedAt
        self.source = source
    }
}
