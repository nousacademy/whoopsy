import SwiftUI

/// The third tab, and it is the three dots again: a short list of the surfaces that are not one of the
/// app's two daily pages.
///
/// **The tab came back for one row and now carries two.** `More`'s four rows left one at a time —
/// Profile to Home's day bar, Device to Home's status badge, a third whose page and view model were
/// deleted, and finally the diagnostics toggle to the profile page's `LOGS` pane — and with no row
/// left the tab went with them. The instruction that brought it back is *"bring back the three dots
/// as last link in lower bottom navigation and place link to energy on it"*, so `Energy` — the third
/// tab itself until then — became its first row; `Activity Routes`, added on the next instruction,
/// is the second.
///
/// **A list on a tab is the `MoreView` shape the app already had, not a new one.** The page owns its
/// `NavigationStack` because it is a tab and not a push, and the row it carries pushes
/// `EnergyStudyView`, which is a pushed page now and therefore owns no stack of its own.
///
/// **Nothing here reads a row.** The page is a set of doors: the Energy row is a `NavigationLink` to
/// an inert study surface, and the routes row hands its view model to a page that reads only the
/// workouts it lists.
public struct MoreView: View {

    /// The routes page's subject, built in `MainContainerView` like every other screen's.
    private let routesViewModel: ActivityRoutesViewModel

    /// The activity page's factory, handed through rather than rebuilt here — a row on the routes page
    /// pushes the same `ActivityDetailView` Home's activity rows do, with the same view model shape.
    private let makeActivityDetailViewModel:
        (WorkoutSession, ActiveFast?) -> ActivityDetailViewModel

    public init(
        routesViewModel: ActivityRoutesViewModel,
        makeActivityDetailViewModel: @escaping
            (WorkoutSession, ActiveFast?) -> ActivityDetailViewModel
    ) {
        self.routesViewModel = routesViewModel
        self.makeActivityDetailViewModel = makeActivityDetailViewModel
    }

    /// The tab's own word. A glyph alone would leave VoiceOver with no name for the tab bar item, which
    /// is why every tab here carries one — see `MainContainerView`'s three `Label`s.
    public nonisolated static let tabTitle = "More"

    /// The one row's title and its caption, held as constants for the reason every string in this
    /// feature is: the runner has no renderer, so a literal written into a `body` is a literal nothing
    /// can assert.
    public nonisolated static let energyRowTitle = "Energy"
    public nonisolated static let energyRowCaption =
        "A traditional energy map — a study of its own, not a measurement."

    /// The second row's title and caption.
    public nonisolated static let routesRowTitle = "Activity Routes"
    public nonisolated static let routesRowCaption =
        "Every stored session that recorded a GPS path, newest first."

    /// The map with the history mark on its corner — the two halves of what the row opens.
    ///
    /// A pair rather than one symbol because SF Symbols has a map and a history arrow and no glyph that
    /// is both; the badge sits inside the 24-point gutter the row's other icon uses, so the two rows'
    /// titles line up.
    private var routeIcon: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "map")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
                .offset(x: 5, y: 4)
        }
        .frame(width: 24, height: 24, alignment: .center)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        EnergyStudyView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "figure.stand")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 24)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(Self.energyRowTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)

                                Text(Self.energyRowCaption)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        ActivityRoutesView(
                            viewModel: routesViewModel,
                            makeActivityDetailViewModel: makeActivityDetailViewModel)
                    } label: {
                        HStack(spacing: 12) {
                            routeIcon
                                .frame(width: 24)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(Self.routesRowTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)

                                Text(Self.routesRowCaption)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundDark)
            .navigationTitle(Self.tabTitle)
            .inlineNavigationTitle()
        }
        .preferredColorScheme(.dark)
    }
}
