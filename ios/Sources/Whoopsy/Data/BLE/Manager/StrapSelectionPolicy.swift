import Foundation

/// The two rules a discovery list needs, as values the suite can drive.
///
/// **Everything else about choosing a strap is a CoreBluetooth callback**, and the runner cannot
/// raise one — constructing a `CBCentralManager` opens the system Bluetooth prompt mid-run. So the
/// decisions that can be wrong are written here, beside `ReconnectPolicy` and `KeepAlivePolicy`, and
/// the manager only applies them. §23 pins them.
public enum StrapSelectionPolicy {

    /// Which discovered strap an **automatic** scan may connect to.
    ///
    /// **A stored choice is a filter, not a preference.** With a chosen strap the answer is that
    /// strap or nothing: a chosen strap that is not in range must not be quietly replaced by
    /// whichever other strap happens to be nearby. That is the difference between an app that
    /// follows its owner's instruction and one that links to a stranger's band on the train.
    ///
    /// With no choice — a fresh install, or a store this build could not read — the first discovered
    /// id is the answer, which is the behavior the app had before there was a choice at all. The
    /// caller then records that first link as the choice, so the next launch targets it first rather
    /// than re-deciding from radio order.
    ///
    /// - Parameters:
    ///   - preferredId: The stored choice, or `nil` when the user has never chosen.
    ///   - discoveredIds: The current session's straps, **strongest signal first** — so the
    ///     no-preference answer is stable against equal input rather than dictionary order.
    public static func connectTarget(preferredId: String?, discoveredIds: [String]) -> String? {
        guard let preferredId else { return discoveredIds.first }
        return discoveredIds.contains(preferredId) ? preferredId : nil
    }

    /// One advertisement folded into the session's list, replacing any earlier row for that strap.
    ///
    /// **Keyed on the peripheral identifier**, which is what a connect is addressed to. A second
    /// advertisement is newer information about the same strap — its signal may have moved — so it
    /// replaces the row rather than appending a duplicate. The list never holds two rows a tap would
    /// connect to the same way.
    public static func merged(_ existing: [WhoopDevice], with device: WhoopDevice) -> [WhoopDevice] {
        var byId = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        byId[device.id] = device
        return Array(byId.values)
    }

    /// The order the Device page draws, and the order `connectTarget` reads a first-run answer from.
    ///
    /// **The chosen strap first**, because it is the one the page is about and the one a reader is
    /// looking for. Then strongest signal first (`RSSI` is negative, so the greater number is the
    /// stronger radio), then name, then identifier — the last two only so equal-strength lists do
    /// not reorder themselves between two identical scans.
    ///
    /// A strap with no RSSI sorts below every strap that has one rather than being assigned a
    /// plausible `-65`: an advertisement this app did not measure a signal for is not a strong one.
    public static func ordered(_ devices: [WhoopDevice], selectedId: String?) -> [WhoopDevice] {
        devices.sorted { lhs, rhs in
            let lhsSelected = selectedId != nil && lhs.id == selectedId
            let rhsSelected = selectedId != nil && rhs.id == selectedId
            if lhsSelected != rhsSelected { return lhsSelected }

            let lhsRssi = lhs.signalStrengthRssi ?? Int.min
            let rhsRssi = rhs.signalStrengthRssi ?? Int.min
            if lhsRssi != rhsRssi { return lhsRssi > rhsRssi }

            if lhs.name != rhs.name {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }
}
