import Foundation
import Whoopsy

// MARK: - 23. The strap choice

/// The second half of §23: which discovered strap an automatic scan may link to, how the Device
/// page's list is ordered, and the one value the choice is stored as.
///
/// **What this cannot show is the radio.** `startDiscovery`, `didDiscover`, `didConnect` and the
/// switch between two straps are CoreBluetooth callbacks, and the runner cannot raise one —
/// constructing a `CBCentralManager` opens the system Bluetooth prompt mid-run, which is the same
/// reason `ReconnectPolicy` is a value-typed function. So the rules are asserted here and the
/// manager only applies them; the wire behavior is verified on a device.
enum StrapSelectionPolicyTests {
    static func run() async throws {
        func strap(
            _ id: String,
            name: String = "Strap",
            rssi: Int?,
            state: WhoopConnectionState = .disconnected
        ) -> WhoopDevice {
            WhoopDevice(
                id: id, name: name, connectionState: state, signalStrengthRssi: rssi)
        }

        // ── Which strap an automatic scan may adopt ────────────────────────────────────────────
        //
        // This is the rule the whole feature turns on. With no choice the app behaves as it did
        // before there was one; with a choice it is a **filter**, and a chosen strap that is absent
        // yields no target at all rather than the nearest other band.
        assertTest(
            StrapSelectionPolicy.connectTarget(preferredId: nil, discoveredIds: []) == nil,
            "With no choice and nothing heard there is no target — the scan keeps listening")
        assertTest(
            StrapSelectionPolicy.connectTarget(preferredId: nil, discoveredIds: ["A", "B"]) == "A",
            "…and with no choice the first id is the target, which is the strongest strap because "
                + "the caller hands the list in `ordered` form")
        assertTest(
            StrapSelectionPolicy.connectTarget(preferredId: "B", discoveredIds: ["A", "B"]) == "B",
            "A stored choice is adopted when it is in range, even when it is not the strongest")
        assertTest(
            StrapSelectionPolicy.connectTarget(preferredId: "B", discoveredIds: ["A", "C"]) == nil,
            "**A chosen strap that is absent is never replaced by one that is in range** — nil is "
                + "the answer, and the scan keeps waiting")
        assertTest(
            StrapSelectionPolicy.connectTarget(preferredId: "B", discoveredIds: []) == nil,
            "…including when nothing at all has been heard yet")

        // ── The session's list ────────────────────────────────────────────────────────────────
        //
        // One row per peripheral, not one per advertisement. A second advertisement is newer
        // information about the same strap and replaces its row; two rows a tap would connect to
        // the same way would make a choice ambiguous.
        let first = strap("A", rssi: -70)
        let stronger = strap("A", rssi: -55)
        let mergedOne = StrapSelectionPolicy.merged([first], with: stronger)
        assertTest(
            mergedOne.count == 1 && mergedOne.first?.signalStrengthRssi == -55,
            "A re-advertisement replaces its strap's row rather than appending a second one")
        let mergedTwo = StrapSelectionPolicy.merged([first], with: strap("B", rssi: -80))
        assertTest(
            mergedTwo.count == 2,
            "…while a different strap is a second row")

        // Ordering is the chosen strap first, then the stronger signal. RSSI is negative, so the
        // greater number is the stronger radio.
        let weak = strap("weak", rssi: -80)
        let strong = strap("strong", rssi: -40)
        assertTest(
            StrapSelectionPolicy.ordered([weak, strong], selectedId: nil).map(\.id)
                == ["strong", "weak"],
            "Without a choice the stronger signal leads")
        assertTest(
            StrapSelectionPolicy.ordered([weak, strong], selectedId: "weak").map(\.id)
                == ["weak", "strong"],
            "…and the chosen strap leads even at the weaker signal, because it is what the page is "
                + "about and what the reader is looking for")
        let measured = strap("measured", rssi: -80)
        let unmeasured = strap("unmeasured", rssi: nil)
        assertTest(
            StrapSelectionPolicy.ordered([measured, unmeasured], selectedId: nil).map(\.id)
                == ["measured", "unmeasured"],
            "A strap whose signal this phone did not measure sorts below every strap it did — a "
                + "missing RSSI is not a strong one")
        let namedB = strap("b", name: "Same", rssi: -60)
        let namedA = strap("a", name: "Same", rssi: -60)
        assertTest(
            StrapSelectionPolicy.ordered([namedB, namedA], selectedId: nil).map(\.id) == ["a", "b"],
            "Equal signal and equal name fall back to the identifier, so two identical scans cannot "
                + "reorder the list under the reader's finger")

        assertTest(
            StrapSelectionPolicy.connectTarget(
                preferredId: nil,
                discoveredIds: StrapSelectionPolicy.ordered([weak, strong], selectedId: nil)
                    .map(\.id)) == "strong",
            "The first-run answer reads the same ordering the page draws, so the strap the list "
                + "shows first is the one an automatic scan adopts")

        // ── The stored choice ─────────────────────────────────────────────────────────────────
        //
        // `UserDefaults` rather than a table, one JSON value rather than a map. These assertions
        // are the round trip a relaunch depends on.
        let suite = "org.whoopsy.tests.strapSelection.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suite) {
            defaults.removePersistentDomain(forName: suite)
            let store = UserDefaultsStrapSelectionRepository(defaults: defaults)
            let empty = await store.selectedStrap()
            assertTest(
                empty == nil,
                "A store nothing was written to has **no choice**, not a default strap")
            let selection = StrapSelection(id: "A", name: "Strap")
            await store.setSelectedStrap(selection)
            let readBack = await store.selectedStrap()
            assertTest(
                readBack == selection,
                "…and a written choice reads back identically, identifier and name")
            await store.setSelectedStrap(nil)
            let cleared = await store.selectedStrap()
            assertTest(
                cleared == nil,
                "…while clearing removes it, so `nil` keeps meaning *never chosen*")
            defaults.removePersistentDomain(forName: suite)
        } else {
            assertTest(false, "Could not create the suite-name UserDefaults for the selection test")
        }
    }
}
