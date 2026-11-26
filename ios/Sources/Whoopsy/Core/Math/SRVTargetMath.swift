import Foundation

/// Everything a text-only SRV session computes locally: the target, the match score, and the noun
/// check the summary runs before the unmask.
///
/// **No server and no network.** The pointer, the coordinates, the epoch and the ground-truth archetype
/// all come from one seed through a small deterministic generator, which is what makes a target
/// reproducible from its pointer alone and keeps the payload on the phone. The archetype pool is
/// bundled here rather than fetched: the exercise needs a target to describe, not a real one.
///
/// The type is pure, so the runner can pin its formats and its scoring with no clock and no database.
public enum SRVTargetMath {

    /// **SplitMix64**, chosen because it is a few lines, deterministic and good enough to spread one
    /// seed across the pointer, three coordinates and the archetype. Nothing here is cryptography —
    /// the pointer is a name, not a secret.
    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        /// A uniform double in `0..<1`.
        mutating func unit() -> Double {
            Double(next() >> 11) / Double(1 << 53)
        }
    }

    /// The archetype pool. Real-ish places, deliberately general: the session asks for primitive
    /// dynamics, so a target whose description is one sentence of material and motion is what the
    /// exercise can score against.
    public static let groundTruths: [SRVGroundTruth] = [
        SRVGroundTruth(
            name: "Basalt plain",
            detail: "A dark, level expanse of cooled lava, radiating heat after a long day.",
            attributes: ["texture": "hard", "density": "solid", "motion": "static", "thermal": "radiating"]),
        SRVGroundTruth(
            name: "Ice shelf",
            detail: "A thick sheet of ice over dark water, creaking and drifting at its edge.",
            attributes: ["texture": "hard", "density": "dense", "motion": "flowing", "thermal": "cold"]),
        SRVGroundTruth(
            name: "Dust storm",
            detail: "A wall of fine particles moving fast, erasing every hard edge behind it.",
            attributes: ["texture": "granular", "density": "porous", "motion": "flowing", "thermal": "ambient"]),
        SRVGroundTruth(
            name: "Gas cloud",
            detail: "A cold volume of gas with no surface, turning slowly around a brighter core.",
            attributes: ["texture": "gaseous", "density": "porous", "motion": "rotating", "thermal": "cold"]),
        SRVGroundTruth(
            name: "Orbital platform",
            detail: "A hard, hollow structure turning in place, its interior warmer than the void.",
            attributes: ["texture": "hard", "density": "hollow", "motion": "rotating", "thermal": "ambient"]),
        SRVGroundTruth(
            name: "Subsurface chamber",
            detail: "A closed pocket of still air under rock, its walls smooth and cold.",
            attributes: ["texture": "hard", "density": "hollow", "motion": "static", "thermal": "cold"]),
        SRVGroundTruth(
            name: "Desert mesa",
            detail: "A flat-topped rock rising above sand, holding the sun and releasing it at dusk.",
            attributes: ["texture": "hard", "density": "solid", "motion": "static", "thermal": "radiating"]),
        SRVGroundTruth(
            name: "Geothermal vent",
            detail: "A cracked opening in hot ground, granular debris rising with the steam.",
            attributes: ["texture": "granular", "density": "porous", "motion": "ascending", "thermal": "radiating"]),
        SRVGroundTruth(
            name: "Abyssal trench",
            detail: "A deep, fluid, high-pressure channel where the bottom moves like slow weather.",
            attributes: ["texture": "fluid", "density": "dense", "motion": "flowing", "thermal": "cold"]),
        SRVGroundTruth(
            name: "Crystalline formation",
            detail: "A hard, dense cluster of facets, motionless and cold, light breaking across it.",
            attributes: ["texture": "hard", "density": "dense", "motion": "static", "thermal": "cold"]),
        SRVGroundTruth(
            name: "Tidal shallows",
            detail: "Shallow warm water over soft sediment, rising and falling in a slow rhythm.",
            attributes: ["texture": "fluid", "density": "porous", "motion": "oscillating", "thermal": "warm"]),
        SRVGroundTruth(
            name: "High plateau",
            detail: "A broad, still, solid surface of thin cold air and low hard ground.",
            attributes: ["texture": "hard", "density": "solid", "motion": "static", "thermal": "cold"]),
    ]

    /// A target from a seed. **The same seed gives the same target**, which is what lets the unmask be
    /// a recomputation rather than a second store.
    public static func target(seed: UInt64, now: Date = Date()) -> SRVTarget {
        var generator = SplitMix64(state: seed)
        let pointer = pointer(from: generator.next())
        let x = coordinate(generator.unit(), range: 25)
        let y = coordinate(generator.unit(), range: 25)
        let z = coordinate(generator.unit(), range: 3)
        let epoch = epochFraction(of: now)
        let truth = groundTruths[Int(generator.next() % UInt64(groundTruths.count))]
        return SRVTarget(
            pointer: pointer, xKpc: x, yKpc: y, zKpc: z, epoch: epoch, groundTruth: truth)
    }

    /// A fresh seed for a session that is about to begin.
    public static func makeTarget(now: Date = Date()) -> SRVTarget {
        target(seed: UInt64.random(in: .min ... .max), now: now)
    }

    /// The eight-character pointer, dashed after the fourth: four hex pairs from one draw.
    public static func pointer(from value: UInt64) -> String {
        let digits = String(format: "%08X", UInt32(truncatingIfNeeded: value))
        let index = digits.index(digits.startIndex, offsetBy: 4)
        return digits[..<index] + "-" + digits[index...]
    }

    private static func coordinate(_ unit: Double, range: Double) -> Double {
        (unit * 2 - 1) * range
    }

    /// The fractional year, so the display's `T` is a clock rather than a second coordinate. Computed
    /// in UTC through the day of the year, which keeps it a fact about the instant.
    public static func epochFraction(of date: Date, calendar: Calendar = .current) -> Double {
        let year = calendar.component(.year, from: date)
        // `ordinality` rather than `.dayOfYear`: the latter is iOS 18 / macOS 15 and this app's
        // deployment target is 17, where the ordinality of a day within a year is the same answer.
        let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let days = calendar.range(of: .day, in: .year, for: date)?.count ?? 365
        return Double(year) + Double(day - 1) / Double(days)
    }

    /// The coordinate line the cue draws — `[X: -14.22 kpc | Y: +08.91 kpc | Z: -01.04 kpc | T: 2026.85]`.
    /// Signed and zero-padded to two whole digits, so a column of them reads as one table.
    public static func coordinateText(_ target: SRVTarget) -> String {
        "[X: \(signed(target.xKpc)) kpc | Y: \(signed(target.yKpc)) kpc | "
            + "Z: \(signed(target.zKpc)) kpc | T: \(String(format: "%.2f", target.epoch))]"
    }

    private static func signed(_ value: Double) -> String {
        String(format: "%+06.2f", value)
    }

    /// How many of the selected primitives the ground truth shares, `0...1`, or `nil` when nothing was
    /// selected — an unplayed session has no score rather than a zero.
    public static func matchScore(
        selection: [String: String], groundTruth: SRVGroundTruth
    ) -> Double? {
        let chosen = selection.filter { groundTruth.attributes[$0.key] != nil }
        guard !chosen.isEmpty else { return nil }
        let matches = chosen.filter { groundTruth.attributes[$0.key] == $0.value }.count
        return Double(matches) / Double(chosen.count)
    }

    /// The words in a summary that look like the object naming the protocol forbids.
    ///
    /// **A noun check, not a taxonomy.** The exercise asks the viewer to stay at primitive dynamics;
    /// any noun in the advanced fields is a sign the mind has named something, and the prompt is to
    /// reduce it. `NSLinguisticTagger` runs on-device, so this stays local like the rest of the
    /// session. The check is a prompt rather than a gate: the protocol's answer to an analytic overlay
    /// is to notice it, not to be blocked by it.
    public static func highLevelNouns(in text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tagger = NSLinguisticTagger(tagSchemes: [.lexicalClass], options: 0)
        tagger.string = trimmed
        var nouns: [String] = []
        let range = NSRange(location: 0, length: (trimmed as NSString).length)
        tagger.enumerateTags(
            in: range, unit: .word, scheme: .lexicalClass,
            options: [.omitWhitespace, .omitPunctuation]
        ) { tag, tokenRange, _ in
            guard tag == .noun else { return }
            nouns.append((trimmed as NSString).substring(with: tokenRange))
        }
        return nouns
    }
}
