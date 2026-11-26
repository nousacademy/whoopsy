import Foundation

/// The primitives a text-only SRV session sorts its impressions into.
///
/// **Four categories and one answer each**, which is the protocol's own split: texture, density,
/// motion and thermal are the raw sensory dynamics a viewer is supposed to report before the mind
/// reaches for an object. The options are the words the session draws as chips, and they are stored in
/// lowercase so a selection compares to a ground-truth profile by `==`.
public enum SRVPrimitive: String, CaseIterable, Identifiable, Sendable {
    case texture
    case density
    case motion
    case thermal

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .texture: return "Texture"
        case .density: return "Density"
        case .motion: return "Motion"
        case .thermal: return "Thermal"
        }
    }

    public var options: [String] {
        switch self {
        case .texture: return ["hard", "soft", "granular", "fluid", "gaseous"]
        case .density: return ["solid", "hollow", "dense", "porous"]
        case .motion: return ["static", "rotating", "ascending", "oscillating", "flowing"]
        case .thermal: return ["cold", "warm", "ambient", "radiating"]
        }
    }
}

/// The payload behind a coordinate pointer: what the session unmasks at the end.
///
/// **A local archetype rather than a claim about a real place.** The coordinates the session draws are
/// pseudo-random — see `SRVTargetMath` — and this description is the target the exercise asks the
/// viewer to describe without naming. Nothing here is a measurement and nothing leaves the phone.
public struct SRVGroundTruth: Equatable, Sendable {
    public let name: String
    public let detail: String
    /// One answer per primitive, keyed by `SRVPrimitive.rawValue`, all lowercase — the same spellings
    /// the session's chips offer, so a match is an equality rather than a normalisation.
    public let attributes: [String: String]

    public init(name: String, detail: String, attributes: [String: String]) {
        self.name = name
        self.detail = detail
        self.attributes = attributes
    }
}

/// One generated target: the pointer a viewer is given, the coordinates shown with it, and the payload
/// held back until the unmask.
public struct SRVTarget: Equatable, Sendable {
    /// The eight-character pointer, dashed after the fourth — `8F92-41A0`. It contains no coordinates;
    /// it is the name of the payload.
    public let pointer: String
    public let xKpc: Double
    public let yKpc: Double
    public let zKpc: Double
    /// The epoch, as a fractional year — `2026.85`.
    public let epoch: Double
    public let groundTruth: SRVGroundTruth

    public init(
        pointer: String, xKpc: Double, yKpc: Double, zKpc: Double, epoch: Double,
        groundTruth: SRVGroundTruth
    ) {
        self.pointer = pointer
        self.xKpc = xKpc
        self.yKpc = yKpc
        self.zKpc = zKpc
        self.epoch = epoch
        self.groundTruth = groundTruth
    }
}
