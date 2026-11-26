import Foundation
import Whoopsy

// MARK: - The cuff entry draft

/// `BloodPressureDraft` is the only place a cuff reading is validated before it reaches the table, so
/// its bands must be the estimator's own and its refusals must be refusals rather than clamps.
enum BloodPressureDraftTests {
    static func run() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        var blank = BloodPressureDraft(now: now)
        assertTest(
            blank.reading(now: now) == nil,
            "A blank draft has nothing to save")
        assertTest(
            blank.validationMessage(now: now) == "Enter both numbers from the cuff.",
            "…and says which two numbers it is waiting for")
        assertTest(!blank.hasStartedEntry, "…and a blank form is not an invalid entry to warn about")
        blank.systolicText = "12"
        assertTest(blank.hasStartedEntry, "…while a partly typed entry is")

        var valid = BloodPressureDraft(now: now)
        valid.systolicText = "120"
        valid.diastolicText = "80"
        assertTest(valid.reading(now: now) != nil, "120/80 is a complete entry")
        let reading = valid.reading(now: now)
        assertTest(
            reading?.systolic == 120 && reading?.diastolic == 80 && reading?.pulse == nil,
            "The reading carries both numbers and no invented pulse")
        assertTest(
            reading?.measuredAt == now,
            "The chosen instant is the reading's own, with no day snap")
        assertTest(
            reading?.source == BloodPressureReading.manualSource,
            "An entered reading names its provenance rather than being assumed")

        var padded = BloodPressureDraft(now: now)
        padded.systolicText = " 120 "
        padded.diastolicText = " 80\n"
        assertTest(padded.reading(now: now) != nil, "Surrounding whitespace is trimmed, not refused")

        var equal = BloodPressureDraft(now: now)
        equal.systolicText = "120"
        equal.diastolicText = "120"
        assertTest(
            equal.reading(now: now) == nil
                && equal.validationMessage(now: now) == "Systolic must be higher than diastolic.",
            "Systolic at or below diastolic is refused")

        for (systolic, diastolic, message) in [
            ("69", "40", "Systolic must be between 70 and 200 mmHg."),
            ("201", "40", "Systolic must be between 70 and 200 mmHg."),
            ("120", "39", "Diastolic must be between 40 and 130 mmHg."),
            ("120", "131", "Diastolic must be between 40 and 130 mmHg."),
        ] {
            var draft = BloodPressureDraft(now: now)
            draft.systolicText = systolic
            draft.diastolicText = diastolic
            assertTest(
                draft.reading(now: now) == nil && draft.validationMessage(now: now) == message,
                "\(systolic)/\(diastolic) is refused with the band's own sentence")
        }

        var decimal = BloodPressureDraft(now: now)
        decimal.systolicText = "120.5"
        decimal.diastolicText = "80"
        assertTest(
            decimal.reading(now: now) == nil,
            "A non-integer systolic is refused rather than truncated")

        var future = BloodPressureDraft(now: now)
        future.systolicText = "120"
        future.diastolicText = "80"
        future.measuredAt = now.addingTimeInterval(60)
        assertTest(
            future.reading(now: now) == nil
                && future.validationMessage(now: now) == "The reading cannot be in the future.",
            "A future instant is refused")

        var crossedClock = BloodPressureDraft(now: now)
        crossedClock.systolicText = "120"
        crossedClock.diastolicText = "80"
        assertTest(
            crossedClock.reading(now: now.addingTimeInterval(-60)) == nil,
            "…and the refusal follows the clock, not only the picker's range")

        var pulsed = BloodPressureDraft(now: now)
        pulsed.systolicText = "120"
        pulsed.diastolicText = "80"
        pulsed.pulseText = "64"
        assertTest(pulsed.reading(now: now)?.pulse == 64, "A plausible pulse is stored")
        pulsed.pulseText = "10"
        assertTest(
            pulsed.reading(now: now) == nil,
            "An implausible pulse is refused, not dropped silently")
        pulsed.pulseText = "  "
        assertTest(
            pulsed.reading(now: now)?.pulse == nil,
            "Whitespace in the optional pulse means no pulse, not a zero")

        let id = valid.id
        valid.systolicText = "121"
        assertTest(valid.id == id, "Editing the draft does not mint a second identity")
    }
}
