import Foundation

/// Dependency Injection Container managing lifecycle and resolving dependencies across Clean Architecture layers.
public final class DIContainer: @unchecked Sendable {
    public static let shared = DIContainer(useMockBLE: false)
    public static let preview = DIContainer(useMockBLE: true)

    // Repositories
    public let bleRepository: any WhoopBLEDeviceRepository
    public let biometricRepository: any BiometricRepository
    public let recoveryRepository: any RecoveryRepository
    public let strainRepository: any StrainRepository
    public let sleepRepository: any SleepRepository
    public let napRepository: any NapRepository
    /// The owner's own cuff readings — local-only, not one of the seven synced resources.
    public let bloodPressureRepository: any BloodPressureRepository
    /// The latest ECG Apple Health holds — a read-through with no table of its own.
    public let electrocardiogramRepository: any ElectrocardiogramRepository
    public let userProfileRepository: any UserProfileRepository
    public let workoutRepository: any WorkoutRepository
    public let receptiveInactivityRepository: any ReceptiveInactivityRepository
    public let stepRepository: any StepRepository
    /// The strap's motion, one 30-second window per row. Local-only — it is the signal the sleep
    /// onset detector reads, not one of the seven synced resources.
    public let motionEpochRepository: any MotionEpochRepository

    // Use Cases
    public let streamBiometricsUseCase: StreamBiometricsUseCase
    public let calculateRecoveryUseCase: CalculateRecoveryUseCase

    /// The one writer that scores a day, run from the foreground after the night refresh. Ring pages
    /// read; this is what makes a day current exactly once per night.
    public let refreshRecoveryUseCase: RefreshRecoveryUseCase
    public let calculateStrainUseCase: CalculateStrainUseCase
    /// Keeps the day's Strain current and repairs the days a late drain delivers. Built here rather
    /// than per screen, on `trackStepsUseCase`'s rule — one process-lifetime owner of the loop.
    public let refreshStrainUseCase: RefreshStrainUseCase
    public let analyzeSleepUseCase: AnalyzeSleepUseCase
    /// Classifies the nights a drain delivered, then publishes them — see `RefreshNightsUseCase`.
    public let refreshNightsUseCase: RefreshNightsUseCase
    public let analyzeStressUseCase: AnalyzeStressUseCase
    /// Fits the cuff readings into a personal calibration — reads only, writes nothing. Built here
    /// rather than in the screen so the pairing rule has one owner.
    public let bloodPressureEstimateUseCase: BloodPressureEstimateUseCase
    /// The strap's beat-interval check behind the Heart Screener card — reads `biometric_samples`
    /// and `sleeps`, writes nothing.
    public let analyzeRhythmUseCase: AnalyzeRhythmUseCase
    public let analyzeSleepStressUseCase: AnalyzeSleepStressUseCase
    public let manageBLEConnectionUseCase: ManageBLEConnectionUseCase
    public let syncHistoricalDataUseCase: SyncHistoricalDataUseCase

    /// The one gate every automatic drain goes through — a connect and a foreground are two triggers
    /// for one operation, and this is what keeps them from superseding each other.
    public let drainCoordinator: DrainCoordinator
    public let exportLocalDataUseCase: ExportLocalDataUseCase
    public let saveWorkoutUseCase: SaveWorkoutUseCase
    /// The strap's step counter. **Long-running rather than call-and-return** — see
    /// `TrackStepsUseCase` — so it is started once from `MainContainerView`'s app-level task and not
    /// from any screen's load.
    public let trackStepsUseCase: TrackStepsUseCase
    /// Long-running beside the step counter, on the same multicast stream: the pedometer reads the
    /// batches for steps and this records them for stillness. Started from `MainContainerView`'s
    /// app-level task, not from a screen.
    public let recordMotionUseCase: RecordMotionUseCase
    public let preferencesRepository: any AppPreferencesRepository
    public let healthKitSync: any HealthKitSyncing
    public let whoopExportImport: any WhoopExportImporting
    /// The Zero fasting tracker's history, as a fourth input. Its own slot rather than a second method
    /// on `whoopExportImport` — different file, different format, different idempotence rule, and its
    /// rows are the first ones in this app with no measurement behind them. See `FastingImporting`.
    public let fastingImport: any FastingImporting
    /// The owner's own notes, as a fifth input. Its own slot again, and this one is separated by the
    /// *table* rather than by the file: it is the only import in the app that writes
    /// `receptive_inactivities`, whose rows have no span, no strain and no measurement of any kind.
    /// See `InactivityImporting`.
    public let inactivityImport: any InactivityImporting
    /// Which model the user has said each strap is. Read by the BLE layer to resolve a generation and
    /// written by the device screen.
    public let strapModelRepository: any StrapModelRepository
    /// Which generations this build can actually frame for. Presentation depends on this rather than
    /// on `Data/BLE` so the device screen can say plainly that a 5.0 has no implementation behind it.
    public let protocolCatalog: any WhoopProtocolProviding

    /// The three objects the `STORAGE` pane is built from, held here rather than constructed by the
    /// pane's view model.
    ///
    /// **They are stored rather than local to `init` because the pane is not the only reader.** The
    /// settings store is what the routing decorator asks on every read and what the engine both reads
    /// and writes, the key store is what every request reads its header from, and the status log is the
    /// record behind the one line a screen draws when a read degraded — so a second instance anywhere
    /// would be a second answer to a question the app has already answered. `syncStatus` is an actor and
    /// `syncKeyStore` is one, which is the other half of the reason: an actor built per read would hold
    /// a set that is always empty and a Keychain read that is always the first, and the key's
    /// single-flight guard lives *inside* the actor precisely so two first-reads cannot mint two keys.
    public let syncSettings: any SyncSettingsRepository
    public let syncKeyStore: any SyncKeyStore
    public let syncStatus: any SyncStatus

    /// What the `STORAGE` pane does when the user presses the button.
    ///
    /// **One object for all seven resources, where this container used to hold three use cases.** The
    /// three were near-copies of one walk — read a range, filter, chunk, post, sum — differing only in
    /// which table they walked and which wire mapper they used, and the settings that justified keeping
    /// them apart are gone: there is one destination and one span for the install, so three copies of
    /// them would be three things to keep in step for no reader. `SyncResources.all(...)` names the
    /// differences instead, one descriptor per resource, and `SyncEngine` walks whichever list it is
    /// handed. `SyncEngine`'s own doc comment carries the whole of that argument.
    ///
    /// **Built unconditionally, unlike the routing decorator below, and the asymmetry is the point.**
    /// The decorator is a hop in the read path, so a build with no database behind it should not pay an
    /// `await` for a settings store that can never route a read anywhere. This is not a hop — nothing
    /// calls it unless a user opens `STORAGE` and presses a button — and the pane needs an object to
    /// ask even when there is no database, because *there is no database behind this build* is a
    /// sentence it draws from `missingCloudKey` one property down. A `nil` here would be a second
    /// spelling of that same fact, free to disagree with the first.
    ///
    /// The cloud half is `UnconfiguredCloudSync` when there is no base URL: every method throws
    /// `.unreachable` with the reason, which is the one error a caller may degrade over, so the failure
    /// surfaces as the pane's own sentence rather than as a crash or a silent no-op.
    ///
    /// **Every store is the same `db` object.** `LocalDatabaseManager` conforms to all seven
    /// `*SyncStore` protocols as bare extensions, and handing the one instance to each is what keeps a
    /// read of `sleeps` and a read of `recoveries` behind one SQLite connection. It is also why the
    /// stores are `LocalDatabaseManager` rather than the repositories: a sync moves *records*, the shape
    /// that carries every stored column and round-trips — `RecoveryMetric` has read-time derivations
    /// with no column, so a push built on the entity would invent them.
    public let syncEngine: SyncEngine

    /// The `STORAGE` pane's table sizes, over this phone's own tables — see `SyncResourceSizing`.
    public let measureSyncResourceSizesUseCase: MeasureSyncResourceSizesUseCase
    /// The once-a-day upload. Long-running (`runLoop` sleeps until 18:00 Eastern), so it is started
    /// from `MainContainerView`'s app-level task like the step counter and the motion recorder.
    public let dailySyncUseCase: DailySyncUseCase

    /// The one path that fills this phone's tables from the API. See `RestoreFromCloudUseCase` for why
    /// it exists and why nothing else reads from the network.
    public let restoreFromCloudUseCase: RestoreFromCloudUseCase

    /// The one path that removes days — from the database first, then from this phone.
    ///
    /// Built here rather than in a screen because it has to hold the container's own `cloud` and
    /// `syncSettings`: the refusal it makes when the API is unreachable is a decision about *this
    /// build's* configuration, and a view model that assembled it could assemble one with no server
    /// behind it and quietly turn the refusal into a local-only delete.
    public let purgeDaysUseCase: PurgeDaysUseCase

    /// The `Info.plist` key this build is missing, or `nil` when it has both.
    ///
    /// **It is the one answer to *has this build got a database*, and it is a key rather than a `Bool`
    /// for the pane's sake.** A build can be missing the address, or missing the credential while the
    /// address is already correct, and the `STORAGE` pane's sentence has to name the line the operator
    /// would go and fill in — the failure being a person re-pasting a token into the wrong key because
    /// the screen told them the other one was empty. `UnconfiguredCloudSync` is constructed with this
    /// same value, so the object that fails this build's requests and the sentence that describes them
    /// are one answer rather than two.
    ///
    /// **A `Bool` beside it would be the same fact spelled twice**, which is why there is not one: the
    /// pane's `isCloudConfigured` and the branch that installs the routing decorator are both this
    /// property's nil-ness, and `SyncStorageViewModel` is where that second spelling lives because it is
    /// the pane's own question rather than the container's.
    ///
    /// This is `false`-shaped for a clone that has never set `WHOOPSYAPIBaseURL`, for one that has set
    /// it without also setting `WHOOPSYAPIToken`, for the host test runner, and for every SwiftUI
    /// preview — `preview` is `shared`'s own initialiser with `useMockBLE: true`, so it reads the same
    /// `Info.plist` and finds the same absent keys. **The two keys are one answer**, because the Worker
    /// refuses every `/v1` request without a credential: a hostname on its own is not a database this
    /// build can read, it is a socket that collects a `401`.
    ///
    /// `DIContainer` reads it off `WhoopsyAPIClient`'s two `configured…` accessors, which already treat
    /// a missing key and a whitespace-only one alike.
    public let missingCloudKey: String?

    @MainActor public let locationTracking: any LocationTracking

    /// The lock-screen card's transport, and **a stored `let` rather than a computed property like
    /// `locationTracking` used to be**.
    ///
    /// That difference is load-bearing. A computed property builds a fresh service per read, and both
    /// of these hold state a second instance cannot reach: `LiveActivityController` holds the `Activity`
    /// handle, so a second instance would have no way to update the card the first one started — the
    /// card would be requested once and then stranded on the lock screen, counting up, until the system
    /// expired it. `CoreLocationTrackingService` holds the `CLLocationManager` it called
    /// `startUpdatingLocation` on, so a second instance's `stop()` would stop a manager that never
    /// started while the first kept the GPS awake for the life of the process. The comment that used to
    /// sit here called the computed shape harmless because "a `CLLocationManager` holds no state this app
    /// reads back" — true about *state*, wrong about *lifecycle*, which is the pair that matters for a
    /// resource that has to be released.
    @MainActor public let liveActivityController: any LiveActivityControlling

    /// The offline map, for the route card at the foot of the activity detail page.
    ///
    /// **Injected rather than built here, and this is the one service in this container where that is
    /// true.** Every other capability is constructed in `init` because the package can name its type.
    /// This one it cannot: the implementation is Mapbox, which cannot be a dependency of `Package.swift`
    /// at all — it is an iOS-only binary artifact and this manifest also declares `.macOS(.v14)` for the
    /// host executable and the test runner. So the SDK lives outside the package in `App/Map/`, and
    /// `WhoopsyApp.init` is the only place in the app that can see it. See `OfflineMapServing` for the
    /// whole of that argument.
    ///
    /// **The default is `UnavailableOfflineMaps`, and it is not a stub.** That type draws the same
    /// `MapKit` card this page drew before the feature existed, so the host build, the runner, a preview
    /// and any iOS build whose package failed to resolve all behave exactly as they did — a card that
    /// needs a network, never a blank one.
    ///
    /// Stored as a `let` for `liveActivityController`'s reason rather than `locationTracking`'s former
    /// one: a computed property would build a fresh tile-store client per read, and the instance that
    /// started a download has to be the one that can report on it.
    ///
    /// **Typed as the drawing half**, so the one instance serves both callers: `LiveSessionUseCase`
    /// takes it as `any OfflineMapServing` — the control surface, all `Domain` may see — and
    /// `ActivityDetailViewModel` takes the same object as `any OfflineMapRendering`, which is what can
    /// draw. One object, two views of it, and no second instance that could disagree about which tiles
    /// are on disk.
    ///
    /// **It is injected into the view model, not read out of the environment.** An earlier version put
    /// an `\.offlineMapService` environment value on this type as a second route to the same object;
    /// that was removed, because a page that can be reached with the value absent and the object
    /// present gives one screen two answers about whether the offline card is available.
    @MainActor public let offlineMaps: any OfflineMapRendering

    /// The live session — **the app's only recording path**, and the reason it is held here rather than
    /// by a screen.
    ///
    /// The user's requirement is that backing out of the session screen leaves it recording, so this
    /// has to outlive any view. `MainContainerView` hands the one instance to `HomeDashboardView`, which
    /// is `@MainActor` and lasts as long as the process does.
    @MainActor public let liveSessionUseCase: LiveSessionUseCase

    private let useMockBLE: Bool

    /// - Parameter offlineMaps: the offline map implementation, defaulting to the one that is honest
    ///   for a build with no map SDK behind it. `WhoopsyApp` passes the real one on the branch where
    ///   Mapbox was linked; see `offlineMaps` above for why it cannot be constructed here.
    public init(
        useMockBLE: Bool = true,
        offlineMaps: any OfflineMapRendering = UnavailableOfflineMaps()
    ) {
        self.useMockBLE = useMockBLE
        // **Which bundle is this?** One line, at the only moment a process has exactly one container.
        // A capture can otherwise show a log from a build nobody names, which cost two rounds of
        // diagnosis on 2026-10-26 — see `AppBuildStamp`.
        CaptureLog.shared.append("APP_START \(AppBuildStamp.describe())")
        let db = LocalDatabaseManager.shared
        // Built before the BLE repository, which is handed it: the manager resolves a strap's
        // generation from these choices, so the store has to exist first.
        let strapModels = UserDefaultsStrapModelRepository()
        self.strapModelRepository = strapModels
        // The *which strap* choice beside the *which model* map — one key, one value, and the same
        // reason it is `UserDefaults` rather than a table: a preference about hardware, not a row.
        let strapSelection = UserDefaultsStrapSelectionRepository()
        // Built here rather than at its own assignment below, because the export is handed it: the
        // `Whoopsy` export is the one reader that takes the app's *settings* as well as its tables —
        // `AppPreferences` is `UserDefaults`-backed and is not a row in any table — so the local has
        // to exist before the use case is constructed. Same shape as `strapModels` above.
        let preferences = UserDefaultsAppPreferencesRepository()
        self.preferencesRepository = preferences
        // The sync's one set of settings, read and written by the engine the pane presses and read on
        // every call by the routing decorator below. Stored on the container as well, because the pane
        // and the decorator are two readers of the same two answers — same shape as `strapModels` and
        // `preferences` above.
        let syncSettings = UserDefaultsSyncSettingsRepository()
        self.syncSettings = syncSettings
        // Built here and not by the pane, for `liveActivityController`'s reason one screen over: this
        // actor's whole job is to make read-or-mint single-flight, and a second instance would be a
        // second read of a Keychain entry that may not exist yet.
        let syncKeyStore = KeychainSyncKeyStore()
        self.syncKeyStore = syncKeyStore
        self.syncStatus = SyncStatusLog()
        // Read once each and stored: the pane that reports this and the wiring immediately below that
        // acts on it must not be able to disagree about whether this build has a database behind it.
        //
        // **Both halves are read here because either one alone is not a configured build.** A base URL
        // with no token is an install that opens a socket on every read to collect a `401` — the Worker
        // refuses every `/v1` request until its own `SYNC_API_TOKEN` is set and matched — so the pair is
        // read as one decision and `nil` on either side means the same thing. See `missingCloudKey`,
        // which is where the decision is published.
        let apiBaseURL = WhoopsyAPIClient.configuredBaseURL()
        let apiToken = WhoopsyAPIClient.configuredToken()
        self.protocolCatalog = WhoopProtocolCatalog()
        self.bleRepository = WhoopBLEDeviceRepositoryImpl(
            useMock: useMockBLE,
            strapModelRepository: strapModels,
            strapSelectionRepository: strapSelection)
        self.biometricRepository = GRDBBiometricRepository(db: db)
        // **The routing decorator, or the plain repository — and the branch is the feature rather than
        // a convenience.** `CloudRecoveryRepository` answers a day from SQLite first and, only when the
        // phone has none *and* the destination is the API, asks the database once — which is the whole
        // of "local to DB is seamless": no screen learns a second read path, because the port's four
        // methods are the same four either way.
        //
        // The `else` is not a degraded mode. A build with no `WHOOPSYAPIBaseURL` — or with one and no
        // `WHOOPSYAPIToken`, which is the same build — has no database to route to, so a decorator
        // there would be a hop that can only add a failure: every call would consult a destination that
        // can never send it anywhere, and take an `await` to do it. That is the host runner, every
        // SwiftUI preview (`preview` is this initialiser with `useMockBLE: true`), and every fresh
        // clone, so the unconfigured branch is the one most builds take and it is byte-identical to the
        // app before this feature existed.
        //
        // Built **before** `whoopExportImport` below, and that ordering is load-bearing: the importer
        // holds whatever it is handed for the life of the process, so a plain repository here would
        // leave the one writer that can reach a historical day writing around the decorator — a day
        // imported under `.cloud` would sit on the phone and never be pushed, with nothing saying so.
        // It is the same class of bug as the fasts/export day skip, one table over.
        //
        // **The cloud is a local rather than an inline expression, because it has two readers.** It was
        // written into the decorator's argument when the decorator was the only thing that needed one;
        // `syncEngine` below is the second, and `HTTPCloudSync` is a value type over a value-type
        // client, so handing the same value to both costs nothing and — the point — leaves one instance
        // of the key store and one base URL behind every request the app makes. The restore gets its
        // own value **on purpose**, and the difference is the one parameter below: the key store is
        // still the same object, so the 32 bytes are minted once and read by both.
        // **The once-a-day gate, injected at the one seam every decorator shares.** Outside
        // 18:00–midnight Eastern a decorated read answers from this phone and never opens a socket;
        // the client repeats the guard as a safety net for the engine's own run.
        let cloudWindow: @Sendable () -> Bool = { SyncSchedule.isOpen() }
        // **Reads never reach the API, and this is the whole of the guarantee.** The seven decorators
        // below still carry their local-first fallback — it is the shape `CloudSync`'s reads were built
        // for — but they are constructed closed, so a screen can no longer be delayed or blanked by a
        // request. Rows the phone does not hold are the restore's job
        // (`RestoreFromCloudUseCase`), which is the one path that fills these tables from the database.
        // Measured 2026-10-27: a Home load was still 32–39 s with the window shut, so the network was
        // never doing this app's reading for it.
        //
        // **The client and the engine keep the real window, because the daily upload is a network write
        // and the 18:00 gate is its.** The restore's client below is the one deliberate exemption.
        let readWindow: @Sendable () -> Bool = { false }
        let cloud: any CloudSync
        let restoreCloud: any CloudSync
        if let apiBaseURL, let apiToken {
            let http = HTTPCloudSync(
                client: WhoopsyAPIClient(
                    baseURL: apiBaseURL, token: apiToken, keyStore: syncKeyStore,
                    isCallWindowOpen: cloudWindow))
            cloud = http
            // **RESTORE's client is a second construction and the window is the whole difference.**
            // Every other call is a schedule, so it is refused between midnight and 6 PM Eastern; a
            // restore is a person pressing a button on a phone that is missing days, and the moment
            // that is most true is the first launch after an uninstall — which can be any hour. So the
            // explicit pull is handed a client whose window is held open, while the launch-time repair
            // (`restoreIfNeeded`) checks `cloudWindow` itself and stays inside the schedule. The two
            // clients share the key store, the base URL and the token, so what is duplicated is one
            // value type over a stateless session, not a connection or a credential.
            restoreCloud = HTTPCloudSync(
                client: WhoopsyAPIClient(
                    baseURL: apiBaseURL, token: apiToken, keyStore: syncKeyStore,
                    isCallWindowOpen: { true }))
            self.recoveryRepository = CloudRecoveryRepository(
                local: GRDBRecoveryRepository(db: db),
                cloud: http,
                settingsStore: syncSettings,
                status: syncStatus,
                isCallWindowOpen: readWindow)
            self.missingCloudKey = nil
        } else {
            // **The key named is the half that is actually absent**, and it is named once: the object
            // below carries it as its own refusal message and the container publishes the same value
            // for the pane's sentence, so a reader is pointed at the line to fill in rather than at the
            // one that is already correct. `WHOOPSYAPIBaseURL` and `WHOOPSYAPIToken` are the two keys
            // this can be — see `Info.plist`, where both are documented as one decision.
            let absent = apiBaseURL == nil
                ? WhoopsyAPIClient.baseURLInfoKey : WhoopsyAPIClient.tokenInfoKey
            cloud = UnconfiguredCloudSync(missingKey: absent)
            restoreCloud = cloud
            self.recoveryRepository = GRDBRecoveryRepository(db: db)
            self.missingCloudKey = absent
        }
        // One engine, seven descriptors, and every store the same database object. The `db` is handed
        // over rather than a repository because the sync moves *records*: `RecoveryRecord` is the only
        // shape carrying all nine stored fields, while `RecoveryMetric` has three read-time derivations
        // with no column, so a push built on the entity would invent them. `LocalDatabaseManager`
        // conforms to all seven `*SyncStore` protocols as bare extensions — see `SyncResources.all`.
        self.syncEngine = SyncEngine(
            resources: SyncResources.all(
                cloud: cloud,
                profileStore: db,
                inactivityStore: db,
                recoveryStore: db,
                sleepStore: db,
                stepCountStore: db,
                strainStore: db,
                workoutStore: db),
            settingsStore: syncSettings,
            isCallWindowOpen: cloudWindow)
        self.measureSyncResourceSizesUseCase = MeasureSyncResourceSizesUseCase(store: db)
        self.dailySyncUseCase = DailySyncUseCase(
            engine: syncEngine,
            settingsStore: syncSettings)
        // The same seven stores the engine uploads through, in the other direction. `db` is handed over
        // rather than the repositories because a restore moves *records*: the port returns `*SyncRow`s
        // and the stores take them, so a restored row and an uploaded row are one shape.
        self.restoreFromCloudUseCase = RestoreFromCloudUseCase(
            cloud: restoreCloud,
            settingsStore: syncSettings,
            profileStore: db,
            inactivityStore: db,
            recoveryStore: db,
            sleepStore: db,
            stepCountStore: db,
            strainStore: db,
            workoutStore: db,
            isCallWindowOpen: cloudWindow)
        // **The purge takes `restoreCloud`, not `cloud`, and that is the same exemption RESTORE gets.**
        // Every scheduled call is refused between midnight and 6 PM Eastern; a purge is a person
        // pressing delete on days they have decided are wrong, and the hour is theirs. Handing it the
        // scheduled client would make the button refuse for eighteen hours of the day — and because
        // the purge deletes *nothing* locally when the database call fails, the button would simply do
        // nothing at the wrong time of day, which is the worst shape this feature could have.
        // The other six resources get the same local-first treatment as recovery: a decorator on the
        // configured branch, the bare GRDB repository otherwise. Strains and workouts add the read-back
        // half — the only three resources (recoveries included) whose `CloudSync` port has a read — and
        // the other four are write-through only, because the port has no read method for them. Naps are
        // not one of the seven synced resources, so `napRepository` stays bare.
        let configured = self.missingCloudKey == nil
        self.strainRepository = configured
            ? CloudStrainRepository(
                local: GRDBStrainRepository(db: db), cloud: cloud, settingsStore: syncSettings,
                status: syncStatus, isCallWindowOpen: readWindow)
            : GRDBStrainRepository(db: db)
        self.sleepRepository = configured
            ? CloudSleepRepository(
                local: GRDBSleepRepository(db: db), cloud: cloud, settingsStore: syncSettings,
                status: syncStatus, isCallWindowOpen: readWindow)
            : GRDBSleepRepository(db: db)
        self.napRepository = GRDBNapRepository(db: db)
        // **Local-only, and deliberately not a synced resource.** The Worker carries no
        // blood-pressure table, and the estimate is this app's own fit to the owner's cuff readings
        // rather than the strap maker's server figure — so there is no decorator here, on the same
        // rule as `napRepository`.
        self.bloodPressureRepository = GRDBBloodPressureRepository(db: db)
        self.userProfileRepository = configured
            ? CloudUserProfileRepository(
                local: GRDBUserProfileRepository(db: db), cloud: cloud, settingsStore: syncSettings,
                isCallWindowOpen: readWindow)
            : GRDBUserProfileRepository(db: db)
        self.workoutRepository = configured
            ? CloudWorkoutRepository(
                local: GRDBWorkoutRepository(db: db), cloud: cloud, settingsStore: syncSettings,
                isCallWindowOpen: readWindow)
            : GRDBWorkoutRepository(db: db)
        self.receptiveInactivityRepository = configured
            ? CloudReceptiveInactivityRepository(
                local: GRDBReceptiveInactivityRepository(db: db), cloud: cloud,
                settingsStore: syncSettings, isCallWindowOpen: readWindow)
            : GRDBReceptiveInactivityRepository(db: db)
        self.stepRepository = configured
            ? CloudStepRepository(
                local: GRDBStepRepository(db: db), cloud: cloud, settingsStore: syncSettings,
                status: syncStatus, isCallWindowOpen: readWindow)
            : GRDBStepRepository(db: db)
        self.motionEpochRepository = GRDBMotionEpochRepository(db: db)
        self.streamBiometricsUseCase = StreamBiometricsUseCase(
            bleRepository: bleRepository,
            biometricRepository: biometricRepository
        )

        self.calculateRecoveryUseCase = CalculateRecoveryUseCase(
            biometricRepository: biometricRepository,
            recoveryRepository: recoveryRepository,
            sleepRepository: sleepRepository,
            userProfileRepository: userProfileRepository
        )

        self.calculateStrainUseCase = CalculateStrainUseCase(
            biometricRepository: biometricRepository,
            strainRepository: strainRepository,
            userProfileRepository: userProfileRepository,
            motionEpochRepository: motionEpochRepository
        )

        self.refreshStrainUseCase = RefreshStrainUseCase(
            calculate: calculateStrainUseCase,
            strainRepository: strainRepository,
            biometricRepository: biometricRepository,
            motionEpochRepository: motionEpochRepository
        )

        // The recovery writer, built from the same use case the pages used to hold themselves. It runs
        // after `refreshNightsUseCase` on every foreground, because its input is the night.
        self.refreshRecoveryUseCase = RefreshRecoveryUseCase(
            calculate: self.calculateRecoveryUseCase,
            repository: self.recoveryRepository,
            sleepRepository: self.sleepRepository)

        // Built here rather than beside the other use cases because it takes the recovery writer: a
        // purge changes the window today's score was computed against, so it forces one re-score after
        // it lands — see `PurgeDaysUseCase.run`. The client is `restoreCloud`, for the reason RESTORE
        // gets it: a purge is a person pressing a button, and the hour is theirs.
        self.purgeDaysUseCase = PurgeDaysUseCase(
            cloud: restoreCloud,
            store: db,
            settingsStore: syncSettings,
            rescorer: self.refreshRecoveryUseCase)

        self.analyzeSleepUseCase = AnalyzeSleepUseCase(
            biometricRepository: biometricRepository,
            sleepRepository: sleepRepository,
            // The night's Sleep Need is a function of the previous day's Strain — see `SleepNeedMath`.
            strainRepository: strainRepository,
            userProfileRepository: userProfileRepository,
            // Sleep onset is a motion question — see `MotionEpoch` and `AnalyzeSleepUseCase`.
            motionRepository: motionEpochRepository
        )

        // Derived on read, like the other no-schema metrics: nothing here writes, so pointing it at
        // any day is safe — which is what distinguishes it from the calculate use cases.
        self.refreshNightsUseCase = RefreshNightsUseCase(
            analyze: analyzeSleepUseCase,
            repository: sleepRepository
        )

        // **The motion repository is not optional in production, however optional the type is.**
        // `StressWindowEvaluator.features` falls back to `motionEpochs` only when no sample carries
        // an accelerometer, and that is exactly the live path: `0x2A37` and packet 40 have a heart
        // rate and R-R and no motion lane. Without this argument a live-only day is refused
        // `notResting` on every window no matter how still the wrist was — measured 2026-11-21, with
        // 6 still epochs at 1.019 G in the bucket and every one of 16 buckets refused. The
        // fallback's default exists so fixtures can omit it; a build that omits it in production
        // cannot score the stress monitor from live data at all.
        self.analyzeStressUseCase = AnalyzeStressUseCase(
            biometricRepository: biometricRepository,
            motionRepository: motionEpochRepository
        )

        // The cuff-calibrated estimate's one reader. It fits the owner's measured readings against
        // that morning's `recoveries` row and writes nothing — see `BloodPressureMath` for the model
        // and `BloodPressureEstimateUseCase` for the morning-pairing rule.
        self.bloodPressureEstimateUseCase = BloodPressureEstimateUseCase(
            readingRepository: bloodPressureRepository,
            recoveryRepository: recoveryRepository
        )

        // The Heart Screener's fallback. It reads the newest stored night and, with none, the last
        // twenty-four hours — and writes nothing.
        self.analyzeRhythmUseCase = AnalyzeRhythmUseCase(
            biometricRepository: biometricRepository,
            sleepRepository: sleepRepository
        )

        // The same no-schema bargain one line up, pointed at the window that model throws away. It
        // reads `biometric_samples` and writes nothing, so like `analyzeStressUseCase` it is safe on
        // any night — including every imported one, where it returns `nil` because the export carries
        // no R-R series at all. `SleepRepository` is deliberately absent: the page's night set is
        // handed in, so this use case cannot select a different history from the cards above it.
        self.analyzeSleepStressUseCase = AnalyzeSleepStressUseCase(
            biometricRepository: biometricRepository
        )

        self.manageBLEConnectionUseCase = ManageBLEConnectionUseCase(
            bleRepository: bleRepository
        )

        self.syncHistoricalDataUseCase = SyncHistoricalDataUseCase(
            bleRepository: bleRepository,
            biometricRepository: biometricRepository
        )
        self.drainCoordinator = DrainCoordinator(
            sync: self.syncHistoricalDataUseCase,
            strain: self.refreshStrainUseCase,
            nights: self.refreshNightsUseCase
        )

        // **The database, not the repositories.** It reads through `LocalDatabaseSnapshotting`, which
        // walks `sqlite_master`, so the export cannot drift from the schema the way a hand-written
        // per-table read would — a migration that adds a table is exported with no edit here. The
        // biometric repository is still handed in for the CSV alone, which is a rendering of one table
        // the JSON already carries in full. See `ExportLocalDataUseCase`.
        self.exportLocalDataUseCase = ExportLocalDataUseCase(
            biometricRepository: biometricRepository,
            snapshotter: db,
            preferencesRepository: preferences
        )
        // Was `LocalWorkoutRepository()`, an in-memory array — a recorded workout did not survive the
        // launch that recorded it. Same store as everything else now, so the ACTIVITIES card can list
        // a day's sessions back.
        self.saveWorkoutUseCase = SaveWorkoutUseCase(repository: workoutRepository)
        self.trackStepsUseCase = TrackStepsUseCase(
            bleRepository: bleRepository,
            stepRepository: stepRepository,
            stateStore: UserDefaultsStepCounterStateStore()
        )
        self.recordMotionUseCase = RecordMotionUseCase(
            bleRepository: bleRepository,
            motionRepository: motionEpochRepository
        )
        // The same repositories the strap path writes through, so an import and a strap run land in
        // one table under one day key rather than two stores that can disagree.
        // One health store object for both readers. The ECG card and the import are two questions to
        // the same store, and a second `HKHealthStore` would be a second authorization handle for no
        // benefit — the preview arm is shared for the same reason.
        let healthStoreClient = useMockBLE
            ? HealthStoreClientFactory.makePreview() : HealthStoreClientFactory.make()
        self.electrocardiogramRepository = HealthKitElectrocardiogramRepository(
            store: healthStoreClient)
        self.healthKitSync = HealthKitBridge(
            store: healthStoreClient,
            recoveryRepository: recoveryRepository,
            sleepRepository: sleepRepository,
            userProfileRepository: userProfileRepository)
        // The one place the two halves of the live session meet. It reads the same
        // `StreamBiometricsUseCase` `HomeViewModel` does — the BLE streams are multicast, so a second
        // consumer is an addition and not a theft, and the first one is never orphaned.
        self.liveActivityController = LiveActivityController()
        // Whatever the app target could build. Assigned here rather than at the property declaration
        // because `liveSessionUseCase` below takes it, and a session that started a download has to
        // hold the same instance the detail page later reads the region's state from.
        self.offlineMaps = offlineMaps
        // Built here rather than per read, so the instance that starts the GPS is the one that stops
        // it — see the note on `locationTracking` above.
        self.locationTracking = useMockBLE
            ? PreviewLocationTrackingService() : CoreLocationTrackingService()
        self.liveSessionUseCase = LiveSessionUseCase(
            controller: liveActivityController,
            locationTracking: locationTracking,
            streamBiometricsUseCase: streamBiometricsUseCase,
            saveWorkoutUseCase: saveWorkoutUseCase,
            userProfileRepository: userProfileRepository,
            // The session's own step reader. `TrackStepsUseCase` above is registered on the same
            // multicast `motionStream`, and both must hold it — see `LiveSessionUseCase`.
            bleRepository: bleRepository,
            // Where a running fast is kept across a relaunch. **Required rather than defaulted**, so a
            // production path cannot quietly ship without one and lose the user's fast at the next
            // launch — the failure would be a fast that silently vanished, which is worse than a
            // compile error. `UserDefaults` for the reason `UserDefaultsStrapModelRepository` records:
            // a shipped migration is frozen and a failing one `fatalError`s at launch, and one start
            // instant is not worth a schema version.
            activeFastRepository: UserDefaultsActiveFastRepository(),
            // The offline map switch on the session screen. **Required rather than defaulted**, so a
            // path that builds a session without one cannot quietly ship a switch that does nothing —
            // the same argument `activeFastRepository` above records. Passed as the control half: the
            // use case has no use for `map(route:unit:regionID:)`, which returns a `SwiftUI` view.
            offlineMaps: offlineMaps
        )
        self.whoopExportImport = WhoopExportImporter(
            recoveryRepository: recoveryRepository,
            sleepRepository: sleepRepository,
            strainRepository: strainRepository,
            napRepository: napRepository,
            workoutRepository: workoutRepository,
            userProfileRepository: userProfileRepository)
        self.fastingImport = ZeroFastingImporter(workoutRepository: workoutRepository)
        self.inactivityImport = InactivityImporter(receptiveRepository: receptiveInactivityRepository)
    }
}