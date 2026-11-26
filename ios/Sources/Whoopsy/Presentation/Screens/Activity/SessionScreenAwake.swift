import SwiftUI

/// Keeps the screen on while a guided session is on it.
///
/// **Auto-lock is the one thing that would end a session a reader cannot see coming.** A pacer or a
/// cool-down is ten to twenty minutes with the phone in a pocket or on a table, and iOS locks an idle
/// screen well inside that — at which point the app is suspended, the voice stops and the session's
/// clock is the only part that survives. `isIdleTimerDisabled` is the platform's answer and it is
/// exactly session-wide: set on appearance and cleared on the way out, so no other screen inherits it.
///
/// **It does not stop a manual lock, and nothing here can.** The app runs no background audio session —
/// the voice is `.ambient`, and `UIBackgroundModes` carries `bluetooth-central` and `location` for the
/// strap and the route rather than `audio` — so a locked phone suspends it whatever the idle timer says.
/// The sessions therefore **pause their clocks** when the scene leaves `.active` and resume where they
/// stopped, and the voice is stopped on the way out rather than left queued into a suspension.
///
/// **`UIKit` is guarded rather than imported**, because the package is built for the host too and the
/// idle timer is an iOS-only concept.
struct SessionScreenAwake: ViewModifier {

    func body(content: Content) -> some View {
        content
            .onAppear { setScreenAwake(true) }
            .onDisappear { setScreenAwake(false) }
    }

    private func setScreenAwake(_ isAwake: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = isAwake
        #endif
    }
}

extension View {
    /// The modifier the two guided sessions apply for the length of their presentation.
    func keepsScreenAwakeDuringSession() -> some View {
        modifier(SessionScreenAwake())
    }
}
