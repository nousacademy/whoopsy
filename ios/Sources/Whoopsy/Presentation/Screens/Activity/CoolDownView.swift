import SwiftUI

/// The guided session behind `Cool-Down & Baseline Entry`: sensory reduction, a foot-to-face
/// progressive muscle relaxation, and a rest period whose heart rate is read as it falls.
///
/// ## The session is three phases, and only the last is measured
///
/// 1. **Setup** — the length (10, 15 or 20 minutes), a checklist of the room, and a free field for the
///    *mind-clearing dump* the protocol asks for.
/// 2. **The scan** — eight muscle groups from the feet to the face, five seconds of tension and ten of
///    release each, which is the two minutes the protocol budgets for it. The cue is the phase a reader
///    follows with their eyes closed, so it is one verb and one body part per stage rather than a
///    paragraph.
/// 3. **The rest** — the remainder of the session, undirected. The protocol's "quiet, undirected
///    period" is exactly a period with no instruction, so the screen falls quiet too.
///
/// ## What it measures, and what it refuses to
///
/// **Resting heart rate decay is live and dense.** `CoolDownMath.decay` is handed the session's own
/// trace as it arrives, and the panel shows the opening rate, the settled low, the drop and when the
/// low arrived. That is the protocol's first figure and the app has a producer for it.
///
/// **lnRMSSD is last night's, against a personal baseline.** The protocol's second figure is HRV, and
/// this app has no live HRV: the strap sends roughly one R-R interval per notification, so a live
/// RMSSD would be built from a handful of pairs — the same limit `ResonanceCoherenceMath` records. The
/// night's stored RMSSD, logged and compared against the recent nights that have one, is the honest
/// stand-in and the one the protocol itself describes (a personal rolling baseline rather than
/// population norms). The panel says whose number it is.
///
/// **No index is drawn from one half.** `CoolDownMath.index` returns `nil` unless both the decay and
/// the night's baseline exist, and the panel draws `—` with the reason rather than a figure built from
/// whichever half it happened to have.
///
/// ## It ends in a summary, not in a write
///
/// The session hands its result back to the sheet that opened it; that sheet already owns `SAVE`, so
/// there is one writer for the row and a closed session can still be discarded. The note is composed
/// there, from `Result.summary` and the reader's own dump.
public struct CoolDownView: View {

    public nonisolated static let headline = "AOL Depressurization (Cool-Down)"
    public nonisolated static let indexLabel = "RECEPTIVE INDEX"

    /// What the decay panel says when the caller has no strap path at all, and when it has one but the
    /// session is younger than `CoolDownMath.minimumSessionSeconds`.
    public nonisolated static let noSignalText = "NO LIVE HEART RATE — the decay panel is blank"
    public nonisolated static let buildingText = "BUILDING — the decay needs five minutes of beats"

    /// The protocol's own instructions, one per setup row. The third is deliberately an *or*: a
    /// completely silent room is hard to find and a single steady sound masks a house just as well.
    public nonisolated static let environmentItems = [
        "Lights off",
        "Eyes closed or covered",
        "Quiet, or one steady sound",
    ]

    /// One stage of the body scan.
    public struct MuscleGroup: Equatable, Sendable {
        public let name: String
        public let cue: String
    }

    /// Feet to face, which is the order the protocol names — the direction is the point: the scan
    /// moves up so the end of it lands on the jaw and the eyes, which is where a mind that has been
    /// working holds tension.
    public nonisolated static let muscleGroups: [MuscleGroup] = [
        MuscleGroup(name: "Feet", cue: "curl the toes and press the heels down"),
        MuscleGroup(name: "Calves", cue: "point the toes away and tighten the shins"),
        MuscleGroup(name: "Thighs", cue: "press the knees together"),
        MuscleGroup(name: "Glutes", cue: "brace as if about to stand"),
        MuscleGroup(name: "Abdomen", cue: "draw the belly in and hold it"),
        MuscleGroup(name: "Hands", cue: "make fists and flex the wrists"),
        MuscleGroup(name: "Shoulders", cue: "raise both shoulders toward the ears"),
        MuscleGroup(name: "Face", cue: "squeeze the eyes and clench the jaw"),
    ]

    /// Five seconds of tension and ten of release per group — `CoolDownMath`'s session needs the scan
    /// out of the way early, and ten seconds is the shortest release a reader can actually let go on.
    public nonisolated static let tenseSeconds: TimeInterval = 5
    public nonisolated static let releaseSeconds: TimeInterval = 10

    /// The scan's whole length, two minutes for eight groups. The rest of the session is rest.
    public nonisolated static let scanSeconds: TimeInterval =
        Double(muscleGroups.count) * (tenseSeconds + releaseSeconds)

    /// What a finished session reports. The sheet turns this into the entry's note and start time.
    public struct Result: Equatable, Sendable {
        public let startedAt: Date
        public let durationSeconds: Int
        /// The protocol's composite, or `nil` when either half of it was missing.
        public let index: Int?
        public let startRate: Double?
        public let lowRate: Double?
        public let settledAt: TimeInterval?
        /// What the reader typed into the mind-clearing dump, verbatim.
        public let dump: String

        /// The sentence the sheet writes into the entry's note, so a stored session reads on the Home
        /// card the way it was run.
        public var summary: String {
            let minutes = Int((Double(durationSeconds) / 60).rounded())
            var parts = ["\(minutes) min"]
            if let startRate, let lowRate {
                parts.append("RHR \(Int(startRate.rounded())) → \(Int(lowRate.rounded())) bpm")
            } else {
                parts.append("no live heart rate")
            }
            if let settledAt {
                parts.append("settled \(Self.clock(settledAt))")
            }
            parts.append("index \(index.map(String.init) ?? "—")")
            return parts.joined(separator: " · ")
        }

        static func clock(_ seconds: TimeInterval) -> String {
            let total = Int(seconds.rounded())
            return "\(total / 60):" + String(format: "%02d", total % 60)
        }
    }

    private enum Length: Int, CaseIterable, Identifiable {
        case ten = 600
        case fifteen = 900
        case twenty = 1200
        public var id: Int { rawValue }
        public var title: String {
            switch self {
            case .ten: return "10 MIN"
            case .fifteen: return "15 MIN"
            case .twenty: return "20 MIN"
            }
        }
    }

    /// Live beats, or `nil` when the caller has no strap path.
    private let heartRates: (@Sendable () -> AsyncStream<Double>)?
    /// The night's figures. A closure rather than values because reading them is a database call and
    /// the view is built inside a `.fullScreenCover` closure, where a synchronous read cannot happen.
    private let factsProvider: (@Sendable () async -> CoolDownMath.Facts)?
    private let onFinish: (Result) -> Void
    private let onCancel: () -> Void

    @State private var length: Length = .ten
    @State private var isRunning = false
    @State private var startedAt: Date?
    @State private var elapsed: Double = 0
    @State private var samples: [(time: TimeInterval, value: Double)] = []
    @State private var checked: Set<String> = []
    @State private var dump = ""
    @State private var facts: CoolDownMath.Facts?

    /// The clock every elapsed figure is measured from — see `ResonancePacerView.clockStartedAt`: it
    /// moves by the time the scene was away, so a locked phone pauses the session.
    @State private var clockStartedAt = Date()
    @Environment(\.scenePhase) private var scenePhase
    @State private var pausedAt: Date?

    /// The spoken guidance, on by default — see `SessionVoice`. The cool-down is the session that needs
    /// it most: the scan asks the reader to work through the body with their eyes closed, and the phone
    /// cannot be read in that posture at all.
    @AppStorage(SessionVoice.enabledKey) private var voiceEnabled = true
    @State private var voice = SessionVoice()

    /// The scan's state: which group, which half of it, how far through the hold, and whether the
    /// session has moved on to the rest.
    ///
    /// **Sequential, like the pacer's breath** — a stage's cue is spoken first and its hold begins when
    /// the voice stops, so the scan runs longer than `scanSeconds`'s arithmetic and nothing is spoken
    /// over the countdown a reader is following.
    @State private var currentGroupIndex = 0
    @State private var isTensingStage = true
    @State private var stageProgress: Double = 0
    @State private var isResting = false
    @State private var isListening = false
    /// When the current hold began; moved with `clockStartedAt` on a scene pause.
    @State private var stageStartedAt: Date?

    public init(
        heartRates: (@Sendable () -> AsyncStream<Double>)?,
        facts: (@Sendable () async -> CoolDownMath.Facts)?,
        onFinish: @escaping (Result) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.heartRates = heartRates
        self.factsProvider = facts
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
            .task(id: isRunning) { await tick() }
            .task(id: isRunning) { await scanStages() }
            .task { await loadFacts() }
            .keepsScreenAwakeDuringSession()
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if let pausedAt {
                        let away = Date().timeIntervalSince(pausedAt)
                        clockStartedAt = clockStartedAt.addingTimeInterval(away)
                        if let stageStartedAt {
                            self.stageStartedAt = stageStartedAt.addingTimeInterval(away)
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

    /// Split out for `ResonancePacerView`'s reason: the single expression it replaced was large enough
    /// that the compiler stopped with a diagnostic rather than a reason.
    private var content: some View {
        VStack(spacing: 16) {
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

            ScrollView {
                VStack(spacing: 16) {
                    if isRunning { runningPanel } else { setupPanel }
                }
                .frame(maxWidth: .infinity)
            }

            Button {
                if isRunning { finish(result: liveResult) } else { start() }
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

    // MARK: - Setup

    private var setupPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            SegmentedPillControl(
                titles: Length.allCases.map(\.title),
                selectedIndex: Length.allCases.firstIndex(of: length) ?? 0,
                onSelect: { index in length = Length.allCases[index] })

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Environment")
                Divider().overlay(Theme.cardBorder)
                ForEach(Self.environmentItems, id: \.self) { item in
                    Button { toggle(item) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: checked.contains(item)
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(checked.contains(item)
                                                 ? Theme.recoveryGreen : Theme.textMuted)
                            Text(item)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item)
                }
            }
            .glassCard(cornerRadius: 12, padding: 14)

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Mind-clearing dump")
                Divider().overlay(Theme.cardBorder)
                TextField(
                    "Whatever is still running — write it down and leave it here.",
                    text: $dump, axis: .vertical
                )
                .lineLimit(2...5)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.actionTint)
                .glassCard(cornerRadius: 12, padding: 12)
            }

            Text("Two minutes of a foot-to-face body scan, then rest with no instruction. The session "
                + "reads your heart rate as it falls — the opening rate, the settled low, and how long "
                + "that took — and pairs it with last night's lnRMSSD against its personal baseline.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ item: String) {
        if checked.contains(item) { checked.remove(item) } else { checked.insert(item) }
    }

    // MARK: - Running

    private var runningPanel: some View {
        VStack(spacing: 16) {
            timerRow
            instructionCard
            decayPanel
        }
    }

    private var remaining: Int { max(0, length.rawValue - Int(elapsed)) }

    private var timerRow: some View {
        HStack {
            Text(Self.Result.clock(Double(remaining)))
                .font(.system(size: 24, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(isResting ? "REST" : "SCAN")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    /// The stage the reader is on. The driver advances it; the rest has no stages because the
    /// protocol gives none.
    @ViewBuilder
    private var instructionCard: some View {
        if !isResting {
            let group = Self.muscleGroups[
                min(max(currentGroupIndex, 0), Self.muscleGroups.count - 1)]
            VStack(spacing: 8) {
                Text(group.name.uppercased())
                    .font(.system(size: 16, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textPrimary)
                Text(isTensingStage ? "TENSE" : "RELEASE")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(isTensingStage ? Theme.recoveryYellow : Theme.recoveryGreen)
                Text(isTensingStage ? group.cue : "let go — completely, and stay still")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(isListening ? "LISTEN" : "\(stageRemaining) s")
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 12, padding: 16)
        } else {
            VStack(spacing: 6) {
                Text("REST")
                    .font(.system(size: 14, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textPrimary)
                Text("No instruction. Let the breath find its own pace and stay with the silence.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 12, padding: 16)
        }
    }

    /// The hold's length and its remaining whole seconds, for the stage card.
    private var stageSeconds: TimeInterval {
        isTensingStage ? Self.tenseSeconds : Self.releaseSeconds
    }

    private var stageRemaining: Int {
        max(1, Int(ceil(stageSeconds * (1 - stageProgress))))
    }

    // MARK: - The measured half

    /// The decay for the trace so far, or `nil` until the trace is long enough to answer.
    private var liveDecay: CoolDownMath.Decay? {
        CoolDownMath.decay(samples: samples)
    }

    private var parasympathetic: Double? {
        guard let facts, let latest = facts.latestLnRMSSD else { return nil }
        return CoolDownMath.parasympatheticScore(lnRMSSD: latest, baseline: facts.baseline)
    }

    private var liveIndex: Int? {
        CoolDownMath.index(
            decay: liveDecay, duration: elapsed, parasympathetic: parasympathetic)
    }

    private var liveResult: Result {
        let decay = liveDecay
        return Result(
            startedAt: startedAt ?? Date(),
            durationSeconds: Int(elapsed),
            index: liveIndex,
            startRate: decay?.startRate,
            lowRate: decay?.lowRate,
            settledAt: decay.flatMap { $0.drop > 0 ? $0.settledAt : nil },
            dump: dump.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var decayPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Self.indexLabel)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(liveIndex.map(String.init) ?? ActivityFigure.dash)
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
            }

            HStack(spacing: 0) {
                figure("NOW", currentRate)
                figure("OPENING", liveDecay.map { "\(Int($0.startRate.rounded()))" })
                figure("LOW", liveDecay.map { "\(Int($0.lowRate.rounded()))" })
                figure("DROP", liveDecay.map { "−\(Int($0.drop.rounded()))" })
            }
            .padding(.vertical, 4)

            heartTrace

            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard(cornerRadius: 12, padding: 14)
    }

    private func figure(_ label: String, _ value: String?) -> some View {
        VStack(spacing: 3) {
            Text(value ?? ActivityFigure.dash)
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Theme.textMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private var currentRate: String? {
        guard let last = samples.last else { return nil }
        return "\(Int(last.value.rounded()))"
    }

    /// A bare trace with no axes. It is a shape, not a chart: the four figures above carry the numbers,
    /// and an axis on a panel that is read with the eyes half closed is noise.
    @ViewBuilder
    private var heartTrace: some View {
        if samples.count > 2 {
            GeometryReader { proxy in
                let values = samples.map(\.value)
                let high = values.max() ?? 0
                let low = values.min() ?? 0
                let span = max(high - low, 1)
                let width = proxy.size.width
                let height = proxy.size.height
                Path { path in
                    for (index, sample) in samples.enumerated() {
                        let x = width * Double(index) / Double(max(samples.count - 1, 1))
                        let y = height * (1 - (sample.value - low) / span)
                        let point = CGPoint(x: x, y: y)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(Theme.livePulseCyan.opacity(0.85), lineWidth: 1.5)
            }
            .frame(height: 34)
        } else {
            Rectangle()
                .fill(Theme.segmentedTrack)
                .frame(height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }

    private var caption: String {
        if heartRates == nil { return Self.noSignalText }
        if facts == nil || facts?.latestLnRMSSD == nil {
            return "No stored HRV from last night, so the index has no second half and stays a dash."
        }
        if liveDecay == nil { return Self.buildingText }
        if liveIndex == nil {
            return "The decay is in and the night's lnRMSSD is in, but the baseline needs "
                + "\(CoolDownMath.minimumBaselineNights) stored nights before it can be compared."
        }
        return "Scale uses last night's logged lnRMSSD against the \(facts?.nightsCounted ?? 0)-night "
            + "baseline, not a live HRV estimate."
    }

    // MARK: - Reading

    private func readHeartRate() async {
        guard isRunning, let heartRates else { return }
        for await beats in heartRates() {
            guard isRunning else { return }
            let time = Date().timeIntervalSince(clockStartedAt)
            samples.append((time, beats))
        }
    }

    private func loadFacts() async {
        guard let factsProvider else { return }
        let loaded = await factsProvider()
        if !loaded.isNone { facts = loaded }
    }

    // MARK: - Running

    private func start() {
        startedAt = Date()
        clockStartedAt = startedAt ?? Date()
        pausedAt = nil
        elapsed = 0
        samples = []
        currentGroupIndex = 0
        isTensingStage = true
        stageProgress = 0
        isResting = false
        isListening = false
        stageStartedAt = nil
        isRunning = true
    }

    private func finish(result: Result) {
        voice.stop()
        isListening = false
        isRunning = false
        onFinish(result)
    }

    /// The session's clock. A `.task(id:)` restarts it on start and stops it on finish, and every tick
    /// re-derives the phase from `elapsed`, so a late wake cannot make the scan skip a group.
    private func tick() async {
        guard isRunning else { return }
        while isRunning {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard isRunning else { return }
            let now = Date().timeIntervalSince(clockStartedAt)
            elapsed = now

            if now >= Double(length.rawValue) {
                finish(result: liveResult)
                return
            }
        }
    }
}

// MARK: - The scan's driver

private extension CoolDownView {

    /// One stage at a time, its cue before its hold — the cool-down's half of `ResonancePacerView.breathe`.
    ///
    /// **The cue is awaited and the hold starts when it finishes**, which is the reader's instruction and
    /// the reason the scan is longer than eight pairs of 5 and 10: the voice is part of the stage rather
    /// than an announcement over it. The rest begins after the last release, and its cue is spoken once
    /// without a hold — the rest is the remainder of the session, not a timed stage.
    func scanStages() async {
        guard isRunning else { return }
        for (index, group) in Self.muscleGroups.enumerated() {
            for tensing in [true, false] {
                guard isRunning else { return }
                currentGroupIndex = index
                isTensingStage = tensing
                stageProgress = 0
                let seconds = tensing ? Self.tenseSeconds : Self.releaseSeconds

                if voiceEnabled {
                    isListening = true
                    let cue = tensing
                        ? SessionVoice.scanTenseCue(
                            group: group.name, instruction: group.cue, seconds: Int(seconds))
                        : SessionVoice.scanReleaseCue(seconds: Int(seconds))
                    await voice.speakAndWait(cue)
                    isListening = false
                    guard isRunning else { return }
                }

                stageStartedAt = Date()
                while isRunning {
                    guard let origin = stageStartedAt else { break }
                    let intoHold = Date().timeIntervalSince(origin)
                    if intoHold >= seconds { break }
                    stageProgress = min(intoHold / seconds, 1)
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                stageProgress = 1

                if Date().timeIntervalSince(clockStartedAt) >= Double(length.rawValue) { return }
            }
        }

        isResting = true
        if voiceEnabled { voice.speak(SessionVoice.restCue) }
    }
}

private extension CoolDownMath.Facts {
    /// Whether the provider answered with nothing at all, which is the same as having no provider.
    var isNone: Bool {
        latestLnRMSSD == nil && baselineMean == nil && nightsCounted == 0
    }
}
