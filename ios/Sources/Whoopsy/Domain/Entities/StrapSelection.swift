import Foundation

/// The strap the user chose from the Device page's discovery list.
///
/// **Two fields, because a screen has to name a strap it cannot see.** `id` is CoreBluetooth's
/// peripheral identifier — the only thing a scan can match a strap against — and `name` is what the
/// strap advertised, kept so the Device page can draw the chosen strap as *not in range* rather than
/// silently forgetting it. Without the name the page could say *nothing is selected* over a link that
/// is only waiting for its owner to walk back into the room.
///
/// **The identifier is per-central and does not survive a reinstall.** CoreBluetooth mints it for
/// this phone and this app; a restore from a backup or a fresh install gives every strap a new one,
/// and the stored pair then names a peripheral nothing will ever advertise again. That is a state
/// the page must handle rather than a state the store may hide: the row says *not in range*, nothing
/// connects, and the user picks again. It is the same lifetime `UserDefaultsStrapModelRepository`'s
/// per-device model map has, and for the same reason — both are preferences about hardware, not
/// measurements.
public struct StrapSelection: Codable, Equatable, Sendable {
    /// The peripheral identifier, spelled exactly as `CBPeripheral.identifier.uuidString` is.
    public let id: String

    /// The name the strap advertised when it was chosen.
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
