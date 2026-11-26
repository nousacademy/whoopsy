import SwiftUI

public struct MainContainerView: View {
    private let container: DIContainer


    /// Whether the app is in front of the user, which is the one moment the link can be re-armed
    /// cheaply.
    @Environment(\.scenePhase) private var scenePhase

    /// The device page's view model, built here and handed to Home's status badge.
    ///
    /// **It is a stored `let` and not a computed property, and that is a correctness requirement
    /// rather than a preference.** `MainContainerView.body` is a `ViewBuilder` and re-evaluates, so a
    /// computed one would build a fresh instance on every pass while `HomeDashboardView` holds it as a
    /// plain `let` — whose `.task` fires once and would never re-fire, leaving the badge blank and the
    /// device subscription attached to an object nothing draws. Building it in `init` is legal because
    /// `View` is `@MainActor`-isolated and this `init` already is — the `restoreFast()` call below is
    /// the proof, being a main-actor method that compiles here.
    ///
    /// **It had two routes and now has one**, since the user removed More's `Device` row. That is why
    /// it is stored rather than built at the destination: the two routes were two pages with two view
    /// models once, and they came to disagree about the same strap's battery. One page with one subject
    /// is the fix, and a `NavigationLink` closure is re-evaluated on every push, so a destination-side
    /// construction would still be a per-push instance.
    private let deviceViewModel: DeviceViewModel

    /// The profile page's view model, built here because Home's top bar is the page's only door.
    ///
    /// **It had a second door and that door is gone**, on the user's instruction: `MoreView`'s `List`
    /// no longer carries a `Profile` row. The view model is still built here rather than at the
    /// destination for the two reasons that survive that removal. `MainContainerView` is the only place
    /// a screen's view model is built, so constructing a `ProfileViewModel` inside the `NavigationLink`
    /// closure would put one construction outside the wiring point; and a destination closure is
    /// re-evaluated on every push, so the page would get a fresh instance per push and lose whatever it
    /// had loaded — the shape `deviceViewModel` is stored to avoid.
    ///
    /// It is a stored `let` rather than a computed property for `deviceViewModel`'s reason: `body` is a
    /// `ViewBuilder` and re-evaluates, so a computed one would be rebuilt on every pass.
    private let profileViewModel: ProfileViewModel

    /// The profile page's `LOGS` tab, built here and handed to Home and through it to the page.
    ///
    /// **It is a second view model rather than more state on `ProfileViewModel`**, because the two tabs
    /// are two subjects: `BIOMETRICS` is a form over `user_profiles`, and `LOGS` is four imports and an export
    /// over `AppPreferences` and the files on disk. One instance would give them one `status` string and
    /// one `isImporting` flag, so an import on `LOGS` could overwrite the sentence a save on `BIOMETRICS` had
    /// just written — which is why the move off Settings was a rename-with-shrink rather than a shared
    /// instance. See `LocalDataViewModel`'s own note.
    ///
    /// **It was `SettingsViewModel`, and that type is deleted.** The four import/export methods moved
    /// here verbatim, and the Privacy toggle — the last thing the old type held — followed on
    /// 2026-10-30, which left `More` with no row and took the tab with it. So the app holds one
    /// instance of what used to be two, and the rename-with-shrink is finally just a rename.
    ///
    /// Stored rather than computed, for `deviceViewModel`'s reason: `body` is a `ViewBuilder` and
    /// re-evaluates, so a computed property would be rebuilt on every pass.
    private let localDataViewModel: LocalDataViewModel

    /// The profile page's `STORAGE` tab, built here for `localDataViewModel`'s reason one pane over.
    ///
    /// **It is a third object rather than more state on either of the two above.** `BIOMETRICS` is a form
    /// over `user_profiles`, `LOGS` is five imports and an export over `AppPreferences` and the files on
    /// disk, and `STORAGE` is a boundary and a key over `SyncSettings` and the Keychain — three subjects
    /// with three `status` strings. Sharing one instance would let a failed upload rewrite the sentence a
    /// refused save had just written, under a pane that is no longer on screen.
    ///
    /// **It is built even on a build with no database behind it**, which is why `isCloudConfigured` is
    /// handed in rather than consulted here: the pane's whole content in that state is the sentence
    /// naming the missing `Info.plist` key, and a `nil` view model would make that state a special case
    /// at the destination instead of a value the pane reads. `UnconfiguredCloudSync` carries the same
    /// argument one layer down.
    ///
    /// Stored rather than computed, for `deviceViewModel`'s reason: `body` is a `ViewBuilder` and
    /// re-evaluates, so a computed property would be rebuilt on every pass — and this one would re-read
    /// the Keychain with it.
    private let syncViewModel: SyncStorageViewModel

    /// `More → Settings`, which is now the Privacy toggle and nothing else.
    ///
    /// **It is built here because `MoreView` stopped taking a container**, and that is a fix rather
    /// than a tidy-up: the row used to construct this inline in its `NavigationLink`'s destination
    /// closure, which is re-evaluated on every push, so the page got a fresh instance each time — the
    /// The Health tab's subject, and the Home card's — **one instance, two surfaces**: the tab's card
    /// draws the same five bands the sheet does, so a second instance would be a second read of the
    /// same rows and a chance for the tab and the sheet to disagree about the night.
    ///
    /// Stored rather than computed for `deviceViewModel`'s reason: `body` re-evaluates, and the sheet
    /// holds it in `@State`.
    private let healthMonitor: HealthMonitorViewModel

    /// The Health tab's Blood Pressure Insights card. Stored beside `healthMonitor` for the same
    /// reason: it is a tab, so its `.task`, its sheet and its card must share one subject, and `body`
    /// re-evaluates.
    private let bloodPressure: BloodPressureViewModel

    /// The Health tab's Heart Screener — an Apple Health ECG when one exists, otherwise the strap's
    /// beat-interval check. Stored with the other Health-tab subjects.
    private let heartScreener: HeartScreenerViewModel

    /// The Activity Routes history behind `More → Activity Routes`. Stored like every other page's
    /// subject: `body` re-evaluates (this view observes `scenePhase`), so constructing it inline
    /// would hand the page a new view model on every foreground.
    private let activityRoutesViewModel: ActivityRoutesViewModel

    public init(container: DIContainer = .preview) {
        self.container = container
        // Two dependencies rather than one: the second is the `UNITS` preference, which is a
        // `UserDefaults` key rather than a `user_profiles` column and therefore arrives through a
        // different repository. See `ProfileViewModel.select(unit:)` for why the toggle writes there
        // while `SAVE` writes the profile row.
        self.profileViewModel = ProfileViewModel(
            repository: container.userProfileRepository,
            preferences: container.preferencesRepository)
        self.localDataViewModel = LocalDataViewModel(
            repository: container.preferencesRepository,
            healthKit: container.healthKitSync,
            whoopExport: container.whoopExportImport,
            fasting: container.fastingImport,
            inactivities: container.inactivityImport,
            exportUseCase: container.exportLocalDataUseCase,
            // The pane's one removing control. Handed over rather than built here because the refusal
            // it makes — delete nothing when the database cannot be reached — depends on this build's
            // own configuration, which is `DIContainer`'s to know.
            purge: container.purgeDaysUseCase)
        // One engine and the key this build is missing, and the split between them is the pane's whole
        // shape: the engine walks all seven resources, so there is no per-resource object for this pane
        // to hold — the selector that chose between three use cases went with the three cutoffs that
        // justified them. The key is not a second object but a fact about this build — which half of
        // the sync's credential `Info.plist` does not carry, or `nil` when it carries both — and the
        // container is the only thing that decides which `CloudSync` the engine got. See
        // `SyncStorageViewModel.missingCloudKey`.
        self.syncViewModel = SyncStorageViewModel(
            engine: container.syncEngine,
            keyStore: container.syncKeyStore,
            restore: container.restoreFromCloudUseCase,
            missingCloudKey: container.missingCloudKey,
            sizes: container.measureSyncResourceSizesUseCase)
        self.healthMonitor = HealthMonitorViewModel(
            recoveryRepository: container.recoveryRepository,
            sleepRepository: container.sleepRepository,
            biometricRepository: container.biometricRepository,
            stepRepository: container.stepRepository,
            userProfileRepository: container.userProfileRepository)
        self.bloodPressure = BloodPressureViewModel(
            repository: container.bloodPressureRepository,
            estimateUseCase: container.bloodPressureEstimateUseCase)
        self.heartScreener = HeartScreenerViewModel(
            electrocardiograms: container.electrocardiogramRepository,
            rhythm: container.analyzeRhythmUseCase)
        self.activityRoutesViewModel = ActivityRoutesViewModel(
            repository: container.workoutRepository,
            biometricRepository: container.biometricRepository,
            userProfileRepository: container.userProfileRepository)
        self.deviceViewModel = DeviceViewModel(
            manage: container.manageBLEConnectionUseCase,
            sync: container.syncHistoricalDataUseCase,
            refreshStrain: container.refreshStrainUseCase,
            preferencesRepository: container.preferencesRepository,
            protocols: container.protocolCatalog,
            biometrics: container.biometricRepository)
        // **The one live session that outlives the process is restored here**, in the initialiser
        // rather than in the `.task` below, because that task runs a frame late — and a frame with no
        // bar over a running fast is a lie about the state of the session. This is the earliest
        // main-actor moment the use case is reachable; see `restoreFast()` for why the use case cannot
        // do it for itself in its own `init`. Idempotent, so a re-created view is harmless, and it
        // cannot resurrect a fast the user has ended, since ending one clears the store.
        container.liveSessionUseCase.restoreFast()
    }
    public var body: some View {
        TabView {
            HomeDashboardView(
                viewModel: HomeViewModel(
                    recoveryRepository: container.recoveryRepository,
                    sleepRepository: container.sleepRepository,
                    strainRepository: container.strainRepository,
                    workoutRepository: container.workoutRepository,
                    receptiveInactivityRepository: container.receptiveInactivityRepository,
                    userProfileRepository: container.userProfileRepository,
                    stepRepository: container.stepRepository,
                    analyzeStress: container.analyzeStressUseCase,
                    manage: container.manageBLEConnectionUseCase,
                    streamUseCase: container.streamBiometricsUseCase,
                    trackSteps: container.trackStepsUseCase,
                    refreshStrain: container.refreshStrainUseCase,
                    refreshNights: container.refreshNightsUseCase,
                    refreshRecovery: container.refreshRecoveryUseCase,
                    restoreFromCloud: container.restoreFromCloudUseCase),
                recoveryViewModel: RecoveryViewModel(
                    repository: container.recoveryRepository,
                    sleepRepository: container.sleepRepository,
                    refreshRecovery: container.refreshRecoveryUseCase),
                // A second `SleepViewModel` beside the Sleep tab's below, and for the same reason
                // Home's `recoveryViewModel` is a second one beside the Recovery tab's: they are two
                // screens with two days, and sharing one would make the pushed copy move the tab's
                // night underneath it.
                sleepViewModel: SleepViewModel(
                    analyze: container.analyzeSleepUseCase,
                    repository: container.sleepRepository,
                    napRepository: container.napRepository,
                    biometricRepository: container.biometricRepository,
                    analyzeSleepStress: container.analyzeSleepStressUseCase,
                    userProfileRepository: container.userProfileRepository,
                    refreshNights: container.refreshNightsUseCase),
                // A third second-instance view model, on the same reasoning as the two above: Home's
                // strain ring pushes a copy seeded with the day on screen, and the Strain tab's own
                // `StrainViewModel` below keeps a private day it would otherwise share.
                strainViewModel: StrainViewModel(
                    repository: container.strainRepository,
                    workoutRepository: container.workoutRepository,
                    stepRepository: container.stepRepository,
                    refresh: container.refreshStrainUseCase,
                    // The measured zone path, added so the card's two `HEART RATE ZONES` rows have a
                    // producer on a day this app recorded. Both are handed over rather than reached
                    // for, like every other dependency this screen is given.
                    biometricRepository: container.biometricRepository,
                    userProfileRepository: container.userProfileRepository),
                // The steps trend page Home's `STEPS` tile pushes. Its subject is a window, not a day,
                // which is why it is built here rather than derived from the selected date.
                stepsViewModel: StepsViewModel(repository: container.stepRepository),
                // The two reading trend pages, on the same window-not-a-day reasoning and reading the
                // same `recoveries` rows every other surface does. Two instances: each page's window
                // belongs to its reader.
                hrvTrendViewModel: ReadingTrendViewModel(
                    kind: .hrv, repository: container.recoveryRepository),
                rhrTrendViewModel: ReadingTrendViewModel(
                    kind: .restingHeartRate, repository: container.recoveryRepository),
                vo2TrendViewModel: ReadingTrendViewModel(
                    kind: .vo2Max,
                    repository: container.recoveryRepository,
                    userProfileRepository: container.userProfileRepository),
                // The one device view model, built in `init` above and shared with More → Device, so
                // pushing the page from either route reaches the same instance. See its declaration
                // for why it is stored rather than computed.
                deviceViewModel: deviceViewModel,
                // The one profile view model, built in `init` above and shared with More → Profile, so
                // the top bar's control and that row open one page with one subject. See its
                // declaration for why it is stored rather than constructed at either destination.
                profileViewModel: profileViewModel,
                // The profile page's second subject, handed down beside the first because they are
                // two tabbed panes of one pushed page. See its declaration for why they are two.
                localDataViewModel: localDataViewModel,
                // The profile page's third subject, handed down beside the other two because they are
                // three tabbed panes of one pushed page. See its declaration for why they are three.
                syncViewModel: syncViewModel,
                // The app's one live session, handed down rather than built here: it has to outlive
                // every screen that draws it, so it is the container's and this passes the reference
                // through. See `LiveSessionUseCase`.
                liveSessionUseCase: container.liveSessionUseCase,
                // The live map `LiveSessionView` draws above END. `UnavailableOfflineMaps` unless the
                // app target linked Mapbox — the same value `makeActivityDetailViewModel`'s route card
                // uses, handed down rather than read from `DIContainer` inside the screen.
                offlineMaps: container.offlineMaps,
                // The Stress Monitor page's live half. It seeds from the day Home computed and appends
                // completed five-minute windows while the page is open, so it needs the samples and
                // the motion epochs and nothing else — the baseline rides on `StressDay`.
                stressMonitor: StressLiveViewModel(
                    biometricRepository: container.biometricRepository,
                    motionEpochRepository: container.motionEpochRepository),
                // The Health Monitor sheet's subject: the night's recovery row, the history its bands
                // are taken over, and the night's samples for its mean heart rate.
                healthMonitor: healthMonitor,
                // The activity detail page's view model, built here and handed over as a factory
                // rather than as an instance.
                //
                // **This is the one screen whose subject is not the day Home is showing.** The three
                // rings push a page about `selectedDate`, so one view model built up front serves every
                // push; an activity row's subject is the row, and which row is not known until it is
                // tapped. Building it here keeps `MainContainerView` the only place a view model is
                // constructed — the closure closes over `container` and nothing else, and the screen
                // supplies the session.
                //
                // **The second parameter is the running fast, or `nil`.** A live fast has no stored row
                // to be handed, so Home projects one from the start instant it holds — and this closure
                // is where the two say the same thing: the page is *about* a session either way, and the
                // fast is the one thing that additionally knows it is still running. See
                // `ActivityDetailViewModel.liveFast` for why the projection cannot carry that itself.
                makeActivityDetailViewModel: { session, liveFast in
                    makeActivityDetail(for: session, liveFast: liveFast)
                }
            )
            .tabItem { Label("Home", systemImage: "house.fill") }
            // The Strain and Sleep tabs are gone, on the user's instruction. **Their pages went with
            // them and their view models did not**: `StrainViewModel` and `SleepViewModel` are still
            // built for the detail pages Home's own rings push, and the two `StrainDashboardView` /
            // `SleepDashboardView` files are deleted. Nothing either dashboard held was assertable —
            // both were a single `struct` whose rules lived in `private var`s — so the suite's
            // assertion count is unmoved by their removal, which is the one thing no renderer could
            // have told us.
            // **The Recovery tab is a heart and no destination, on the user's instruction**
            // (*"remove the link to recovery and replace icon with a heart icon, it will not link to
            // anything yet"*), and the word under it is `Health` — the second half of that
            // instruction, so the tab reads as a section that is coming rather than as the page it
            // stopped being. `RecoveryDashboardView` still exists and is one line away — it is the
            // page this tab used to draw — but drawing it here would be the link the instruction
            // removed. Its `RecoveryViewModel` is therefore not built for this tab any more; Home's
            // recovery ring keeps its own instance for `RecoveryDetailView`.
            HealthTabView(
                healthMonitor: healthMonitor,
                bloodPressure: bloodPressure,
                heartScreener: heartScreener)
                .tabItem { Label("Health", systemImage: "heart.fill") }
            MoreView(
                routesViewModel: activityRoutesViewModel,
                makeActivityDetailViewModel: { session, liveFast in
                    makeActivityDetail(for: session, liveFast: liveFast)
                })
                .tabItem { Label(MoreView.tabTitle, systemImage: "ellipsis") }
            // **The third tab is the three dots again, and it carries two rows.**
            //
            // On the user's instruction — *"bring back the three dots as last link in lower bottom
            // navigation and place link to energy on it"* — `More` returns as the last tab and the
            // Energy page moves behind it. The bar's two daily pages stay Home and Health; the three
            // dots are the shape this app already used for *the surfaces that are not one of those*,
            // and `MoreView` keeps that shape with the two rows it now holds rather than a new control.
            //
            // **`EnergyStudyView` is still a study surface that reads nothing, and it is unchanged by
            // the move.** It began as today's strain under a new name and the user corrected that on
            // 2026-10-30: *"its not going to move my stats energy tab is different study im conducting
            // and should be ignored from app."* No `StrainViewModel`, no repository, no day — a study
            // surface that read the app's own rows could be mistaken for a view of them.

        }.tint(Theme.livePulseCyan).preferredColorScheme(.dark)
        // **The foreground half of the link's recovery.** A standing connect survives suspension, so
        // this is not the mechanism that keeps the strap connected while the app is away — the BLE
        // layer's is. It covers the two cases that mechanism cannot: a process the system moved out of
        // memory, whose pending connect went with it, and a strap that was never found in the first
        // place. See `WhoopBLEManager.rearmConnection` for what it deliberately leaves alone.
        //
        // Attached to the root so it exists for the life of the scene, and gated on `.active` rather
        // than `.background` because a link is only worth re-arming when someone can see the result.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await container.manageBLEConnectionUseCase.rearmConnection()

                // **The two catch-up runs yield to the first screen, and that is ordering rather than
                // a timer for correctness.** Both are background work whose result no screen is
                // waiting on: `runIfDue` uploads the span since the last sync, and `refreshToday`
                // re-reads a whole day of samples and folds it. They stay behind the first screen
                // deliberately — reported 2026-10-24 as "the ring took a while to populate on the
                // first load", which was a day's fold started in the same instant as
                // `HomeViewModel.load`. The database is a pool with `nonisolated` reads now, so the
                // ring no longer queues behind this work, but keeping the launch quiet is still the
                // cheaper answer. Nothing is lost by waiting: `lastDailySyncDay` still bounds the sync
                // to one run an evening, and the five-minute tick would score the day anyway.
                try? await Task.sleep(for: .seconds(2))

                // **Before the catch-up, and only on an empty phone.** A fresh install pointed at an
                // existing database has no rows of its own, and this is the deliberate pull that gives
                // it the last thirty days; on a phone that holds any day it returns without asking.
                // It sits ahead of `runIfDue` so a restored device does not first upload an empty span.
                await container.restoreFromCloudUseCase.restoreIfNeeded()

                // **The catch-up that makes the schedule reliable.** A suspended app's 18:00 timer
                // does not fire; opening the app after the window on an unmarked day runs it once,
                // and `lastDailySyncDay` prevents a second run the same evening.
                await container.dailySyncUseCase.runIfDue()
                // **The drain's second trigger, and the one a night needs.** A phone that stayed
                // connected all night never re-connects in the morning, so the connect-triggered
                // drain never runs and the night sits in the strap's flash until someone presses
                // `SYNC HISTORY`. `DrainCoordinator` makes this safe to call on every foreground: it
                // is skipped while a drain is in flight, and a strap with nothing new answers in one
                // cheap batch.
                await container.drainCoordinator.drain()
                // **A foreground also considers today's night on its own.** The coordinator classifies
                // the range a drain covered; a drain whose cursor already passed the night delivers
                // nothing, and the records sitting in storage are precisely the case this covers. One
                // indexed read when the night is already stored, so a steady state costs nothing.
                await container.refreshNightsUseCase.refresh(from: nil, to: nil)
                // **The night is what Recovery is scored from, so this runs after the refresh above
                // and nowhere else.** A ring page reads; this one call is the whole of "the calculation
                // happens once" — it scores a day only when the stored row says it has not seen this
                // night (`recoveries.algorithm` and `recoveries.scored_through`, `v39`).
                await container.refreshRecoveryUseCase.refreshToday()
                // A foreground is the moment a day that changed while the app was suspended gets
                // scored, without waiting for the five-minute tick.
                await container.refreshStrainUseCase.refreshToday()
            }
        }
        // The strap's step counter, started once for the life of the app.
        //
        // **Here and nowhere else.** `TrackStepsUseCase` consumes a multicast stream, so a
        // subscription opened per screen — or worse, per day-step tap inside `HomeViewModel.load` —
        // would either orphan the previous consumer or accumulate one per call, and the failure is
        // silent: a `for await` that stops receiving looks exactly like a strap that went quiet. This
        // is the root view, so its `.task` lives as long as the process does, and the use case's own
        // `isRunning` guard makes a second call a no-op rather than a second consumer.
        //
        // It writes nothing until a motion batch arrives, and no motion batch arrives on any build
        // without a strap — so on every machine here this task attaches a consumer to an empty stream
        // and idles. See `WhoopBLEDeviceRepository.motionStream`.
        //
        // The orphan sweep runs **first**, and it has to run somewhere: a Live Activity outlives the
        // process that requested it, so an app killed mid-session leaves a lock-screen card counting up
        // from a start instant nothing is recording. This build has no in-flight session persistence,
        // so a relaunch cannot adopt one — it can only end it. Ordered ahead of the step counter
        // because that call never returns.
        .task {
            await container.liveSessionUseCase.endOrphanedLiveActivities()
            // **The drain runs itself now.** `SYNC HISTORY` was the only caller of
            // `SyncHistoricalDataUseCase`, so a strap that had banked a night handed it over only when
            // someone pressed a button — which is not how a strap's cache is meant to be used, and
            // the owner said so plainly. This watches the link and drains **once per connection**,
            // because a drain is a loop of writes and re-running it on every state callback would
            // fight itself; the flag resets on a disconnect, so the next link drains again.
            startAutoSyncOnConnect()
            // **Both streams run for the life of the app, so they cannot be awaited in sequence** —
            // the first never returns. A task group keeps the step counter and the motion recorder
            // alive together on the same multicast stream; neither steals the other's batches.
            let steps = container.trackStepsUseCase
            let motion = container.recordMotionUseCase
            let dailySync = container.dailySyncUseCase
            let strain = container.refreshStrainUseCase
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await steps.start() }
                group.addTask { await motion.start() }
                group.addTask { await dailySync.runLoop() }
                group.addTask { await strain.start() }
            }
        }
    }
}

extension MainContainerView {
    /// The activity page's view model — one factory for the two pages that push it, so Home's rows and
    /// the routes page's rows build the same screen from the same dependencies.
    ///
    /// **It is a method rather than a stored closure** because it is only ever called from a
    /// `NavigationLink` destination or a `.navigationDestination` builder, both of which re-evaluate
    /// inside the view; nothing holds an instance, so there is nothing for a property to keep.
    private func makeActivityDetail(
        for session: WorkoutSession, liveFast: ActiveFast?
    ) -> ActivityDetailViewModel {
        ActivityDetailViewModel(
            session: session,
            workoutRepository: container.workoutRepository,
            userProfileRepository: container.userProfileRepository,
            biometricRepository: container.biometricRepository,
            recoveryRepository: container.recoveryRepository,
            // The route card's map. `UnavailableOfflineMaps` unless the app target linked Mapbox —
            // see `DIContainer.offlineMaps`, which carries the whole argument.
            offlineMaps: container.offlineMaps,
            liveFast: liveFast)
    }

    /// Drains the strap's flash once each time it connects, without a button.
    ///
    /// **Once per connection, and the flag is what makes that true.** `SyncHistoricalDataUseCase`
    /// writes a drain through the multicast historical stream; a second run started from the next
    /// `deviceStream` callback would supersede the first (the manager concludes it as `.aborted`) and
    /// neither would finish. So the flag is set when a drain starts and cleared only on a disconnect —
    /// the same shape `DeviceViewModel.load()`'s `guard task == nil` uses for the same reason.
    ///
    /// **A failed drain is logged and not surfaced**: it happens at launch, before any screen is up,
    /// and the device page's own `SYNC HISTORY` remains the manual retry. Starting a second drain
    /// while one is running is the one thing this must not do, so an in-flight drain also holds the
    /// flag.
    func startAutoSyncOnConnect() {
        let container = self.container
        Task {
            var drainedThisLink = false
            for await device in container.manageBLEConnectionUseCase.deviceStream {
                guard !Task.isCancelled else { return }
                switch device.connectionState {
                case .disconnected, .scanning, .connecting, .error:
                    // A link that ended gets a fresh drain when it returns.
                    drainedThisLink = false
                case .syncing:
                    // A drain in progress is the same link, not a new one: the flag stays set so the
                    // state change cannot queue a second drain behind the first.
                    continue
                case .connected:
                    guard !drainedThisLink else { continue }
                    drainedThisLink = true
                    // One gate for every automatic drain — the connect here and the foreground
                    // below are two triggers for one operation, and `DrainCoordinator` is what keeps
                    // them from superseding each other. It also owns the retry a silent strap gets.
                    await container.drainCoordinator.drain()
                }
            }
        }
    }
}
