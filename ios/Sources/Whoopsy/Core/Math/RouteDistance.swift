import Foundation

/// The length of a path over the earth — the one great-circle rule this app measures distance with.
///
/// **It lives in `Core` because two layers need the same number and neither may import the other's
/// owner.** `ActivityRoute` (Presentation) turns a session's fixes into the route card's distance and
/// speed; `LiveSessionUseCase` (Domain) pushes the live distance into the Live Activity. `Core` can
/// name neither `WorkoutRoutePoint` nor a SwiftUI view, so it takes plain coordinates and both callers
/// map theirs in — which is what keeps the card and the lock screen from disagreeing about how far a
/// run has gone by the width of a second haversine.
///
/// **A single sphere rather than an ellipsoid**: over a session's few kilometres the two differ by well
/// under a tenth of a percent, far inside GPS's own error, and a great-circle sum is reproducible
/// against a literal in a way an ellipsoidal one is not. `6_371_008.8` is the IUGG mean radius, which
/// is the figure `ActivityRoute` has always been asserted against.
public enum RouteDistance {

    /// The IUGG mean earth radius, in metres.
    public static let earthRadiusMeters: Double = 6_371_008.8

    /// How many fixes make a path. Two, and it is here rather than on `ActivityRoute` because the
    /// Live Activity's distance has the same floor and `Domain` may not reach a `Presentation` type
    /// for it — the compiler would allow it in one module, which is exactly why the rule is written
    /// where both layers can read it.
    public static let minimumPointCount = 2

    /// The haversine distance between two coordinates, in metres.
    ///
    /// Hand-rolled rather than `CLLocation.distance(from:)` for `ActivityRoute`'s recorded reason: a
    /// distance obtainable only from the framework is a distance the runner cannot pin, and this one
    /// is asserted against a literal at one degree of latitude (`111_195.08 m`).
    public static func meters(
        fromLatitude: Double, fromLongitude: Double,
        toLatitude: Double, toLongitude: Double
    ) -> Double {
        let phi1 = fromLatitude * .pi / 180
        let phi2 = toLatitude * .pi / 180
        let deltaPhi = (toLatitude - fromLatitude) * .pi / 180
        let deltaLambda = (toLongitude - fromLongitude) * .pi / 180

        let a = sin(deltaPhi / 2) * sin(deltaPhi / 2)
            + cos(phi1) * cos(phi2) * sin(deltaLambda / 2) * sin(deltaLambda / 2)
        return 2 * earthRadiusMeters * atan2(a.squareRoot(), (1 - a).squareRoot())
    }

    /// The sum of consecutive great-circle distances, in metres — the path's own length rather than
    /// the span between its ends, because a route that doubles back is longer than its endpoints say.
    public static func meters(along coordinates: [(latitude: Double, longitude: Double)]) -> Double {
        guard coordinates.count >= 2 else { return 0 }
        return zip(coordinates, coordinates.dropFirst()).reduce(0) { total, pair in
            total + meters(
                fromLatitude: pair.0.latitude, fromLongitude: pair.0.longitude,
                toLatitude: pair.1.latitude, toLongitude: pair.1.longitude)
        }
    }

    // MARK: - The path's measured length

    /// How far a fix may sit from the line it is supposed to be on before it is kept as a corner.
    ///
    /// **Five metres is the noise floor of a consumer GPS fix, not a styling choice.** Summing every
    /// consecutive pair makes a stationary phone's jitter a distance — measured on this app's own
    /// recorder, a walk whose true path was a straight line came back longer because the fixes
    /// wandered left and right of it. Simplifying first (Douglas–Peucker at this tolerance) folds a
    /// wander smaller than one GPS error into the line it belongs to, while a real corner — a switchback
    /// of hundreds of metres — is kept.
    public static let pathSimplificationToleranceMeters: Double = 5.0

    /// The indexes to keep when the path is simplified: first and last always, corners that deviate
    /// from the line between their neighbours by more than `toleranceMeters`.
    ///
    /// **Douglas–Peucker over a local equirectangular projection.** A route is at most a few
    /// kilometres, so projecting latitude and longitude to metres around the first fix is exact
    /// enough to measure a five-metre tolerance; a spherical perpendicular distance would be the same
    /// number at more arithmetic. The projection is not a second distance rule — every figure a
    /// screen shows still comes from `meters(from:…)` above; this only chooses which fixes feed it.
    ///
    /// The implementation is iterative rather than recursive: a route is thousands of fixes and the
    /// pathological case would recurse once per point.
    public static func simplifiedIndexes(
        along coordinates: [(latitude: Double, longitude: Double)],
        toleranceMeters: Double = pathSimplificationToleranceMeters
    ) -> [Int] {
        guard coordinates.count > 2 else {
            return coordinates.isEmpty ? [] : Array(coordinates.indices)
        }

        // The equirectangular projection, about the first fix. A route that crosses the antimeridian
        // would frame badly here as it already does on the map; no session this app records does.
        let originLatitude = coordinates[0].latitude * .pi / 180
        let cosOrigin = cos(originLatitude)
        let projected: [(x: Double, y: Double)] = coordinates.map { coordinate in
            (
                x: coordinate.longitude * .pi / 180 * earthRadiusMeters * cosOrigin,
                y: coordinate.latitude * .pi / 180 * earthRadiusMeters
            )
        }

        var keep: Set<Int> = [0, coordinates.count - 1]
        var pending: [(start: Int, end: Int)] = [(0, coordinates.count - 1)]

        while let segment = pending.popLast() {
            guard segment.end > segment.start + 1 else { continue }
            let start = projected[segment.start]
            let end = projected[segment.end]
            let dx = end.x - start.x
            let dy = end.y - start.y
            let lengthSquared = dx * dx + dy * dy

            var farthestOffset = 0.0
            var farthestIndex = segment.start
            for index in (segment.start + 1)..<segment.end {
                let point = projected[index]
                let perpendicular: Double
                if lengthSquared == 0 {
                    perpendicular = hypot(point.x - start.x, point.y - start.y)
                } else {
                    let t = max(
                        0,
                        min(
                            1,
                            ((point.x - start.x) * dx + (point.y - start.y) * dy)
                                / lengthSquared))
                    perpendicular = hypot(
                        point.x - (start.x + t * dx), point.y - (start.y + t * dy))
                }
                if perpendicular > farthestOffset {
                    farthestOffset = perpendicular
                    farthestIndex = index
                }
            }

            if farthestOffset > toleranceMeters {
                keep.insert(farthestIndex)
                pending.append((segment.start, farthestIndex))
                pending.append((farthestIndex, segment.end))
            }
        }

        return keep.sorted()
    }

    /// The path's measured length, with fixes that only wander folded into the line they belong to.
    ///
    /// **The one function a screen and the Live Activity both call.** It is `meters(along:)` over the
    /// simplified path, so the card's distance and the lock screen's cannot disagree, and a noise
    /// cluster contributes the distance of the line it sits on rather than the sum of its zigzags.
    public static func pathMeters(
        along coordinates: [(latitude: Double, longitude: Double)]
    ) -> Double {
        let kept = simplifiedIndexes(along: coordinates).map { coordinates[$0] }
        return meters(along: kept)
    }
}
