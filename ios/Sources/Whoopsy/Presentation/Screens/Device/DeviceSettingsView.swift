import SwiftUI

/// The strap's own page, and the app's only one — reached from Home's status badge and from
/// More → Device, both of which now push this screen.
///
/// ## Why there is one page and not two
///
/// This capability was split across two screens until the user asked for the device page to be
/// updated against a WHOOP-app reference: `DeviceSettingsView` was a thin `Form` behind More → Device
/// and `DeviceDetailView` was the real page behind Home's badge. They duplicated the connection,
/// battery and firmware rows, and the duplication had already gone wrong — the Settings copy printed
/// `device?.batteryPercentage ?? 0`, so it showed a fabricated `0%` with no strap attached and the
/// entity's literal `100` the moment one was merely *discovered*, while the badge's page gated the
/// same reading correctly. Two screens disagreeing about one strap is not a layout problem, so the fix
/// is one page, one view model (`DeviceViewModel`), and one gated battery readout.
///
/// ## What it will not draw
///
/// One figure the reference carries has **no producer in this app**, and it renders the dash instead —
/// `ActivityFigure.dash`, the app's one `—` literal:
///
/// - **The reference's red cloud-X** depicts *sync failed*, which nothing on this page can detect.
///   What the page can say is *nothing has ever arrived from the strap*, so the mark is drawn exactly
///   when `lastSync == nil` and it means that.
///
/// **Firmware is a reading now, not a permanent dash.** The strap's Device Information Service carries
/// it in `2A26`, `WhoopBLEManager` reads that post-bond, and `WhoopDevice.firmwareVersion` is what the
/// read fills. The entity's former default — the literal `"41.14.2.0"` — is gone, so an unread value is
/// `nil` and the dash means *not read yet* rather than *a number this app wrote down*. It still matters
/// that the answer is honest: `SET_CLOCK`'s payload length is firmware-specific and a wrong-length set
/// is acknowledged but never latched (`docs/BLE_PROTOCOL.md` §5), so "unknown" is informative.
///
/// The two facts beside it are **not** dashes, and the difference is a producer rather than a
/// preference. `DEVICE ID` is `WhoopDevice.id` — the CoreBluetooth peripheral identifier, written at
/// discovery and the key the model choice is stored against, so it names the strap this app is
/// actually looking at. `SIGNAL` is the advertisement's RSSI. **`serialNumber` now has a producer** —
/// DIS `2A25`, stored on the device and logged — but the facts row is deliberately three columns, and
/// a fourth would squeeze the 36-character identifier, so it is not drawn here.
///
/// ## The ADVANCED tab
///
/// The reference's ADVANCED tab is a row of labelled marks over a pair of full-width cards, and that
/// is the arrangement here: **`DEVICE ID`, `FIRMWARE` and `SIGNAL`** as one row of glyph-and-label
/// facts, then **`UNPAIR DEVICE`** as a card with its caption. **`PAIR A DEVICE` is gone**, because
/// scanning is no longer pairing: STATUS owns a discovery list, and a tap on one of its rows is what
/// chooses the strap. A second scan control here would be a second door to that list.
///
/// **The row carries three facts where the reference carries two**, and `SIGNAL` is the addition. All
/// three now have a producer — the identifier at discovery, firmware from the strap's Device
/// Information Service, RSSI from the advertisement — but `SIGNAL` remains the only one that is a
/// *live* diagnostic rather than a stored fact, and deleting it for the reference's two would leave
/// the page with no reading of the link at all. The reference's row is the shape and this is the same
/// shape with the strap facts this app has.
///
/// **`UNPAIR DEVICE` is a disconnect and not a forget, and its caption says so.** There is no forget
/// path anywhere in this app — `WhoopBLEManager.didDiscover` links to the first matching peripheral
/// and the stored model choice is keyed on the peripheral identifier, which nothing clears — so the
/// next scan re-links to the same strap. The reference's caption promises a removal from an account
/// this app does not have; the caption here states what the button does instead.
///
/// ## The controls that are absent on purpose
///
/// The reference draws an **X** top-left and an **ⓘ** top-right. Neither is here. The X would be a
/// second dismiss control: this page is *pushed* onto a `NavigationStack` from both entry points, so
/// it already carries a back chevron — the same affordance. The ⓘ would be a second route to words
/// that are already on the page: the protocol caveat lives on the ADVANCED tab, so a button whose
/// only job is to reveal it would be a control with nothing to reveal.
///
/// ## What the layout takes from the reference
///
/// The page is arranged the way the reference is: a **two-column header** — the relation and its
/// subject on the left, `LAST SYNC` and its instant on the right — over a **row of underlined tabs**,
/// with the strap's own drawing and the state word *below* those tabs rather than above them.
///
/// **The three header lines are now two, and the third moved down with the drawing.** The reference
/// splits the sentence in half: `NOT CONNECTED TO / WHOOP DEVICE` is the header, and
/// `WHOOP DISCONNECTED` is the caption under the illustration. This page previously put `lead` and
/// `stateWord` together in the header, which reads *"NOT CONNECTED TO / WHOOP DISCONNECTED"* — one
/// fact said twice in two type sizes. `Hero`'s three fields are unchanged and still the right three;
/// what changed is which of them the header draws.
///
/// **The strap's mark is `StrapGlyph`, carrying a plus.** That is the user's own specification — *"use
/// the capsule icon we used on home page but this time with that plus sign in the right corner of
/// it"* — and it replaces `sensor.tag.radiowaves.forward.fill`, which is the glyph this page drew while
/// its comment claimed it matched Home. The plus is not decoration: on the reference's own row the
/// left mark is the thing that is *paired*, and the row the reader is looking at says the strap is not.
/// The pair of marks still means what the dashed line between them says — this end is the strap, that
/// end is the link — and the plus is what the button below does about it.
///
/// The reference's **strap photograph is still not drawn**, and now for the reason it was always
/// going to be: this app has no such asset, and an approximation of a physical object reads as a
/// mistake where a mark reads as a symbol. That is also why the mark carries the pairing idea and not
/// an image of the hardware.
public struct DeviceSettingsView: View {
    @State private var viewModel: DeviceViewModel

    /// Which tab is showing. A `@State` because it is the screen's own, and a `Tab` value rather than
    /// an `Int` so the two cases are the only two there are.
    @State private var tab: Tab = .status

    /// Whether the reboot confirmation is up. See `rebootSection`.
    @State private var isConfirmingReboot = false
    @State private var isRenaming = false
    @State private var renameDraft = ""

    /// Whether the persistent-recording confirmation is up, and which state it would send.
    ///
    /// **Two explicit actions rather than a switch.** The strap cannot be asked what its
    /// `PERSISTENT_R21` flag is — `0x9A` is a write whose ACK does not report programming — so a
    /// toggle would draw a state the app does not know. `true` is ON (`[1, 1]`), `false` is the
    /// revert (`[1, 0]`). See `persistentRecordingSection`.
    @State private var isConfirmingPersistentRecording = false
    @State private var persistentRecordingTarget = true

    public init(viewModel: DeviceViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    // MARK: - Values the runner can assert

    /// The two tabs, in the order they are drawn.
    ///
    /// A nested `enum` rather than two `Bool`s or an index, on `ActivityMenu.Entry`'s and
    /// `DayBarRules`' rule: **the runner has no renderer**, so a decision written into a `body` is a
    /// decision nothing can assert. Here the decision is small — which sections are drawn — but the
    /// titles and their order are the drawing, and they are what the reference fixes.
    public enum Tab: String, CaseIterable, Identifiable, Sendable {
        case status = "STATUS"
        case advanced = "ADVANCED"

        public var id: String { rawValue }
        public var title: String { rawValue }
    }

    /// What the header names as the thing [`hero(for:)`] is about.
    ///
    /// A constant rather than a sixth field on `Hero`, deliberately: it is **one value in all six
    /// arms**, so a field would be six copies of one string and a place for them to drift. The
    /// reference says `WHOOP DEVICE` where this app says `WHOOP` everywhere else, and the reference's
    /// word is used because the subject of the sentence is the hardware rather than the company.
    ///
    /// **It is asserted not to equal any arm's `stateWord`**, which is the trap it exists next to: the
    /// header reads `NOT CONNECTED TO / WHOOP DEVICE` and the caption below the tabs reads
    /// `WHOOP DISCONNECTED`, and a subject that had been typed as a state word would put the same
    /// sentence on the page twice in two sizes — which is the defect this arrangement fixes rather
    /// than one it introduces. §14 sweeps all six arms against it.
    public nonisolated static let subject = "STRAP DEVICE"

    /// The relation, the state, and what to do about it — three fields rather than one composed
    /// sentence, because they are three different weights of type on the screen.
    ///
    /// **They are not drawn in one place, and that is the reference's own arrangement rather than a
    /// split of convenience**: `lead` sits in the header beside [`subject`], while `stateWord` and
    /// `sentence` sit below the tabs as the caption under the strap's mark. Composing them in the
    /// `body` would put the words out of the suite's reach; `ActivityDetailView.typicalDurationCaption`
    /// and `SleepConsistencyCard.legendLabel` are the same extraction for the same reason.
    public struct Hero: Equatable, Sendable {
        public let lead: String
        public let stateWord: String
        public let sentence: String

        public init(lead: String, stateWord: String, sentence: String) {
            self.lead = lead
            self.stateWord = stateWord
            self.sentence = sentence
        }
    }

    /// What the header says for a connection state.
    ///
    /// **An exhaustive `switch` over `WhoopConnectionState`, so a seventh case is a compile error**
    /// rather than a blank pair of lines on the screen. The `.disconnected` copy is the reference's
    /// own — *"Tap 'Pair a Device' … to continue."* — and it names the button because that is the only
    /// thing the reader can do from here.
    ///
    /// **Two arms say `on the STATUS tab` and name `Scan`.** The control those sentences point at is
    /// the discovery list's scan, which is the row immediately below the caption rather than a
    /// separate `PAIR A DEVICE` card; naming the tab and the control is what keeps the sentence
    /// actionable after the list replaced that card. Both arms still name the control, which is the
    /// half §14 asserts.
    public nonisolated static func hero(for state: WhoopConnectionState) -> Hero {
        switch state {
        case .disconnected:
            return Hero(
                lead: "NOT CONNECTED TO",
                stateWord: "STRAP DISCONNECTED",
                sentence: "Tap 'Scan' on the STATUS tab to look for straps.")
        case .scanning:
            return Hero(
                lead: "NOT CONNECTED TO",
                stateWord: "SEARCHING FOR STRAP",
                sentence: "Keep the strap nearby and awake. The list shows every strap this app hears.")
        case .connecting:
            return Hero(
                lead: "NOT CONNECTED TO",
                stateWord: "CONNECTING TO STRAP",
                sentence: "Linking to the strap. This takes a few seconds.")
        case .connected:
            return Hero(
                lead: "CONNECTED TO",
                stateWord: "STRAP CONNECTED",
                sentence: "The strap is linked. Sync history to pull in anything it recorded while this app was closed.")
        case .syncing:
            return Hero(
                lead: "CONNECTED TO",
                stateWord: "SYNCING HISTORY",
                sentence: "Draining what the strap banked in flash. Leave the app open until it reports complete.")
        case .error:
            return Hero(
                lead: "NOT CONNECTED TO",
                stateWord: "STRAP ERROR",
                sentence: "The link dropped unexpectedly. Tap 'Scan' on the STATUS tab to try again.")
        }
    }

    /// The battery figure, gated on the strap being *connected* rather than merely discovered.
    ///
    /// `WhoopDevice.batteryPercentage` is **not optional and defaults to `100`**, and
    /// `WhoopBLEManager` writes that same literal at discovery — so a percentage read off a strap that
    /// is not connected is a constant this app wrote down, not a measurement it took. The gate itself
    /// is `WhoopDevice.batteryReading`, which is where the rule is defined once and where its refusal
    /// of `.syncing` is argued; it is a static over a bare `WhoopDevice` so it can be asserted with no
    /// view model and no dependency behind it. The readout the old Settings page printed instead was
    /// `device?.batteryPercentage ?? 0`, which read a fabricated `0%` for an absent strap and a
    /// fabricated `100%` for one merely discovered.
    ///
    /// **Nothing draws this any more, and it is kept rather than deleted.** The user's own instruction
    /// took the `Strap` section — the `CONNECTION` and `BATTERY` rows — off the STATUS tab, so the
    /// dash-drawing half of the gate left the screen. What remains of the rule is `batteryReading`,
    /// which Home's badge still reads, and this function is its only `dash`-drawing reader — the
    /// `ActivityDurationBar` precedent, recorded in `CLAUDE.md`: a suite with no test discovery cannot
    /// tell a deleted assertion from a passing one, so deleting this would drop five passing assertions
    /// whose only trace is a falling `assertions=` count. Its assertions are also the clearest statement
    /// of the gate in the repo — the same `WhoopDevice` reporting `batteryPercentage == 100` *and*
    /// `batteryText == "—"`, side by side — so the constant and the gate stay legible together.
    /// **If the row comes back, this is what it draws.** See `docs/ARCHITECTURE.md` §2.C.
    public nonisolated static func batteryText(for device: WhoopDevice?) -> String {
        device?.batteryReading ?? ActivityFigure.dash
    }

    /// The instant the strap last delivered something, or the dash.
    ///
    /// **The mockup's `08/22` is deliberately not reproduced.** A literal `MM/dd` is a US-only format,
    /// and this repo already carries `formattedShortDate()` and `formattedHourMinute()` with a stated
    /// stance against formats that only hold in one locale — so the figure is composed from those two
    /// and reads `Fri, Aug 22 · 5:39 PM` on this machine and something else, correctly, on another.
    public nonisolated static func lastSyncText(_ instant: Date?) -> String {
        guard let instant else { return ActivityFigure.dash }
        return "\(instant.formattedShortDate()) · \(instant.formattedHourMinute())"
    }

    /// How long a live reading stays on this page as a reading.
    ///
    /// **A heart rate is a claim about *now*, and the page must stop making it when the strap stops
    /// talking.** The last notification is all this app knows: holding "62 bpm" on screen after the
    /// stream fell silent would show a pulse that may have ended — the same fabrication class as a
    /// defaulted battery percentage, in the one figure where it could alarm someone. Thirty seconds
    /// is longer than any plausible gap between the two known producers (the 4.0's `0x2A37` and the
    /// 5.0's packet 40, both roughly one notification a second) and short enough that a strap taken
    /// off the wrist stops drawing a heartbeat promptly.
    public static let liveHeartRateFreshness: TimeInterval = 30

    /// What the LIVE HEART RATE row reads — the pulse, or the dash.
    ///
    /// `nil` rate, `nil` instant, and a rate older than `liveHeartRateFreshness` all draw the dash.
    /// A static over plain values so §14 can assert the arms with no view model, a clock, or a strap,
    /// the same shape `lastSyncText(_:)` and `batteryText(for:)` take.
    public nonisolated static func liveHeartRateText(
        _ heartRate: Int?,
        at instant: Date?,
        now: Date
    ) -> String {
        guard let heartRate, let instant,
              now.timeIntervalSince(instant) <= liveHeartRateFreshness
        else {
            return ActivityFigure.dash
        }
        return "\(heartRate) bpm"
    }

    /// The facts the ADVANCED tab draws as one row of marks.
    ///
    /// A `CaseIterable` enum rather than three literals in a `body`, following `Tab` above and
    /// `ActivityMenu.Entry` / `DeviceFact`'s siblings across the app: **the runner has no renderer**, so
    /// the labels' words and their order are the drawing and nothing else can check them.
    ///
    /// **The row carries three where the reference carries two, and `SIGNAL` is the third.** The
    /// reference's two are a device identifier and a firmware version; both have producers now (see
    /// [`factValue`]), but each is a fact the strap told this app once, while `SIGNAL` is the one live
    /// diagnostic — a reading off the advertisement — and deleting it for the reference's two would
    /// leave the page with no reading of the link at all.
    ///
    /// **`FRAMEWORK`, `SERIAL` and the rest of the reference's rows are absent rather than dashed
    /// here.** `SERIAL` now has a producer — DIS `2A25` — but the row is deliberately three columns and
    /// a fourth would squeeze the 36-character identifier, so it is stored and logged rather than drawn.
    public enum DeviceFact: String, CaseIterable, Identifiable, Sendable {
        case deviceId = "DEVICE ID"
        case firmware = "FIRMWARE"
        case signal = "SIGNAL"

        public var id: String { rawValue }

        /// The word drawn under the mark.
        public var label: String { rawValue }

        /// The mark drawn above it.
        ///
        /// `DEVICE ID` reuses `StrapMark.symbol` rather than naming `capsule.portrait` a second time, so
        /// the app keeps one definition of the strap's mark — the same rule that has `StrapGlyph` shared
        /// between Home's badge and this page.
        ///
        /// **A wrong symbol name is not an error**: it draws an empty chip, invisible to the compiler and
        /// to any screenshot of a different row, which is why §14 asserts every arm non-empty. Neither of
        /// the two new names is a deployment-target risk — `memorychip` and
        /// `antenna.radiowaves.left.and.right` are both iOS 13, and this app targets 17.0 — unlike the
        /// `figure.*` family `CLAUDE.md` warns about.
        public var symbol: String {
            switch self {
            case .deviceId: return StrapMark.symbol
            case .firmware: return "memorychip"
            case .signal: return "antenna.radiowaves.left.and.right"
            }
        }
    }

    /// A strap this app can actually name, or `nil`.
    ///
    /// **The empty identifier is the whole test, and it is not a formality.** `WhoopBLEManager`'s
    /// `startScanning` builds `WhoopDevice(id: "", name: "Scanning...", connectionState: .scanning)` and
    /// omits every argument it can — so that object carries the entity's **defaulted
    /// `signalStrengthRssi` of `-65`**, and printing it would put a confidently plausible
    /// `-65 dBm` on screen for a strap that has not been found yet. It is the only object in the app
    /// that holds that default: `resolvedDevice` passes `fallback?.signalStrengthRssi` *explicitly*, so
    /// a device built without a fallback gets `nil` rather than the default, and a discovered one gets
    /// the advertisement's real RSSI. Gating on the identifier is therefore what keeps the default off
    /// the screen, and it is one gate for both facts that need it rather than two copies of the test.
    private nonisolated static func named(_ device: WhoopDevice?) -> WhoopDevice? {
        guard let device, !device.id.isEmpty else { return nil }
        return device
    }

    /// What one fact reads for a device — the row's own `batteryText(for:)`.
    ///
    /// A static over a bare `WhoopDevice` so §14 can assert all three arms with no view model and no
    /// dependency behind it, which is the shape `batteryText(for:)` and `lastSyncText(_:)` already take.
    public nonisolated static func factValue(_ fact: DeviceFact, device: WhoopDevice?) -> String {
        switch fact {
        case .deviceId:
            // The CoreBluetooth peripheral identifier: written at discovery, and the key the model
            // choice is stored against, so it names the strap rather than describing it.
            return named(device)?.id ?? ActivityFigure.dash
        case .firmware:
            // **The strap's own `2A26`, or the dash until it has been read.** `WhoopDevice` no longer
            // defaults the field to a literal, so an absent version is `nil` and the dash means *not
            // read yet* rather than a number this app wrote down. An empty string is treated the same
            // way: `DeviceInformationPayload` refuses one, but the guard keeps a hand-built device from
            // printing a blank where the row's dash belongs.
            guard let version = named(device)?.firmwareVersion, !version.isEmpty else {
                return ActivityFigure.dash
            }
            return version
        case .signal:
            guard let rssi = named(device)?.signalStrengthRssi else { return ActivityFigure.dash }
            return "\(rssi) dBm"
        }
    }

    /// What the state word is drawn in.
    ///
    /// A three-way split, and the reason it is not two is that the colour is the state: a page that
    /// drew `WHOOP ERROR` in green would be contradicting its own words, and a page that drew a strap
    /// it is still hunting for in red would be calling it absent. `nil` — no strap object at all —
    /// reads as disconnected, which is what it is.
    ///
    /// **The comment here used to claim this was "the same three-way split
    /// `HomeDashboardView.connectionColor` makes", and no such property exists.** Home's badge is a dot
    /// on a strap glyph and it answers a three-way question — `WhoopConnectionState.linkColor`, which is
    /// right for a 7 pt dot and wrong for a title, since it paints `.scanning` and `.connecting` red and
    /// `.disconnected` yellow, where the title below draws those three states differently.
    /// The two are deliberately different rules over the same state and neither should be described as
    /// the other.
    private var stateInk: Color {
        switch viewModel.device?.connectionState {
        case .connected: return Theme.recoveryGreen
        case .scanning, .connecting, .syncing: return Theme.recoveryYellow
        case .disconnected, .error, nil: return Theme.textPrimary
        }
    }

    private var hero: Hero {
        Self.hero(for: viewModel.device?.connectionState ?? .disconnected)
    }

    // MARK: - Body

    public var body: some View {
        Form {
            headerSection
            tabSection
            if tab == .status {
                statusSections
            } else {
                advancedSections
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.backgroundDark)
        .navigationTitle("Device Settings")
        .inlineNavigationTitle()
        .task { await viewModel.load() }
        .onDisappear { Task { await viewModel.stopDiscovery() } }
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    /// The relation on the left, the last sync on the right.
    ///
    /// **Two columns rather than a stacked block, which is the reference's arrangement.** The pair on
    /// the left is the sentence's subject (`NOT CONNECTED TO` / `WHOOP DEVICE`); the pair on the right
    /// is when the strap last reached this app. They are set at different weights and on opposite
    /// alignments because they answer different kinds of question — *what is this page about* and *how
    /// stale is it* — and the reference's own visual argument is that the second one is a status, not a
    /// subtitle.
    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hero.lead)
                        .font(.caption2.weight(.semibold))
                        .tracking(0.9)
                        .foregroundStyle(Theme.textMuted)
                    Text(Self.subject)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                }
                Spacer(minLength: 8)
                lastSyncBlock
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 8, trailing: 16))
            .accessibilityElement(children: .combine)
        }
    }

    /// When the strap last delivered anything, and a mark when it never has.
    ///
    /// **The mark is drawn only on the `nil` branch**, which is where it means something: it is the
    /// reference's red cloud-X mapped onto a condition this app can actually see — *nothing has ever
    /// arrived from the strap*. On a strap that has synced there is no mark, because there is nothing
    /// to warn about. `arrow.down.circle.dotted` is the honest glyph for it: data that has not come
    /// down yet, rather than a cloud failure this app has no network to have.
    ///
    /// **The figure turns red with the mark, and the label does not.** The mark is the signal and one
    /// red word beside it is the reading it belongs to; painting `LAST SYNC` red as well would make the
    /// label a claim rather than a caption, and the label is true on every strap.
    private var lastSyncBlock: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text("LAST SYNC")
                .font(.caption2.weight(.semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.textMuted)
            HStack(spacing: 6) {
                if viewModel.lastSync == nil {
                    Image(systemName: "arrow.down.circle.dotted")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.recoveryRed)
                }
                Text(Self.lastSyncText(viewModel.lastSync))
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(viewModel.lastSync == nil ? Theme.recoveryRed : Theme.textPrimary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Last sync \(Self.lastSyncText(viewModel.lastSync))"))
    }

    // MARK: - Tabs

    /// The two tabs, underlined rather than segmented.
    ///
    /// **This replaced the app's first segmented `Picker`, and the reference is why.** A segmented
    /// control draws a filled trough that claims a slot in the layout; the reference's tabs are two
    /// words on the page's own background with a rule under the selected one, which is a lighter
    /// thing — and it is the whole reason the state block below them can sit directly on the page
    /// instead of inside another card. The strap list below is the page's one other list-like
    /// control, and it is rows rather than a `Picker` because its options are discovered rather
    /// than known: a strap appears on the list when the radio hears it, not from a fixed set.
    ///
    /// **The rule is drawn on both tabs and filled on one**, so the row's height does not change by a
    /// pixel when the selection moves — a cleared rectangle and a coloured one are the same height,
    /// and a conditional `Rectangle` would make the whole block jump on every tap.
    private var tabSection: some View {
        Section {
            HStack(spacing: 24) {
                ForEach(Tab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        VStack(spacing: 7) {
                            Text(item.title)
                                .font(.footnote.weight(.bold))
                                .tracking(0.9)
                                .foregroundStyle(tab == item ? Theme.textPrimary : Theme.textMuted)
                            Rectangle()
                                .fill(tab == item ? Theme.textPrimary : Color.clear)
                                .frame(height: 2)
                        }
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? [.isSelected] : [])
                }
                Spacer(minLength: 0)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 10, trailing: 16))
        }
    }

    // MARK: - STATUS

    /// The state, then the two things that can be done about it.
    ///
    /// **The `Strap` section is gone, at the user's instruction** — *"from device settings page under
    /// status tab, remove 'Strap' area with connection and battery items"*. What it held was a
    /// `CONNECTION` row repeating `WHOOP DISCONNECTED` from the caption directly above it, and a
    /// `BATTERY` row whose figure this app only has while the strap is linked. Neither is a loss of
    /// reachable information: the state is on the caption in larger type, and the battery gate survives
    /// as `batteryText(for:)` and is still what Home's badge reads.
    ///
    /// **`PAIR A DEVICE` was replaced by the strap list, not moved.** A scan now exists to fill a
    /// list the reader chooses from, so the button and the list are one control; deleting the card
    /// rather than keeping it beside the list leaves one door to discovery rather than two.
    @ViewBuilder
    private var statusSections: some View {
        captionSection
        strapsInRangeSection

        // **The page's one live measurement.** Everything else here describes the link or reports a
        // past action; this is the strap's current pulse, and it is the surface that shows the two
        // heart-rate producers working — `0x2A37` on a 4.0, packet 40 on a 5.0/MG once
        // `0x03 TOGGLE_REALTIME_HR` has been armed.
        Section {
            liveHeartRateRow
        } footer: {
            Text("A figure appears while the strap is sending live data and clears after 30 seconds without one. History recovered in the flash sync is not a pulse and never appears here.")
        }

        Section {
            Button {
                Task { await viewModel.syncNow() }
            } label: {
                Text("SYNC HISTORY")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(viewModel.isConnected ? Theme.actionTint : Theme.textMuted)
            }
            .disabled(!viewModel.isConnected)
        } footer: {
            Text("Syncing needs a connected strap. It drains what the strap banked in flash, so it is the one action here that can take a while.")
        }

        if !viewModel.status.isEmpty {
            Section {
                Text(viewModel.status)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    /// The live pulse, or the dash.
    ///
    /// **A `TimelineView` rather than a plain read of `Date()`**, because the freshness rule has to
    /// expire on its own: SwiftUI re-evaluates this body when the view model changes, and a stream
    /// that simply stops produces no change — so a figure drawn once would stay on screen forever,
    /// past the exact moment its honesty ended. The five-second cadence is coarser than the thirty
    /// the gate allows, so the dash can arrive up to five seconds late, which is the right direction
    /// to be wrong in.
    private var liveHeartRateRow: some View {
        HStack {
            Text("LIVE HEART RATE")
                .font(.caption2.weight(.semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.textMuted)
            Spacer()
            TimelineView(.periodic(from: Date(), by: 5)) { context in
                let text = Self.liveHeartRateText(
                    viewModel.liveHeartRate, at: viewModel.liveHeartRateAt, now: context.date)
                Text(text)
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(text == ActivityFigure.dash ? Theme.textMuted : Theme.textPrimary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(
            "Live heart rate \(Self.liveHeartRateText(viewModel.liveHeartRate, at: viewModel.liveHeartRateAt, now: Date()))"))
    }

    /// The strap, a dashed line to where it leads, and the state in words.
    ///
    /// **This block sits below the tabs and not in the header, which is the reference's arrangement.**
    /// Its first line — `WHOOP DISCONNECTED` — is the state, and the header above already says the
    /// relation the state is about; putting both up there said one fact twice. Down here the mark is
    /// what the state is *of*, so the sentence reads as a caption on the drawing rather than as a third
    /// heading.
    ///
    /// It is **hidden from VoiceOver**, because it says nothing the state word beneath it does not say
    /// in words — the mark is a picture of the sentence directly below it.
    private var captionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                connector
                VStack(alignment: .leading, spacing: 4) {
                    Text(hero.stateWord)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(stateInk)
                    Text(hero.sentence)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
        }
    }

    /// The strap's mark, a dashed line, and the link's mark.
    ///
    /// **The left mark is `StrapGlyph` badged with a plus** — the capsule Home's badge draws, which is
    /// the user's own specification, replacing the `sensor.tag.radiowaves.forward.fill` this row used
    /// to draw. The plus is what the button below is *for*: this end of the dashed line is the thing
    /// that gets paired, and it says so before the reader reaches the button. `Theme.backgroundDark` is
    /// the ring's colour because it is what the mark is drawn on — the row is clear over the page's own
    /// background, so a ring in the card colour would draw a dark halo.
    private var connector: some View {
        HStack(spacing: 10) {
            StrapGlyph(size: 22, surface: Theme.backgroundDark) {
                StrapBadge(sign: "plus", surface: Theme.backgroundDark)
            }
            DashedConnector()
                .stroke(Theme.textMuted, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(height: 1)
            Image(systemName: viewModel.isConnected ? "checkmark.circle.fill" : "xmark.circle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(viewModel.isConnected ? Theme.recoveryGreen : Theme.textMuted)
        }
        .accessibilityHidden(true)
    }

    // MARK: - Straps in range

    /// The straps this discovery session has heard, and the one the app is using.
    ///
    /// **A list rather than a `Picker`, because a strap is not a value the phone knows in advance.**
    /// The rows are the session's advertisements — name, resolved model, and the signal they were
    /// first heard at — and the mark on the right distinguishes the link from the choice. The chosen
    /// strap is drawn even when it is not in range, from the name `UserDefaults` remembered, which is
    /// what stops a strap that is merely switched off from looking like a forgotten one.
    @ViewBuilder
    private var strapsInRangeSection: some View {
        Section {
            ForEach(viewModel.discoveredStraps) { strap in
                strapRow(strap)
            }
            if let absent = viewModel.absentSelection {
                absentStrapRow(absent)
            }
            if viewModel.discoveredStraps.isEmpty, viewModel.absentSelection == nil {
                Text(viewModel.isScanning ? "Looking for straps…" : "No straps heard yet.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            Button {
                Task { await viewModel.scan() }
            } label: {
                Text(viewModel.isScanning ? "SCAN AGAIN" : "SCAN")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(Theme.actionTint)
            }
            .accessibilityHint("Restarts the discovery session")
        } header: {
            Text("STRAPS IN RANGE")
                .font(.caption2.weight(.semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.textMuted)
        } footer: {
            Text(strapsFooter)
        }
    }

    /// One discovered strap. The whole row is the control, as `ActivityPickerRow`'s is.
    private func strapRow(_ strap: WhoopDevice) -> some View {
        let state = DeviceViewModel.rowState(
            strapId: strap.id,
            selectedId: viewModel.selectedStrap?.id,
            connectedId: viewModel.hasDevice ? viewModel.device?.id : nil)
        return Button {
            Task { await viewModel.select(strap) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: StrapMark.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: ActivityGlyph.listGutter, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(strap.name)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(strap.hardwareGeneration.displayName)
                        .font(.caption2)
                        .foregroundStyle(Theme.textMuted)
                }
                Spacer(minLength: 8)
                if let rssi = strap.signalStrengthRssi {
                    Text("\(rssi) dBm")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }
                strapStateMark(state)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(strap.name), \(strap.hardwareGeneration.displayName), \(strapAccessibilityState(state))")
    }

    /// The chosen strap when the session has not heard it.
    ///
    /// **A row with no signal and no model, because neither was measured.** The stored name is the
    /// only fact there is; drawing a dash for the RSSI and *not in range* for the model is the honest
    /// rendering of a strap that is simply elsewhere.
    private func absentStrapRow(_ selection: StrapSelection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: StrapMark.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textMuted)
                .frame(width: ActivityGlyph.listGutter, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(selection.name)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Text("Not in range")
                    .font(.caption2)
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer(minLength: 8)
            Image(systemName: "questionmark.circle")
                .foregroundStyle(Theme.textMuted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(selection.name), chosen strap, not in range")
    }

    @ViewBuilder
    private func strapStateMark(_ state: DeviceViewModel.StrapRowState) -> some View {
        switch state {
        case .connected:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.recoveryGreen)
        case .selected:
            Image(systemName: "checkmark")
                .foregroundStyle(Theme.actionTint)
        case .available:
            Image(systemName: "circle")
                .foregroundStyle(Theme.textMuted)
                .opacity(0.5)
        }
    }

    private func strapAccessibilityState(_ state: DeviceViewModel.StrapRowState) -> String {
        switch state {
        case .connected: return "connected"
        case .selected: return "chosen"
        case .available: return "not connected"
        }
    }

    /// The one sentence under the list. State-dependent, because an empty scan and an absent
    /// chosen strap need different words and only one of them is a problem.
    private var strapsFooter: String {
        if let absent = viewModel.absentSelection {
            return "Your chosen strap \(absent.name) is not in range. The app keeps scanning for it and will not connect to another strap automatically. Tap another strap to choose it instead."
        }
        if viewModel.discoveredStraps.isEmpty {
            return viewModel.isScanning
                ? "Looking for straps. Keep the strap nearby and awake."
                : "No straps heard yet. Bring the strap close and scan again."
        }
        return "Tap a strap to link to it. One strap at a time — choosing another replaces the link."
    }

    /// Drops the Bluetooth link, and says plainly that it is not a forget.
    ///
    /// **The reference's caption promises a removal this app cannot perform, so the caption here states
    /// what the button does instead.** There is no forget path anywhere in this codebase:
    /// `WhoopBLEManager` links back to the chosen strap and both stored choices — the model and the
    /// chosen strap, keyed on the peripheral identifier — are cleared by nothing. *"This will remove
    /// the Bluetooth connection"* is true of the link and would read as true of the pairing, which is
    /// the half a reader would take away.
    ///
    /// **It is dimmed and disabled exactly when there is no link**, which is both the honest gate and the
    /// reference's own drawing: the reference's screen is in the not-connected state and its unpair card
    /// is drawn greyed for that reason. `isConnected` is the gate rather than `hasDevice`, because a
    /// strap this app has discovered but not linked to has no connection to drop — `didDisconnect`
    /// leaves the device object in place with its identifier intact, so `hasDevice` stays true across
    /// exactly the state this button does nothing in.
    private var unpairSection: some View {
        Section {
            Button {
                Task { await viewModel.unpair() }
            } label: {
                HStack(spacing: 10) {
                    StrapGlyph(size: 20, surface: Theme.cardBackground) {
                        StrapBadge(sign: "minus", surface: Theme.cardBackground)
                    }
                    Text("UNPAIR DEVICE")
                        .font(.subheadline.weight(.bold))
                        .tracking(0.7)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.textPrimary)
                .opacity(viewModel.isConnected ? 1 : 0.55)
                .frame(maxWidth: .infinity)
                .glassCard(cornerRadius: 14, padding: 16)
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.isConnected)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
        } footer: {
            Text("Unpairing drops the Bluetooth link to this strap. Nothing is forgotten — the next scan links to it again, and the model you chose for it is kept.")
        }
    }

    // MARK: - ADVANCED

    /// The strap's facts, then what can be done with the strap, then this app's own settings for it.
    ///
    /// **The order is the reference's**: its row of labelled marks sits directly under the tabs, and its
    /// two full-width cards follow. The pairing pair leads the cards because those two are about the
    /// hardware and everything below them is about this app's opinion of the hardware.
    ///
    /// **`DIAGNOSTICS` is now `deviceFactsSection`, and the row replaced the section rather than joining
    /// it.** Both drew `FIRMWARE` and `SIGNAL`, and two renderings of one reading on one screen is the
    /// drift `DeviceFact` exists to prevent — so the labelled rows went and the marks are what is left.
    /// `SERIAL` went with them: the reference's row has no serial in it, and the row here is three
    /// columns. Serial is now read off DIS `2A25` and logged; nothing draws it.
    /// **`REBOOT STRAP` — the recovery for a strap that stopped recording.** It exists because of a
    /// measured state rather than as a nicety: the owner's 5.0 held a flash recording from
    /// `2026-08-24` and nothing later, and a strap whose RTC was lost is documented to stop writing
    /// history entirely. A reboot is the documented way to re-initialise that path and it erases
    /// nothing, so it sits here beside the pairing controls as the other thing that acts on the
    /// hardware rather than on this app's opinion of it.
    ///
    /// It is **gated on a live link**, like `UNPAIR DEVICE`: a command needs somewhere to go. The
    /// confirmation is a dialog rather than a second tap, because the link visibly drops when it
    /// lands.
    private var rebootSection: some View {
        Section {
            Button {
                isConfirmingReboot = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .semibold))
                    Text("REBOOT STRAP")
                        .font(.subheadline.weight(.bold))
                        .tracking(0.7)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.textPrimary)
                .opacity(viewModel.isConnected ? 1 : 0.55)
                .frame(maxWidth: .infinity)
                .glassCard(cornerRadius: 14, padding: 16)
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.isConnected)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
        } footer: {
            Text("Restarts the strap's firmware. The Bluetooth link drops and reconnects on its own. Nothing is erased — this is the documented recovery when a strap stops recording history.")
        }
        .confirmationDialog(
            "Restart the strap?",
            isPresented: $isConfirmingReboot,
            titleVisibility: .visible
        ) {
            Button("Reboot strap") { Task { await viewModel.rebootStrap() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The link drops while the strap restarts, then reconnects.")
        }
    }

    /// The persistent-recording experiment, and **the only route to `0x9A` in this app**.
    ///
    /// **It exists because the flash recorder stopped**, not as a feature: the owner's 5.0 has written
    /// no history since 2026-08-26 with a correct clock, a healthy link and no battery-related change,
    /// and `docs/TODO.md` §7.2 records this as the last lever NOOP's 5.0 command table offers. It sits
    /// beside REBOOT STRAP because it is the other command that acts on the hardware's own policy.
    ///
    /// **Two explicit actions, never a switch.** The strap cannot be asked what the flag is — the ACK
    /// does not report programming — so a toggle would draw a state the app does not know. Each action
    /// confirms first, and the footer carries the cost rather than hiding it behind the tap.
    ///
    /// **Gated on a live 5.0/MG link**, not on `supportsSync`: that answers whether this *build*
    /// frames the selected model, while this command is published for those two generations alone.
    private var persistentRecordingSection: some View {
        Section {
            advancedAction(
                "ENABLE PERSISTENT RECORDING", symbol: "record.circle",
                available: viewModel.supportsPersistentRecording
            ) {
                persistentRecordingTarget = true
                isConfirmingPersistentRecording = true
            }
            advancedAction(
                "REVERT PERSISTENT RECORDING", symbol: "arrow.uturn.backward",
                available: viewModel.supportsPersistentRecording
            ) {
                persistentRecordingTarget = false
                isConfirmingPersistentRecording = true
            }
        } footer: {
            Text("Experimental, and the only control here that changes the strap's own recording policy. Sends 0x9A TOGGLE_PERSISTENT_R21 to a 5.0/MG. The strap acknowledges the write but does not confirm the setting, and the flag is stored across reboots — verify with SYNC HISTORY. The reference warns it can keep the optical engine running and drain the battery; REVERT clears the flag, and a reboot is the recovery if the engine stays on.")
        }
        .confirmationDialog(
            persistentRecordingTarget ? "Enable persistent recording?" : "Revert persistent recording?",
            isPresented: $isConfirmingPersistentRecording,
            titleVisibility: .visible
        ) {
            Button(persistentRecordingTarget ? "Send ON" : "Send REVERT") {
                Task { await viewModel.setPersistentRecording(persistentRecordingTarget) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(persistentRecordingTarget
                ? "Sends 0x9A with state 1. The strap acknowledges the write but does not confirm the setting. This can keep the optical engine running across reboots and drain the battery."
                : "Sends 0x9A with state 0. Clearing the flag does not stop an engine already running — reboot the strap if the LED stays on.")
        }
    }

    /// One full-width action card — `rebootSection`'s shape, extracted for its second user.
    private func advancedAction(
        _ title: String, symbol: String, available: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .tracking(0.7)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textPrimary)
            .opacity(available ? 1 : 0.55)
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 14, padding: 16)
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
    }

    @ViewBuilder
    private var advancedSections: some View {
        deviceFactsSection

        unpairSection
        rebootSection
        persistentRecordingSection

        renameSection
        protocolSection

        Section {
            Toggle("BROADCAST LIVE HR", isOn: Binding(
                get: { viewModel.preferences.liveHeartRateBroadcastEnabled },
                set: { value in Task { await viewModel.setBroadcast(value) } }))
        } footer: {
            Text("Preference is stored locally. Broadcasting requires a supported strap transport.")
        }
    }

    /// The strap's own facts as one row of marks, which is the reference's shape.
    ///
    /// Three columns rather than a `Section` of `LabeledContent` rows, and each column is a mark, a word
    /// and a figure stacked and centred — the reference draws an *item* per fact rather than a row, so
    /// the label sits under the glyph instead of beside it.
    ///
    /// **A dash is drawn in the muted ink and a reading in the primary one**, which is the one place this
    /// row does something the reference does not: on a fresh install two of the three are dashes, and a
    /// `—` in the same white as a real figure reads as a value at a glance. It is the same distinction
    /// `ActivityFigure` draws between an absent figure and a measured zero, made in type colour rather
    /// than in glyphs.
    private var deviceFactsSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                ForEach(DeviceFact.allCases) { fact in
                    factColumn(fact)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 18, leading: 16, bottom: 14, trailing: 16))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Firmware is read from the strap's Device Information Service (2A26) once the link is bonded. It is a dash until the strap answers, and it is worth having: the clock-set payload is firmware-specific, and a wrong-length set is accepted but never latched.")
                Text("Signal is the advertisement's RSSI as read when the strap was found. Nothing refreshes it while connected, so it describes discovery rather than the link's quality now.")
            }
        }
    }

    /// One fact: its mark, its word, and what it reads.
    ///
    /// The value is truncated in the **middle** rather than the tail, because `DEVICE ID` is a 36-
    /// character UUID in a column a third of the screen wide: a head-truncation and a tail-truncation of
    /// one UUID are the same eight characters either way, so the two ends are what distinguishes it from
    /// another strap's. The whole value is spoken regardless, through the accessibility label.
    private func factColumn(_ fact: DeviceFact) -> some View {
        let value = Self.factValue(fact, device: viewModel.device)
        return VStack(spacing: 6) {
            Image(systemName: fact.symbol)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.textSecondary)
            Text(fact.label)
                .font(.caption2.weight(.semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.textMuted)
            Text(value)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.7)
                .foregroundStyle(value == ActivityFigure.dash ? Theme.textMuted : Theme.textPrimary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(fact.label) \(value)"))
    }

    /// Renames the strap — the one thing on this page that changes the strap rather than this phone.
    ///
    /// **The name is not GAP's `0x2A00`**, which CoreBluetooth hides from every app; it is a
    /// proprietary command (`WhoopCommandFrames.setAdvertisingName`), and neither generation confirms
    /// the write. So the footer says what the strap will do — advertise it — and the status line says
    /// *requested*, because a sent frame is all this app can prove.
    @ViewBuilder
    private var renameSection: some View {
        Section {
            Button {
                renameDraft = viewModel.advertisingName ?? ""
                isRenaming = true
            } label: {
                HStack {
                    Text("NAME")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(viewModel.advertisingName ?? "—")
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .disabled(!viewModel.hasDevice)
        } header: {
            Text("Strap")
        } footer: {
            Text("The name the strap advertises to every phone that scans it. Up to 15 characters. The strap does not acknowledge the write, so the app reads the stored name back from it a moment later.")
        }
        .alert("Rename strap", isPresented: $isRenaming) {
            TextField("Name", text: $renameDraft)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                Task { await viewModel.rename(renameDraft) }
            }
        } message: {
            Text("Up to 15 characters. The new name can take a few minutes to appear — that is the strap's advertisement lagging, not a failure.")
        }
    }

    /// Whether this build can frame commands for that model, and the honest caveat if it cannot.
    ///
    /// Moved here from `DeviceDetailView` so the words stay on one screen. This is also where the
    /// reference's ⓘ button's content ended up: the caveat is drawn, not hidden behind a second tap.
    private var protocolSection: some View {
        Section("Sync") {
            if viewModel.supportsSync {
                Label("Protocol implemented", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.recoveryGreen)
                // The envelope named here is the selected model's own, because there are two of them
                // and the sentence used to name the 4.0 unconditionally. A 5.0 framed with the 4.0's
                // envelope is not a message that strap rejects — it is a different one.
                Text("Commands are framed with the \(viewModel.protocolEnvelopeName) envelope recorded in docs/BLE_PROTOCOL.md.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                // Said plainly rather than left to the docs: the envelopes match independent
                // reverse-engineering references and their checksums are pinned by published vectors,
                // but no frame this app builds has ever been seen by a strap. The 5.0's sentence is a
                // different one — see `DeviceViewModel.protocolCaveat`.
                Text(viewModel.protocolCaveat)
                    .font(.caption)
                    .foregroundStyle(Theme.textMuted)
            } else {
                Label("No proprietary protocol", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.recoveryYellow)
                Text("This model has no proprietary packet envelope, so nothing is framed for it and only the standard heart-rate service is read.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

}

// MARK: - Platform

/// The disc that badges the strap's mark, carrying the sign for what can be done with it.
///
/// **One definition for its readers** — the STATUS tab's connector and `UNPAIR DEVICE` — so they
/// cannot come to draw the pairing sign at two sizes. The sign and the surface are the parameters
/// and the geometry is not: every caller draws one disc at one size, because the marks are one idea
/// (*this is the strap, and here is what can be done about it*), and a per-caller size is where they
/// would drift apart.
///
/// It is a **non-generic** type with its own `static let`s for `StrapGlyph`'s reason in reverse: a
/// generic type cannot hold a static stored property, so the sizes live here rather than on `StrapMark`,
/// which holds only what the two *screens* share. The disc's size is this page's, not Home's.
///
/// **The badge is placed by the alignment alone and carries no `offset`** — that is `StrapGlyph`'s own
/// contract, stated there: a ring is drawn around the mark and the badge is hung on its corner, so an
/// offset would push it off the ring on one glyph size and onto the mark's own drawing on another.
private struct StrapBadge: View {
    let sign: String
    let surface: Color

    private static let discSize: CGFloat = 13
    private static let signSize: CGFloat = 8

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.textPrimary)
                .frame(width: Self.discSize, height: Self.discSize)
            Image(systemName: sign)
                .font(.system(size: Self.signSize, weight: .bold))
                .foregroundStyle(surface)
        }
    }
}

/// The dashed line joining the strap's mark to the state's mark.
///
/// A `Shape` rather than a `Divider` with an overlay, because a stroke dash is a drawing decision and
/// this is the smallest type that can hold one. It stretches to whatever width the row gives it, which
/// is what makes the connector read as a link rather than as a rule.
private struct DashedConnector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
