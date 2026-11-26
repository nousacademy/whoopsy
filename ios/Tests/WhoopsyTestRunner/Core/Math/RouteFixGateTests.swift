import Foundation
import Whoopsy

// MARK: - Which fixes may join a route

/// `RouteFixGate` — the capture-time half of the distance fix. Extracted from the CoreLocation
/// delegate precisely so these numbers can be asserted on a machine that must not build a manager.
enum RouteFixGateTests {
    static func run() async throws {
        assertTest(
            !RouteFixGate.accepts(horizontalAccuracy: -1, speed: 1.4, isFirstFix: false),
            "A negative horizontal accuracy is CoreLocation's invalid coordinate and is refused")
        assertTest(
            !RouteFixGate.accepts(horizontalAccuracy: 50, speed: 1.4, isFirstFix: false),
            "A 50 m fix is less certain than the walk between fixes and is refused")
        assertTest(
            RouteFixGate.accepts(horizontalAccuracy: 20, speed: 1.4, isFirstFix: false),
            "The accuracy ceiling includes its own edge")
        assertTest(
            RouteFixGate.accepts(horizontalAccuracy: 5, speed: 1.4, isFirstFix: false),
            "A good walking fix is accepted")

        assertTest(
            RouteFixGate.accepts(horizontalAccuracy: 5, speed: 0, isFirstFix: true),
            "The first fix is accepted while standing still, so the offline map can centre")
        assertTest(
            !RouteFixGate.accepts(horizontalAccuracy: 5, speed: 0, isFirstFix: false),
            "A later standing-still fix is refused — this is the jitter that inflated the distance")
        assertTest(
            !RouteFixGate.accepts(horizontalAccuracy: 5, speed: 0.39, isFirstFix: false),
            "Below the moving threshold is still standing still")
        assertTest(
            RouteFixGate.accepts(horizontalAccuracy: 5, speed: 0.4, isFirstFix: false),
            "…and the threshold includes its own edge")
        assertTest(
            RouteFixGate.accepts(horizontalAccuracy: 5, speed: -1, isFirstFix: false),
            "An unknown speed cannot refuse a fix; only a known, too-slow one can")
    }
}
