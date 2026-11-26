import Foundation

/// The entry sheet's mutable value, and the only place a cuff reading is validated before it reaches
/// the database.
///
/// **The bands are the estimator's own** (`BloodPressureMath.plausibleSystolic` / `.plausibleDiastolic`),
/// so the sheet cannot store a reading the model would later refuse — a split pair of ranges would
/// let a typo live in the table while the estimate silently ignored it.
///
/// The draft mints a fresh `id` per presentation, like `AddActivityDraft`, so two entries are two
/// rows rather than one rewritten one. A second reading on the same morning is stored and shown; the
/// estimate pairs the **later** one (see `BloodPressureEstimateUseCase`), and the earlier one can be
/// removed from the sheet's list.
public struct BloodPressureDraft: Equatable, Sendable {
    public let id: String
    public var measuredAt: Date
    public var systolicText: String
    public var diastolicText: String
    public var pulseText: String

    public init(now: Date = Date()) {
        self.id = UUID().uuidString
        self.measuredAt = now
        self.systolicText = ""
        self.diastolicText = ""
        self.pulseText = ""
    }

    public var systolic: Int? { Self.integer(systolicText) }
    public var diastolic: Int? { Self.integer(diastolicText) }
    public var pulse: Int? { pulseText.trimmedForEntry.isEmpty ? nil : Self.integer(pulseText) }

    public var isComplete: Bool { reading(now: Date()) != nil }

    /// Whether the owner has typed anything yet. A blank form must not open with a red error line
    /// under it — the validation sentence is for an entry, not for the sheet's first frame.
    public var hasStartedEntry: Bool {
        !systolicText.trimmedForEntry.isEmpty
            || !diastolicText.trimmedForEntry.isEmpty
            || !pulseText.trimmedForEntry.isEmpty
    }

    /// The first rule the entry breaks, in the sheet's own words — one sentence, because the sheet
    /// draws one line under the fields.
    public func validationMessage(now: Date) -> String? {
        if measuredAt > now { return "The reading cannot be in the future." }
        guard let systolic, let diastolic else { return "Enter both numbers from the cuff." }
        guard BloodPressureMath.plausibleSystolic.contains(systolic) else {
            return "Systolic must be between 70 and 200 mmHg."
        }
        guard BloodPressureMath.plausibleDiastolic.contains(diastolic) else {
            return "Diastolic must be between 40 and 130 mmHg."
        }
        guard systolic > diastolic else { return "Systolic must be higher than diastolic." }
        if !pulseText.trimmedForEntry.isEmpty {
            guard let pulse, (20...250).contains(pulse) else {
                return "Pulse must be between 20 and 250 bpm, or left blank."
            }
        }
        return nil
    }

    /// The row to write, or `nil` when the entry is not valid yet. **No clamping anywhere**: a value
    /// outside the band is refused, not pulled to the edge of it.
    public func reading(now: Date) -> BloodPressureReading? {
        guard validationMessage(now: now) == nil,
              let systolic, let diastolic else { return nil }
        return BloodPressureReading(
            id: id,
            measuredAt: measuredAt,
            systolic: systolic,
            diastolic: diastolic,
            pulse: pulse)
    }

    private static func integer(_ text: String) -> Int? {
        Int(text.trimmedForEntry)
    }
}

private extension String {
    var trimmedForEntry: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
