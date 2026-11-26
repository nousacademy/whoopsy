import Foundation
import Observation

/// The history behind `Activity Routes`: every stored session that carries GPS fixes, newest first,
/// with the path's length computed on read.
///
/// **A route is a property of a session and not a record of its own**, so this page is a filtered
/// `workouts` read rather than a second table. `getWorkoutHistory(days:endingOn:)` already assembles
/// each session's route points, which is why the filter is `!route.isEmpty` and nothing here parses
/// coordinates out of a column.
///
/// **The window is a year and it is a window rather than everything**, for `getWorkoutHistory`'s
/// reason: the read is bounded at both ends and anchored on today, and a page that walked the whole
/// table would load every route's points to draw one screen. A session older than the window is not
/// lost — it is on Home's day, which is the page a day is read on.
///
/// **The distance is `RouteDistance.pathMeters`' and not a second formula.** The activity page and the
/// Live Activity already share that fitted path; the list calls the same function so a row and the page
/// it pushes cannot answer *how far did this go* differently. Reaching for the raw `meters` sum here —
/// which this list did — counts a standing phone's jitter, so the same walk read longer in the list
/// than on the page it opened.
@MainActor @Observable public final class ActivityRoutesViewModel {

    /// One routed session, with the one figure this page computes.
    public struct Entry: Identifiable, Sendable {
        public let session: WorkoutSession
        /// The path's fitted length in metres — `0` for a route with a single fix, which is not a path.
        public let distanceMeters: Double

        /// How hard the session was, as a **weighted mean zone** on WHOOP's five-band scale: `1.0` is
        /// all of it in zone 1 and `5.0` all of it in zone 5, with time below zone 1 left out because
        /// no band names it. `nil` when the session has neither a stored zone block nor samples a zone
        /// table can fold — the absence the `HARDEST` order sorts last rather than guesses a zero for.
        public let difficulty: Double?

        public var id: UUID { session.id }

        public init(session: WorkoutSession, distanceMeters: Double, difficulty: Double? = nil) {
            self.session = session
            self.distanceMeters = distanceMeters
            self.difficulty = difficulty
        }
    }

    /// How far back the page reads. A year, and the constant is here rather than in the view so the
    /// window is one fact a test can assert.
    public nonisolated static let windowDays = 365

    /// How the page orders its rows. **Three answers and not a free sort**, because these are the three
    /// questions a route history is read with: what did I do lately, which was the biggest, and where
    /// did this start.
    public enum Sort: String, CaseIterable, Identifiable, Sendable {
        case newest
        case longest
        case hardest
        case oldest

        public var id: String { rawValue }

        /// The menu's own words, in sentence case — the platform's menu convention rather than the
        /// uppercase the app's own pill controls use. The value is the label, so the string a reader
        /// picks is the string that names the case.
        public var title: String {
            switch self {
            case .newest: return "Newest"
            case .longest: return "Longest"
            case .hardest: return "Hardest"
            case .oldest: return "Oldest"
            }
        }
    }

    /// Every routed row the window produced, before the page's own filter and sort.
    ///
    /// **`entries` is computed off this rather than being the loaded array**, because a filter that
    /// re-read the repository would be a database call per chip. The read is one; the rest is ordering.
    private var allEntries: [Entry] = []

    /// The rows the page draws: `allEntries` filtered and ordered by the two controls.
    public var entries: [Entry] {
        let filtered: [Entry]
        if let activityFilter {
            filtered = allEntries.filter { $0.session.activityName == activityFilter }
        } else {
            filtered = allEntries
        }
        switch sort {
        case .newest:
            return filtered.sorted { $0.session.startedAt > $1.session.startedAt }
        case .longest:
            // Distance descending, and the started instant breaks a tie so two rows of the same
            // length do not swap places between draws.
            return filtered.sorted {
                if $0.distanceMeters == $1.distanceMeters {
                    return $0.session.startedAt > $1.session.startedAt
                }
                return $0.distanceMeters > $1.distanceMeters
            }
        case .hardest:
            // The weighted zone mean, descending, with an unscored session after every scored one —
            // `nil` is *nothing measured this*, and sorting it as a zero would put it between zone 1
            // and no reading. The started instant breaks a tie for LONGEST's reason.
            return filtered.sorted {
                let left = $0.difficulty ?? -1
                let right = $1.difficulty ?? -1
                if left == right { return $0.session.startedAt > $1.session.startedAt }
                return left > right
            }
        case .oldest:
            return filtered.sorted { $0.session.startedAt < $1.session.startedAt }
        }
    }

    /// Whether the window held any route at all, before the activity filter.
    ///
    /// The two empty states need it: *nothing in the year* and *nothing for this chip* are different
    /// sentences, and the page can only choose between them if it knows which absence it is in.
    public var hasAnyRoutes: Bool { !allEntries.isEmpty }

    /// The activity names the window held, sorted — what the activity control offers.
    ///
    /// **Built from the routes and not from the whole catalogue**, so a chip can never filter the page
    /// to nothing: every name here has at least one row behind it.
    public var activityNames: [String] {
        Set(allEntries.compactMap(\.session.activityName)).sorted()
    }

    /// The current order. `NEWEST` is the default on `load()`'s own sort reason: a history is read from
    /// the most recent run backwards.
    public private(set) var sort: Sort = .newest

    /// The chosen activity, or `nil` for all of them.
    public private(set) var activityFilter: String?

    /// What the page says when the window held nothing to draw. Two absences share one sentence here
    /// because the reader's next move is the same for both: a route needs a live session with a map on,
    /// and imported history cannot supply one.
    public nonisolated static let emptyMessage =
        "No recorded routes in the last year. A route is saved only while a session runs with "
        + "USE LIVE MAP or USE OFFLINE MAP chosen, so imported history has none."

    /// The page's reading message, shown only while the first read is in flight.
    public private(set) var isLoading = false

    /// A failed read's sentence, or `nil`. The page draws it in red rather than showing an empty list
    /// and letting the reader conclude there are no routes.
    public private(set) var errorMessage: String?

    /// What the page says when the window held routes but the activity filter hides them all.
    ///
    /// **A second sentence rather than the empty one**, because *"no routes in the last year"* over a
    /// list the reader has just filtered would say the year is empty when it is the chip that is.
    public nonisolated static let filteredEmptyMessage =
        "No recorded routes for that activity in the last year."

    /// A failed rename's sentence, or `nil`. Separate from `errorMessage` because a rename that fails
    /// leaves a good list on screen — the page's own error view would replace it for one row's write.
    public private(set) var renameError: String?

    private let repository: any WorkoutRepository
    /// The samples a live session's zone time is folded from — the only producer a routed session can
    /// have, because a route exists only on a session this app recorded itself, and `end()` stores
    /// `hrZonePercents: nil` on those deliberately.
    private let biometricRepository: any BiometricRepository
    /// The profile whose bands the fold needs.
    private let userProfileRepository: any UserProfileRepository

    public init(
        repository: any WorkoutRepository,
        biometricRepository: any BiometricRepository,
        userProfileRepository: any UserProfileRepository
    ) {
        self.repository = repository
        self.biometricRepository = biometricRepository
        self.userProfileRepository = userProfileRepository
    }

    /// Reads the window and keeps the sessions that have a path.
    ///
    /// **The sort is newest first and it is the page's order**, where the repository's is earliest
    /// first: a history is read from the most recent run backwards, which is also what makes the top
    /// row the one a reader came to check.
    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let sessions = try await repository.getWorkoutHistory(
                days: Self.windowDays, endingOn: Date())
            // The bands are read once for the whole page. A profile read that throws leaves the table
            // empty, which is the same answer as a session with no samples: no difficulty, sorted last
            // by HARDEST rather than scored against bands this app could not build.
            var zones: [HeartRateZone] = []
            var restingHeartRate = 0
            if let profile = try? await userProfileRepository.getUserProfile() {
                restingHeartRate = profile.restingHeartRate
                zones = StrainAccumulatorMath.computeZones(
                    maxHR: profile.maxHeartRate, restHR: profile.restingHeartRate)
            }

            var loaded: [Entry] = []
            for session in sessions where !session.route.isEmpty {
                loaded.append(Entry(
                    session: session,
                    distanceMeters: Self.distance(along: session.route),
                    difficulty: try? await difficulty(
                        of: session, zones: zones, restingHeartRate: restingHeartRate)))
            }
            allEntries = loaded
            // **A filter whose activity the window no longer holds is cleared**, rather than left
            // pointing at a chip that is no longer drawn — the state a reload after a deletion can
            // otherwise reach, and the one that would leave the page empty with no chip selected.
            if let activityFilter, !activityNames.contains(activityFilter) {
                self.activityFilter = nil
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The session's weighted mean zone, from the stored block when it has one and from its own
    /// samples otherwise.
    ///
    /// **Two producers, and the order between them is a fact about the app rather than a preference.**
    /// A WHOOP export row carries its own five band percents and this app recorded no samples for it;
    /// a live session carries samples and no block, because `LiveSessionUseCase.end()` refuses to
    /// write this app's own zone split into WHOOP's column. So each session has at most one source,
    /// and the block is checked first only because it is free.
    private func difficulty(
        of session: WorkoutSession, zones: [HeartRateZone], restingHeartRate: Int
    ) async throws -> Double? {
        if let block = session.hrZonePercents, let scored = Self.weightedZoneMean(percents: block) {
            return scored
        }
        guard !zones.isEmpty else { return nil }
        guard let samples = try? await biometricRepository.getSamples(
            from: session.startedAt, to: session.endedAt)
        else { return nil }
        guard let totals = ZoneTimeMath.totals(
            samples: samples, zones: zones, restingHeartRate: restingHeartRate)
        else { return nil }
        return Self.weightedZoneMean(seconds: totals.zoneSeconds)
    }

    /// The mean band, weighted by time — shared by the two producers so a block and a fold answer one
    /// scale rather than two that happen to look alike.
    ///
    /// `nil` when nothing in the input carries a band: a block of five zero percents is a measured
    /// workout below zone 1, which has no band to average, and a fold whose zone seconds are all zero
    /// is the same. Both are an absence of difficulty rather than a zero.
    static func weightedZoneMean(percents: [Double]) -> Double? {
        guard percents.count == HeartRateZoneIndex.allCases.count else { return nil }
        let total = percents.reduce(0, +)
        guard total > 0 else { return nil }
        let weighted = percents.enumerated().reduce(0) {
            $0 + $1.element * Double($1.offset + 1)
        }
        return weighted / total
    }

    static func weightedZoneMean(seconds: [Double]) -> Double? {
        guard seconds.count == HeartRateZoneIndex.allCases.count else { return nil }
        let total = seconds.reduce(0, +)
        guard total > 0 else { return nil }
        let weighted = seconds.enumerated().reduce(0) {
            $0 + $1.element * Double($1.offset + 1)
        }
        return weighted / total
    }

    /// Renames the session — the list's pencil — and rewrites its row.
    ///
    /// **The name is a field of the session, so this is a save and not a second table.** Every other
    /// field is carried across untouched, which is what makes the write an update rather than an edit
    /// that drops what it did not name; the route and splits go back exactly as they came, and
    /// `GRDBWorkoutRepository.save` rewrites the children inside the same transaction.
    ///
    /// A blank name clears to `nil` — the list then draws `Activity` — on `ReceptiveInactivityDraft`'s
    /// rule that `""` is not a value anybody supplied.
    public func rename(_ id: UUID, to name: String?) async {
        guard let index = allEntries.firstIndex(where: { $0.id == id }) else { return }
        let entry = allEntries[index]
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard newName != entry.session.activityName else { return }

        let updated = Self.session(entry.session, renamedTo: newName)
        do {
            try await repository.save(updated)
            allEntries[index] = Entry(
                session: updated,
                distanceMeters: entry.distanceMeters,
                difficulty: entry.difficulty)
            if let activityFilter, !activityNames.contains(activityFilter) {
                self.activityFilter = nil
            }
            renameError = nil
        } catch {
            renameError = error.localizedDescription
        }
    }

    /// The same session with one field changed — every other value carried verbatim.
    private static func session(_ session: WorkoutSession, renamedTo name: String?) -> WorkoutSession {
        WorkoutSession(
            id: session.id,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            strain: session.strain,
            averageHeartRate: session.averageHeartRate,
            maxHeartRate: session.maxHeartRate,
            route: session.route,
            splits: session.splits,
            source: session.source,
            activityName: name,
            hrZonePercents: session.hrZonePercents,
            steps: session.steps,
            offlineRegionID: session.offlineRegionID,
            offlineRegionCenter: session.offlineRegionCenter,
            rpe: session.rpe)
    }

    /// Sets the order. A repeat write is dropped, the chip control's own rule.
    public func setSort(_ sort: Sort) {
        self.sort = sort
    }

    /// Sets the activity filter, or clears it with `nil`.
    public func setActivityFilter(_ activity: String?) {
        guard activity != activityFilter else { return }
        activityFilter = activity
    }

    /// Drops a session the detail page deleted, so the list behind the pop agrees with what happened.
    public func remove(_ id: UUID) {
        allEntries.removeAll { $0.id == id }
    }

    /// Takes a session the detail page saved: replaced in place when it still has a route, removed
    /// from the list when an edit cleared it — a row with no path is not a route.
    ///
    /// **The entry's difficulty is carried from the row it replaces**, because an edit from the
    /// detail page changes the name or the rating and nothing the zone figure was folded from. The
    /// `Entry` initialiser defaults `difficulty` to `nil`; rebuilding without it would drop the
    /// `zone x.x` subtitle and sort the session last under `HARDEST` until the page was reloaded.
    public func update(_ session: WorkoutSession) {
        guard !session.route.isEmpty else {
            remove(session.id)
            return
        }
        let existingDifficulty = allEntries.first { $0.id == session.id }?.difficulty
        let entry = Entry(
            session: session,
            distanceMeters: Self.distance(along: session.route),
            difficulty: existingDifficulty)
        if let index = allEntries.firstIndex(where: { $0.id == session.id }) {
            allEntries[index] = entry
        } else {
            allEntries.append(entry)
        }
    }

    /// The page's one distance rule — `RouteDistance.pathMeters`, the fitted length the detail page
    /// and the Live Activity use. **Both call sites go through here** so a later edit cannot put the
    /// raw `meters` sum back on one of them and leave the list disagreeing with the page it opens.
    private static func distance(along route: [WorkoutRoutePoint]) -> Double {
        RouteDistance.pathMeters(
            along: route.map { (latitude: $0.latitude, longitude: $0.longitude) })
    }

    /// What a row prints under the session's name.
    ///
    /// Kilometres with two decimals above a kilometre and whole metres below it, which is the split the
    /// activity page's own route card uses: `0.83 km` for a run and `640 m` for the short walk to the
    /// corner, where `0.64 km` would read as a measurement with more precision than GPS has.
    public nonisolated static func distanceText(meters: Double) -> String {
        guard meters.isFinite, meters > 0 else { return ActivityFigure.dash }
        if meters < 1_000 { return "\(Int(meters.rounded())) m" }
        return String(format: "%.2f km", meters / 1_000)
    }
}
