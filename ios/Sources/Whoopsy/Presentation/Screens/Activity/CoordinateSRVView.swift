import Observation
import SwiftUI

/// The session's live readings, held in a reference the views observe individually.
///
/// **The heart rate arrives about once a second and only the AOL pause needs it.** Kept as `@State` on
/// the view, each sample re-rendered the whole session — including the text fields — while a reader was
/// typing; the arithmetic is the same, but a field that is redrawn under a keyboard is a field that can
/// lose its focus. An `@Observable` object scopes the update to the views that read it, and the only
/// one that does is the pause overlay.
@MainActor @Observable
private final class SRVReadings {
    var heartRate: Double?
}

/// The text-only SRV session: a locally generated target, five phases, and an unmask at the end.
///
/// ## It is a study, not a measurement
///
/// Nothing this screen draws comes from a sensor: the pointer, the coordinates and the epoch are
/// pseudo-random and generated on the phone, and the payload it unmasks is a bundled archetype rather
/// than a claim about a real place. The heart rate is the one measured thing on the page, and it is
/// read for the AOL pause's before/after only. The session's row is written when it ends, like the
/// pacer's and the cool-down's.
///
/// ## The five phases
///
/// 1. **Coordinate cue** — the pointer and the coordinate line. `INITIATE PROBE` stops the latency
///    timer the cue started, and the summary records how long the reader took.
/// 2. **Primitives** — four categories, one option each, as chips.
/// 3. **Advanced matrix** — three free-text fields, categorized so a perception stays an attribute
///    rather than an object.
/// 4. **AOL intercept** — available throughout the second and third phases: a button opens a sheet,
///    the guess is logged, and the session pauses for `aolPauseSeconds` with the heart rate on screen
///    before and after.
/// 5. **Summary and unmask** — the descriptors are consolidated, a noun check prompts a reader whose
///    advanced fields name an object, and `DECRYPT` reveals the payload and scores the primitives.
public struct CoordinateSRVView: View {

    /// One AOL intercept, kept out of the descriptors it was cleared from.
    public struct AOLIntercept: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let text: String
        public let beforeHeartRate: Double?
        public let afterHeartRate: Double?
        public let pauseSeconds: Int
    }

    /// What a finished session hands back: the note the entry stores and when the probe began.
    public struct Result: Equatable, Sendable {
        public let startedAt: Date
        public let note: String
    }

    public nonisolated static let headline = "Universal Coordinate Generation"
    public nonisolated static let probeTitle = "INITIATE PROBE"
    public nonisolated static let aolTitle = "AOL INTERCEPT"
    public nonisolated static let aolPrompt = "What is your brain guessing?"
    public nonisolated static let decryptTitle = "DECRYPT TARGET GROUND TRUTH"

    /// How long the session waits after an AOL intercept. Twenty seconds, inside the protocol's
    /// fifteen-to-thirty, and one constant rather than a range so the countdown and the record agree.
    public nonisolated static let aolPauseSeconds = 20

    public nonisolated static let disclaimer =
        "A text-only exercise. The coordinate is generated on this phone and the target is a local "
        + "archetype — nothing here measures a real place."

    private enum Phase { case cue, primitives, matrix, summary }

    @State private var target: SRVTarget
    @State private var phase: Phase = .cue
    @State private var cueShownAt = Date()
    @State private var probeStartedAt: Date?
    @State private var latencyMilliseconds: Int?
    @State private var selection: [String: String] = [:]
    @State private var auditoryText = ""
    @State private var luminanceText = ""
    @State private var structuralText = ""
    @State private var aolEntries: [AOLIntercept] = []
    @State private var isPresentingAOL = false
    @State private var aolDraft = ""
    @State private var pauseRemaining: Int?
    @State private var readings = SRVReadings()
    @State private var revealed: Bool = false
    @State private var matchScore: Double?

    private let heartRates: (@Sendable () -> AsyncStream<Double>)?
    private let onFinish: (Result) -> Void
    private let onCancel: () -> Void

    public init(
        target: SRVTarget = SRVTargetMath.makeTarget(),
        heartRates: (@Sendable () -> AsyncStream<Double>)?,
        onFinish: @escaping (Result) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _target = State(initialValue: target)
        self.heartRates = heartRates
        self.onFinish = onFinish
        self.onCancel = onCancel
    }

    public var body: some View {
        ZStack {
            content
            if let remaining = pauseRemaining { pauseOverlay(remaining) }
        }
        .background(Theme.backgroundDark)
        .preferredColorScheme(.dark)
        .task { await readHeartRate() }
        .sheet(isPresented: $isPresentingAOL) { aolSheet }
    }

    private var content: some View {
        VStack(spacing: 14) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch phase {
                    case .cue: cuePanel
                    case .primitives: primitivesPanel
                    case .matrix: matrixPanel
                    case .summary: summaryPanel
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            footer
        }
        .padding(20)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(Self.headline.uppercased())
                .font(.system(size: 12, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
            Button("CLOSE", action: onCancel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textMuted)
                .buttonStyle(.plain)
        }
    }

    // MARK: - Phase 1 — the cue

    private var cuePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(target.pointer)
                .font(.system(size: 34, weight: .bold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(Theme.textPrimary)

            Text(SRVTargetMath.coordinateText(target))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(Self.disclaimer)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14, padding: 16)
    }

    // MARK: - Phase 2 — primitives

    private var primitivesPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(SRVPrimitive.allCases) { primitive in
                VStack(alignment: .leading, spacing: 8) {
                    Text(primitive.title.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.9)
                        .foregroundStyle(Theme.textSecondary)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 82), spacing: 8)],
                        alignment: .leading, spacing: 8
                    ) {
                        ForEach(primitive.options, id: \.self) { option in
                            chip(
                                option.uppercased(),
                                isOn: selection[primitive.rawValue] == option
                            ) {
                                if selection[primitive.rawValue] == option {
                                    selection[primitive.rawValue] = nil
                                } else {
                                    selection[primitive.rawValue] = option
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Phase 3 — the matrix

    private var matrixPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            matrixField(
                title: "COLLOQUIAL / AUDITORY",
                placeholder: "Low hum, rhythmic thud, wind hiss, silent",
                text: $auditoryText)
            matrixField(
                title: "LUMINANCE / VISUAL PRIMITIVE",
                placeholder: "Bright central point, dark gradient, high-contrast edge",
                text: $luminanceText)
            matrixField(
                title: "DIMENSIONAL / STRUCTURAL LINES",
                placeholder: "Vertical emphasis, diagonal expanse, curved perimeter",
                text: $structuralText)
        }
    }

    private func matrixField(
        title: String, placeholder: String, text: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Theme.textSecondary)

            ZStack(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textMuted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }

                // **`TextEditor` rather than a vertical `TextField`.** The multi-line `TextField` was
                // losing its focus after a character inside this cover; a `TextEditor` is the UIKit
                // text view underneath and keeps the keyboard attached while the page re-renders.
                TextEditor(text: text)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textPrimary)
                    .tint(Theme.actionTint)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 64)
                    .padding(.horizontal, -5)
            }
            .glassCard(cornerRadius: 12, padding: 12)
        }
    }

    // MARK: - Phase 5 — summary, validation and unmask

    private var advancedText: String {
        [auditoryText, luminanceText, structuralText]
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nouns: [String] {
        SRVTargetMath.highLevelNouns(in: advancedText)
    }

    private var summaryPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(target.pointer)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                Text(SRVTargetMath.coordinateText(target))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                if let latencyMilliseconds {
                    Text("Latency \(latencyMilliseconds) ms")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }
            }

            summarySection("PRIMITIVES", body: primitivesSummary)
            if !auditoryText.isEmpty { summarySection("AUDITORY", body: auditoryText) }
            if !luminanceText.isEmpty { summarySection("LUMINANCE", body: luminanceText) }
            if !structuralText.isEmpty { summarySection("STRUCTURAL", body: structuralText) }

            if !nouns.isEmpty, !revealed {
                Text(
                    "This reads like an object rather than a sensation: "
                        + nouns.joined(separator: ", ")
                        + ". Reduce those words to what was felt before unmasking.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.recoveryYellow)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !aolEntries.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AOL CONTAINER")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.9)
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(aolEntries) { entry in
                        Text("“\(entry.text)” — HR " + heartRateDelta(entry))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if revealed {
                revealedPanel
            }
        }
    }

    private func summarySection(_ title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Theme.textSecondary)
            Text(body)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var revealedPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GROUND TRUTH")
                .font(.system(size: 10, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Theme.textSecondary)
            Text(target.groundTruth.name)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            Text(target.groundTruth.detail)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(scoreText)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cardBorder, lineWidth: 1))
    }

    private var scoreText: String {
        guard let matchScore, let count = selectedCount else { return "No primitives selected" }
        return "\(Int((matchScore * 100).rounded()))% match over \(count) "
            + (count == 1 ? "primitive" : "primitives")
    }

    private var selectedCount: Int? {
        let count = selection.filter { SRVPrimitive(rawValue: $0.key) != nil }.count
        return count > 0 ? count : nil
    }

    private var primitivesSummary: String {
        guard let selectedCount else { return "None selected" }
        return SRVPrimitive.allCases.compactMap { primitive -> String? in
            guard let value = selection[primitive.rawValue] else { return nil }
            return "\(primitive.title.lowercased()) \(value)"
        }.joined(separator: " · ")
    }

    private func heartRateDelta(_ entry: AOLIntercept) -> String {
        guard let before = entry.beforeHeartRate, let after = entry.afterHeartRate else {
            return "not measured"
        }
        return "\(Int(before.rounded()))→\(Int(after.rounded())) over \(entry.pauseSeconds) s"
    }

    // MARK: - The footer's control

    private var footer: some View {
        HStack(spacing: 12) {
            if showsAOL {
                Button {
                    aolDraft = ""
                    isPresentingAOL = true
                } label: {
                    Text(Self.aolTitle)
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.9)
                        .foregroundStyle(Theme.recoveryYellow)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Theme.recoveryYellow.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .disabled(pauseRemaining != nil)
            }

            Button(action: advance) {
                Text(footerTitle)
                    .font(.system(size: 13, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(Theme.backgroundDark)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.textPrimary))
            }
            .buttonStyle(.plain)
            // **No `disabled` here for the unrevealed summary.** The same control both reveals the
            // target and saves the session, so gating it on `revealed` disabled the only way to
            // become revealed — the button read `DECRYPT TARGET GROUND TRUTH` and could not be pressed.
        }
    }

    private var footerTitle: String {
        switch phase {
        case .cue: return Self.probeTitle
        case .primitives, .matrix: return "NEXT"
        case .summary: return revealed ? "SAVE SESSION" : Self.decryptTitle
        }
    }

    private var showsAOL: Bool {
        phase == .primitives || phase == .matrix
    }

    private func advance() {
        switch phase {
        case .cue:
            probeStartedAt = Date()
            latencyMilliseconds = max(
                0, Int(Date().timeIntervalSince(cueShownAt) * 1_000))
            phase = .primitives
        case .primitives:
            phase = .matrix
        case .matrix:
            phase = .summary
        case .summary:
            if revealed {
                onFinish(Result(startedAt: probeStartedAt ?? Date(), note: noteText))
            } else {
                matchScore = SRVTargetMath.matchScore(
                    selection: selection, groundTruth: target.groundTruth)
                revealed = true
            }
        }
    }

    // MARK: - AOL

    private var aolSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.aolPrompt)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Logged into the AOL container, not the descriptor field.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
            ZStack(alignment: .topLeading) {
                if aolDraft.isEmpty {
                    Text("Looks like…")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textMuted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $aolDraft)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textPrimary)
                    .tint(Theme.actionTint)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 80)
                    .padding(.horizontal, -5)
            }
            .glassCard(cornerRadius: 12, padding: 12)
            HStack {
                Button("CANCEL") { isPresentingAOL = false }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .buttonStyle(.plain)
                Spacer()
                Button("LOG") { logAOL() }
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(Theme.textPrimary)
                    .buttonStyle(.plain)
                    .disabled(aolDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.backgroundDark)
        .presentationDetents([.height(260)])
        .preferredColorScheme(.dark)
    }

    private func logAOL() {
        let text = aolDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        aolDraft = ""
        isPresentingAOL = false
        let before = readings.heartRate
        pauseRemaining = Self.aolPauseSeconds
        Task { @MainActor in
            var remaining = Self.aolPauseSeconds
            while remaining > 0, pauseRemaining != nil {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                remaining -= 1
                pauseRemaining = remaining
            }
            aolEntries.append(AOLIntercept(
                text: text,
                beforeHeartRate: before,
                afterHeartRate: readings.heartRate,
                pauseSeconds: Self.aolPauseSeconds))
            pauseRemaining = nil
        }
    }

    private func pauseOverlay(_ remaining: Int) -> some View {
        VStack(spacing: 10) {
            Text("RECOVERING")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)
            Text("\(remaining)")
                .font(.system(size: 44, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
            if let heartRate = readings.heartRate {
                Text("\(Int(heartRate.rounded())) bpm")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.backgroundDark.opacity(0.94))
    }

    // MARK: - Reading

    private func readHeartRate() async {
        guard let heartRates else { return }
        for await beats in heartRates() {
            readings.heartRate = beats
        }
    }

    // MARK: - The note

    private var noteText: String {
        var lines: [String] = []
        lines.append("SRV target \(target.pointer)")
        lines.append(SRVTargetMath.coordinateText(target))
        if let latencyMilliseconds { lines.append("Latency \(latencyMilliseconds) ms") }
        lines.append("Primitives: \(primitivesSummary)")
        if !auditoryText.isEmpty { lines.append("Auditory: \(auditoryText)") }
        if !luminanceText.isEmpty { lines.append("Luminance: \(luminanceText)") }
        if !structuralText.isEmpty { lines.append("Structural: \(structuralText)") }
        for entry in aolEntries {
            lines.append("AOL: “\(entry.text)” (\(heartRateDelta(entry)))")
        }
        lines.append("Unmasked: \(target.groundTruth.name) — \(target.groundTruth.detail)")
        lines.append(scoreText)
        return lines.joined(separator: "\n")
    }

    // MARK: - The chip

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isOn ? Theme.backgroundDark : Theme.textSecondary)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(isOn ? Theme.textPrimary : Theme.cardBackground))
                .overlay(
                    Capsule().strokeBorder(isOn ? Color.clear : Theme.cardBorder, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}
