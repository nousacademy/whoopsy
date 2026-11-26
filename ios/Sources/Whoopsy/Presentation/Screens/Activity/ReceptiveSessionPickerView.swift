import SwiftUI

/// The picker behind the `+` menu's `START RECEPTIVE INACTIVITY` row: the three guided sessions, and
/// nothing else.
///
/// **It lists `ReceptiveInactivityCatalog.sessionNames` and not the catalogue's own names.** The pacer,
/// the cool-down and the text-only SRV training are sessions — a screen a reader sits inside for ten to
/// twenty minutes — while every other receptive name is a row a reader files on a day. The two lists do
/// not overlap, and that is the user's instruction: *"the 2 new receptive activities… should only be
/// available on a new option when plus sign is clicked"*. So this picker cannot offer a dream, and the
/// sheet's picker cannot offer a session.
///
/// **A row's mark comes from `ActivityGlyph.mark(for:)`**, so the SRV session draws the reticle here and
/// on Home's card from one table — a name written in this list and nowhere in that table would draw the
/// running-figure fallback in both places.
///
/// **It writes one value and pops**, exactly as `ActivityPickerView` and the receptive picker do. The
/// caller watches the binding and presents the session the name means; a picker that also presented
/// its own destination would be a second place the start flow's order lives.
public struct ReceptiveSessionPickerView: View {

    @Binding private var selection: String?

    @Environment(\.dismiss) private var dismiss

    public init(selection: Binding<String?>) {
        self._selection = selection
    }

    /// The picker's title, drawn as the page's navigation title.
    public nonisolated static let title = "Start Receptive Inactivity"

    public var body: some View {
        List {
            ForEach(ReceptiveInactivityCatalog.sessionNames, id: \.self) { name in
                ActivityPickerRow(
                    name: name,
                    isSelected: ActivityName.matches(name, selection)
                ) {
                    selection = name
                    dismiss()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.backgroundDark)
        .navigationTitle(Self.title)
        .inlineNavigationTitle()
        .preferredColorScheme(.dark)
    }
}
