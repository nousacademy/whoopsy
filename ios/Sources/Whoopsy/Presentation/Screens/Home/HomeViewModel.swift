import Foundation
import SwiftUI

@MainActor @Observable public final class HomeViewModel {
    public var recovery: RecoveryMetric?
    public var strain: StrainScore?
    public var sleep: SleepSession?

    /// The composite sleep score Home's ring prints, or `nil` when the night cannot produce two terms.
    ///
    /// Read from the same `MetricWeek` the tiles and the week chart are built from — the week ends on
    /// the selected day, so `days.last` is the anchor — which is what keeps this ring and the sleep
    /// page's ring on one figure. It is not `sleep.sleepSufficiencyPercentage`: that ratio is the
    /// `HOURS VS. NEEDED` row and the Recovery input.
    public private(set) var sleepScore: Int?

    public var heartRate = 0
    public var isLoading = false
    public var errorMessage: String?

    /// The strap's live status, for the battery readout.
    ///
    /// `nil` renders as a dash, and so does a device that is not connected — see the view. That is not
    /// caution for its own sake: `WhoopBLEManager` sets `batteryPercentage: 100` as a literal at
    /// discovery and `WhoopDevice`'s initialiser defaults it to `100` too, so a percentage read off a
    /// strap that is not currently connected is a constant this app wrote down, not a measurement it
    /// took.
    public var device: WhoopDevice?

    /// The sessions recorded on the selected day, earliest first. Empty when there are none.
    public var workouts: [WorkoutSession] = []

    /// Drops one session from the list Home is drawing, after it has been deleted from storage.
    ///
    /// **A local removal rather than a reload, and that is the design rather than a shortcut.** Home
    /// learns of a deletion from `ActivityDetailView`'s `onDeleted`, which fires on the way out of a
    /// pushed page — and whether a `.task` re-fires when a destination pops is undocumented behaviour
    /// that differs by OS version, so nothing may depend on it. `load(for:)` is also nine reads with a
    /// `streamUseCase` re-subscription, and it is not reentrant; calling it here would race whatever else
    /// is loading.
    ///
    /// It is exact because **no other figure on Home is built from a workout**: `metricWeek` comes from
    /// the strain, recovery and sleep histories plus the profile's maximal heart rate, `monthTiers` is
    /// recovery-only, and the steps and stress tiles read their own tables. So there is nothing else to
    /// invalidate, and the removal converges whether or not the day is ever re-read.
    ///
    /// Removing an id that is not in the list is a no-op, not a fault: it can only mean the list was
    /// already reloaded without it.
    public func removeWorkout(_ id: UUID) {
        workouts.removeAll { $0.id == id }
    }

    /// Replaces one session in the list Home is drawing, after the activity page has edited it.
    ///
    /// **It is not a mirror of `removeWorkout(_:)`, and the difference is the re-sort.** That method
    /// drops a row and the order of what is left cannot move; this one can change the value the list is
    /// ordered by, because a trim moves `startedAt` and Home's `ACTIVITIES` card draws the list in the
    /// order it is stored. `getWorkoutHistory(days:endingOn:)` documents itself as returning *"earliest
    /// first"*, so a replacement that kept its old slot would leave the card in an order no read of the
    /// day would produce — and it would stay wrong until the day was reloaded. Re-sorting here is what
    /// keeps the local list and a fresh read the same list.
    ///
    /// **There is a drop case, and the list is now the covering read's rather than the day key's.**
    /// `ActivityEditDraft` clamps a session's *start* to `original.startedAt.endOfDay`, so it cannot
    /// leave the day it was on — but that clamp constrains only one of the sheet's two handles, and the
    /// *end* handle can be dragged down to `start + minimumDuration` (60 s). Shortening a three-day fast
    /// that way removes it from days 2 and 3 while Home, showing one of them, would otherwise go on
    /// drawing the row — and because that day is now **after** `endedAt`, `elapsedSeconds(byEndOf:)`
    /// clamps to the whole duration and the pill shows the fast's *overall* zone. That is exactly the
    /// wrong answer this screen's day-scoped pill exists to remove, so the drop is not an edge case to
    /// leave: a session the day no longer covers is filtered out here, and a session it does not yet
    /// cover is not appended either.
    ///
    /// Replacing an id that is in the list keeps its slot's identity, and the list is not otherwise
    /// re-read, for `removeWorkout(_:)`'s reason: no other figure on Home is built from a workout.
    public func updateWorkout(_ workout: WorkoutSession, on day: Date) {
        if let index = workouts.firstIndex(where: { $0.id == workout.id }) {
            workouts[index] = workout
        } else if workout.covers(day) {
            workouts.append(workout)
        }
        workouts.removeAll { !$0.covers(day) }
        workouts.sort { $0.startedAt < $1.startedAt }
    }

    /// Writes one hand-added session for `day` and folds it into the list Home is drawing, reporting
    /// whether the write succeeded so the page can dismiss its sheet only when there is something to
    /// dismiss.
    ///
    /// **The merge is `updateWorkout(_:on:)` rather than an append**, for its own reasons and for one
    /// of this feature's: a new row is inserted-or-appended by that method and the list is re-sorted,
    /// so the card's order matches what a fresh read of the day would return — and if the write is a
    /// second presentation of the same draft it replaces rather than duplicates, because the draft's id
    /// is the row's primary key and `save` is INSERT-or-UPDATE by it.
    ///
    /// **A failed write leaves the list untouched and puts the failure on `errorMessage`**, which is
    /// this screen's banner, so the sheet stays up with the entry still in it — `saveReceptiveInactivity`
    /// records the same contract for the sheet one row away in the menu.
    /// Live heart rate, one value per sample that carries one — the resonance pacer's only input.
    ///
    /// **Heart rate and not R-R**, because that is the stream that is dense at rest; the pacer's
    /// coherence figure is computed from it, and `ResonanceCoherenceMath` carries the reasoning for
    /// why a live LF/HF split is not available on this link.
    public func heartRateUpdates() -> AsyncStream<Double> {
        let source = streamUseCase.execute()
        return AsyncStream { continuation in
            let task = Task {
                for await sample in source where sample.heartRate > 0 {
                    continuation.yield(Double(sample.heartRate))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The night half of the cool-down session's index: the most recent stored RMSSD, logged, and the
    /// mean and spread of the recent nights that carry one.
    ///
    /// **It reads the stored nights and computes nothing new.** The RMSSD the recovery model scored the
    /// night with is the figure the protocol asks for, and re-deriving an HRV here would mint a second
    /// definition of a quantity `docs/ALGORITHMS.md` and `WhoopsyExportParser` already agree on. The log
    /// is `CoolDownMath`'s, so the share the session draws is the same arithmetic §28 pins.
    ///
    /// **Windowed back from today, not from the day on screen**, which is the one deliberate departure
    /// from `getRecoveryHistory(days:endingOn:)` here: a session is run now, and its baseline is the
    /// nights behind the session rather than behind a day Home happens to be showing.
    public func coolDownFacts() async -> CoolDownMath.Facts {
        guard let rows = try? await recoveryRepository.getRecoveryHistory(
            days: CoolDownMath.baselineNights) else { return .none }
        let values = rows
            .sorted { $0.date < $1.date }
            .compactMap { row -> Double? in
                guard row.hrvMetric == .rmssd else { return nil }
                return CoolDownMath.lnRMSSD(milliseconds: row.hrvValueMs)
            }
        let baseline = CoolDownMath.baseline(values)
        return CoolDownMath.Facts(
            latestLnRMSSD: values.last,
            baselineMean: baseline?.mean,
            baselineStdDev: baseline?.stdDev,
            nightsCounted: values.count)
    }

    @discardableResult
    public func saveActivity(_ activity: WorkoutSession, on day: Date) async -> Bool {
        do {
            try await workoutRepository.save(activity)
            updateWorkout(activity, on: day)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// The strap's step total for the selected day, or `nil` when it measured no motion for it.
    ///
    /// **Read from `StepRepository` and from nowhere else**, which is the change this property
    /// records: steps used to be the one value on Home that came from HealthKit — a daily *sum*, the
    /// single quantity that is not a reading the app could file under a day key, so it was read on
    /// demand through `HKStatisticsQuery(.cumulativeSum)` and never stored. That made it the one tile
    /// needing a permission this app could not verify was granted, and HealthKit never discloses
    /// read-permission status, so a denial, an empty day and a device with no source were all the same
    /// dash. The strap is now the producer: `TrackStepsUseCase` accumulates the count off the 100 Hz
    /// motion stream and writes one row per day, and this reads it.
    ///
    /// `nil` is the absence rule's ordinary case — a day the strap did not measure has **no row at
    /// all**, not a reserved zero — and the view renders it `—`. A *measured* day of no walking is a
    /// real `0` and renders as a figure; `StepCount.hasMeasurement` is the test that separates them,
    /// and it is the same test the writer gates on.
    public var steps: Int?

    /// The receptive inactivities filed on the selected day, in the order the store returns them.
    ///
    /// **A second list beside `workouts` rather than a filtered view of one**, because the two are
    /// different tables: a receptive inactivity is not a session with the instants missing, it is a row
    /// in `receptive_inactivities` that has no instants to miss. Every rule this screen applies to a
    /// workout — the covering read, the fast pill, the strain figure — would have to be guarded away
    /// here, which is the shape this type exists to avoid.
    ///
    /// Empty on a day with none, which is the ordinary case rather than an absence to draw: the card
    /// says so in words.
    public var receptiveInactivities: [ReceptiveInactivity] = []

    /// Drops one entry from the list Home is drawing, after it has been deleted from storage.
    ///
    /// `removeWorkout(_:)`'s method, for its reasons: the removal is local because the page that
    /// reported it is on its way out and whether a `.task` re-fires on a pop is undocumented, and it is
    /// exact because no other figure on Home is built from a receptive inactivity. Removing an id that is
    /// not in the list is a no-op rather than a fault.
    public func removeReceptiveInactivity(_ id: UUID) {
        receptiveInactivities.removeAll { $0.id == id }
    }

    /// Writes one entry for `day` and folds the result into the list Home is drawing, reporting whether
    /// the write succeeded so the page can dismiss its sheet only when there is something to dismiss.
    ///
    /// **The re-sort is the whole of the merge, and it is `updateWorkout(_:on:)`'s reason.** A saved
    /// entry can move the value the list is ordered by — an edit adding or clearing a time — so an
    /// insertion kept at the end of the array would leave the card in an order no read of the day would
    /// produce. It sorts by `ReceptiveInactivity.isOrderedBefore`, which is the Domain statement of the
    /// read's own `ORDER BY`, so the local list and a fresh read of the same day are one list.
    ///
    /// A failed write leaves the list untouched and puts the failure on `errorMessage`, which is the
    /// screen's banner — the sheet stays up with the user's edit still in it.
    @discardableResult
    public func saveReceptiveInactivity(_ activity: ReceptiveInactivity) async -> Bool {
        do {
            try await receptiveInactivityRepository.save(activity)
            if let index = receptiveInactivities.firstIndex(where: { $0.id == activity.id }) {
                receptiveInactivities[index] = activity
            } else {
                receptiveInactivities.append(activity)
            }
            receptiveInactivities.sort(by: ReceptiveInactivity.isOrderedBefore)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Removes one entry from storage and, on a real removal, from the list Home is drawing.
    ///
    /// **The local drop happens only when the store reports it removed a row.** `delete(_:)` answers
    /// from the affected-row count rather than from "did it throw", so an id that matched nothing comes
    /// back `false` — and a page that dropped the row anyway would stop drawing an entry that is still
    /// on disk, which is the one failure a delete path must not have.
    @discardableResult
    public func deleteReceptiveInactivity(_ id: UUID) async -> Bool {
        do {
            guard try await receptiveInactivityRepository.delete(id) else { return false }
            removeReceptiveInactivity(id)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// The selected day's daytime activation — the aggregate and the windows behind it — or `nil`
    /// when its samples yielded no score.
    ///
    /// One property rather than two, because the tile's number and the chart's line have to come from
    /// one evaluation: a `stress` fetched separately from a `stressWindows` could describe a different
    /// day and nothing on screen would say so.
    public var stressDay: StressDay?

    /// The aggregate figure the tile shows, read through `stressDay`.
    ///
    /// Computed rather than stored. `@Observable` instruments the stored property this reads, so the
    /// tile still invalidates when the day loads, and there is no second field that can drift from the
    /// series it is the mean of.
    public var stress: StressScore? { stressDay?.score }

    /// The selected day's week — the seven days ending on it, with the rolling baselines the four
    /// metric panels print under their values.
    ///
    /// One property rather than the histories it is built from, for the same reason `stressDay` is
    /// one: the chart's seven points, the highlighted day's labels and the four baselines have to
    /// describe the same seven days, and separately-stored arrays could disagree about which day is
    /// which with nothing on screen to say so. The VO₂ max readings are read through from HealthKit
    /// rather than from a repository, and are folded into this same value so that a day cannot be one
    /// date in the chart and another under the panel beside it.
    public var metricWeek: MetricWeek?

    /// The day before the selected one, for the deltas shown under the tiles.
    ///
    /// Carried as whole entities rather than as pre-computed differences so the view can render each
    /// tile's delta by the same rule, including the case where only one of the two days has a value —
    /// which is a dash, not a change from zero.
    public var previousDaySteps: Int?
    public var previousDaySleep: SleepSession?

    private let recoveryRepository: any RecoveryRepository
    private let sleepRepository: any SleepRepository
    private let strainRepository: any StrainRepository
    private let workoutRepository: any WorkoutRepository
    private let receptiveInactivityRepository: any ReceptiveInactivityRepository
    private let userProfileRepository: any UserProfileRepository
    private let stepRepository: any StepRepository
    private let analyzeStress: AnalyzeStressUseCase
    private let manage: ManageBLEConnectionUseCase
    private let streamUseCase: StreamBiometricsUseCase

    /// The day's step writer, read for its one output: the totals it stores as the strap walks.
    ///
    /// **Handed in rather than reached for, and required rather than defaulted**, so a screen cannot
    /// ship without it and quietly go back to a tile that only moves when the day changes — the exact
    /// "saved row is not a drawn one" failure this subscription exists to close.
    private let trackSteps: TrackStepsUseCase

    /// The day's strain writer, read for the same one output `trackSteps` provides: rows it saves as
    /// the day is scored.
    ///
    /// Handed in and required for `trackSteps`' reason — without it Home's ring would hold whatever
    /// `strains` held when the day was tapped, and the ring is the figure the whole model exists to
    /// move.
    private let refreshStrain: RefreshStrainUseCase

    /// Classifies the nights a drain delivered. Optional so a test that draws a day without a strap
    /// does not have to build an analyzer; production wiring passes it (`MainContainerView`).
    private let refreshNights: RefreshNightsUseCase?

    /// The recovery writer — optional for `refreshNights`' reason.
    private let refreshRecovery: RefreshRecoveryUseCase?

    /// The restore, so the rings reload after one fills the tables behind this screen.
    private let restoreFromCloud: RestoreFromCloudUseCase?

    private var task: Task<Void, Never>?
    private var deviceTask: Task<Void, Never>?
    private var stepsTask: Task<Void, Never>?
    private var strainTask: Task<Void, Never>?
    private var nightsTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var restoreTask: Task<Void, Never>?

    /// Bumped by `applyLiveRecovery`, so a load that read before the write does not put the older row
    /// back — `liveSleepWrites`' rule for the recovery ring.
    private var liveRecoveryWrites = 0

    /// The day `load(for:)` last read, so a live write can be matched against the day on screen.
    private var loadedDay: Date?

    /// How many live writes for `loadedDay` have been folded in since the last `load`, which is what
    /// lets the load refuse to overwrite one it did not see.
    private var liveStepWrites = 0

    /// The same counter for the day's strain, kept separate from the step one because the two writers
    /// flush on different schedules and one must not be able to excuse the other's stale read.
    private var liveStrainWrites = 0

    /// The same counter for the night, kept separate for the same reason: a classification that lands
    /// while a read is in flight is newer than the read and must survive it.
    private var liveSleepWrites = 0

    public init(
        recoveryRepository: any RecoveryRepository,
        sleepRepository: any SleepRepository,
        strainRepository: any StrainRepository,
        workoutRepository: any WorkoutRepository,
        receptiveInactivityRepository: any ReceptiveInactivityRepository,
        userProfileRepository: any UserProfileRepository,
        stepRepository: any StepRepository,
        analyzeStress: AnalyzeStressUseCase,
        manage: ManageBLEConnectionUseCase,
        streamUseCase: StreamBiometricsUseCase,
        trackSteps: TrackStepsUseCase,
        refreshStrain: RefreshStrainUseCase,
        refreshNights: RefreshNightsUseCase? = nil,
        refreshRecovery: RefreshRecoveryUseCase? = nil,
        restoreFromCloud: RestoreFromCloudUseCase? = nil
    ) {
        self.recoveryRepository = recoveryRepository
        self.sleepRepository = sleepRepository
        self.strainRepository = strainRepository
        self.workoutRepository = workoutRepository
        self.receptiveInactivityRepository = receptiveInactivityRepository
        self.userProfileRepository = userProfileRepository
        self.stepRepository = stepRepository
        self.analyzeStress = analyzeStress
        self.manage = manage
        self.trackSteps = trackSteps
        self.refreshStrain = refreshStrain
        self.refreshNights = refreshNights
        self.refreshRecovery = refreshRecovery
        self.restoreFromCloud = restoreFromCloud
        self.streamUseCase = streamUseCase
    }

    /// Deep sleep plus REM — the two stages WHOOP calls restorative. `nil` when the night is absent.
    ///
    /// An absent night is the normal case on a strap-less install: an unclassifiable night is never
    /// written, so `sleep` being `nil` is a real answer and not a gap to be defaulted.
    public var restorativeSleepSeconds: TimeInterval? {
        guard let sleep else { return nil }
        return sleep.deepSleepSeconds + sleep.remSleepSeconds
    }

    public var previousDayRestorativeSleepSeconds: TimeInterval? {
        guard let sleep = previousDaySleep else { return nil }
        return sleep.deepSleepSeconds + sleep.remSleepSeconds
    }

    /// Subscribes to the strap's status stream, for the battery readout.
    ///
    /// Separate from `load(for:)` because the day stepper calls that on every tap, and re-subscribing
    /// to a stream on each one would stack a new listener per tap for no new information. Idempotent
    /// so the view can call it from `.task` without tracking whether it already has.
    public func observeDevice() async {
        guard deviceTask == nil else { return }
        device = await manage.getCurrentDevice()
        deviceTask = Task { [weak self, manage] in
            for await item in manage.deviceStream {
                guard !Task.isCancelled else { return }
                self?.device = item
            }
        }
    }

    /// Follows the day's step total as the strap writes it.
    ///
    /// **This is the tile's only live source, and without it the tile never populates in the ordinary
    /// case.** `load(for:)` reads `stepCounts` once per day selection, and `TrackStepsUseCase` stores a
    /// new total every second of motion — so Home, which is open before the strap has produced its
    /// first batch, holds the `—` it read at launch for as long as the screen stays up. Switching day
    /// and back would show the figure, which is precisely what makes the stale screen read as "steps
    /// are never recorded".
    ///
    /// Idempotent, on `observeDevice()`'s rule: the view calls it from `.task` without tracking whether
    /// the subscription exists.
    public func observeSteps() {
        guard stepsTask == nil else { return }
        stepsTask = Task { [weak self, trackSteps] in
            for await written in trackSteps.stepUpdates {
                guard !Task.isCancelled else { return }
                self?.applyLiveStepCount(written)
            }
        }
    }

    /// Folds one written total into the tile, if it belongs to the day on screen.
    ///
    /// A write for any other day is dropped rather than queued: the screen draws one day, and a total
    /// from yesterday is not a stale version of today's figure. `liveStepWrites` is bumped here and
    /// only here, so it counts exactly the writes `load(for:)` could otherwise undo.
    private func applyLiveStepCount(_ written: StepCount) {
        guard let loadedDay, written.date == loadedDay else { return }
        liveStepWrites += 1
        steps = written.measuredStepCount
    }

    /// Follows the day's Strain as `RefreshStrainUseCase` writes it.
    ///
    /// `observeSteps()`'s sibling and for its reason: `load(for:)` reads `strains` once per day
    /// selection, and the day's score is rewritten as samples arrive — so without this the ring shows
    /// whatever it read when the day was tapped, which on a morning open is `—` and stays `—`.
    ///
    /// Idempotent, on `observeDevice()`'s rule.
    public func observeStrain() {
        guard strainTask == nil else { return }
        let stream = refreshStrain.strainUpdates
        strainTask = Task { [weak self] in
            for await written in stream {
                guard !Task.isCancelled else { return }
                self?.applyLiveStrain(written)
            }
        }
    }

    /// Follows the nights `RefreshNightsUseCase` classifies after a drain.
    ///
    /// `observeStrain()`'s sibling, and for the same reason: `load(for:)` reads `sleeps` once per day
    /// selection, and a night classified after that read — which is exactly what a morning drain
    /// produces — would otherwise stay a dash until something else re-ran the load. No screen has to
    /// be opened for the ring to fill.
    ///
    /// Idempotent, on `observeDevice()`'s rule.
    public func observeNights() {
        guard nightsTask == nil, let refreshNights else { return }
        let stream = refreshNights.nightUpdates
        nightsTask = Task { [weak self] in
            for await written in stream {
                guard !Task.isCancelled else { return }
                self?.applyLiveNight(written)
            }
        }
    }

    /// Reloads the day on screen after a restore wrote rows behind it.
    ///
    /// **The pane is pushed over Home and a pop re-fires no `.task`**, so a restore would otherwise
    /// fill the tables and leave this screen drawing what it read before it ran — the
    /// "a saved row is not a drawn one" rule, at the one control that writes hundreds of days at once.
    public func observeRestore() {
        guard restoreTask == nil, let restoreFromCloud else { return }
        let stream = restoreFromCloud.completions
        restoreTask = Task { [weak self] in
            for await rows in stream {
                guard !Task.isCancelled, rows > 0, let self else { continue }
                CaptureLog.shared.append("HOME reloaded after restore rows=\(rows)")
                await self.load(for: self.loadedDay ?? Date())
            }
        }
    }

    /// Follows the rows `RefreshRecoveryUseCase` computes on the foreground.
    ///
    /// `observeNights()`'s sibling: `load` reads `recoveries` once, and a score computed after that
    /// read — which is the morning case, because the night is what it is scored from — would otherwise
    /// stay a dash until the user left and came back. Idempotent on the same rule.
    public func observeRecovery() {
        guard recoveryTask == nil, let refreshRecovery else { return }
        let stream = refreshRecovery.updates
        recoveryTask = Task { [weak self] in
            for await written in stream {
                guard !Task.isCancelled else { return }
                self?.applyLiveRecovery(written)
            }
        }
    }

    /// Folds one computed row in, if it belongs to the day on screen.
    private func applyLiveRecovery(_ written: RecoveryMetric) {
        guard let loadedDay, written.date.startOfDay == loadedDay else {
            CaptureLog.shared.append(
                "RECOVERY dropped day=\(written.date.ISO8601Format()) "
                    + "loaded=\(loadedDay?.ISO8601Format() ?? "-")")
            return
        }
        liveRecoveryWrites += 1
        recovery = written
        CaptureLog.shared.append("RECOVERY applied day=\(written.date.ISO8601Format())")
    }

    /// Folds one **edited** night in, if it belongs to the day on screen.
    ///
    /// **The pop re-fires no `.task`**, so without this the `SLEEP` row behind the page would keep
    /// printing the span the night had before the edit — the "a saved row is not a drawn one" gotcha.
    /// It is `applyLiveNight`'s day rule and nothing else: a night for another day is dropped, and the
    /// ring's score is left alone because an edit moves *when* the night ran, not what was measured.
    public func updateSleep(_ session: SleepSession) {
        guard let loadedDay, session.date.startOfDay == loadedDay else { return }
        sleep = session
    }

    /// Folds one classified night in, if it belongs to the day on screen.
    ///
    /// A night for another day is dropped rather than queued, for `applyLiveStrain`'s reason: the screen
    /// draws one day, and last night is not an older version of tonight.
    private func applyLiveNight(_ written: SleepSession) {
        let loaded = loadedDay?.ISO8601Format() ?? "-"
        guard let loadedDay, written.date.startOfDay == loadedDay else {
            // The other half of the `NIGHTS` trail: published for a day this screen is not drawing.
            CaptureLog.shared.append(
                "NIGHTS dropped night=\(written.date.ISO8601Format()) loaded=\(loaded)")
            return
        }
        liveSleepWrites += 1
        sleep = written
        CaptureLog.shared.append(
            "NIGHTS applied night=\(written.date.ISO8601Format()) loaded=\(loaded)")
    }

    /// Folds one written row into the ring, if it belongs to the day on screen.
    ///
    /// A row for another day is dropped rather than queued: the screen draws one day, and yesterday's
    /// score is not a stale version of today's. `liveStrainWrites` is bumped here and only here, so it
    /// counts exactly the writes `load(for:)` could otherwise undo.
    private func applyLiveStrain(_ written: StrainScore) {
        guard let loadedDay, written.date.startOfDay == loadedDay else { return }
        liveStrainWrites += 1
        strain = written
    }

    public func load(for date: Date) async {
        let started = Date()
        isLoading = true
        defer { isLoading = false }

        // Cleared first so a failure on one day does not outlive the day it describes.
        errorMessage = nil
        let day = date.startOfDay
        // **A day being left behind takes everything that described it with it.** These values are
        // only ever replaced as their own read returns, so stepping the day bar used to leave the
        // previous day's night, activities, steps and stress on screen until the new load finished —
        // and for good if one of its reads threw. Measured 2026-10-27 from the user's report ("data
        // from previously looked at day remains"): the screen was showing a night that belonged to
        // another day, which is the one thing a day-keyed screen must never do.
        //
        // **A same-day reload clears nothing**, and that half is a correction too. `HomeDashboardView`'s
        // `.task` re-runs when the screen is shown again, so returning from the sleep page re-runs this
        // load — and clearing here blanked the ring at its start, before a single read had returned,
        // for the whole length of the load. The sleep page made the same correction one screen over
        // (`SleepViewModel.load`); what is left is the clear that earns its place, applied to the day
        // that is actually being replaced.
        if loadedDay != day {
            recovery = nil
            strain = nil
            sleep = nil
            sleepScore = nil
            previousDaySleep = nil
            workouts = []
            receptiveInactivities = []
            stressDay = nil
            steps = nil
            previousDaySteps = nil
            metricWeek = nil
        }
        let previousDay = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date

        // The day is recorded **before** the reads, so a step total written while they are in flight
        // is matched against the day being loaded rather than the one being left. `stepWritesBefore`
        // is the other half: a write that lands during the load is newer than the read that follows
        // it, and assigning the read would put the dash back under a figure the user just watched
        // arrive.
        loadedDay = day
        let stepWritesBefore = liveStepWrites
        let strainWritesBefore = liveStrainWrites
        let recoveryWritesBefore = liveRecoveryWrites
        let sleepWritesBefore = liveSleepWrites

        do {
            // The VO₂ estimate's only non-per-day input, started with the other reads so it overlaps
            // them. Awaited below with `try?` on purpose: a profile this app cannot read is not an
            // error the user can act on — it costs one panel its anchor — so it must not raise the
            // screen's error banner over an otherwise fully-loaded day.
            async let profileRead = userProfileRepository.getUserProfile()

            async let r = recoveryRepository.getRecovery(for: date)
            async let s = strainRepository.getStrain(for: date)
            async let sl = sleepRepository.getSleepSession(for: date)
            async let slPrevious = sleepRepository.getSleepSession(for: previousDay)
            // The **covering** read, not the day-key one: a fast that was underway on this day is a
            // thing that happened on this day, so an 86-hour fast draws a row on all five of its days
            // rather than on its start day alone. Every other reader of `workouts` — the strain page's
            // zone rows, the zone aggregates, the export's day skip — keeps asking `getWorkouts(for:)`,
            // and `WorkoutRepository` documents why the two must not be merged.
            async let w = workoutRepository.getWorkouts(covering: date)
            // The **day-keyed** read, and the contrast with the line above is the two tables' shapes
            // rather than an inconsistency: a receptive inactivity has no end, so there is no overlap for
            // a covering read to express and no `covering:` sibling on its repository to call. One entry
            // is on one day.
            async let ra = receptiveInactivityRepository.getReceptiveInactivities(for: date)
            async let st = analyzeStress.executeDay(for: date)
            // One day each, read rather than computed. These sit with the other repository reads
            // rather than in the HealthKit pair's old position outside the `do`: a step row is stored
            // data, so a read that fails is a real error the same way a failed recovery read is, and
            // the screen's banner is the honest place for it. Outside, a throw would have had to be
            // swallowed with `try?` and the tile would then have drawn a dash — the same thing it draws
            // for a day the strap never measured, which is a state it can be in and this is not.
            async let stepsToday = stepRepository.getStepCount(for: date)
            async let stepsYesterday = stepRepository.getStepCount(for: previousDay)
            // Seven days ending on the selected one, for the strain and recovery slots. The sleep
            // read is wider — `MetricWeek.sleepScoreLookbackDays` — because each slot's composite
            // needs four prior nights for its consistency term, and the oldest of the seven slots
            // needs records from before the week. `MetricWeek` keeps the seven slots it was asked
            // for and ignores the rest rather than being handed a window it has to trust.
            async let strainHistory = strainRepository.getStrainHistory(
                days: MetricWeek.dayCount, endingOn: date)
            async let recoveryHistory = recoveryRepository.getRecoveryHistory(
                days: MetricWeek.dayCount, endingOn: date)
            async let sleepHistory = sleepRepository.getSleepHistory(
                days: MetricWeek.sleepScoreLookbackDays, endingOn: date)

            // **A cumulative mark per read, in `capture.txt`.** The load was measured at 32–39 s on a
            // real database and the only way to know which read that was is to stamp each await: they
            // are sequential on one `DatabaseQueue`, so each `ms=` is the time since the load began and
            // the differences are the phases. Cheap, and it is instrumentation rather than a rule.
            func mark(_ phase: String) {
                CaptureLog.shared.append(
                    "HOME phase=\(phase) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
            }

            let readRecovery = try await r
            if liveRecoveryWrites == recoveryWritesBefore, loadedDay == day { recovery = readRecovery }
            mark("recovery")
            let readStrain = try await s
            mark("strain")
            // **The same yield the step read makes, one writer over.** `s` was started before the
            // other reads and awaited here, so a score saved in that window is newer than this answer
            // and has already been folded in by `applyLiveStrain`. Assigning would put the older
            // figure back under a ring the user just watched move.
            if liveStrainWrites == strainWritesBefore, loadedDay == day { strain = readStrain }
            // The night, with the same guard the strain read makes: a classification that landed
            // while these reads were in flight is newer than this answer, and assigning would put the
            // dash back under a ring the user just watched fill.
            let readSleep = try await sl
            mark("sleep")
            if liveSleepWrites == sleepWritesBefore, loadedDay == day { sleep = readSleep }
            previousDaySleep = try await slPrevious
            mark("sleepPrevious")
            workouts = try await w
            mark("workouts")
            receptiveInactivities = try await ra
            mark("receptive")
            stressDay = try await st
            mark("stress")
            // The absence gate, applied as the row becomes the tile's number. `hasMeasurement` is
            // `measuredSeconds > 0` — the same comparison `TrackStepsUseCase` makes before it writes,
            // which is the rule: a writer persists only when it produced a measurement, and the test
            // it uses is the one its readers use. A *measured* day of no walking is a real `0` and
            // passes through as one; a row holding no measured span draws a dash.
            let readSteps = try await stepsToday.flatMap(Self.measuredSteps)
            // **The read yields to a live write it did not see.** `stepsToday` was started before the
            // other reads and awaited after them, so a total stored in that window is newer than this
            // answer — and it has already been folded into the tile by `applyLiveStepCount`. Assigning
            // here would overwrite the newer figure with the older one, which is the same defect from
            // the opposite direction. The day is re-checked because a second `load` may have moved on
            // while this one was awaiting.
            if liveStepWrites == stepWritesBefore, loadedDay == day { steps = readSteps }
            mark("steps")
            previousDaySteps = try await stepsYesterday.flatMap(Self.measuredSteps)
            mark("stepsPrevious")
            let profile = try? await profileRead
            mark("profile")
            let weekStrain = try await strainHistory
            mark("strainHistory")
            let weekRecovery = try await recoveryHistory
            mark("recoveryHistory")
            let weekSleep = try await sleepHistory
            mark("sleepHistory")
            metricWeek = MetricWeek(
                endingOn: date,
                strain: weekStrain,
                recovery: weekRecovery,
                sleep: weekSleep,
                maxHeartRate: profile?.maxHeartRate,
                age: profile?.age)
            sleepScore = metricWeek?.days.last?.sleepScore
        } catch {
            // **The banner is drawn by no view, so this log is the only trace a failed day leaves.**
            // Every read below the failure keeps its previous value — on a first load that is `nil` —
            // which is why a throw could make Home look empty rather than wrong. Logged with its
            // screen and day so an archive can tell a failed read from a slow one.
            AppLogger.database.error("""
                Home load failed for \(date.description, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """)
            errorMessage = error.localizedDescription
        }

        let millis = Int(Date().timeIntervalSince(started) * 1000)
        AppLogger.ui.notice("""
            Home for \(date.description, privacy: .public) loaded in \
            \(millis, privacy: .public) ms
            """)
        // The audit's line, and the one a capture can read: how long one Home load took, which day,
        // and whether it ended in the error path — beside the `API` lines each request wrote, so a
        // slow load can be told from a chatty one.
        CaptureLog.shared.append(
            "HOME load day=\(day.ISO8601Format()) ms=\(millis) "
                + "error=\(errorMessage == nil ? "no" : "yes")")

        task?.cancel()
        task = Task { [weak self, streamUseCase] in
            for await sample in streamUseCase.execute() {
                guard !Task.isCancelled else { return }
                self?.heartRate = sample.heartRate
            }
        }
    }

    /// A stored step row as the tile reads it: the count, or `nil` when the row holds no measurement.
    ///
    /// Static and shared by the day and its predecessor so the two tiles cannot come to gate
    /// differently — the same reason `MetricChange` was lifted out of this screen. The gate itself is
    /// `StepCount.measuredStepCount`, forwarded rather than restated: the strain detail page's `STEPS`
    /// row reads the same rows, and two copies of the ternary are two chances to write it the other
    /// way round.
    private static func measuredSteps(_ count: StepCount) -> Int? {
        count.measuredStepCount
    }

    // MARK: - The month calendar

    /// The recovery tier per day of the month the calendar is displaying, keyed by `startOfDay`.
    ///
    /// **A day absent from this map is a day with no measurement**, which is what the calendar draws
    /// grey. It is not keyed on whether a row exists: a row left by an older build holds `score: 0`
    /// and reports `.red`, so a map built from row existence would paint an unworn night as a hard
    /// red day — the same fabrication the dash convention exists to prevent, in a calendar cell.
    /// `hasMeasurement` is the gate, as it is for every other reader.
    public private(set) var monthTiers: [Date: RecoveryMetric.RecoveryState] = [:]

    /// Whether ``loadMonth(containing:)`` is still reading. The calendar draws its grid either way:
    /// a month with nothing stored is not a month still loading, and testing `monthTiers.isEmpty`
    /// to decide would spin forever on a month the export never covered.
    public private(set) var isLoadingMonth = false

    /// Reads one displayed month for the calendar.
    ///
    /// Separate from `load(for:)` and deliberately not cached. `load(for:)` runs on every chevron
    /// tap and a month read riding along with it would fetch a month of rows to draw a bar showing
    /// one day; and a cache would be a second source of truth that an import — which writes hundreds
    /// of rows behind More → Settings — could silently invalidate while the calendar held a stale
    /// month. One indexed range query over a table of ~910 rows is cheaper than that risk.
    public func loadMonth(containing month: Date) async {
        let calendar = Calendar.current
        guard let grid = MonthGrid.make(for: month, calendar: calendar),
              let first = grid.days.first,
              let last = grid.days.last
        else {
            monthTiers = [:]
            return
        }

        isLoadingMonth = true
        defer { isLoadingMonth = false }

        do {
            // The window is inclusive at both ends and runs from `endingOn - days`, so the distance
            // between the month's own bounds is exactly the month. `days: 30` would reach into the
            // previous month on a 31-day one, and `days: dayCount` would pull in the 1st of the next
            // — which the grid, joining on day keys, would then be free to paint. Anchoring
            // `endingOn` on the month's last day rather than on `Date()` is what makes this read the
            // same one whatever day the app happens to run on.
            let span = calendar.dateComponents([.day], from: first, to: last).day ?? 0
            let rows = try await recoveryRepository.getRecoveryHistory(days: span, endingOn: last)
            monthTiers = rows.reduce(into: [:]) { tiers, row in
                // A measured-but-unscored day is not a tier: its reserved `0` is "no score", and
                // painting it red would state a result the app refused to produce.
                guard row.hasScore else { return }
                tiers[calendar.startOfDay(for: row.date)] = row.state
            }
        } catch {
            monthTiers = [:]
            errorMessage = error.localizedDescription
        }
    }
}
