import Foundation

/// The two optional tags a receptive entry can carry about where energy was felt, and which way it went.
///
/// ## Why these are enums and not free text
///
/// The point and the direction are the two questions a dream log can answer without prose: **which of
/// the seven** and **which way**. A note can say both and does — the owner's own log reports a third
/// eye feeding the root, a box of energy at the base of the spine, a lower centre "off the charts"
/// while the upper two sat quiet — but prose cannot be counted across entries. Two closed vocabularies
/// can be, and they are the ones `docs/ENERGY_GUIDE.md` already draws: the column's seven vortices and
/// the three directions a current is described as moving in.
///
/// **A closed set is also an absence rule.** An entry with no tag is an entry whose owner said nothing
/// about where or which way, which is the ordinary case; `nil` is that answer and no enum case means
/// *unknown*. Nothing here defaults, and nothing is derived.
///
/// **These are the owner's own report, not a measurement.** No figure on any screen is computed from
/// either, and the Energy tab — which reads nothing — is still the page this vocabulary belongs to.
/// The tags live on the entry so the log can be read back; they do not score it.
public enum EnergyPoint: String, CaseIterable, Identifiable, Sendable {
    case crown
    case brow
    case throat
    case heart
    case solarPlexus = "solar_plexus"
    case sacral
    case root

    public var id: String { rawValue }

    /// The word the sheet's chips draw and the entry stores. "Solar plexus" is two words in the
    /// catalogue's own vocabulary (`docs/ENERGY_GUIDE.md`'s vortex table), and the raw value keeps the
    /// underscore so a stored row is a stable identifier rather than a display string.
    public var title: String {
        switch self {
        case .crown: return "Crown"
        case .brow: return "Brow"
        case .throat: return "Throat"
        case .heart: return "Heart"
        case .solarPlexus: return "Solar plexus"
        case .sacral: return "Sacral"
        case .root: return "Root"
        }
    }
}

/// Which way the noticed energy felt like it was going: into the body, out of it, or round it.
///
/// **Three cases rather than two**, because the log already uses all three — the incoming current at
/// the crown, the outflow at the palms, and the circulating pair that the symbolic synthesis draws
/// across the torso. A fourth case would be a direction the guide does not have.
public enum EnergyDirection: String, CaseIterable, Identifiable, Sendable {
    case entering
    case leaving
    case circulating

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .entering: return "Entering"
        case .leaving: return "Leaving"
        case .circulating: return "Circulating"
        }
    }
}
