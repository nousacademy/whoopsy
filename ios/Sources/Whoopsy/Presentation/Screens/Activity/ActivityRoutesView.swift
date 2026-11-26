import SwiftUI

/// The page behind `More → Activity Routes`: every stored session that recorded a path, newest first,
/// with the route sketched beside its name.
///
/// **The sketch is drawn from the stored points and not from a map SDK.** A list of seven MapKit views
/// would pay a map's cost for a thumbnail, and the offline card's rule already says the drawing is
/// `Presentation`'s: a normalised polyline in a 56-point box is enough to recognise a route, and the
/// real map stays on the activity page one tap away.
///
/// **A pushed page owns no `NavigationStack`** — `MoreView` supplies the chrome — and the rows push the
/// existing `ActivityDetailView` rather than a second session page, so a route is inspected where its
/// session, splits and zone rows already are.
public struct ActivityRoutesView: View {

    @State private var viewModel: ActivityRoutesViewModel
    private let makeActivityDetailViewModel:
        (WorkoutSession, ActiveFast?) -> ActivityDetailViewModel

    /// The row whose detail page is pushed. `navigationDestination(item:)` rather than a
    /// `NavigationLink` per row, because each row is now two controls — the row itself and its
    /// pencil — and a `NavigationLink` label swallows a button inside it.
    @State private var presentedRoute: WorkoutSession?

    /// The row whose name is being edited, held until the sheet closes.
    @State private var renaming: ActivityRoutesViewModel.Entry?

    public init(
        viewModel: ActivityRoutesViewModel,
        makeActivityDetailViewModel: @escaping
            (WorkoutSession, ActiveFast?) -> ActivityDetailViewModel
    ) {
        _viewModel = State(initialValue: viewModel)
        self.makeActivityDetailViewModel = makeActivityDetailViewModel
    }

    public var body: some View {
        content
            .background(Theme.backgroundDark)
            .navigationTitle("Activity Routes")
            .preferredColorScheme(.dark)
            .task { await viewModel.load() }
            .navigationDestination(item: $presentedRoute) { session in
                ActivityDetailView(
                    viewModel: makeActivityDetailViewModel(session, nil),
                    onDeleted: { viewModel.remove($0) },
                    onSaved: { viewModel.update($0) },
                    onEndFast: {})
            }
            .sheet(item: $renaming) { entry in
                RouteNameSheet(initialName: entry.session.activityName) { name in
                    Task { await viewModel.rename(entry.id, to: name) }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let error = viewModel.errorMessage {
            ScrollView {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.recoveryRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        } else {
            VStack(spacing: 10) {
                if viewModel.hasAnyRoutes { filterBar }

                if viewModel.isLoading && !viewModel.hasAnyRoutes {
                    ProgressView()
                        .tint(Theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if viewModel.entries.isEmpty {
                    Text(viewModel.hasAnyRoutes
                         ? ActivityRoutesViewModel.filteredEmptyMessage
                         : ActivityRoutesViewModel.emptyMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                    Spacer(minLength: 0)
                } else {
                    routesList
                }
            }
        }
    }

    /// The two filters, as menus in one row — the platform's pattern for a list's order and scope.
    ///
    /// **They were a segmented control and a grid of chips, and that was too loud for a list.** Four
    /// titles in one track crowded each other, and a wrapping chip grid changed shape with the data;
    /// both put the page's furniture in front of its subject. A `Menu` holding a `Picker` is the
    /// system's own answer and does two things the custom controls could not: it states the current
    /// value in place, and it draws the selected option's checkmark without a second style for
    /// "selected". The activity menu is drawn only when the window holds more than one name, so a
    /// page whose routes are all the same activity has one control rather than two.
    private var filterBar: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Sort", selection: sortBinding) {
                    ForEach(ActivityRoutesViewModel.Sort.allCases) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
            } label: {
                filterLabel(viewModel.sort.title)
            }

            Spacer(minLength: 0)

            if viewModel.activityNames.count > 1 {
                Menu {
                    Picker("Activity", selection: activityBinding) {
                        Text("All activities").tag(String?.none)
                        ForEach(viewModel.activityNames, id: \.self) { name in
                            Text(name).tag(String?.some(name))
                        }
                    }
                } label: {
                    filterLabel(viewModel.activityFilter ?? "All activities")
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 4)
    }

    /// One menu's label: the live value and the platform's disclosure chevron.
    private func filterLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
        }
        // The app's own tint, which is what the tab bar and the sheet controls already use — the
        // platform's menu labels are tinted, and a grey one reads as disabled.
        .foregroundStyle(Theme.livePulseCyan)
    }

    /// The two-way bindings a `Picker` inside a `Menu` needs. The view model owns the values; these
    /// forward, so the menu cannot hold a second copy that disagrees with the list.
    private var sortBinding: Binding<ActivityRoutesViewModel.Sort> {
        Binding(
            get: { viewModel.sort },
            set: { viewModel.setSort($0) })
    }

    private var activityBinding: Binding<String?> {
        Binding(
            get: { viewModel.activityFilter },
            set: { viewModel.setActivityFilter($0) })
    }

    private var routesList: some View {
        List {
            ForEach(viewModel.entries) { entry in
                HStack(spacing: 10) {
                    Button {
                        presentedRoute = entry.session
                    } label: {
                        row(entry)
                    }
                    .buttonStyle(.plain)

                    // **The pencil is a sibling control and not part of the row's own button**, so a
                    // tap on it renames rather than opening the page the rest of the row opens.
                    Button {
                        renaming = entry
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textMuted)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename route")

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textMuted)
                }
            }
        }
        .scrollContentBackground(.hidden)
        // The page's own message for a failed write, under the list rather than over it: the rows are
        // still good, and replacing eight of them with one sentence would lose the list for the error.
        .safeAreaInset(edge: .bottom) {
            if let error = viewModel.renameError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.recoveryRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(Theme.backgroundDark)
            }
        }
    }

    private func row(_ entry: ActivityRoutesViewModel.Entry) -> some View {
        HStack(spacing: 12) {
            RouteSketch(route: entry.session.route)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.session.activityName ?? "Activity")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                Text(subtitle(entry))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    /// Date, distance and — when the session has a scored difficulty — the mean zone it came from.
    ///
    /// The zone figure is shown here rather than only used for sorting, because `HARDEST` otherwise
    /// orders rows by a number the reader cannot see and cannot check. It is the same weighted mean,
    /// to one decimal, and it is omitted rather than dashed when the session has no zone data.
    private func subtitle(_ entry: ActivityRoutesViewModel.Entry) -> String {
        var parts = [
            entry.session.startedAt.formattedShortDate(),
            ActivityRoutesViewModel.distanceText(meters: entry.distanceMeters),
        ]
        if let difficulty = entry.difficulty {
            parts.append(String(format: "zone %.1f", difficulty))
        }
        return parts.joined(separator: " · ")
    }
}

/// The rename sheet: one text field, and a name that may be cleared.
///
/// **A sheet rather than an inline field**, because renaming is a write and the row behind it is a
/// list of buttons — an inline field would take the row's own tap target and would have to decide what
/// a tap outside it means. The field starts with the current name, and `SAVE` with it blank clears the
/// name to *no activity*, which the list draws as `Activity`.
private struct RouteNameSheet: View {

    let initialName: String?
    let onSave: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(initialName: String?, onSave: @escaping (String?) -> Void) {
        self.initialName = initialName
        self.onSave = onSave
        _text = State(initialValue: initialName ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("NAME ROUTE")
                .font(.system(size: 12, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)

            TextField("Activity", text: $text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.actionTint)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Theme.cardBorder, lineWidth: 1))

            HStack(spacing: 12) {
                Button("CANCEL") { dismiss() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button("SAVE") {
                    onSave(text)
                    dismiss()
                }
                .font(.system(size: 12, weight: .bold))
                .tracking(1.0)
                .foregroundStyle(Theme.textPrimary)
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.backgroundDark)
        .presentationDetents([.height(210)])
        .preferredColorScheme(.dark)
    }
}

/// A route as a shape: the stored fixes normalised into a small box, aspect preserved.
///
/// **One scale for both axes**, so a route is not stretched to fill the thumbnail — an east-west run and
/// a north-south one of the same distance must look the same length. A single fix is drawn as a dot at
/// the centre rather than as a line of zero length, which is what a route with nothing to draw looks
/// like anyway.
private struct RouteSketch: View {

    let route: [WorkoutRoutePoint]

    private static let size = CGSize(width: 56, height: 44)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Theme.cardBackground)
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)

            if !route.isEmpty {
                Canvas { context, size in
                    let points = Self.project(route, into: size)
                    guard let start = points.first else { return }
                    if points.count == 1 {
                        let dot = Path(ellipseIn: CGRect(
                            x: start.x - 2, y: start.y - 2, width: 4, height: 4))
                        context.fill(dot, with: .color(Theme.livePulseCyan))
                        return
                    }
                    var path = Path()
                    path.move(to: start)
                    for point in points.dropFirst() { path.addLine(to: point) }
                    context.stroke(
                        path, with: .color(Theme.livePulseCyan),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
                .padding(5)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// The fixes in the sketch's own coordinates, uniform in scale and centred.
    private static func project(_ route: [WorkoutRoutePoint], into size: CGSize) -> [CGPoint] {
        let latitudes = route.map(\.latitude)
        let longitudes = route.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(),
              let minLon = longitudes.min(), let maxLon = longitudes.max()
        else { return [] }

        // Longitude shrinks with latitude, so a degree of longitude is a shorter distance than a
        // degree of latitude. Scaling both by the cosine keeps the sketch's shape a route's shape.
        let meanLatitude = (minLat + maxLat) / 2
        let xScale = cos(meanLatitude * .pi / 180)
        let spanX = max((maxLon - minLon) * xScale, .leastNonzeroMagnitude)
        let spanY = max(maxLat - minLat, .leastNonzeroMagnitude)
        let inset: CGFloat = 4
        let available = CGSize(
            width: max(size.width - inset * 2, 1),
            height: max(size.height - inset * 2, 1))
        let scale = min(available.width / spanX, available.height / spanY)
        let drawnWidth = spanX * scale
        let drawnHeight = spanY * scale
        let offsetX = (size.width - drawnWidth) / 2
        let offsetY = (size.height - drawnHeight) / 2

        return route.map { point in
            let x = offsetX + (point.longitude - minLon) * xScale * scale
            // Latitude grows upward on the earth and downward in a view, so the y axis is inverted.
            let y = offsetY + (maxLat - point.latitude) * scale
            return CGPoint(x: x, y: y)
        }
    }
}
