import Foundation

/// Which position fixes are worth filing into a route.
///
/// **Every figure here is a way a distance comes out wrong.** A fix whose horizontal accuracy is
/// negative is CoreLocation's own "not valid"; one with a twenty-metre radius or worse spends more
/// uncertainty than the walk moves between fixes, and a phone standing still still reports fixes as
/// the estimate wanders. Summing those is how a route reports more distance than its owner walked.
///
/// The rule is extracted from `CoreLocationTrackingService` for the reason every comparison in this
/// repo is: the runner must not construct a `CLLocationManager`, so a condition written inside
/// `didUpdateLocations` would be a rule no test could reach. The service supplies the two numbers
/// CoreLocation owns; this type decides.
public enum RouteFixGate {

    /// The worst horizontal accuracy a route fix may carry. Twenty metres is about the distance a
    /// person walks between 5 m-throttled fixes at an ordinary pace; a fix less certain than that is
    /// not evidence of where the walker was.
    public static let maximumHorizontalAccuracyMeters: Double = 20.0

    /// Below this speed a fix is treated as standing still. 0.4 m/s is 1.4 km/h, slower than an
    /// ordinary walk and above the residual drift CoreLocation reports at rest.
    public static let minimumMovingSpeedMetersPerSecond: Double = 0.4

    /// Whether one fix may join the path.
    ///
    /// **The first fix is exempt from the speed test, and that is load-bearing.** Choosing the
    /// offline map starts the route and then waits for the route's own newest fix to centre the
    /// download; a user who selects it standing still would otherwise wait for a fix that the gate
    /// keeps refusing, and the download would time out before they took a step. Accuracy still
    /// applies — a 60 m first fix is not a centre either.
    ///
    /// A negative `speed` is CoreLocation's "unknown", so it cannot refuse a fix; only a known,
    /// too-slow speed can.
    public static func accepts(
        horizontalAccuracy: Double,
        speed: Double,
        isFirstFix: Bool
    ) -> Bool {
        guard horizontalAccuracy >= 0,
              horizontalAccuracy <= maximumHorizontalAccuracyMeters else { return false }
        guard !isFirstFix else { return true }
        if speed >= 0, speed < minimumMovingSpeedMetersPerSecond { return false }
        return true
    }
}
