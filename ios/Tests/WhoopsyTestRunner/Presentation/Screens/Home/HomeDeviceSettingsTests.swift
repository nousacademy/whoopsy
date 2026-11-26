import Foundation
import SwiftUI
import Whoopsy

// MARK: - 14. The device page, the strap's mark, and Home's badge

/// A file of §14's body, cut at the section's own `// ---- Title ----` boundary and
/// moved verbatim. `HomeSourceTests.run()` calls it, in the order the section ran it in.

enum HomeDeviceSettingsTests {
    static func run() async throws {
        // ---- The battery trap, and why the readout is gated on connection state ----

        let disconnected = WhoopDevice(id: "no-strap", connectionState: .disconnected)
        assertTest(
            disconnected.batteryPercentage == 100,
            "A disconnected strap reports battery 100% — the default this app writes, not a measurement "
                + "it took (WhoopBLEManager sets the same literal at discovery). This is why both battery "
                + "readouts gate on `WhoopDevice.batteryReading` rather than printing this value.")

        // ---- The device page: one screen, and the readings it refuses to invent ----

        // The two tabs, in the order they are drawn. `allCases` is the enum's own order, so this is the
        // assertion that fails if a case is renamed or the two are swapped.
        assertTest(
            DeviceSettingsView.Tab.allCases.map(\.title) == ["STATUS", "ADVANCED"],
            "The device page's tabs are STATUS then ADVANCED in that order — the order the tab row draws "
                + "them in, which is the reference's own layout. `allCases` is the enum's own order, so "
                + "this is the assertion that fails if the two are swapped.")

        // ---- The strap's mark, which is now one definition for two screens ----
        //
        // It was a *comment* asserting a rule and enforcing none: this page's connector drew
        // `sensor.tag.radiowaves.forward.fill` while its own doc claimed it drew "the same glyph Home's
        // badge draws", and Home draws `capsule.portrait`. Nothing caught it and nothing could — a wrong
        // symbol draws a different picture rather than an error, and the runner has no renderer. The user
        // asking for the capsule here is what turned the claim into `StrapGlyph`.
        assertTest(
            StrapMark.symbol == "capsule.portrait",
            "The strap's mark is `capsule.portrait` — pinned as a literal, because this is the one string "
                + "both Home's status badge and the device page's connector resolve through. A typo in it "
                + "draws an empty box on both screens and fails nothing else.")
        assertTest(
            StrapMark.ringWidth == 1.5,
            "The badge's knockout ring is 1.5 pt — the value Home's dot was measured at, now shared. The "
                + "ring is what stops a badge merging into the outline it crosses, so it is a reading "
                + "constant and not a style: at 12 pt a dot drawn straight onto the stroke is a blob.")

        // `WhoopConnectionState` is not `CaseIterable`, so the six are listed here rather than derived.
        // A seventh case is a compile error inside `hero(for:)` — its `switch` is exhaustive — and that
        // is the guarantee this list cannot give; what the list covers is that no case draws a blank.
        let connectionStates: [WhoopConnectionState] = [
            .disconnected, .scanning, .connecting, .connected, .syncing, .error,
        ]
        let deviceHeroes = connectionStates.map { DeviceSettingsView.hero(for: $0) }
        assertTest(
            deviceHeroes.allSatisfy { !$0.lead.isEmpty && !$0.stateWord.isEmpty && !$0.sentence.isEmpty },
            "Every one of the six connection states draws a non-empty lead line, state word and sentence. "
                + "A case that fell through would draw three empty strings, which reads on screen as a "
                + "layout bug rather than as a missing case.")
        assertTest(
            Set(deviceHeroes.map(\.stateWord)).count == connectionStates.count,
            "All six state words are distinct. A copy-paste that left two cases saying `STRAP CONNECTED` "
                + "satisfies every non-empty check above and puts one state's words on another's screen.")
        assertTest(
            DeviceSettingsView.hero(for: .disconnected).sentence.contains("Scan"),
            "The disconnected header names the control that restarts discovery — `Tap 'Scan' on the "
                + "STATUS tab to look for straps.` It is the only instruction a reader in that state can "
                + "act on, and the control it names is now the discovery list's rather than the removed "
                + "`PAIR A DEVICE` card.")

        // ---- The header says the relation, the caption says the state, and neither says both ----
        //
        // The header draws `lead` beside `subject` and the caption below the tabs draws `stateWord`. That
        // split is what fixes a defect the old arrangement had: with `lead` and `stateWord` both in the
        // header, `.disconnected` drew `NOT CONNECTED TO / WHOOP DISCONNECTED` — one fact in two type
        // sizes. The pair below is what fails if the subject is ever retyped as a state word, which is the
        // one edit that would restore it.
        assertTest(
            DeviceSettingsView.subject == "STRAP DEVICE",
            "The header's subject is `STRAP DEVICE` — this app's word for the hardware, and the "
                + "half of the sentence `lead` completes. It is a constant on the view rather than a sixth "
                + "field on `Hero`, because it is one value in all six arms and six copies are six places "
                + "to drift.")
        assertTest(
            deviceHeroes.allSatisfy {
                $0.stateWord != DeviceSettingsView.subject && $0.sentence != DeviceSettingsView.subject
            },
            "No state's `stateWord` or `sentence` equals the header's subject. **This is the assertion "
                + "that fails if the header starts saying the state twice**: the header reads "
                + "`NOT CONNECTED TO / STRAP DEVICE` and the caption under the mark reads "
                + "`STRAP DISCONNECTED`, so a subject typed as a state word would put one fact on the page "
                + "in two sizes — which is the arrangement this replaced.")
        assertTest(
            deviceHeroes.allSatisfy { !$0.lead.isEmpty } && Set(deviceHeroes.map(\.lead)).count == 2,
            "The lead line has exactly two arms across the six states — `CONNECTED TO` and "
                + "`NOT CONNECTED TO` — so the header's first line is a relation and not a seventh state "
                + "word. `.connected` and `.syncing` are the pair that take the other arm, which is the "
                + "same split `isLinked` makes for Home's dot.")

        // **The trap above and its gate, side by side.** The assertion establishes that a
        // `.disconnected` device reports `100`; these three establish that the page withholds the
        // reading anyway, and prints it only when the strap is really attached.
        assertTest(
            DeviceSettingsView.batteryText(for: disconnected) == ActivityFigure.dash,
            "A disconnected strap's battery renders `—` even though the same object reports "
                + "`batteryPercentage == 100`, per the assertion above — that figure is a constant this "
                + "app wrote down at discovery rather than a measurement it took.")
        assertTest(
            DeviceSettingsView.batteryText(for: nil) == ActivityFigure.dash,
            "No strap at all is the same dash and not `0%`. **This is the assertion that fails if "
                + "`device?.batteryPercentage ?? 0` comes back**: the Settings page this replaced printed "
                + "exactly that, so a strap that was absent read a fabricated `0%` and one merely "
                + "discovered read a fabricated `100%`, while the badge's page gated the same reading "
                + "correctly. Two screens disagreeing about one strap is what the merge removed.")
        assertTest(
            DeviceSettingsView.batteryText(
                for: WhoopDevice(
                    id: "strap", batteryPercentage: 62, batteryIsMeasured: true,
                    connectionState: .connected)) == "62%",
            "A connected strap's battery is its own stored percentage — the gate withholds the reading "
                + "when there is none and prints it when there is one.")
        // **The second gate, and the one the badge was missing.** A `.connected` device whose
        // percentage is the discovery literal is not a reading: on 2026-10-21 the badge drew a
        // confident `100%` on a linked strap that had never answered `0x2A19`, which the owner read
        // as a disconnected strap showing a full battery.
        assertTest(
            DeviceSettingsView.batteryText(
                for: WhoopDevice(id: "strap", batteryPercentage: 100, connectionState: .connected))
                == ActivityFigure.dash
                && WhoopDevice(id: "strap", batteryPercentage: 100, connectionState: .connected)
                    .batteryReading == nil,
            "…and a connected strap whose value is the literal `100` draws the dash, not `100%` — "
                + "`batteryIsMeasured` is what separates an answered `0x2A19` from the constant every "
                + "`WhoopDevice` starts with")

        // ---- The link loss the radio takes away without a callback ----
        //
        // `WhoopBLEManager.centralManagerDidUpdateState` moves the device to `.disconnected` when the
        // central goes `.poweredOff`, because CoreBluetooth does not promise `didDisconnectPeripheral`
        // for that transition. Measured on 2026-10-24 with Airplane Mode on: the device page read
        // "Connected" and Home's badge kept a green dot beside the battery figure, on a phone whose
        // radio was off. The move goes through `updating(connectionState:)` — the one mutator that
        // cannot reset a field — so this asserts it keeps everything discovery and the battery read
        // put on the object.
        let lostLink = WhoopDevice(
            id: "strap", name: "WHOOP 5.0", hardwareGeneration: .whoop5,
            batteryPercentage: 62, batteryIsMeasured: true, connectionState: .connected,
            firmwareVersion: "50.42.1.0", serialNumber: "SERIAL")
            .updating(connectionState: .disconnected)
        assertTest(
            lostLink.connectionState == .disconnected
                && lostLink.batteryPercentage == 62 && lostLink.batteryIsMeasured
                && lostLink.firmwareVersion == "50.42.1.0" && lostLink.serialNumber == "SERIAL"
                && lostLink.hardwareGeneration == .whoop5,
            "A radio loss moves the state and nothing else — the battery, the generation and the DIS "
                + "fields survive it")
        assertTest(
            lostLink.batteryReading == nil && lostLink.connectionState.linkColor != Theme.recoveryGreen,
            "…and the badge then withholds the figure and stops drawing the link green, which is the "
                + "drawing half of the same fix")

        // ---- The gate those three read, over the whole enum, and the two drawings of its absence ----
        //
        // Swept rather than sampled because the arm that matters is the one nobody would write a case for:
        // `.syncing` is a live strap that the dot beside this figure draws green, so `== .connected` and
        // `isLinked` are two plausible gates that differ on exactly that state and on nothing else. Either
        // is defensible; what is not is leaving the choice unwritten, since a figure admitted on the
        // strength of what `.syncing` means is admitted on no evidence at all — `WhoopBLEManager` never
        // constructs it, so no battery has ever been read during a drain here. Pinned to `.connected`.
        let batteryStates = connectionStates.map { state in
            WhoopDevice(id: "strap", batteryPercentage: 62, batteryIsMeasured: true, connectionState: state).batteryReading
        }
        assertTest(
            batteryStates == [nil, nil, nil, "62%", nil, nil],
            "Only `.connected` yields a battery figure; the other five states yield none, on one strap "
                + "object constructed with a truthful-looking `62` in every case. **`.syncing` is the arm "
                + "to read**: the link is up there and the dot beside this figure says so, but "
                + "`WhoopBLEManager` never constructs the state, so nothing here has seen a battery read "
                + "during a drain — and a figure admitted because the state *probably* has one is the "
                + "discovery literal `100` printed as a measurement.")
        assertTest(
            connectionStates.allSatisfy { state in
                let device = WhoopDevice(
                    id: "strap", batteryPercentage: 62, batteryIsMeasured: true, connectionState: state)
                return DeviceSettingsView.batteryText(for: device)
                    == (device.batteryReading ?? ActivityFigure.dash)
            },
            "The device page's row is the gate plus the dash, on every state, so the two screens cannot "
                + "come to disagree about *when* there is a reading — only about how to draw its absence, "
                + "which is the one thing they are meant to differ on. `batteryText(for: nil)` is covered "
                + "by the three assertions above it.")
        assertTest(
            DeviceSettingsView.batteryText(for: disconnected) == ActivityFigure.dash,
            "…and on any other strap the two part company deliberately: the device page draws the dash, "
                + "because a labelled `BATTERY` row in a `Form` with no value looks unfinished, while "
                + "Home's badge draws nothing at all. The gate is one rule; the absent case is each "
                + "screen's own drawing of it.")

        assertTest(
            DeviceSettingsView.lastSyncText(nil) == ActivityFigure.dash,
            "A strap that has never delivered a sample draws `—`. The producer is the newest row in "
                + "`biometric_samples`, which holds 0 rows in every database on this machine — so this is "
                + "what the page draws here, and it is an honest absence rather than a bug. It populates "
                + "the moment a strap is connected and writes its first sample.")
        // Asserted as a *property* rather than as a literal, on §11's and §13's rule: a hardcoded format
        // string is a test that fails on someone else's machine. The mockup's `08/22` is deliberately not
        // reproduced — a literal `MM/dd` is US-only — so the figure is composed from the app's two
        // locale-aware formatters and this checks it reaches both of them.
        let syncInstant = Date(timeIntervalSince1970: 1_755_889_140)
        let syncText = DeviceSettingsView.lastSyncText(syncInstant)
        assertTest(
            syncText != ActivityFigure.dash
                && syncText.contains(syncInstant.formattedShortDate())
                && syncText.contains(syncInstant.formattedHourMinute()),
            "A stored instant renders as its own short date and clock time — `\(syncText)`. Both halves "
                + "come from the app's existing formatters rather than a literal pattern, so the figure "
                + "moves with the device's locale instead of breaking in it.")

        // ---- The ADVANCED tab's fact row: three marks, and one default that must never print ----
        //
        // The row is the reference's, carrying three facts where the reference draws two. `SIGNAL` is the
        // addition and its justification is a producer rather than a preference: firmware has none at all
        // and the device identifier has none until a strap is discovered, so a row built to the reference's
        // two would be two permanent dashes with this app's one live diagnostic deleted from the page it
        // belongs on.
        //
        // What is assertable is the **value** each column draws. The marks, the stacking and the
        // middle-truncation are drawings and this runner has no renderer — §15's caveat about its bars
        // applies verbatim.
        assertTest(
            DeviceSettingsView.DeviceFact.allCases.map(\.label) == ["DEVICE ID", "FIRMWARE", "SIGNAL"],
            "The fact row draws DEVICE ID, FIRMWARE and SIGNAL in that order — the reference's own left-to-"
                + "right order with SIGNAL appended. `allCases` is the enum's order, so this is the "
                + "assertion that fails if a case is renamed, dropped or reordered.")
        assertTest(
            DeviceSettingsView.DeviceFact.allCases.allSatisfy { !$0.symbol.isEmpty },
            "Every fact carries a non-empty SF Symbol name. **A wrong symbol name is not an error** — it "
                + "draws an empty chip, which is invisible to the compiler and to any screenshot of a "
                + "different row, so this and `ActivityMenu`'s matching assertion are the only things in the "
                + "repo that can see a typo. What it cannot see is the deployment target: a name introduced "
                + "in iOS 18 resolves here and draws nothing on a 17.0 device, because the runner is a macOS "
                + "binary whose own symbol catalogue is the newest OS on the machine.")
        assertTest(
            Set(DeviceSettingsView.DeviceFact.allCases.map(\.symbol)).count
                == DeviceSettingsView.DeviceFact.allCases.count,
            "All three marks are distinct. Three columns drawing one glyph reads as one fact repeated "
                + "rather than as a row of three, and it satisfies the non-empty check above.")
        assertTest(
            DeviceSettingsView.DeviceFact.deviceId.symbol == StrapMark.symbol,
            "DEVICE ID's mark reads `StrapMark.symbol` rather than naming `capsule.portrait` a second time, "
                + "so the app keeps one definition of the strap's mark — the same rule that has `StrapGlyph` "
                + "shared between Home's badge and this page. This fails if the literal is retyped here.")

        // The device identifier is the one fact with a real producer on a discovered strap: it is
        // `peripheral.identifier.uuidString`, written in `didDiscover` and the key the model choice is
        // stored against — so it names the strap rather than describing it.
        let factStrap = WhoopDevice(
            id: "E1A2B3C4-0000-1111-2222-5F60788099AA",
            batteryPercentage: 62,
            connectionState: .connected,
            signalStrengthRssi: -71)
        assertTest(
            DeviceSettingsView.factValue(.deviceId, device: factStrap) == factStrap.id,
            "A discovered strap's DEVICE ID is its own peripheral identifier — the real producer, and the "
                + "only fact in the row that is both present and about a specific strap.")

        // **The firmware pair is the one that keeps a written-down number off the screen while letting a
        // real one on.** The entity's default literal `"41.14.2.0"` is gone, so an unread version is
        // `nil` and the dash means *not read yet*; a version the strap reported through DIS `2A26` is
        // printed as it arrived. Asserting only the dash would pass for a page that never printed a real
        // firmware either, and asserting only the reading would pass for a page that printed the default.
        assertTest(
            factStrap.firmwareVersion == nil
                && DeviceSettingsView.factValue(.firmware, device: factStrap) == ActivityFigure.dash,
            "FIRMWARE is `—` on a strap whose Device Information Service has not answered yet. The dash "
                + "is the honest answer, and it is informative rather than apologetic: the clock-set "
                + "payload is firmware-specific and a wrong-length set is accepted but never latched.")
        let readStrap = factStrap.updating(firmwareVersion: "41.17.6.0")
        assertTest(
            DeviceSettingsView.factValue(.firmware, device: readStrap) == "41.17.6.0",
            "…and a version the strap reported is printed **verbatim** rather than gated away: the field "
                + "is now filled by the DIS read, and a page that kept returning the dash would make that "
                + "read reach no screen at all")
        assertTest(
            DeviceSettingsView.factValue(.firmware, device: factStrap.updating(firmwareVersion: ""))
                == ActivityFigure.dash,
            "…while an empty string draws the dash, not a blank: `DeviceInformationPayload` refuses an "
                + "empty read before it reaches the entity, and the guard here keeps a hand-built device "
                + "from putting empty space in a column titled FIRMWARE")

        // **The `-65` trap, and this assertion is the reason the gate exists at all.**
        // `WhoopBLEManager.startScanning` builds its placeholder as
        // `WhoopDevice(id: "", name: "Scanning...", connectionState: .scanning)` — omitting every argument
        // it can, including `signalStrengthRssi`, whose entity default is `-65`. So during a scan there is
        // an object in hand carrying a plausible-looking RSSI for a strap that has not been found. It is the
        // *only* such object: `resolvedDevice` passes `fallback?.signalStrengthRssi` explicitly, so a
        // device built with no fallback gets `nil` and not the default. The empty identifier is what
        // separates them.
        let scanningPlaceholder = WhoopDevice(id: "", name: "Scanning...", connectionState: .scanning)
        assertTest(
            scanningPlaceholder.signalStrengthRssi == -65
                && DeviceSettingsView.factValue(.signal, device: scanningPlaceholder) == ActivityFigure.dash,
            "The scanning placeholder carries the entity's defaulted `-65` RSSI and the row withholds it. "
                + "**This is the pair that fails if the identifier gate is dropped**: the first half proves "
                + "the fabricated-looking value is really on the object, and the second proves it does not "
                + "reach the screen. A row that printed it would show `-65 dBm` — a confident signal reading "
                + "for a strap that has not been found, which is the discovery-`100` battery defect wearing "
                + "a different unit.")
        assertTest(
            DeviceSettingsView.factValue(.deviceId, device: scanningPlaceholder) == ActivityFigure.dash,
            "…and the same placeholder draws no device identifier either, from the same gate and for the "
                + "same reason: `id` is the empty string it was constructed with, and a column titled "
                + "DEVICE ID holding blank space is worse than one holding the app's word for no reading.")
        assertTest(
            DeviceSettingsView.factValue(.signal, device: factStrap) == "-71 dBm",
            "A discovered strap's SIGNAL is its own advertisement RSSI, in dBm. **It is a discovery-time "
                + "reading and the page says so**: the value comes from `didDiscover` and nothing refreshes "
                + "it while connected, so it describes the moment the strap was found rather than the link's "
                + "quality now.")
        assertTest(
            DeviceSettingsView.DeviceFact.allCases.allSatisfy {
                DeviceSettingsView.factValue($0, device: nil) == ActivityFigure.dash
            },
            "With no strap object at all, every fact in the row draws `—`. Not `0`, and not an empty "
                + "column: the dash is this app's one word for *nothing was measured*, and a fact row on a "
                + "fresh install is the state this covers.")

        // **`unpair()` is not asserted here, and saying so is the point rather than an omission.** Its whole
        // behaviour is `ManageBLEConnectionUseCase.disconnect()` → `WhoopBLEManager.cancelPeripheralConnection`,
        // and reaching that requires a `CBCentralManager` — which raises a system Bluetooth prompt mid-run,
        // the reason `CLAUDE.md` gives for the strap-model precedence rule living in a `public static` rather
        // than behind a manager. So what covers the button is the two things around it: its **gate** is
        // `DeviceViewModel.isConnected`, whose underlying `connectionState` is asserted across all six cases
        // above, and its **destination** is the disconnect path this app already had. What is not covered is
        // that the tap does anything, and the reader should read that as *unverified* rather than as *tested*.

        // ---- Home's badge: the connection dot's rule, which is the whole of what is assertable ----
        //
        // The dot is a drawing and this runner has no renderer, so what is covered is the **value the
        // drawing reads** rather than the dot: `WhoopConnectionState.isLinked` and the `linkColor` derived
        // from it, in `Presentation/DesignSystem/WhoopConnectionState+Extensions.swift`. The same caveat
        // §15 attaches to its bars applies here — a passing run is evidence about the rule and not about
        // the picture, and the dot's size, position and knockout ring are the user's to check on a screen.
        let linkedStates = connectionStates.filter(\.isLinked)
        assertTest(
            linkedStates == [.connected, .syncing],
            "Exactly two of the six connection states are a live link: `.connected`, and `.syncing`, which "
                + "is a connected strap draining its history. The other four are not, and neither is `nil` "
                + "— Home reads no strap object at all as `.disconnected`, where this arm already lands. "
                + "`.syncing` is the arm that makes the rule worth asserting rather than assuming: a dot "
                + "that read *connected* and *everything else* would draw red beside the words "
                + "`SYNCING HISTORY`, which is the app calling a working strap absent. Note that neither "
                + "`.syncing` nor `.error` is constructed anywhere in this build — `WhoopBLEManager` "
                + "assigns the other four only — so both arms are unreachable today and are held by this "
                + "assertion rather than by a screen.")
        assertTest(
            linkedStates.allSatisfy { $0.linkColor == Theme.recoveryGreen },
            "The dot is green for a linked strap — `.connected` and `.syncing` — which is the arm "
                + "unchanged from the rule this replaced.")
        assertTest(
            connectionStates.filter { $0 == .disconnected }.allSatisfy { $0.linkColor == Theme.recoveryYellow },
            "…and yellow for `.disconnected`, the \"stale connected\" state: a strap that was linked and "
                + "is no longer is a warning rather than a failure. **This is the change** — the two-arm "
                + "rule this replaced drew `.disconnected` in red, and the user corrected it to yellow.")
        assertTest(
            connectionStates.filter { [.scanning, .connecting, .error].contains($0) }
                .allSatisfy { $0.linkColor == Theme.recoveryRed },
            "…and red stays for `.scanning`, `.connecting` and `.error` — hunting for a strap, or a link "
                + "that failed, is neither there nor stale. The three arms are the whole of the rule: "
                + "green linked, yellow stale, red not-there-yet.")

        // ---- The charging bolt, and the dot it may and may not replace ----
        //
        // `StrapEventDecoder` maps the strap's events 7/8 to `.chargingOn`/`.chargingOff`, which are
        // the only writers of `WhoopDevice.isCharging`; the battery characteristic carries no charging
        // flag, so this is the whole provenance. What a renderer would show is not assertable here —
        // the same caveat the dot's block states — so what is pinned is **when** the bolt is drawn.
        assertTest(
            connectionStates.allSatisfy {
                StrapLinkBadge.showsCharging(isCharging: true, state: $0) == $0.isLinked
            },
            "A charging strap draws the bolt only while it is **linked** — `.connected` or `.syncing`. "
                + "The dot's other job is to say the link is gone, so a charging bolt must not stand in "
                + "for a disconnected strap's yellow dot; the charging state survives that disconnect "
                + "and reappears with the bolt when the link returns.")
        assertTest(
            connectionStates.allSatisfy {
                !StrapLinkBadge.showsCharging(isCharging: false, state: $0)
            },
            "…and a strap that has never reported charging draws the dot in every state, so the bolt is "
                + "a reading rather than a default.")
        assertTest(
            !StrapLinkBadge.chargingSymbol.isEmpty
                && StrapLinkBadge.chargingSymbol == "bolt.fill",
            "The bolt's symbol is the one the badge names — a wrong name draws an empty badge, which "
                + "no build and no screenshot of another screen can see")
        assertTest(
            StrapLinkBadge.chargingColor == Theme.recoveryYellow,
            "The bolt is drawn in the same yellow the disconnected dot uses — borrowed rather than given "
                + "a token of its own, for `linkColor`'s reason")
        assertTest(
            StrapLinkBadge.chargingDiameter > StrapLinkBadge.dotDiameter,
            "The charging badge is larger than the dot, because the bolt needs a frame inside the "
                + "`StrapGlyph` knockout ring — at `dotDiameter` its tips would meet the ring")

        // ── The dot's three bands ─────────────────────────────────────────────────────────────────
        //
        // WHOOP publishes one percentage→colour scale, and it is the wireless PowerPack's: green at
        // 50–100, yellow at 20–49, red below 20. The sensor itself publishes only five red flashes
        // below 5%. These assertions pin the boundaries, the colour each band draws, and the fact
        // that no reading keeps the *link* colour rather than inventing a full battery.
        for (percentage, expected) in [(100, BatteryBand.healthy), (50, .healthy), (49, .low),
                                       (20, .low), (19, .critical), (0, .critical),
                                       (150, .healthy), (-5, .critical)] {
            assertTest(
                BatteryBand.band(for: percentage) == expected,
                "\(percentage)% is \(expected) — 50 is the green floor and 20 the red one, both "
                    + "inclusive, exactly as WHOOP writes the PowerPack's ranges")
        }
        assertTest(
            BatteryBand.healthy.color == Theme.recoveryGreen
                && BatteryBand.low.color == Theme.recoveryYellow
                && BatteryBand.critical.color == Theme.recoveryRed,
            "Each band draws the app's three verdict tokens — one mapping, read by the badge")
        assertTest(
            StrapLinkBadge.dotColor(band: .critical, state: .connected) == Theme.recoveryRed,
            "…and a measured band outranks the link colour, so a linked strap at 9% draws red: the "
                + "dot is about the charge, and the figure beside it says the percentage")
        assertTest(
            StrapLinkBadge.dotColor(band: nil, state: .disconnected)
                == WhoopConnectionState.disconnected.linkColor,
            "…while no reading keeps the link colour — a disconnected strap has no charge to report, "
                + "and a red dot there would read as a dead strap rather than an absent reading")
        assertTest(
            WhoopDevice(id: "strap", isCharging: false).updating(isCharging: true).isCharging
                && !WhoopDevice(id: "strap", isCharging: true).updating(isCharging: false).isCharging,
            "The device's charging flag moves both ways through `updating`, so an unplug reappears as "
                + "the dot rather than a bolt that can only ever be turned on")

        // ---- The absent row, and the strap the page is actually connected to ----

        // **A connected peripheral stops advertising.** Reopening the Device page starts a fresh
        // discovery session, so the chosen strap — the one the hero above calls CONNECTED — is not in
        // `discoveredStraps`; the absent row used to draw "Not in range" for it, with the footer
        // insisting the app kept scanning for a strap it was holding. The rule now treats a held or
        // forming link as present, while a disconnected current device still answers the row.
        let chosen = StrapSelection(id: "strap-a", name: "Whoop Life")
        assertTest(
            DeviceViewModel.absentSelection(
                selected: chosen, discoveredIds: ["strap-a"], currentDevice: nil) == nil,
            "A chosen strap in the discovery list is not the absent row")
        assertTest(
            DeviceViewModel.absentSelection(
                selected: chosen, discoveredIds: [], currentDevice: nil) == chosen,
            "…and one nowhere in range is, with its remembered name")
        assertTest(
            DeviceViewModel.absentSelection(
                selected: chosen, discoveredIds: [],
                currentDevice: WhoopDevice(id: "strap-a", connectionState: .connected)) == nil,
            "The connected strap is not 'not in range' even though it stopped advertising")
        for state in [WhoopConnectionState.connecting, .syncing, .error] {
            assertTest(
                DeviceViewModel.absentSelection(
                    selected: chosen, discoveredIds: [],
                    currentDevice: WhoopDevice(id: "strap-a", connectionState: state)) == nil,
                "…and a \(state.rawValue.lowercased()) link still counts as present")
        }
        assertTest(
            DeviceViewModel.absentSelection(
                selected: chosen, discoveredIds: [],
                currentDevice: WhoopDevice(id: "strap-a", connectionState: .scanning)) == chosen,
            "A scanning device with no link does not hide an absent strap")
        assertTest(
            DeviceViewModel.absentSelection(
                selected: chosen, discoveredIds: [],
                currentDevice: WhoopDevice(id: "strap-a", connectionState: .disconnected)) == chosen,
            "…while a disconnected current device is exactly the out-of-range row's case")
        assertTest(
            DeviceViewModel.absentSelection(
                selected: chosen, discoveredIds: [],
                currentDevice: WhoopDevice(id: "strap-b", connectionState: .connected)) == chosen,
            "Another strap being connected does not make the chosen one present")
        assertTest(
            DeviceViewModel.absentSelection(
                selected: nil, discoveredIds: [], currentDevice: nil) == nil,
            "No choice means no absent row")
    }
}
