import Foundation

/// The user's choice of which nearby strap this app uses.
///
/// **A separate protocol from `StrapModelRepository`, and the separation is the point.** That one
/// answers *what model is this strap*, keyed by the same peripheral identifier; this one answers
/// *which strap is mine*. Folding them into one map would let an absent model and an absent choice
/// arrive as the same `nil`, and the two absences mean opposite things: an unknown model falls back
/// to the strap's own evidence, while an unknown choice is the only state in which the app may link
/// to whatever it hears first.
///
/// Both are preferences about the user's hardware rather than measured data, so both live in
/// `UserDefaults` beside each other — see `UserDefaultsStrapSelectionRepository`.
public protocol StrapSelectionRepository: Sendable {
    /// The chosen strap, or `nil` when the user has never chosen one.
    func selectedStrap() async -> StrapSelection?

    /// Remembers `selection`, or clears the choice when it is `nil`.
    func setSelectedStrap(_ selection: StrapSelection?) async
}
