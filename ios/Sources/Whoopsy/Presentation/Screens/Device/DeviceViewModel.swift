import Foundation
import SwiftUI

/// The device page's state: which strap is connected, what the user says it is, and when it last
/// delivered anything.
///
/// **One view model for one page.** This used to be two — `DeviceViewModel` for More → Device, and a
/// `DeviceDetailViewModel` for the page Home's badge pushed — and the two screens disagreed about the
/// same strap: the Settings copy printed `device?.batteryPercentage ?? 0`, so it showed a fabricated
/// `0%` with no strap attached and a fabricated `100%` the moment one was discovered, while the badge's
/// page gated correctly. The user's instruction was to merge them, and the merge is what makes the
/// gated reading the only one there is.
@MainActor @Observable public final class DeviceViewModel {
    /// The connected strap, as the BLE layer currently describes it.
    public private(set) var device: WhoopDevice?

    /// Whether the discovery radio is running. The Device page's list is a session, so this stays
    /// true until the page goes away or a strap is chosen — it is not a one-shot spinner.
    public var isScanning = false
    public private(set) var status = ""
    public var preferences = AppPreferences()

    /// The straps this discovery session has heard, chosen first, then strongest signal.
    ///
    /// **Not the connected strap and not a substitute for `device`.** A row here may be an
    /// advertisement only; `device` is the link this app actually holds. The two are drawn together
    /// on the Device page so a reader can see which row is the link.
    public private(set) var discoveredStraps: [WhoopDevice] = []

    /// The user's choice of strap, or `nil` when they never made one.
    ///
    /// Kept beside `discoveredStraps` so the page can draw the chosen strap when it is **not** in
    /// range: the remembered name is all that is left of a strap that is switched off or elsewhere.
    public private(set) var selectedStrap: StrapSelection?

    /// The instant the strap last delivered something to this app, or `nil` when it never has.
    ///
    /// **The producer is the newest stored sample, and it is deliberately not
    /// `WhoopDevice.lastSyncTime`.** That field exists on the entity and no code path ever writes it —
    /// `WhoopBLEManager.resolvedDevice` propagates it from a device that was itself built with `nil` —
    /// so a figure read from it would be the entity's default dressed as a reading, which is the
    /// fabrication class this repo has shipped before. `biometric_samples.timestamp` is a real column
    /// written by the BLE path, and the newest of them is the last moment the strap was actually heard
    /// from.
    ///
    /// It reads `nil` in every database on this machine: `biometric_samples` holds 0 rows here, because
    /// no strap has ever been connected. That is an honest dash rather than a bug — see
    /// `DeviceSettingsView.lastSyncText`.
    public private(set) var lastSync: Date?

    /// The most recent live heart rate this app received, and the instant it arrived.
    ///
    /// **Both fields or neither**: a rate with no arrival instant cannot be aged, and
    /// `DeviceSettingsView.liveHeartRateText` refuses to draw one. The pair is written by the live
    /// telemetry subscription in `load()` — the standard `0x2A37` notification on a 4.0 and packet 40
    /// on a 5.0/MG — and never by a drained record, which is history rather than a pulse.
    public private(set) var liveHeartRate: Int?
    public private(set) var liveHeartRateAt: Date?

    private let manage: ManageBLEConnectionUseCase
    private let sync: SyncHistoricalDataUseCase
    /// The drain's other half — see `syncNow()`. Handed in rather than reached for, on the rule that a
    /// view model is constructed in `MainContainerView` and nowhere else.
    private let refreshStrain: RefreshStrainUseCase
    private let preferencesRepository: any AppPreferencesRepository
    private let protocols: any WhoopProtocolProviding
    private let biometrics: any BiometricRepository
    private var task: Task<Void, Never>?
    private var telemetryTask: Task<Void, Never>?
    private var discoveryTask: Task<Void, Never>?

    public init(
        manage: ManageBLEConnectionUseCase,
        sync: SyncHistoricalDataUseCase,
        refreshStrain: RefreshStrainUseCase,
        preferencesRepository: any AppPreferencesRepository,
        protocols: any WhoopProtocolProviding,
        biometrics: any BiometricRepository
    ) {
        self.manage = manage
        self.sync = sync
        self.refreshStrain = refreshStrain
        self.preferencesRepository = preferencesRepository
        self.protocols = protocols
        self.biometrics = biometrics
    }

    /// Whether a strap is attached well enough to be told about.
    ///
    /// `device.id` is empty while the manager is scanning or idle — `startScanning` yields a device
    /// with no id at all — so an id is the honest test for "there is a strap here", not `device != nil`.
    public var hasDevice: Bool {
        guard let device else { return false }
        return !device.id.isEmpty
    }

    /// The generation this page speaks to **the strap's**, not a stored choice.
    ///
    /// **The model picker is gone, and this replaces it.** It existed because nothing in the app could
    /// tell a 5.0 from a 5.0 MG except its owner; the strap's own Device Information Service answers
    /// `0x2A24` and does separate them, so `WhoopBLEManager` now resolves the generation from that
    /// string, the service list and — only when neither has spoken — the advertised name. What the
    /// page draws is the answer that resolution produced.
    private var connectedModel: WhoopHardwareGeneration {
        device?.hardwareGeneration ?? .whoop4
    }

    /// Whether this build can frame commands for the connected strap's generation.
    public var supportsSync: Bool {
        protocols.supportsProprietarySync(connectedModel)
    }

    /// What the sync caption calls the envelope, e.g. `4.0`. Falls back to the model's own name when
    /// the catalog frames nothing, which only happens on the branch that prints no caption.
    public var protocolEnvelopeName: String {
        protocols.protocolEnvelopeName(connectedModel) ?? connectedModel.displayName
    }

    /// The honest caveat under that caption — **and it differs per generation, because the two have
    /// different open questions rather than the same one twice.**
    ///
    /// The 4.0's is unvalidatedness alone: the envelope matches two independent references and its
    /// checksums are pinned by published vectors, but no frame it builds has been seen by a strap. The
    /// 5.0's has a second, more specific blocker — §7 Q6, the command characteristic's authenticated
    /// SMP bond, which nothing in this project establishes is completable from a third-party iOS app.
    /// One generic sentence for both would hide the reason a 5.0 sync is the more likely of the two to
    /// do nothing, which is the one thing this caption exists to say.
    ///
    /// It is drawn on the ADVANCED tab rather than behind an ⓘ button: the reference screenshot has one
    /// in its top bar, and a second route to the same words would be a control whose only purpose is to
    /// reveal something already on the page.
    public var protocolCaveat: String {
        switch connectedModel {
        case .whoop4:
            return "That envelope has not been validated against real hardware yet, so a strap may still ignore what this app sends."
        case .whoop5, .whoop5MG:
            return "Two things are unproven here. The envelope has never been validated against real hardware, and this model's command characteristic needs an authenticated bond that no third-party app in this project has established — so a 5.0 is the strap most likely to ignore what this app sends."
        case .standardBleHR, .simulator:
            return ""
        }
    }

    /// Whether the strap is attached right now, as opposed to merely discovered.
    public var isConnected: Bool {
        device?.connectionState == .connected
    }

    public func load() async {
        device = await manage.getCurrentDevice()
        selectedStrap = await manage.selectedStrap()
        preferences = await preferencesRepository.load()
        // **Ask the strap what it has stored, on every open of this page.** The advertisement a phone
        // shows may be CoreBluetooth's cached name, so it cannot settle whether a rename took; this
        // read is the strap's own answer, and its raw reply lands in `Documents/capture.txt`.
        if isConnected { await manage.requestAdvertisingName() }
        await refreshLastSync()

        // **The discovery list starts before the idempotence guards below, and that placement is
        // deliberate.** Those guards are about *subscriptions*: a second `load()` must not open a
        // second `for await` on a multicast stream. A page that was popped and pushed again still
        // needs a fresh scan, though, so starting the radio cannot sit behind a guard that returns on
        // the second call.
        if discoveryTask == nil {
            discoveryTask = Task { [weak self, manage] in
                for await straps in manage.discoveredStrapsStream {
                    guard !Task.isCancelled else { return }
                    self?.discoveredStraps = straps
                }
            }
        }
        await startDiscovery()

        // **Idempotent, and that guard is a fix rather than tidying.** `.task` fires once per push and
        // this view model is built once in `MainContainerView`, so a second `load()` on the same
        // instance would abandon the first `for await` **without cancelling it** — leaving a
        // continuation registered in `deviceStream`'s multicast dictionary for the life of the process.
        // That is the silent failure `WhoopBLEManager`'s registry exists to prevent: a consumer that
        // stops receiving looks exactly like a strap that went quiet.
        //
        // A second subscriber beside `HomeViewModel.observeDevice()` is safe by construction — the
        // stream is multicast precisely so it is — but a second subscriber *on one instance* is not a
        // subscriber at all.
        guard task == nil else { return }
        task = Task { [weak self, manage] in
            for await item in manage.deviceStream {
                guard !Task.isCancelled else { return }
                self?.device = item
                // **A first-run link records its own choice in the BLE layer**, and this page may
                // have been open before that happened (`selectedStrap` was read at `load()`). The
                // connected device is the signal to re-read it, so the row switches from
                // *available* to *chosen* without the user having to reopen the page.
                if !item.id.isEmpty, self?.selectedStrap == nil {
                    self?.selectedStrap = await manage.selectedStrap()
                }
            }
        }

        // The pulse subscription, guarded the same way and for the same reason. A second `for await`
        // on one instance would orphan the first continuation in the multicast registry, and the
        // symptom — a figure that stops updating — is indistinguishable from a strap that went quiet.
        guard telemetryTask == nil else { return }
        telemetryTask = Task { [weak self, manage] in
            for await sample in manage.liveTelemetryStream {
                guard !Task.isCancelled else { return }
                self?.liveHeartRate = sample.heartRate
                self?.liveHeartRateAt = sample.timestamp
            }
        }
    }

    /// Runs a drain and says what happened, in three states rather than one.
    ///
    /// **This used to print "History sync complete." before anything had completed** — the use case
    /// sent a request and returned, so the sentence described an intention. The drain now runs to its
    /// conclusion before this line executes, which is why the string can be earned rather than
    /// asserted, and why it is worth three of them: a strap that reported it was done, a strap that
    /// caught up to the present, and a drain that stopped for any other reason are three different
    /// facts and only the first two support the word "complete".
    ///
    /// The pending string matters because a 5.0's idle window is 60 s. Without it the button appears
    /// to do nothing for a minute — and the button takes no other busy state, so this is the only
    /// signal there is.
    public func syncNow() async {
        status = "Syncing history…"
        do {
            let outcome = try await sync.execute()
            let records = "\(outcome.recordCount) record(s) in \(outcome.batchCount) batch(es)"
            status = outcome.ending == .caughtUpToLiveEdge
                ? "History sync complete — caught up to now, \(records)."
                : "History sync complete — \(records)."
            // The drain is the app's one producer of stored samples on a strap that has been off the
            // wrist for a while, so this is the read most likely to move the header's LAST SYNC row.
            await refreshLastSync()
            // **The records are on disk; the days they cover are not scored until this runs.** A
            // backlog drain can deliver a fortnight, and the foreground loop would reach each past day
            // only on a later tick — with no screen ever opening one, the strain would stay absent.
            await refreshStrain.refresh(from: outcome.oldestRecord, to: outcome.newestRecord)
        } catch {
            status = error.localizedDescription
            // A drain that stopped early still wrote what it read — see `WhoopSyncError.recordRange`.
            if let range = (error as? WhoopSyncError)?.recordRange {
                await refreshStrain.refresh(from: range.oldest, to: range.newest)
            }
        }
    }

    /// Restarts the strap's firmware and reports what happened, on `syncNow()`'s shape.
    ///
    /// **The link drops when the strap restarts**, and the standing connect re-establishes it — so the
    /// message says that rather than reporting a failure when the disconnect arrives.
    public func rebootStrap() async {
        status = "Restarting the strap… the link will drop and come back."
        do {
            try await manage.rebootStrap()
        } catch {
            status = error.localizedDescription
        }
    }

    /// Whether the connected strap can take the persistent-recording command: a live link to a 5.0/MG.
    ///
    /// **Not `supportsSync`**, which answers a different question — whether this *build* frames the
    /// selected model at all. `0x9A` is published for the 5.0/MG alone; the 4.0's table lists the byte
    /// but nothing here has captured a body for it, so the command is refused there whatever the build
    /// can frame.
    public var supportsPersistentRecording: Bool {
        isConnected && (connectedModel == .whoop5 || connectedModel == .whoop5MG)
    }

    /// Asks the strap to persist its motion recording, or to stop.
    ///
    /// **The sentence says *requested*, because the strap's ACK does not confirm the setting** — only a
    /// later drain can. The two actions are explicit rather than a switch: the app cannot read the
    /// flag, so a toggle would draw a state it does not know.
    ///
    /// See `docs/TODO.md` §7.2 for the experiment and `WhoopCommandFrames.persistentR21` for the
    /// opcode's battery warning.
    public func setPersistentRecording(_ enabled: Bool) async {
        status = enabled ? "Requesting persistent recording…" : "Reverting persistent recording…"
        do {
            try await manage.setPersistentRecording(enabled)
            status = enabled
                ? "Persistent recording ON requested. The strap does not confirm the setting — sync history to check."
                : "Persistent recording OFF requested. If the optical engine stays on, reboot the strap."
        } catch {
            status = error.localizedDescription
        }
    }

    /// Starts a **fresh discovery session**: clears the list, rescans, and leaves the radio on.
    ///
    /// This is the Device page's own scan, not `startScanning()`. That one adopts a strap as soon as
    /// it hears it and stops — which is the right automatic behavior at launch, and the wrong one
    /// for a page whose job is to show the alternatives. A session means *what has been heard since
    /// this scan began*, so tapping the control twice does not accumulate straps from an hour ago.
    public func scan() async {
        await manage.stopDiscovery()
        await startDiscovery()
    }

    private func startDiscovery() async {
        isScanning = true
        status = "Scanning for nearby straps…"
        await manage.startDiscovery()
    }

    /// Stops the radio when the page goes away. The list stays as it was until the next session.
    public func stopDiscovery() async {
        await manage.stopDiscovery()
        isScanning = false
    }

    /// Chooses a discovered strap and links to it.
    ///
    /// The BLE layer answers `false` when the row's strap is no longer in the discovery set — a
    /// strap that walked away between the scan and the tap. Nothing is remembered in that case, and
    /// the page says so rather than reporting a connection nothing heard.
    public func select(_ strap: WhoopDevice) async {
        let linked = await manage.selectStrap(strap.id)
        guard linked else {
            status = "\(strap.name) is no longer in range. Scan again."
            return
        }
        selectedStrap = await manage.selectedStrap()
        isScanning = false
        await manage.stopDiscovery()
        status = "Connecting to \(strap.name)…"
    }

    /// Which mark a discovered row carries.
    ///
    /// A pure rule rather than three `if`s in the view: the runner has no renderer, and the
    /// connected marker outranking the selected one is the part that can be wrong (one strap is both
    /// at once, and it has to say *connected* rather than merely *chosen*).
    public enum StrapRowState: Equatable, Sendable {
        case connected
        case selected
        case available
    }

    public nonisolated static func rowState(
        strapId: String, selectedId: String?, connectedId: String?
    ) -> StrapRowState {
        if strapId == connectedId { return .connected }
        if strapId == selectedId { return .selected }
        return .available
    }

    /// The remembered strap when it is **not** among the discovered ones and not the link this app
    /// holds, for the absent row.
    ///
    /// `nil` when the chosen strap is in range (it is drawn in the list) or when nothing has ever
    /// been chosen. Keeping the absent strap as a value rather than a `Bool` is what lets the row
    /// print the name the user will recognise.
    public var absentSelection: StrapSelection? {
        Self.absentSelection(
            selected: selectedStrap,
            discoveredIds: Set(discoveredStraps.map(\.id)),
            currentDevice: device)
    }

    /// The absent-row rule, pure so the two-sided case is testable.
    ///
    /// **A connected peripheral stops advertising**, so a discovery session started by reopening the
    /// Device page never hears the strap its own hero calls CONNECTED. Without the current-device
    /// check the page drew *Not in range* — and the *“The app keeps scanning”* footer — for the link
    /// it was describing. The check is for a **held or forming** link (`connecting`, `connected`,
    /// `syncing`, `error`); a `.disconnected` or `.scanning` current device still answers the row,
    /// because that is exactly the out-of-range state the row exists for.
    public nonisolated static func absentSelection(
        selected: StrapSelection?,
        discoveredIds: Set<String>,
        currentDevice: WhoopDevice?
    ) -> StrapSelection? {
        guard let selected else { return nil }
        if discoveredIds.contains(selected.id) { return nil }
        if let currentDevice, currentDevice.id == selected.id,
           currentDevice.connectionState != .disconnected,
           currentDevice.connectionState != .scanning {
            return nil
        }
        return selected
    }

    /// Drops the link to the strap, and nothing else.
    ///
    /// **It is a disconnect and not a forget**, which is why the page's caption states the limit rather
    /// than repeating the reference's *"This will remove the Bluetooth connection."* — that sentence is
    /// true of the link and would read as true of the pairing. `disconnect()` reaches
    /// `WhoopBLEManager.cancelPeripheralConnection`, which ends the link and leaves both stored
    /// choices — the model and the chosen strap, both keyed on the peripheral identifier in
    /// `UserDefaults` — untouched. The next automatic scan links back to the chosen strap, and the
    /// Device page's list can be used to pick a different one. There is no forget path in this
    /// codebase to call, so there is nothing else this method could do.
    ///
    /// **The device is deliberately not re-read here.** `cancelPeripheralConnection` is asynchronous:
    /// the state change arrives on `didDisconnectPeripheral` and reaches this object through
    /// `manage.deviceStream`, which `load()` already holds a subscription to. Reading
    /// `getCurrentDevice()` on the next line would return the *old* `.connected` object and assign it
    /// back over the stream's answer, so the button would appear to do nothing at all. The status line
    /// is the only immediate acknowledgement, and it names the half that actually happened.
    public func unpair() async {
        await manage.disconnect()
        status = "Bluetooth link dropped. The chosen strap is remembered for the next scan."
    }

    public func setBroadcast(_ value: Bool) async {
        preferences.liveHeartRateBroadcastEnabled = value
        await preferencesRepository.save(preferences)
        status = value ? "Broadcast preference saved. This strap transport is not available yet." : "Broadcast preference disabled."
    }

    /// Records the user's choice and re-resolves the strap's generation.
    ///
    /// The name the strap advertises **as the strap itself reports it**, falling back to what the scan
    /// heard until `GET_ADVERTISING_NAME` has answered.
    ///
    /// The fallback matters: `device.name` comes from the advertisement, which CoreBluetooth caches, so
    /// it can lag a rename by minutes. `device.advertisingName` is the stored value read straight off
    /// the strap and is the only one that answers "did it take?".
    public var advertisingName: String? { device?.advertisingName ?? device?.name }

    /// Asks the strap to advertise a different name, and reports only that the request was sent.
    ///
    /// **The strap does not confirm this write**, on either generation — see
    /// `WhoopCommandFrames.setAdvertisingName`. So the status line says *requested*, and the name in
    /// the next advertisement is the only evidence; the caller is told to look there rather than left
    /// believing the rename took.
    public func rename(_ name: String) async {
        let clamped = WhoopCommandFrames.clampedAdvertisingName(name)
        guard !clamped.isEmpty else {
            status = "A strap needs a name of at least one character."
            return
        }
        do {
            try await manage.setAdvertisingName(clamped)
            status = "Rename sent to the strap: \(clamped). Reading it back…"
            // Ask the strap what it stored a moment later, so the row can show the *true* name rather
            // than an advertisement the phone may be caching. The write is not acknowledged; this read
            // is the acknowledgement.
            try? await Task.sleep(for: .seconds(2))
            await manage.requestAdvertisingName()
        } catch {
            status = "Could not send the rename: \(error.localizedDescription)"
        }
    }

    /// The newest stored sample's instant, or `nil` when there is none.
    ///
    /// A throw is folded into `nil` deliberately: a read that failed and a database that has never held
    /// a sample both leave the page unable to name an instant, and the dash is the conservative answer
    /// for both. What must not happen is a caught error rendering as a time.
    private func refreshLastSync() async {
        lastSync = try? await biometrics.getLatestSample()?.timestamp
    }
}
