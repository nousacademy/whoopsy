import SwiftUI

/// The one control that adds a cuff reading — and, through its list, the one control that removes a
/// mistyped one.
///
/// **It writes a measured number into a local table and nothing else.** The estimate is fitted on
/// read, so a saved row changes the card immediately; there is no "recalibrate" step to forget.
///
/// The shape is `AddActivitySheet`'s: a `NavigationStack` the sheet owns, the page's dark background,
/// `.inlineNavigationTitle()`, a `✕` at `.cancellationAction`, and a bottom `SAVE` that is disabled
/// until the draft is valid. **The sheet does not dismiss itself** — the page dismisses it once the
/// write reports back, so a failed save leaves the entry on screen.
public struct BloodPressureEntrySheet: View {

    @Binding private var draft: BloodPressureDraft
    private let readings: [BloodPressureReading]
    private let isSaving: Bool
    private let onSave: () -> Void
    private let onDelete: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    public init(
        draft: Binding<BloodPressureDraft>,
        readings: [BloodPressureReading],
        isSaving: Bool,
        onSave: @escaping () -> Void,
        onDelete: @escaping (String) -> Void
    ) {
        self._draft = draft
        self.readings = readings
        self.isSaving = isSaving
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private static let gutter: CGFloat = 16

    public nonisolated static let title = "ADD CUFF READING"
    public nonisolated static let saveTitle = "SAVE"
    public nonisolated static let readingSectionTitle = "CUFF READING"
    public nonisolated static let whenSectionTitle = "WHEN"
    public nonisolated static let storedSectionTitle = "STORED READINGS"
    public nonisolated static let morningCaption =
        "Take it in the morning, before activity, so it pairs with that morning's overnight "
        + "resting rate."
    public nonisolated static let closeAccessibilityLabel = "Close"
    public nonisolated static let deleteAccessibilityPrefix = "Remove the reading from "

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    readingSection
                    whenSection
                    if draft.hasStartedEntry,
                       let message = draft.validationMessage(now: Date()) {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.recoveryRed)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    storedSection
                }
                .padding(.horizontal, Self.gutter)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The scroll view is the sheet's whole surface; without the explicit infinite frame its
            // background paints a column the width of its content (CLAUDE.md's scroll-view gotcha).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.backgroundDark)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .principal) { titleLabel }
            }
            .safeAreaInset(edge: .bottom) { saveButton }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Chrome

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityLabel(Self.closeAccessibilityLabel)
    }

    private var titleLabel: some View {
        Text(Self.title)
            .font(.system(size: 14, weight: .bold))
            .tracking(1.1)
            .foregroundStyle(Theme.textPrimary)
    }

    // MARK: - Fields

    private var readingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(Self.readingSectionTitle)

            VStack(spacing: 12) {
                field(title: "SYSTOLIC (mmHg)", text: $draft.systolicText)
                Divider().overlay(Theme.cardBorder)
                field(title: "DIASTOLIC (mmHg)", text: $draft.diastolicText)
                Divider().overlay(Theme.cardBorder)
                field(title: "PULSE (OPTIONAL)", text: $draft.pulseText)
            }
            .glassCard(cornerRadius: 12, padding: 14)

            Text(Self.morningCaption)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Theme.textSecondary)

            TextField(ActivityFigure.dash, text: text)
                .numericKeyboard(decimal: false)
                .monospacedDigit()
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var whenSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(Self.whenSectionTitle)

            DatePicker(
                Self.whenSectionTitle,
                selection: $draft.measuredAt,
                in: ...Date(),
                displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.compact)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 12, padding: 14)
        }
    }

    // MARK: - Stored readings

    private var storedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !readings.isEmpty {
                SectionLabel(Self.storedSectionTitle)

                VStack(spacing: 0) {
                    ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                        storedRow(reading)
                        if index < readings.count - 1 {
                            Divider().overlay(Theme.cardBorder)
                        }
                    }
                }
                .glassCard(cornerRadius: 12, padding: 14)
            }
        }
    }

    private func storedRow(_ reading: BloodPressureReading) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(reading.systolic)/\(reading.diastolic)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()

                Text(reading.measuredAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
            }

            Spacer(minLength: 0)

            if let pulse = reading.pulse {
                Text("\(pulse) bpm")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .monospacedDigit()
            }

            Button {
                onDelete(reading.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.recoveryRed)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityLabel(
                Self.deleteAccessibilityPrefix
                    + reading.measuredAt.formatted(.dateTime.day().month(.wide)))
        }
        .padding(.vertical, 8)
    }

    // MARK: - Save

    private var saveButton: some View {
        let isLive = draft.reading(now: Date()) != nil && !isSaving
        return Button {
            onSave()
        } label: {
            Text(Self.saveTitle)
                .font(.system(size: 15, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(isLive ? Theme.backgroundDark : Theme.textMuted)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(
                    isLive ? Theme.textPrimary : Theme.homeCard,
                    in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!isLive)
        .padding(.horizontal, Self.gutter)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.backgroundDark)
    }
}
