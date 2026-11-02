import SwiftUI

/// The guided session behind `Resonant Coherence Pacer`: a breath pacer, a hum cue on the exhale, and
/// one live figure — the share of the heart rate's variation sitting at the breathing frequency.
///
/// **It shows heart-rate coherence and nothing else about the body, and that is a data decision.** The
/// protocol describes RMSSD and an LF/HF split, both of which are spectra of the *R-R series*; this
/// app's live link carries at most four intervals per notification and usually one, so a live spectral
/// split would be built from a handful of pairs. Heart rate arrives at about one value a second, and
/// the oscillation this protocol chases is visible in it — so the gauge is `ResonanceCoherenceMath`'s
/// ratio, labelled as coherence, and the nightly HRV figures remain the place to read RMSSD and LF/HF.
/// **A pacer with no live heart rate still runs.** The breath cue needs no sensor, so the session is
/// usable with the strap off, and the gauge says why it is blank rather than drawing a zero.
///
/// **It ends in a summary, not in a write.** The session hands its result back to the sheet that
/// opened it, and `SAVE` on that sheet is what stores the entry — one writer for the row, the same as
/// every other receptive inactivity.
public struct ResonancePacerView: View {

    public nonisolated static let headline = "The Gateway / Monroe Protocol: Resonance Breathing"
    public nonisolated static let coherenceLabel = "COHERENCE"
    public nonisolated static let reachedText = "COHERENCE REACHED"
    public nonisolated static let buildingText = "BUILDING — the figure needs two minutes of beats"
    public nonisolated static let noSignalText = "NO LIVE HEART RATE — the breath guide runs without it"

    /// What a finished session reports.
    public struct Result: Equatable, Sendable {
        public let startedAt: Date
        public let durationSeconds: Int
        public let breathsPerMinute: Int
        public let peakCoherence: Double?

        /// The sentence written into the entry's note, so a stored session reads on the Home card the
        /// way it was run.
        public var summary: String {
            let minutes = Int((Double(durationSeconds) / 60).rounded())
            var parts = ["\(minutes) min", "\(breathsPerMinute) breaths/min"]
            if let peak = peakCoherence {
                parts.append("coherence \(Int((peak * 100).rounded()))%")
            }
            return parts.joined(separator: " · ")
        }
    }

    private let heartRates: (@Sendable () -> AsyncStream<Double>)?
    private let onFinish: (Result) -> Void
    private let onCancel: () -> Void

    /// The two patterns the protocol names. Both are six breaths a minute — a ten-second cycle — and
    /// differ only in how it is split, which is why the pacer's target frequency is one number.
    public enum Pattern: String, CaseIterable, Identifiable {
        case equal = "5-5"
        case vagal = "4-6"
        public var id: String { rawValue }
        public var inhale: Double { self == .equal ? 5 : 4 }
        public var exhale: Double { self == .equal ? 5 : 6 }
        public var title: String { self == .equal ? "5 IN / 5 OUT" : "4 IN / 6 OUT" }
    }

    private enum Length: Int, CaseIterable, Identifiable {
        case ten = 600
        case fifteen = 900
        public var id: Int { rawValue }
        public var title: String { self == .ten ? "10 MIN" : "15 MIN" }
    }

    @State private var pattern: Pattern = .equal
    @State private var length: Length = .ten
    @State private var isRunning = false
    @State private var startedAt: Date?
    @State private var elapsed: Double = 0
    @State private var cycles = 0
    @State private var samples: [(time: TimeInterval, value: Double)] = []
    @State private var coherence: Double?
    @State private var peak: Double?

    public init(
        heartRates: (@Sendable () -> AsyncStream<Double>)?,
        onFinish: @escaping (Result) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.heartRates = heartRates
        self.onFinish = onFinish
        self.onCancel = onCancel
    }

    public var body: some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.backgroundDark)
            .preferredColorScheme(.dark)
            .task(id: isRunning) { await readHeartRate() }
            .onDisappear { isRunning = false }
    }

    /// The body, split out so each section type-checks on its own — the single expression it replaced
    /// was large enough that the compiler gave up with a diagnostic rather than a reason.
    private var content: some View {
        VStack(spacing: 18) {
            Text(Self.headline.uppercased())
                .font(.system(size: 12, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)

            Spacer(minLength: 8)
            breathRing
            Spacer(minLength: 8)
            timerRow
            coherencePanel

            if !isRunning {
                choices
            }

            Button {
                if isRunning { finishEarly() } else { start() }
            } label: {
                Text(isRunning ? "END" : "START")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.backgroundDark)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.textPrimary))
            }
            .buttonStyle(.plain)

            Button("CLOSE", action: onCancel)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .buttonStyle(.plain)
        }
    }

    /// Reads live beats for the length of the session and keeps a bounded rolling window.
    private func readHeartRate() async {
        guard isRunning, let heartRates else { return }
        let started = Date()
        for await beats in heartRates() {
            guard isRunning else { return }
            let time = Date().timeIntervalSince(started)
            samples.append((time, beats))
            // A rolling four minutes: more than two windows of the floor, and bounded so a long
            // session does not re-transform an hour of beats every second.
            if let first = samples.first, time - first.time > 240 { samples.removeFirst() }
            if samples.count > 3, time > 5 {
                let value = ResonanceCoherenceMath.coherence(samples: samples)
                coherence = value
                if let value { peak = max(peak ?? 0, value) }
            }
        }
    }

    // MARK: - The breath

    private var phase: (title: String, progress: Double, inhaling: Bool) {
        guard isRunning else { return ("READY", 0, true) }
        let inhale = pattern.inhale
        let cycle = inhale + pattern.exhale
        let position = elapsed.truncatingRemainder(dividingBy: cycle)
        if position < inhale {
            return ("INHALE", position / inhale, true)
        }
        return ("EXHALE · HUM", (position - inhale) / pattern.exhale, false)
    }

    private var breathRing: some View {
        let current = phase
        // The ring grows on the inhale and falls on the exhale: a circle that fits the chest rather
        // than a bar, because the instruction is a size and a pace, not a quantity.
        let diameter = 150 + 90 * current.progress
        return ZStack {
            Circle()
                .fill((current.inhaling ? Theme.livePulseCyan : Theme.recoveryGreen).opacity(0.16))
                .frame(width: diameter, height: diameter)
            Circle()
                .strokeBorder(
                    (current.inhaling ? Theme.livePulseCyan : Theme.recoveryGreen).opacity(0.8),
                    lineWidth: 2)
                .frame(width: diameter, height: diameter)
            VStack(spacing: 6) {
                Text(current.title)
                    .font(.system(size: 14, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textPrimary)
                if isRunning {
                    Text("\(Int((pattern.inhale + pattern.exhale))) S CYCLE")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMuted)
                }
            }
        }
        .frame(height: 260)
        .animation(isRunning ? .linear(duration: 0.25) : .none, value: elapsed)
        .task(id: isRunning) {
            guard isRunning else { return }
            let started = Date()
            while isRunning {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard isRunning else { return }
                let now = Date().timeIntervalSince(started)
                let previous = elapsed
                elapsed = now
                let cycle = pattern.inhale + pattern.exhale
                if Int(now / cycle) > Int(previous / cycle) { cycles += 1 }
                if now >= Double(length.rawValue) { finishEarly(); return }
            }
        }
    }

    private var timerRow: some View {
        HStack {
            Text(timeText)
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Text("\(cycles) CYCLES")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var timeText: String {
        let remaining = max(0, length.rawValue - Int(elapsed))
        return String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    // MARK: - The one live figure

    private var coherencePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Self.coherenceLabel)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if let coherence {
                    Text("\(Int((coherence * 100).rounded()))%")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                }
            }

            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.segmentedTrack).frame(height: 8)
                    if let coherence {
                        Capsule()
                            .fill(coherence >= ResonanceCoherenceMath.reachedThreshold
                                  ? Theme.recoveryGreen : Theme.livePulseCyan)
                            .frame(width: width * coherence, height: 8)
                    }
                    // Where "reached" begins, drawn so the number and the mark cannot disagree.
                    Rectangle()
                        .fill(Theme.textMuted)
                        .frame(width: 1.5, height: 14)
                        .offset(x: width * ResonanceCoherenceMath.reachedThreshold)
                }
                .frame(height: 14)
            }
            .frame(height: 14)

            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var caption: String {
        if heartRates == nil { return Self.noSignalText }
        guard let coherence else { return Self.buildingText }
        return coherence >= ResonanceCoherenceMath.reachedThreshold
            ? Self.reachedText
            : "A share of the heart rate's variation at the breathing frequency — not LF/HF, which is read from the night."
    }

    private var choices: some View {
        VStack(spacing: 10) {
            SegmentedPillControl(
                titles: Pattern.allCases.map(\.title),
                selectedIndex: Pattern.allCases.firstIndex(of: pattern) ?? 0,
                onSelect: { index in pattern = Pattern.allCases[index] })
            SegmentedPillControl(
                titles: Length.allCases.map(\.title),
                selectedIndex: Length.allCases.firstIndex(of: length) ?? 0,
                onSelect: { index in length = Length.allCases[index] })
        }
    }

    // MARK: - Running

    private func start() {
        startedAt = Date()
        elapsed = 0
        cycles = 0
        samples = []
        coherence = nil
        peak = nil
        isRunning = true
    }

    private func finishEarly() {
        guard let startedAt else { return onCancel() }
        isRunning = false
        onFinish(Result(
            startedAt: startedAt,
            durationSeconds: Int(elapsed),
            breathsPerMinute: 60 / Int(pattern.inhale + pattern.exhale),
            peakCoherence: peak))
    }
}
