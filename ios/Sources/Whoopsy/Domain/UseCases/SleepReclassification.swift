import Foundation

/// When a stored night has to be classified again, as a rule a test can assert rather than a
/// condition buried in a screen.
///
/// **The question this answers is a watermark question**, the same one `RefreshStrainUseCase` asks of
/// a day: has input arrived that the stored result did not include? The sleep page used to skip the
/// question entirely and re-run the classifier on every open, which is both slow and — over a night
/// whose drain had not finished — destructive, because an inconclusive run over a rule that had not
/// changed was treated as a verdict and the row was deleted.
///
/// The two other answers live outside this type because they are not about input: an **imported**
/// night is never reclassified (WHOOP's own figure is not this app's to re-decide), and a row whose
/// `algorithm` is not `SleepAlgorithm.current` is always reclassified (the rule that made it no
/// longer exists here). This type is only the third case — the version matches, and the question is
/// whether the night has grown.
public enum SleepReclassification {

    /// Whether the night has input the stored classification did not see.
    ///
    /// **A watermark is required to answer `false`.** `inputEdge` is what the analyzer can see now;
    /// when it is `nil` there is nothing newer than any row, so nothing is owed. When the row has no
    /// watermark the caller should not be here at all — a current-version row always records one — but
    /// the answer is conservative: `true`, because a row that cannot say what it saw is a row this
    /// app cannot vouch for.
    /// How far past a night's end new input can still belong to that night.
    ///
    /// **Ten minutes, and it is the classifier's own onset threshold** — a night is a sustained
    /// ten-minute quiet run, so data within that much of the end is data the night may still be
    /// growing into. Anything later is wake time.
    public static let extensionGraceSeconds: TimeInterval = 600

    /// A stored night shorter than this is **provisional**, whatever its wake verdict says.
    ///
    /// **Measured 2026-10-31.** The phone classified a night at 08:06 from a window whose samples
    /// stopped at 00:06 — an hour of stillness before bed, closed by the movement of getting into it.
    /// The analyzer was right about what it could see, and the row it wrote said *trimmed at a wake*,
    /// which is the verdict that makes a night final. When the drain an hour later delivered the real
    /// seven-hour sleep, nothing re-ran: a night ending at a movement cannot grow, and the day already
    /// had its one night. The user was left with `10:48pm → 11:49pm`.
    ///
    /// The fix is a floor rather than a new verdict: **a night too short to be a night is not final**.
    /// When input has arrived past its grace the day is re-classified, and the analyzer's own rule —
    /// the first qualifying run opens the night, the last closes it — then answers with the real
    /// night. It converges in one pass: that night is long, so this branch stops firing.
    ///
    /// Two hours, because the app already has a separate table for naps and a night under this is a
    /// mis-detection far more often than it is a short night.
    public static let provisionalNightSeconds: TimeInterval = 2 * 3600

    /// `nightEnd` is the stored night's own end, and it is what stops the morning churn.
    ///
    /// **Measured 2026-10-27.** The edge was the newest sample anywhere in the 21:00 → 10:00 read
    /// window, so every sample after waking made the stored night "owed": it was re-classified and
    /// re-saved on every foreground and every open of the sleep page, each time folding tens of
    /// thousands of samples to produce the same night, and each save redrew Home's ring. None of that
    /// input can change the night — a night ends when the wrist starts moving — so the test is now
    /// *could this input still belong to the night*, and input more than `extensionGraceSeconds` past
    /// the stored end is wake time.
    ///
    /// **A phone that has not classified the night yet is unaffected**: with no `nightEnd` the rule is
    /// the original one, which is what every caller sees before a row exists.
    public static func isOwed(
        watermark: Date?,
        inputEdge: Date?,
        nightEnd: Date? = nil,
        endedAtDataEdge: Bool? = nil,
        nightStart: Date? = nil,
        force: Bool = false
    ) -> Bool {
        guard let watermark else { return true }
        // **A forced run is the reader asking for a recomputation, not a claim about input.** It sits
        // above the edge guard because the edge can be `nil` — a phone with no samples in the window
        // still has a stored night a person may want re-decided — and above the watermark guard for
        // the same reason: a pull-down is exactly the case where the row says *current* and the
        // reader disagrees. The imported-row rule is the caller's, and it stays above this.
        if force { return true }
        guard let inputEdge else { return false }
        guard inputEdge > watermark else { return false }
        guard let nightEnd else { return true }
        // **A night too short to be one is provisional**, and this is the branch that reopens it. It
        // has to sit above the switch: `some(false)` is the verdict that says *final*, and the whole
        // failure this rule answers was a short night carrying exactly that verdict.
        if let nightStart,
           nightEnd.timeIntervalSince(nightStart) < provisionalNightSeconds,
           inputEdge > nightEnd.addingTimeInterval(extensionGraceSeconds) {
            return true
        }
        // **The night's own record of how it ended decides, and nothing has to be inferred.**
        switch endedAtDataEdge {
        case .some(true):
            // Cut at the data edge: everything after it is still the same night, however much later
            // it arrives. Measured 2026-10-28, a 54-minute night that seven hours of later records
            // could not reopen.
            return true
        case .some(false):
            // Trimmed at a wake, so only input inside the grace after it can still belong to the night
            // — **unless the row was classified at the edge of its own evidence.** A classification
            // that ran mid-night (a foreground, or the drain a reconnect starts) sees its newest input
            // at the stored end; the epoch that closed the span may be a stir rather than a wake, and
            // the rest of the night had not arrived yet. `endedAtDataEdge` cannot tell those apart,
            // because a stir inside the grace is exactly what a wake looks like. The row's own
            // watermark can: input **continuing** past the end is a wake, input **stopping** at the end
            // is the edge of what the classifier had. Without this branch the two-hour floor below is
            // the only thing that reopens such a row, so a fragment longer than that is frozen.
            if endedAtItsOwnEvidenceEdge(watermark: watermark, nightEnd: nightEnd) { return true }
            return inputEdge <= nightEnd.addingTimeInterval(extensionGraceSeconds)
        case .none:
            // No verdict recorded — every row written before `v40`. One re-classification stamps it,
            // and the row it writes takes one of the two branches above, so this fires at most once
            // per such row rather than on every foreground.
            return true
        }
    }

    /// Whether a night's newest **seen** input stops at its own end.
    ///
    /// The row's `scoredThrough` is what the classification actually saw, so a watermark at (or a
    /// rounding step before) the end means the classifier ran out of evidence there — not that the
    /// wearer woke there. Input continuing for longer than `extensionGraceSeconds` past the end is the
    /// opposite: the classifier saw awake time after the night and still closed it, which is a wake it
    /// can stand behind.
    ///
    /// The comparison is **two-sided**: a watermark at the end (to within a rounding window) is the
    /// edge, while a watermark hours *after* the end is the opposite fact — the classifier saw the
    /// wearer awake and closed the night anyway. A one-sided `nightEnd - watermark <= grace` would
    /// call every later instant an edge, which is the churn rule inverted.
    ///
    /// **A duration floor cannot answer this**, which is why it is a separate question. The two-hour
    /// `provisionalNightSeconds` catches a short fragment whatever its tail; this catches a long one
    /// classified mid-night. Each has a hole the other fills.
    public static func endedAtItsOwnEvidenceEdge(watermark: Date, nightEnd: Date) -> Bool {
        abs(nightEnd.timeIntervalSince(watermark)) <= extensionGraceSeconds
    }
}
