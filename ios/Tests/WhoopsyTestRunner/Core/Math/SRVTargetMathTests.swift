import Foundation
import Whoopsy

// MARK: - 29. The SRV session's target, its match score and its noun check

/// §29's body: the three pure rules a text-only SRV session runs before a target is written down.
///
/// The session itself is a set of screens with text fields; what can be pinned is the generator's
/// determinism and formats, the scoring's denominator, and the noun check that prompts a viewer back
/// to primitive descriptions. None of it is a measurement, which is why nothing here asserts a target
/// is *real*.
enum SRVTargetMathTests {
    static func run() async throws {
        // ---- The pointer and the coordinates ----

        assertTest(
            SRVTargetMath.pointer(from: 0x8F92_41A0) == "8F92-41A0",
            "A pointer is eight upper-case hex digits with a dash after the fourth, which is the shape "
                + "the session shows (\(SRVTargetMath.pointer(from: 0x8F92_41A0)))")

        let seed: UInt64 = 0xDEAD_BEEF_1234_5678
        let first = SRVTargetMath.target(seed: seed, now: Date(timeIntervalSince1970: 1_700_000_000))
        let again = SRVTargetMath.target(seed: seed, now: Date(timeIntervalSince1970: 1_700_000_000))
        assertTest(
            first == again,
            "One seed gives one target, so the unmask can recompute the payload rather than store a "
                + "second copy")

        assertTest(
            abs(first.xKpc) <= 25 && abs(first.yKpc) <= 25 && abs(first.zKpc) <= 3
                && (2_023...2_027).contains(first.epoch),
            "…and its coordinates sit in the ranges the display claims — 25 kpc in the plane, 3 kpc "
                + "above it, and a fraction of a year in T "
                + "(\(SRVTargetMath.coordinateText(first)))")

        assertTest(
            SRVTargetMath.groundTruths.contains(first.groundTruth)
                && SRVTargetMath.groundTruths.count == 12,
            "…and its payload is one of the bundled archetypes (\(SRVTargetMath.groundTruths.count))")

        let placed = SRVTarget(
            pointer: "8F92-41A0", xKpc: -14.221, yKpc: 8.914, zKpc: -1.041, epoch: 2_026.85,
            groundTruth: SRVTargetMath.groundTruths[0])
        assertTest(
            SRVTargetMath.coordinateText(placed)
                == "[X: -14.22 kpc | Y: +08.91 kpc | Z: -01.04 kpc | T: 2026.85]",
            "The coordinate line is signed, two decimals and zero-padded to the reference's shape "
                + "(\(SRVTargetMath.coordinateText(placed)))")

        assertTest(
            SRVTargetMath.highLevelNouns(in: "A space station above a dark mountain")
                .map { $0.lowercased() }.contains("station"),
            "The noun check sees the object a summary named")

        assertTest(
            SRVTargetMath.highLevelNouns(in: "   ") == [],
            "…and an empty field names nothing")

        // ---- The score ----

        let truth = SRVTargetMath.groundTruths[0]
        assertTest(
            SRVTargetMath.matchScore(selection: truth.attributes, groundTruth: truth) == 1,
            "Selecting every primitive the truth holds scores one")

        assertTest(
            SRVTargetMath.matchScore(
                selection: ["texture": "soft", "density": "hollow"], groundTruth: truth) == 0,
            "…and none of them scores zero rather than being declined")

        let partial = SRVTargetMath.matchScore(
            selection: ["texture": "hard", "density": "hollow"], groundTruth: truth)
        assertTest(
            partial == 0.5,
            "…while one of two is one half, over the primitives the viewer actually selected "
                + "(\(partial.map { String($0) } ?? "nil"))")

        assertTest(
            SRVTargetMath.matchScore(selection: [:], groundTruth: truth) == nil,
            "…and a session that selected nothing has no score rather than a zero")
    }
}
