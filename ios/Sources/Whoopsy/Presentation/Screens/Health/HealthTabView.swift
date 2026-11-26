import SwiftUI

/// The **Health** tab: the reference's four cards, three of which this app can fill.
///
/// **The Health Monitor, Blood Pressure Insights and Heart Screener have producers.** The monitor
/// draws the night's five vitals; blood pressure draws the owner's own cuff readings and, once three
/// mornings have paired with a measured night, this app's `(EST.)` value fitted to them; the heart
/// screener draws an ECG read from Apple Health (Apple's own classification) or, with none, the
/// strap's beat-interval check. **The Healthspan card's dial draws when it has its three inputs and
/// names whichever is missing otherwise** — `docs/TODO.md` §8 records WHOOP Age as partly unbuilt.
///
/// **The strap has no blood-pressure value and no ECG this app can decode.** The decoded records
/// carry no BP, the 5.0's flash banks only layouts 18 and 26 (no optical record), the MG's ECG
/// command family is unverified, and the strap maker computes its own estimates on its servers — so
/// blood pressure's measured input is a cuff reading the owner enters, and the heart screener's is
/// either an Apple Watch's ECG or the strap's own beat intervals, labelled as not an ECG.
///
/// **No chevron is drawn on the two that lead nowhere**, and the Health Monitor card has one because
/// it does: the same rule that keeps the `•••` menus honest.
public struct HealthTabView: View {

    @State private var healthMonitor: HealthMonitorViewModel
    @State private var bloodPressure: BloodPressureViewModel
    @State private var heartScreener: HeartScreenerViewModel

    /// Whether the Health Monitor sheet is up.
    @State private var isPresentingHealthMonitor = false

    /// The blood-pressure entry sheet, its draft, and whether a write is in flight.
    @State private var isPresentingBloodPressureEntry = false
    @State private var bloodPressureDraft = BloodPressureDraft()
    @State private var isSavingBloodPressure = false

    @Environment(\.scenePhase) private var scenePhase

    public init(
        healthMonitor: HealthMonitorViewModel,
        bloodPressure: BloodPressureViewModel,
        heartScreener: HeartScreenerViewModel
    ) {
        _healthMonitor = State(initialValue: healthMonitor)
        _bloodPressure = State(initialValue: bloodPressure)
        _heartScreener = State(initialValue: heartScreener)
    }

    private static let gutter: CGFloat = 16

    /// The reference's order for the five vitals — a different order from the sheet's, which lists the
    /// personal ones first. The card is a status strip, so it runs left to right as the reference does.
    private static let monitorOrder: [HealthMonitorSummary.Vital] = [
        .respiratoryRate, .bloodOxygen, .restingHeartRate, .heartRateVariability, .skinTemperature,
    ]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    healthspanCard
                    riskProfileCard
                    healthMonitorCard
                    bloodPressureCard
                    heartScreenerCard
                }
                .padding(.horizontal, Self.gutter)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity)
            .background(Theme.backgroundDark)
            .inlineNavigationTitle()
            .toolbar { ToolbarItem(placement: .principal) { titleLabel } }
        }
        .task {
            await healthMonitor.load(for: Date())
            await bloodPressure.load()
            await heartScreener.load()
        }
        // **The estimate's one daily input lands during the foreground chain, after this tab's
        // `.task`.** A `TabView` child does not re-run `.task` on a tab switch, so without this the
        // card would keep the morning's "no overnight row" after the night was scored behind it.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await bloodPressure.load()
                await heartScreener.load()
            }
        }
        .sheet(isPresented: $isPresentingHealthMonitor) {
            HealthMonitorView(viewModel: healthMonitor, date: Date())
        }
        .sheet(isPresented: $isPresentingBloodPressureEntry) {
            BloodPressureEntrySheet(
                draft: $bloodPressureDraft,
                readings: bloodPressure.readings,
                isSaving: isSavingBloodPressure,
                onSave: saveBloodPressure,
                onDelete: deleteBloodPressure)
        }
    }

    /// Saves the sheet's valid draft, then dismisses. A failed write leaves the sheet up with the
    /// entry intact — the page, not the sheet, owns the dismissal.
    private func saveBloodPressure() {
        guard let reading = bloodPressureDraft.reading(now: Date()) else { return }
        isSavingBloodPressure = true
        Task {
            let saved = await bloodPressure.save(reading)
            isSavingBloodPressure = false
            guard saved else { return }
            bloodPressureDraft = BloodPressureDraft()
            isPresentingBloodPressureEntry = false
        }
    }

    /// Removes one reading; the view model reloads, so the card recalibrates while the sheet is up.
    private func deleteBloodPressure(_ id: String) {
        isSavingBloodPressure = true
        Task {
            _ = await bloodPressure.delete(id: id)
            isSavingBloodPressure = false
        }
    }

    /// What the dial is waiting on, in the reader's own terms.
    ///
    /// **Three absences, three instructions.** A dash cannot tell them apart, and one of them is a field
    /// the reader can fill in right now rather than a model this app has not built.
    static func absenceSentence(_ absence: HealthMonitorViewModel.LongevityAbsence) -> String {
        switch absence {
        case .noMeasuredNight:
            return "A Whoopsy Age needs a night with a resting rate to read. The strap has not recorded "
                + "one in the last year, so there is nothing to place against a life table yet."
        case .noBirthDate:
            return "Add your birthday in Profile → BIOMETRICS. Without an age there is no reference "
                + "point for your risk to be compared with."
        case .noLifeTable:
            return "No life table is bundled for your region yet, so your risk cannot be turned into years."
        }
    }

    private var titleLabel: some View {
        Text("HEALTH")
            .font(.system(size: 14, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(Theme.textPrimary)
    }

    // MARK: - Healthspan

    /// The reference's Healthspan card: a pace-of-aging figure on the left, the Whoopsy Age dial on the
    /// right, and a line under them.
    ///
    /// **The pace of aging is a dash and the dial is not**: this app has no pace-of-aging model, but it
    /// can turn a measured profile into an age — see `LongevityEstimate` — so only the first is a
    /// permanent absence. The dial draws `—` until it has the three things it needs, and
    /// `longevityAbsence` says which one is missing rather than leaving the reader to guess.
    private var healthspanCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Healthspan")

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PACE OF AGING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)

                    Text("—")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textMuted)
                        .monospacedDigit()
                }

                Spacer(minLength: 8)

                VStack(spacing: 2) {
                    if let equivalent = healthMonitor.longevity?.equivalentAgeYears {
                        Text(String(format: "%.0f", equivalent))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .monospacedDigit()
                    } else {
                        Text("—")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textMuted)
                            .monospacedDigit()
                    }

                    Text("WHOOPSY AGE")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(width: 84, height: 84)
                .overlay(Circle().strokeBorder(Theme.textMuted.opacity(0.4), lineWidth: 2))
            }

            if let longevity = healthMonitor.longevity, let equivalent = longevity.equivalentAgeYears {
                let difference = Double(longevity.age) - equivalent
                Text(
                    String(format: "%.0f years %@ than your %d", abs(difference),
                           difference >= 0 ? "younger" : "older", longevity.age))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(difference >= 0 ? Theme.recoveryGreen : Theme.recoveryRed)
                    .monospacedDigit()

                // **A figure from an older night says so.** The dial survives a gap in the record by
                // standing on the most recent measured day; printing that day is what keeps the number
                // from reading as today's.
                if let day = healthMonitor.healthspanDay {
                    Text("From your last measured day, "
                        + day.formatted(.dateTime.day().month(.abbreviated).year()))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                }
            } else if let absence = healthMonitor.longevityAbsence {
                // **A dash is not an answer.** Three different things can leave the dial empty and each
                // one needs a different action from the reader — so the card names the one it is.
                Text(Self.absenceSentence(absence))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let mass = healthMonitor.leanBodyMass {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("LEAN BODY MASS (EST.)")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)

                    Spacer(minLength: 8)

                    Text(String(format: "≈%.0f kg", mass.medianKg))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()

                    Text(String(format: "%.0f–%.0f", mass.lowKg, mass.highKg))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                        .monospacedDigit()
                }
            }

            Text("A risk-equivalent age, not WHOOP's model: your measured profile's mortality risk, run "
                + "through the life table, is the risk of the average person that age in that population. "
                + "Three of WHOOP's nine inputs feed it — fitness, steps and resting rate; the six it does "
                + "not use, and the coefficient table WHOOP has not published, are what its own WHOOP Age "
                + "would add.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Healthspan, not computed yet"))
    }

    // MARK: - The mortality-risk profile

    /// The half of a longevity estimate this app can actually compute: three published relative risks
    /// multiplied together, with no life table and no age.
    @ViewBuilder
    private var riskProfileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Mortality risk profile")

            if let profile = healthMonitor.riskProfile {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", profile.multiplier))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()

                    Text("× the reference profile's all-cause mortality risk")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let longevity = healthMonitor.longevity {
                    Divider().overlay(Theme.cardBorder)

                    HStack(spacing: 8) {
                        Text("Life expectancy at \(longevity.age)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)

                        Spacer(minLength: 8)

                        Text(String(format: "%.1f yrs", longevity.baselineYears))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                    }

                    HStack(spacing: 8) {
                        Text("With your profile")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)

                        Spacer(minLength: 8)

                        Text(String(format: "%.1f yrs", longevity.adjustedYears))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .monospacedDigit()

                        Text(String(format: "%+.1f", longevity.deltaYears))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(longevity.deltaYears >= 0
                                ? Theme.recoveryGreen : Theme.recoveryRed)
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                    }
                } else {
                    Text("No life table for this region yet, so the multiplier above is all this app "
                        + "can say — turning it into years needs a published table for where you live.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 6) {
                    ForEach(profile.factors) { factor in
                        HStack(spacing: 8) {
                            Text(factor.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)

                            Spacer(minLength: 8)

                            Text(factor.valueText)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .monospacedDigit()

                            Text(String(format: "×%.2f", factor.relativeRisk))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(factor.relativeRisk <= 1
                                    ? Theme.recoveryGreen : Theme.recoveryRed)
                                .monospacedDigit()
                                .frame(width: 48, alignment: .trailing)
                        }
                    }
                }
            } else {
                Text("No reading in the last year — this profile needs a resting rate, a fitness "
                    + "estimate and a step count, and none of them is stored yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            footnoteForRisk
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(riskProfileSpoken))
    }

    /// The sentence that keeps the number honest: what it is anchored to, what it is not, and what was
    /// left out of it.
    private var footnoteForRisk: some View {
        let table = healthMonitor.longevity.map {
            " The years are \($0.countryName), \($0.year) — \($0.source) — with your multiplier "
                + "applied to every remaining year, which assumes a relative risk holds for a lifetime "
                + "and no cohort has shown that."
        } ?? ""
        // The three readings are one day's, and it is not necessarily the day on screen — see
        // `HealthMonitorViewModel.healthspanLookbackDays`. Naming it keeps an older night's numbers
        // from reading as this morning's.
        let readings = healthMonitor.healthspanDay.map {
            " The readings are from \($0.formatted(.dateTime.day().month(.abbreviated).year())), the most "
                + "recent day measured."
        } ?? ""
        return Text(
            "The product of three published relative risks, each against \(MortalityRiskProfile.referenceDescription), "
                + "clamped to \(String(format: "%.1f", MortalityRiskProfile.multiplierRange.lowerBound))–"
                + "\(String(format: "%.1f", MortalityRiskProfile.multiplierRange.upperBound)). "
                + "It is not a biological age." + table + readings + " "
                + MortalityRiskProfile.unusedFactors.joined(separator: " "))
            .font(.system(size: 11))
            .foregroundStyle(Theme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var riskProfileSpoken: String {
        guard let profile = healthMonitor.riskProfile else {
            return "Mortality risk profile, no reading yet"
        }
        let factors = profile.factors
            .map { "\($0.name) \($0.valueText)" }
            .joined(separator: ", ")
        return "Mortality risk profile, \(String(format: "%.2f", profile.multiplier)) times the "
            + "reference profile's all-cause mortality risk. " + factors
    }

    // MARK: - Health Monitor

    /// The one card with real data: five vitals, each ticked when it sits inside its own band, over the
    /// count the sheet's bands produce. Tapping it opens that sheet.
    private var healthMonitorCard: some View {
        Button {
            isPresentingHealthMonitor = true
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel("Health Monitor")
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textMuted)
                }

                HStack(alignment: .top, spacing: 0) {
                    ForEach(Self.monitorOrder, id: \.self) { vital in
                        monitorColumn(vital)
                            .frame(maxWidth: .infinity)
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: withinRangeCount == HealthMonitorSummary.total
                        ? "checkmark.square.fill" : "square.dashed")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(withinRangeColor)

                    Text("\(withinRangeCount)/\(HealthMonitorSummary.total) metrics within range")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(withinRangeColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(
            "Health monitor, \(withinRangeCount) of \(HealthMonitorSummary.total) metrics within range. Opens the readings."))
    }

    private func monitorColumn(_ vital: HealthMonitorSummary.Vital) -> some View {
        let reading = healthMonitor.readings.first { $0.vital == vital }

        return VStack(spacing: 5) {
            Image(systemName: HealthMonitorView.symbol(for: vital))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .frame(height: 18)
                .accessibilityHidden(true)

            Text(Self.columnLabel(vital))
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            // A tick only where a band was cleared. No reading, no band and an out-of-range value all
            // draw the same muted square-dash — the card is a status strip, and the sheet is where the
            // difference between "not measured" and "outside" is spelled out.
            Image(systemName: reading?.isWithin == true ? "checkmark.square.fill" : "square.dashed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(reading?.isWithin == true ? Theme.recoveryGreen : Theme.textMuted)
        }
    }

    private static func columnLabel(_ vital: HealthMonitorSummary.Vital) -> String {
        switch vital {
        case .respiratoryRate: return "RESP"
        case .bloodOxygen: return "SPO2"
        case .restingHeartRate: return "RHR"
        case .heartRateVariability: return "HRV"
        case .skinTemperature: return "TEMP"
        }
    }

    /// How many of the five sit inside their band — the count the sheet's bands produce, not a second
    /// calculation. A vital with no reading contributes nothing.
    private var withinRangeCount: Int {
        healthMonitor.readings.filter(\.isWithin).count
    }

    private var withinRangeColor: Color {
        withinRangeCount == HealthMonitorSummary.total ? Theme.recoveryGreen : Theme.textSecondary
    }

    // MARK: - Blood Pressure (the card with a model behind it)

    /// The card's labels and its one footnote.
    ///
    /// **`LAST CUFF` and `TODAY'S ESTIMATE` never share a label**, because one is a measurement and the
    /// other is a model's output; the `(EST.)` marker travels with the number itself. `nonisolated
    /// static` so §14 can assert the copy without a renderer, on `AddActivitySheet`'s rule.
    public nonisolated static let bloodPressureMeasuredLabel = "LAST CUFF"
    public nonisolated static let bloodPressureEstimateLabel = "TODAY'S ESTIMATE"
    public nonisolated static let bloodPressureEstimateMarker = "(EST.)"
    public nonisolated static let bloodPressureFootnote =
        "This app's estimate, not a cuff reading."

    private static let dashPair = "\(ActivityFigure.dash)/\(ActivityFigure.dash)"

    private static func pair(_ reading: BloodPressureReading) -> String {
        "\(reading.systolic)/\(reading.diastolic)"
    }

    private var bloodPressureCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionLabel("Blood Pressure Insights")
                Spacer(minLength: 8)
                Button {
                    bloodPressureDraft = BloodPressureDraft()
                    isPresentingBloodPressureEntry = true
                } label: {
                    Text("ADD CUFF READING")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Theme.livePulseCyan)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a cuff reading")
            }

            switch bloodPressure.state {
            case let .notCalibrated(paired, required):
                bloodPressureValueRow(
                    label: Self.bloodPressureEstimateLabel, value: Self.dashPair)
                caption(
                    "Three morning cuff readings, on three different mornings, calibrate this "
                        + "app's estimate. \(paired) of \(required) so far.")

            case let .calibrating(latest, paired, required):
                bloodPressureValueRow(
                    label: Self.bloodPressureMeasuredLabel, value: Self.pair(latest))
                caption(
                    "\(latest.measuredAt.formatted(.dateTime.day().month(.abbreviated))) · "
                        + "\(paired) of \(required) mornings paired. The estimate appears after "
                        + "the third.")

            case let .estimated(estimate), let .stale(estimate):
                if let value = estimate.estimate {
                    bloodPressureEstimateRow(value)
                    caption(calibrationLine(estimate))
                    if let latest = estimate.latestMeasured {
                        caption(
                            "Last cuff \(Self.pair(latest)) · "
                                + latest.measuredAt.formatted(.dateTime.day().month(.abbreviated)),
                            size: 10)
                    }
                    if estimate.isStale {
                        Text(staleLine(estimate))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.recoveryYellow)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    caption(Self.bloodPressureFootnote)
                } else {
                    // Not reachable through the model, which only reports `.estimated`/`.stale`
                    // with a value; a dash is still the honest drawing if it ever is.
                    bloodPressureValueRow(
                        label: Self.bloodPressureEstimateLabel, value: Self.dashPair)
                }

            case let .noOvernight(estimate):
                bloodPressureValueRow(
                    label: Self.bloodPressureEstimateLabel, value: Self.dashPair)
                caption(Self.refusalSentence(.noOvernightReading))
                if let latest = estimate.latestMeasured {
                    caption(
                        "Last cuff \(Self.pair(latest)) · "
                            + latest.measuredAt.formatted(.dateTime.day().month(.abbreviated)))
                }

            case let .refused(reason, _):
                bloodPressureValueRow(
                    label: Self.bloodPressureEstimateLabel, value: Self.dashPair)
                caption(Self.refusalSentence(reason))

            case .unavailable:
                bloodPressureValueRow(
                    label: Self.bloodPressureEstimateLabel, value: Self.dashPair)
                caption("Couldn't read the cuff readings stored on this phone.")
            }
        }
        .glassCard()
    }

    private func bloodPressureValueRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textSecondary)

            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value) millimetres of mercury")
    }

    private func bloodPressureEstimateRow(_ value: BloodPressureMath.Estimate) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.bloodPressureEstimateLabel)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textSecondary)

            Text("\(value.systolic)/\(value.diastolic)")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()

            Text(Self.bloodPressureEstimateMarker)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.textSecondary)

            Text("± \(value.systolicError)/\(value.diastolicError)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Blood pressure, estimated \(value.systolic) over \(value.diastolic), plus or minus "
                + "\(value.systolicError) over \(value.diastolicError). This app's estimate, not a "
                + "cuff reading.")
    }

    private func caption(_ text: String, size: CGFloat = 11) -> some View {
        Text(text)
            .font(.system(size: size))
            .foregroundStyle(Theme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// `From 4 cuff mornings · last calibrated 2 days ago.` — the count is the number the fit used,
    /// not the number of readings stored, and the age is calendar days.
    private func calibrationLine(_ estimate: BloodPressureEstimate) -> String {
        let age = calibrationAgeDays(estimate)
        let when = age == 0 ? "today" : "\(age) \(age == 1 ? "day" : "days") ago"
        return "From \(estimate.calibrationPairCount) cuff mornings · last calibrated \(when)."
    }

    private func staleLine(_ estimate: BloodPressureEstimate) -> String {
        let age = calibrationAgeDays(estimate)
        return "Calibration is \(age) days old — add a fresh morning reading."
    }

    private func calibrationAgeDays(_ estimate: BloodPressureEstimate) -> Int {
        guard let last = estimate.lastCalibrationDay else { return 0 }
        let calendar = Calendar.current
        return max(
            0,
            calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: last),
                to: calendar.startOfDay(for: estimate.today)
            ).day ?? 0)
    }

    private static func refusalSentence(_ reason: BloodPressureMath.Refusal) -> String {
        switch reason {
        case .noOvernightReading:
            return "No overnight resting heart rate for today to estimate from."
        case .noRestingHeartRateVariance:
            return "Your calibration mornings stored the same resting rate, so there is no rate "
                + "change to estimate from. Add a reading on a morning with a different rate."
        case .estimateOutsidePlausibleRange:
            return "The estimate fell outside a plausible blood-pressure range, so it is not "
                + "shown. Check the calibration readings."
        case .tooFewPairs:
            return "Three mornings have not paired with an overnight resting rate yet."
        }
    }

    // MARK: - Heart Screener

    /// The card's labels and captions, `nonisolated static` so §14 can pin the copy without a
    /// renderer.
    public nonisolated static let ecgReportTitle = "LAST ECG REPORT"
    public nonisolated static let rhythmCheckTitle = "BEAT INTERVAL CHECK"
    public nonisolated static let ecgSourceCaption =
        "Recorded by an Apple Watch and classified by Apple. Not this app's measurement."
    public nonisolated static let ecgCaution =
        "Apple's classification, not a diagnosis. Talk to a clinician about what it means."
    public nonisolated static let rhythmCaption =
        "A beat-interval check, not an ECG. It cannot diagnose a rhythm."
    public nonisolated static let heartScreenerUnavailable =
        "No ECG in Apple Health and no stored beats to check. An ECG needs a recording from an "
        + "Apple Watch; the strap's own ECG capture is not implemented."

    private var heartScreenerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Heart Screener")

            switch heartScreener.state {
            case let .electrocardiogram(ecg):
                ecgReport(ecg)

            case let .rhythm(check):
                rhythmReport(check)

            case .unavailable:
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.ecgReportTitle)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)

                    Text("—")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textMuted)
                        .monospacedDigit()
                }
                caption(Self.heartScreenerUnavailable)
            }
        }
        .glassCard()
    }

    private func ecgReport(_ ecg: ElectrocardiogramReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.ecgReportTitle)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textSecondary)

            Text(ecg.classification.title)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(
                    ecg.classification == .atrialFibrillation
                        ? Theme.recoveryYellow : Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            caption(
                ecg.recordedAt.formatted(.dateTime.day().month(.abbreviated).year())
                    + (ecg.averageHeartRate.map { " · \($0) bpm" } ?? ""))

            caption(Self.ecgSourceCaption)

            if ecg.classification == .atrialFibrillation {
                Text(Self.ecgCaution)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.recoveryYellow)
                    .fixedSize(horizontal: false, vertical: true)
            } else if ecg.classification.isInconclusive {
                caption("The recording could not be classified. It is not a normal result.")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Last ECG report, \(Self.spoken(ecg.classification)), recorded "
                + ecg.recordedAt.formatted(.dateTime.day().month(.wide).year())
                + ". \(Self.ecgSourceCaption)")
    }

    private func rhythmReport(_ check: RhythmCheck) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.rhythmCheckTitle)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 18) {
                rhythmMetric("RMSSD", "\(Int(check.rmssdMs.rounded())) ms")
                rhythmMetric("pNN50", "\(Int(check.pnn50Percentage.rounded()))%")
            }
            HStack(spacing: 18) {
                rhythmMetric("IRREGULAR", String(format: "%.1f%%", check.irregularPercentage))
                rhythmMetric(
                    "PAUSES",
                    check.pauseCount == 1 ? "1" : "\(check.pauseCount)")
            }

            caption(rhythmWindow(check))
            caption(Self.rhythmCaption)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Beat interval check. RMSSD \(Int(check.rmssdMs.rounded())) milliseconds, pNN50 "
                + "\(Int(check.pnn50Percentage.rounded())) percent, "
                + String(format: "%.1f", check.irregularPercentage)
                + " percent irregular, \(check.pauseCount) pauses. \(Self.rhythmCaption)")
    }

    private func rhythmMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
        }
    }

    private func rhythmWindow(_ check: RhythmCheck) -> String {
        let date = check.windowEnd.formatted(.dateTime.day().month(.abbreviated))
        let minutes = max(
            1, Int((check.windowEnd.timeIntervalSince(check.windowStart) / 60).rounded()))
        // **The strip's length is printed because the check is a bounded sample, not the whole
        // night.** Thirty minutes is ~1,800 beats — far past the floor — and saying so keeps "the
        // night of" from claiming more than was read.
        let window = check.isFromSleep
            ? "From the night of \(date) · \(minutes) min"
            : "From the last \(minutes) min"
        return "\(window) · \(check.intervalCount) beats"
    }

    private static func spoken(_ classification: ElectrocardiogramReading.Classification) -> String {
        switch classification {
        case .sinusRhythm: return "sinus rhythm"
        case .atrialFibrillation: return "atrial fibrillation"
        case .inconclusiveLowHeartRate: return "inconclusive, low heart rate"
        case .inconclusiveHighHeartRate: return "inconclusive, high heart rate"
        case .inconclusivePoorReading: return "inconclusive, poor reading"
        case .inconclusiveOther: return "inconclusive"
        case .unrecognized: return "unrecognised classification"
        case .notSet: return "not classified"
        }
    }
}
