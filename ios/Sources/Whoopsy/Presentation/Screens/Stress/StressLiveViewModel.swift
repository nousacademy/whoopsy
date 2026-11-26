import Foundation
import SwiftUI

/// The Stress Monitor page's live half: it extends the day's already-scored windows as new
/// five-minute buckets complete, without ever re-reading the fourteen-day baseline.
///
/// ## Why it polls rather than consumes the live streams
///
/// The live heart-rate record carries R-R intervals and a heart rate but **no accelerometer**, while
/// the stillness gate needs motion — from the samples when they measured it, or from the
/// `motionEpochs` the recorder writes from R1 otherwise. Polling the **unscored tail** of both tables
/// is the shape that works for either source: a drain writes samples the live stream never saw, a
/// connected strap writes epochs the drained samples do not carry, and a minute's tail is a handful
/// of rows rather than the 1.2 M a full evaluation reads.
///
/// ## What a tick may and may not do
///
/// It scores only buckets that are **complete** — a five-minute span whose end has passed — and only
/// those after the last stored window. The anchor is the day's first stored window's start, which is
/// the same anchor `AnalyzeStressUseCase` used, so a live window lands on the grid the stored ones
/// are on. It never rescales or replaces a stored window, and a refused bucket is skipped rather than
/// invented: a gap in the line is a window the model could not read.
///
/// ## Which baseline a live window is scored against
///
/// The day's carried baseline when there is one — the personal, fortnight reference, which also
/// stops a tick re-reading days of samples. When the day has none (fewer than three prior days with
/// stillness), the day was scored **relative to its own preceding hours**, so each live window gets
/// the same treatment: `StressWindowEvaluator.recentBaseline(before:windows:)` over the windows the
/// page already holds, whose features it carries. That is why a new window is appended with its
/// features — they are the next window's priors.
@MainActor @Observable public final class StressLiveViewModel {

    /// The day's windows as the page draws them: the stored ones, then any completed live ones.
    public private(set) var windows: [StressWindow] = []

    /// The most recent scored window, or `nil` on a day with none — the gauge's figure and time.
    public private(set) var latest: StressWindow?

    /// Whether the day's baseline is available, which is what live scoring stands on.
    public private(set) var canScoreLive = false

    /// What the windows on screen are scored against, so the page can name it.
    ///
    /// `.personal` on a day with three prior days of stillness; `.recent(span:)` otherwise, and the
    /// page says "your last 6 hours" rather than "your fortnight" because those are two different
    /// claims. `nil` before the first window is scored.
    public private(set) var baselineScope: StressBaselineScope?

    public private(set) var isTicking = false

    /// Whether the tick is waiting for the strap to send anything at all.
    ///
    /// **Distinct from a refused window**, and the page needs the difference: no samples is a link
    /// that is not carrying data, while a refused window is data that arrived and failed one of the
    /// model's three gates. "Nothing on screen" otherwise covers both.
    public private(set) var awaitingSamples = false

    /// Why the most recent complete bucket was refused, or `nil` when the last one scored.
    ///
    /// The page turns this into one sentence naming the missing input — a heart rate with no R-R
    /// intervals and a heart rate with no motion are two different problems, and the capture line
    /// alone was the only place they could be told apart.
    public private(set) var lastRefusal: StressWindowRefusal?

    /// The day being shown, for the header and the chart's calendar bounds.
    public private(set) var date: Date = Date()

    private let biometricRepository: any BiometricRepository
    private let motionRepository: (any MotionEpochRepository)?
    private let calendar: Calendar
    private let tickInterval: Duration
    /// The clock a tick reads. Injected so the suite can drive a tick at a fixed instant inside the
    /// waking window; production takes the default.
    private let now: () -> Date

    private var baseline: StressBaseline?
    private var anchor: Date?
    private var hasLoggedNoSamples = false

    /// Every window the gates let through, scored or not — the priors a recent baseline is built
    /// from.
    ///
    /// **Not the same array as `windows`**, and the difference is the point: a window with too few
    /// priors is not scored, so it is not drawn, but its features are real measurements and behind
    /// them sits another window. The analyzer keeps the same distinction (its `priors` grows by one
    /// per gate-passing bucket), which is what makes the live extension agree with a later full
    /// evaluation of the same day. The placeholders' scores are never read — `recentBaseline` reads
    /// `start` and `features`.
    private var priors: [StressWindow] = []

    public init(
        biometricRepository: any BiometricRepository,
        motionEpochRepository: (any MotionEpochRepository)? = nil,
        calendar: Calendar = .current,
        tickInterval: Duration = .seconds(60),
        now: @escaping () -> Date = { Date() }
    ) {
        self.biometricRepository = biometricRepository
        self.motionRepository = motionEpochRepository
        self.calendar = calendar
        self.tickInterval = tickInterval
        self.now = now
    }

    /// Seeds the page from Home's already-computed day and, for today, ticks until cancelled.
    ///
    /// The loop is the `.task` the page attaches, so leaving the screen cancels it — there is no
    /// detached timer to stop.
    public func run(day: StressDay?, date: Date) async {
        prepare(day: day, date: date)

        guard canScoreLive, calendar.isDateInToday(date) else { return }

        isTicking = true
        defer { isTicking = false }
        while !Task.isCancelled {
            await scoreNewWindows()
            do {
                try await Task.sleep(for: tickInterval)
            } catch {
                return
            }
        }
    }

    /// Seeds the page from Home's day **without starting the loop** — the first half of `run`.
    ///
    /// Public so the suite can exercise one tick (`scoreOnce()`) without an unbounded task, and so a
    /// caller can re-seed a page it already owns. It is not a second way to start ticking.
    public func prepare(day: StressDay?, date: Date) {
        self.date = date
        windows = day?.windows ?? []
        latest = windows.last
        priors = windows
        baseline = day?.baseline
        // A day exists and carries no baseline exactly when it was scored relative to its own
        // preceding hours — `StressDay`'s own rule — so the page can name that reference even though
        // there are four numbers nowhere to read it from.
        baselineScope = day.map { $0.baseline?.scope ?? .recent(span: StressMath.recentBaselineSpan) }
        anchor = windows.first?.start
        // **A stored window is no longer required to start.** The analyzer anchors its grid on the
        // first sample of the day's waking window, so the live monitor can establish the same anchor
        // itself — and requiring one stored window left the monitor dead on exactly the days it is
        // for: a fresh day, or any day Home has not reloaded since the strap started sending. A
        // carried baseline still makes scoring immediate; without one the first hour builds the
        // recent reference, which is the model's own rule rather than a startup failure.
        canScoreLive = StressMath.wakingWindow(on: date.startOfDay, calendar: calendar) != nil
        hasLoggedNoSamples = false
        awaitingSamples = false
        lastRefusal = nil
    }

    /// One tick: scores every bucket that has completed since the last stored window.
    ///
    /// Exposed so the suite can drive the decision without `run`'s unbounded loop; the loop's body is
    /// exactly this call.
    public func scoreOnce() async {
        await scoreNewWindows()
    }

    /// Scores every bucket that has completed since the last stored window.
    private func scoreNewWindows() async {
        // **The live half scores only the hours the model scores.** The analyzer filters to
        // `StressMath.wakingWindow` before it buckets anything, so a tick that ran past the window's
        // end would add a window the stored day could never hold — and the day average would drift
        // downwards through the evening for a reason nothing on screen would explain.
        guard let waking = StressMath.wakingWindow(on: date.startOfDay, calendar: calendar)
        else { return }
        let now = self.now()
        // Established lazily, because a day with no stored window still has a first sample to anchor
        // on — and until samples arrive there is no grid to score, which is a wait rather than an
        // absence. See `resolveAnchor`.
        guard let anchor = await resolveAnchor(waking: waking, now: now) else {
            awaitingSamples = true
            return
        }
        let windowSeconds = StressMath.windowSeconds

        // The next bucket index the line does not hold. `windows.count` is not it: the analyzer omits
        // buckets its gates refused, so a day with one scored window can be three buckets in.
        let lastStart = windows.last?.start
        let nextIndex: Int
        if let lastStart {
            nextIndex = Int(((lastStart.timeIntervalSince(anchor)) / windowSeconds).rounded()) + 1
        } else {
            nextIndex = 0
        }

        let start = anchor.addingTimeInterval(Double(nextIndex) * windowSeconds)
        guard start.addingTimeInterval(windowSeconds) <= now, waking.contains(start) else { return }

        let samples = (try? await biometricRepository.getSamples(from: start, to: now)) ?? []
        let epochs = (try? await motionRepository?.getMotionEpochs(from: start, to: now)) ?? []
        guard !samples.isEmpty else {
            awaitingSamples = true
            // **One line, not one a minute.** A page that is open over a strap sending nothing
            // otherwise looks exactly like a model whose gates refuse everything, and the two
            // need opposite answers: wait for the link, or look at what it is sending.
            if !hasLoggedNoSamples {
                hasLoggedNoSamples = true
                CaptureLog.shared.append(
                    "STRESS live no-samples day=\(date.startOfDay.ISO8601Format()) "
                        + "from=\(start.ISO8601Format()) to=\(now.ISO8601Format())")
            }
            return
        }

        var index = nextIndex
        var bucketStart = start
        while bucketStart.addingTimeInterval(windowSeconds) <= now, waking.contains(bucketStart) {
            let bucketEnd = bucketStart.addingTimeInterval(windowSeconds)
            let bucketSamples = samples.filter { $0.timestamp >= bucketStart && $0.timestamp < bucketEnd }
            let magnitudes = epochs
                .filter { $0.start < bucketEnd && $0.end > bucketStart }
                .map(\.meanMagnitudeG)

            // The gate first, because the window's features are needed for the **next** window's
            // recent baseline whether or not this one scores.
            let extraction = StressWindowEvaluator.features(
                samples: bucketSamples, motionMagnitudes: magnitudes)
            awaitingSamples = false
            guard case let .features(features) = extraction else {
                // **Which gate refused it, and with what it was handed.** `short=` with `rr=0` is a
                // heart rate that carries no intervals; `notResting` with `motion=0` is a live
                // record with no motion lane and no recorded epochs — a link problem rather than a
                // still-wrist verdict. One line per five-minute bucket is bounded, and it is the
                // only place the live half can say why the chart is empty.
                if case let .refused(refusal) = extraction { lastRefusal = refusal }
                let rr = bucketSamples.compactMap(\.rrIntervalMs).count
                CaptureLog.shared.append(
                    "STRESS live refused day=\(date.startOfDay.ISO8601Format()) "
                        + "start=\(bucketStart.ISO8601Format()) "
                        + "samples=\(bucketSamples.count) rr=\(rr) motion=\(magnitudes.count)")
                index += 1
                bucketStart = anchor.addingTimeInterval(Double(index) * windowSeconds)
                continue
            }
            lastRefusal = nil

            // `baseline` is the personal one the day carried. Without it this day is
            // recent-relative, and the reference is the windows already seen — the same rule
            // `AnalyzeStressUseCase` applied to the stored ones. The candidate is offered to its own
            // baseline calculation and excluded by `recentBaseline`'s strict `start <` test.
            let candidate = StressWindow(start: bucketStart, score: 0, features: features)
            let reference = baseline ?? StressWindowEvaluator.recentBaseline(
                before: bucketStart, windows: priors + [candidate])
            priors.append(candidate)
            if let reference {
                let score = StressWindowEvaluator.score(features, baseline: reference)
                let window = StressWindow(start: bucketStart, score: score, features: features)
                windows.append(window)
                latest = window
                baselineScope = reference.scope
                CaptureLog.shared.append(
                    "STRESS live day=\(date.startOfDay.ISO8601Format()) "
                        + "start=\(bucketStart.ISO8601Format()) score="
                        + String(format: "%.1f", score)
                        + " baseline=\(reference.scope == .personal ? "personal" : "recent")")
            }
            index += 1
            bucketStart = anchor.addingTimeInterval(Double(index) * windowSeconds)
        }
    }

    /// The grid's origin: the stored day's first window, or — on a day with none — the first sample
    /// of the day's waking window.
    ///
    /// **The second half is what makes the monitor live on a fresh day.** `AnalyzeStressUseCase`
    /// groups samples into buckets anchored on the first sample it reads, so a sample is the same
    /// anchor the analyzer would have used; a stored window's start is already a point on that grid.
    /// Until either exists there is nothing to score, and returning `nil` leaves the tick waiting
    /// rather than ending the page's loop — the next minute tries again, which is why a monitor
    /// opened before the strap starts sending begins on its own.
    private func resolveAnchor(waking: Range<Date>, now: Date) async -> Date? {
        if let anchor { return anchor }
        let end = min(now, waking.upperBound)
        guard end > waking.lowerBound else { return nil }
        let samples = (try? await biometricRepository.getSamples(
            from: waking.lowerBound, to: end)) ?? []
        guard let first = samples.first?.timestamp else { return nil }
        anchor = first
        CaptureLog.shared.append(
            "STRESS live anchor day=\(date.startOfDay.ISO8601Format()) "
                + "start=\(first.ISO8601Format()) from=\(samples.count) sample(s)")
        return first
    }
}
