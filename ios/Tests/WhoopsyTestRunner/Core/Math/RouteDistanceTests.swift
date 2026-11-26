import Foundation
import Whoopsy

// MARK: - The measured length of a route

/// `RouteDistance`'s simplification: a wander smaller than a GPS error is not distance, a corner is.
enum RouteDistanceTests {
    static func run() async throws {
        // Two fixes are a path already, and simplifying cannot remove an endpoint.
        assertTest(
            RouteDistance.simplifiedIndexes(along: []) == [],
            "An empty path has no indexes")
        assertTest(
            RouteDistance.simplifiedIndexes(along: [(51.5, -0.12)]) == [0],
            "One fix keeps its only index")
        assertTest(
            RouteDistance.simplifiedIndexes(along: [(51.5, -0.12), (51.51, -0.12)]) == [0, 1],
            "Two fixes are both kept")

        // Four fixes on one meridian are a straight line; the middle two add nothing to its shape.
        let straight: [(latitude: Double, longitude: Double)] = [
            (51.500, -0.12), (51.501, -0.12), (51.502, -0.12), (51.503, -0.12),
        ]
        assertTest(
            RouteDistance.simplifiedIndexes(along: straight) == [0, 3],
            "Collinear fixes simplify to their endpoints")
        assertTest(
            abs(RouteDistance.pathMeters(along: straight)
                - RouteDistance.meters(along: straight)) < 0.001,
            "…and a straight path's measured length is unchanged by simplifying it")

        // A corner hundreds of metres off the line is kept, so a switchback still measures as one.
        let dogleg: [(latitude: Double, longitude: Double)] = [
            (51.500, -0.120), (51.520, -0.120), (51.520, -0.100),
        ]
        assertTest(
            RouteDistance.simplifiedIndexes(along: dogleg) == [0, 1, 2],
            "A real corner survives the tolerance")
        assertTest(
            abs(RouteDistance.pathMeters(along: dogleg)
                - RouteDistance.meters(along: dogleg)) < 0.001,
            "…and the dogleg is still longer than its endpoints say")

        // **The bug this exists for.** A stationary phone's fixes wander a few metres either way; a
        // raw sum counts every wander, and the simplified path counts the line it was standing on.
        var jitter: [(latitude: Double, longitude: Double)] = [(51.5000, -0.12)]
        for index in 0..<40 {
            let wobble = 0.00004 * (index.isMultiple(of: 2) ? 1.0 : -1.0)  // ≈ 4.4 m
            jitter.append((51.5000 + wobble, -0.12))
        }
        jitter.append((51.5090, -0.12))  // ≈ 1 km north

        let raw = RouteDistance.meters(along: jitter)
        let measured = RouteDistance.pathMeters(along: jitter)
        assertTest(
            measured < 1_010,
            "A jitter cluster adds nothing to the measured length (got \(measured.formattedOneDecimal()) m)")
        assertTest(
            raw > 1_200,
            "…while the raw sum would have counted every wobble (got \(raw.formattedOneDecimal()) m)")
        assertTest(
            measured < raw / 1.2,
            "…so the fix removes at least a sixth of a jittered route's phantom distance "
                + "(raw \(raw.formattedOneDecimal()) m, measured \(measured.formattedOneDecimal()) m)")
    }
}
