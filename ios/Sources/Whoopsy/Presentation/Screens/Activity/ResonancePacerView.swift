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

    /// The clock every elapsed figure is measured from — **and it moves when the scene goes away**, so a
    /// locked phone pauses the session rather than eating its minutes.
    ///
    /// The two tasks that read it (the tick and the heart-rate consumer) both measure against this
    /// value rather than each capturing its own `Date()`, which is what makes one shift pause both.
    @State private var clockStartedAt = Date()
    @Environment(\.scenePhase) private var scenePhase
    /// When the scene left `.active`, or `nil` while it is in front.
    @State private var pausedAt: Date?

    /// The spoken guidance, and whether it is on. **On by default**, because the session's whole ask is
    /// that the reader look away from the phone; the toggle in the header is how a reader turns it off.
    @AppStorage(SessionVoice.enabledKey) private var voiceEnabled = true
    @State private var voice = SessionVoice()

    /// The phase the driver is in, its hold and how far through the hold it is.
    ///
    /// **The clock is sequential rather than a modulo of the session's elapsed time**, because the
    /// reader asked for the cue first and the countdown after it — *"let it talk then the countdown
    /// starts"*. A phase therefore begins when its cue finishes, and the cycle is longer by however
    /// long the voice took.
    @State private var inhalingNow = true
    @State private var phaseProgress: Double = 0
    @State private var phaseSeconds: Double = 5
    /// True while the voice is speaking the phase's cue, which is the window before its hold begins.
    @State private var isListening = false
    /// When the current hold began. Moved with `clockStartedAt` when the scene pauses, so a locked
    /// phone does not eat the hold either.
    @State private var phaseStartedAt: Date?

    /// When the current breath began and how long the last whole breath took, so the coherence figure
    /// is measured **at the rate this session is actually breathing**. A voice-guided cycle is longer
    /// than 5-5 plus 4-6's arithmetic, and measuring it against a fixed 0.1 Hz would make calmer
    /// breathing read as less coherent.
    @State private var cycleStartedAt: Date?
    @State private var measuredTargetHz: Double = ResonanceCoherenceMath.targetHz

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
            .task(id: isRunning) { await tickElapsed() }
            .task(id: isRunning) { await breathe() }
            .keepsScreenAwakeDuringSession()
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    // **Resume where it stopped**, not where the wall clock got to: the pause shifts the
                    // clock's origin by the time the app was away, so the remaining minutes and the
                    // breath phase are the ones the reader left.
                    if let pausedAt {
                        let away = Date().timeIntervalSince(pausedAt)
                        clockStartedAt = clockStartedAt.addingTimeInterval(away)
                        if let phaseStartedAt {
                            self.phaseStartedAt = phaseStartedAt.addingTimeInterval(away)
                        }
                        // **The cycle clock moves with the other two.** It measures the breath the
                        // target rate is derived from; leaving it on the old origin made a cycle
                        // that spanned a lock include the whole away period, so the measured rate
                        // was far too low and the coherence band was centred on the wrong frequency.
                        if let cycleStartedAt {
                            self.cycleStartedAt = cycleStartedAt.addingTimeInterval(away)
                        }
                        self.pausedAt = nil
                    }
                } else {
                    pausedAt = Date()
                    voice.stop()
                }
            }
            .onDisappear {
                isRunning = false
                voice.stop()
            }
            .onChange(of: voiceEnabled) { _, isOn in
                if !isOn { voice.stop() }
            }
    }

    /// The body, split out so each section type-checks on its own — the single expression it replaced
    /// was large enough that the compiler gave up with a diagnostic rather than a reason.
    private var content: some View {
        VStack(spacing: 18) {
            ZStack(alignment: .top) {
                Text(Self.headline.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                HStack {
                    Spacer(minLength: 0)
                    SessionVoiceToggle()
                }
            }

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
        for await beats in heartRates() {
            guard isRunning else { return }
            // **A paused scene stops the window.** A beat that arrives while the app is away is
            // stamped against the pre-shift clock, and the resume moves the origin forward — so a
            // sample taken during the pause would sit *ahead* of every sample after it, breaking the
            // monotonic time axis `ResonanceCoherenceMath.coherence` interpolates over.
            guard pausedAt == nil else { continue }
            let time = Date().timeIntervalSince(clockStartedAt)
            samples.append((time, beats))
            // A rolling four minutes: more than two windows of the floor, and bounded so a long
            // session does not re-transform an hour of beats every second.
            if let first = samples.first, time - first.time > 240 { samples.removeFirst() }
            if samples.count > 3, time > 5 {
                let value = ResonanceCoherenceMath.coherence(
                    samples: samples, targetHz: measuredTargetHz)
                coherence = value
                if let value { peak = max(peak ?? 0, value) }
            }
        }
    }

    // MARK: - The breath

    private var phase: (title: String, progress: Double, inhaling: Bool) {
        guard isRunning else { return ("READY", 0, true) }
        if isListening { return ("LISTEN", 0, inhalingNow) }
        return (inhalingNow ? "INHALE" : "EXHALE · HUM", phaseProgress, inhalingNow)
    }

    /// The hold's remaining whole seconds, for the ring's caption. At least one, so the last second
    /// reads `1 S` rather than `0 S` under a ring still moving.
    private var holdRemaining: Int {
        max(1, Int(ceil(phaseSeconds * (1 - phaseProgress))))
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
                    Text(isListening ? "LISTEN" : "\(holdRemaining) S")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }
            }
        }
        .frame(height: 260)
        .animation(isRunning ? .linear(duration: 0.25) : .none, value: phaseProgress)
    }

    /// The session's two clocks, split because they answer different questions.
    ///
    /// **`tickElapsed` is the session's length** — how much of the chosen ten or fifteen minutes has
    /// gone — and it is the only thing that ends a session. **`breathe` is the rhythm**: it speaks a
    /// phase's cue, waits for the voice to finish, then runs that phase's hold. Splitting them is what
    /// makes the cue a lead-in rather than an interruption.
    private func tickElapsed() async {
        guard isRunning else { return }
        while isRunning {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard isRunning else { return }
            elapsed = Date().timeIntervalSince(clockStartedAt)
            if elapsed >= Double(length.rawValue) {
                finishEarly()
                return
            }
        }
    }

    /// One phase at a time, in order, with the voice in front of each hold.
    ///
    /// **The hold begins when the cue ends**, which is the reader's instruction and the reason the
    /// cycle is longer than the pattern's arithmetic: 5-5 plus two spoken cues is more than ten
    /// seconds. The alternative — holding while the voice is still talking — is what made the guide
    /// feel rushed.
    private func breathe() async {
        guard isRunning else { return }
        while isRunning {
            for inhaling in [true, false] {
                guard isRunning else { return }
                inhalingNow = inhaling
                phaseSeconds = inhaling ? pattern.inhale : pattern.exhale
                phaseProgress = 0

                if voiceEnabled {
                    isListening = true
                    await voice.speakAndWait(SessionVoice.breathCue(
                        inhaling: inhaling, seconds: Int(phaseSeconds)))
                    isListening = false
                    guard isRunning else { return }
                }

                phaseStartedAt = Date()
                while isRunning {
                    // **A pause holds the phase.** The resume shifts `phaseStartedAt` back by the
                    // away time, so advancing while paused would let a hold complete in the
                    // background and be measured as far longer than it was — the same corruption of
                    // `measuredTargetHz` the cycle clock shift removes.
                    if pausedAt != nil {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        continue
                    }
                    guard let origin = phaseStartedAt else { break }
                    let intoHold = Date().timeIntervalSince(origin)
                    if intoHold >= phaseSeconds { break }
                    phaseProgress = min(max(intoHold / phaseSeconds, 0), 1)
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                phaseProgress = 1
                if !inhaling {
                    cycles += 1
                    if let cycleStartedAt {
                        let seconds = Date().timeIntervalSince(cycleStartedAt)
                        if seconds > 0 {
                            // The two-minute floor is the window's own, not this measure's: a shorter
                            // cycle than that cannot be the rate a whole gauge is built on.
                            measuredTargetHz = min(max(1 / seconds, 0.04), 0.2)
                        }
                    }
                    self.cycleStartedAt = Date()
                }

                if pausedAt == nil, Date().timeIntervalSince(clockStartedAt) >= Double(length.rawValue) {
                    return
                }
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
        clockStartedAt = startedAt ?? Date()
        pausedAt = nil
        elapsed = 0
        cycles = 0
        samples = []
        coherence = nil
        peak = nil
        inhalingNow = true
        phaseProgress = 0
        phaseSeconds = pattern.inhale
        isListening = false
        phaseStartedAt = nil
        cycleStartedAt = Date()
        measuredTargetHz = ResonanceCoherenceMath.targetHz
        isRunning = true
    }

    private func finishEarly() {
        guard let startedAt else { return onCancel() }
        voice.stop()
        isListening = false
        isRunning = false
        onFinish(Result(
            startedAt: startedAt,
            durationSeconds: Int(elapsed),
            breathsPerMinute: 60 / Int(pattern.inhale + pattern.exhale),
            peakCoherence: peak))
    }
}
