import SwiftUI
import SwiftData
import Charts
import LiftCore
import LiftMap
import LiftMapCore

struct ClientDetailView: View {
    let client: Client
    /// Called with the client's id once they have been removed. `nil` on a
    /// phone, where this page pops itself back to the roster;
    /// `RosterSplitView` passes one that clears the selection, so the pane
    /// beside the list shows its empty state rather than whoever is now
    /// quietest.
    var onRemoved: ((String) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// Every send on this device. Queried rather than fetched so the Booked
    /// card appears the moment a plan is shared from Train, and read through
    /// `bookedKey` so the join runs when something changed and not on every
    /// redraw -- the rule `CookPlanView` learned about decoding the meal-owner
    /// map per row.
    @Query private var sentPlans: [SentPlan]
    @State private var booked = PlanAndLog.Result(groups: [], byLift: [], footer: PlanAndLog.footer)
    @State private var pendingRemoval: RemovalImpact?
    /// Set the moment the client is deleted. Nearly every line of this page
    /// reads that `Client`, and reading a deleted SwiftData model is not
    /// defined -- this keeps the one render between the delete and the page
    /// going away from touching it at all.
    @State private var removed = false
    /// The route's street download sheet. Held here, on the card, and not on
    /// the offer button: a download hides the button, and a sheet attached to
    /// it would go with it.
    @State private var presentingStreets = false
    /// Connect's "Show effort as RIR". Only the words change: what is stored
    /// and sent stays RPE (`EffortSetting`).
    @AppStorage(EffortSetting.key) private var effortRaw = EffortScale.rpe.rawValue
    private var effort: EffortScale { EffortSetting.scale(effortRaw) }

    private var sortedDays: [TrainingDay] {
        client.trainingDays.sorted { $0.dayKey < $1.dayKey }
    }

    /// Display only. Storage, the wire format and every statistic stay in
    /// pounds — see `ClientDisplay`.
    private var unit: String { client.displayUnit }

    /// Only days that actually hold sets. A client who weighs in daily but
    /// trains elsewhere used to produce a run of rows that expanded to
    /// nothing.
    private var sessionDays: [TrainingDay] {
        ClientDisplay.sessionDays(client.trainingDays)
    }

    /// What the Booked card depends on: this client's sends and the days they
    /// have logged. Keyed on content rather than on time, so an unrelated
    /// redraw costs nothing.
    private struct BookedKey: Equatable {
        let clientID: String
        let lastImported: Date
        let days: Int
        let plans: [String]
        /// The Booked rows say effort as Connect does, so a change re-reads them.
        let effort: String
    }

    private var bookedKey: BookedKey {
        BookedKey(clientID: client.id, lastImported: client.lastImportedAt,
                  days: client.trainingDays.count,
                  plans: sentPlans.filter { $0.clientID == client.id }
                      .map { "\($0.id.uuidString)@\($0.sentAtEpochSec)" }
                      .sorted(),
                  effort: effortRaw)
    }

    var body: some View {
        Group {
            if removed {
                // The client is gone; the page leaves on the next pass.
                Theme.background
            } else {
                page
            }
        }
        .coachScreen()
        .background(Theme.background)
        .navigationTitle(removed ? "" : client.name)
        .removeClientAlert($pendingRemoval) { id in leave(removing: id) }
        .task(id: bookedKey) {
            // A removed client's page must not be read again, here least of
            // all: this reads the days of a `Client` that may be gone.
            guard !removed else { return }
            booked = PlanAndLog.compare(client: client, in: context, effort: effort)
        }
    }

    private var page: some View {
        AdaptiveScrollPage { width in
            if AdaptiveLayout.columns(for: width, maxColumns: 2) == 1 {
                volumeChart
                fuelChart
                bodyweightChart
                tapeCard
                oneRepMaxChart
                outdoorSection(wide: false)
                weekTable
                // Immediately above Sessions, below the summary cards, where a
                // coach already scrolls to read the week.
                BookedSection(result: booked, width: width)
                sessionLog
            } else if AdaptiveLayout.showsSideColumn(width: width) {
                // Sessions and weeks in a column of their own, beside the
                // charts rather than a long scroll below them.
                HStack(alignment: .top, spacing: AdaptiveLayout.gutter) {
                    VStack(alignment: .leading, spacing: AdaptiveLayout.gutter) {
                        chartGrid
                        outdoorSection(wide: true)
                        // The card is `span-all` on the web, so it takes the
                        // width it is given here too rather than a column of
                        // the chart grid.
                        BookedSection(result: booked,
                                      width: width - AdaptiveLayout.sideColumnWidth
                                          - AdaptiveLayout.gutter)
                    }
                    VStack(alignment: .leading, spacing: AdaptiveLayout.gutter) {
                        sessionLog
                        weekTable
                    }
                    .frame(width: AdaptiveLayout.sideColumnWidth)
                }
            } else {
                chartGrid
                outdoorSection(wide: true)
                BookedSection(result: booked, width: width)
                Grid(alignment: .topLeading, horizontalSpacing: AdaptiveLayout.gutter) {
                    GridRow {
                        sessionLog
                        weekTable
                    }
                }
            }
            removeButton
        }
    }

    // MARK: - Remove this client

    /// At the foot of the page, as Coach web and Coach Android both have it:
    /// out of the way of reading a client, and behind a confirmation that says
    /// what goes. Outlined rather than filled red -- it asks a question, it
    /// does not delete -- matching web's ghost button and Android's
    /// `OutlinedButton`.
    private var removeButton: some View {
        Button("Remove this client") {
            if let impact = ClientRemoval.impact(clientID: client.id, in: context) {
                pendingRemoval = impact
            } else {
                // Not on this device any more -- removed in the other pane, or
                // restored over. There is nothing to confirm, and nothing left
                // for this page to show.
                leave(removing: client.id)
            }
        }
        .buttonStyle(.bordered)
        .tint(Theme.accentText)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }

    private func leave(removing id: String) {
        removed = true
        if let onRemoved {
            onRemoved(id)
        } else {
            dismiss()
        }
    }

    /// Two abreast, paired by height rather than by topic: the two single
    /// charts share a row, and Fuel -- a chart plus up to nine nutrient lines
    /// -- sits beside the per-lift charts. Pairing Volume with Fuel left the
    /// Volume card two-thirds empty.
    private var chartGrid: some View {
        Grid(alignment: .topLeading,
             horizontalSpacing: AdaptiveLayout.gutter,
             verticalSpacing: AdaptiveLayout.gutter) {
            GridRow {
                volumeChart
                bodyweightChart
            }
            // Under body weight, across both columns: a card of plain lines,
            // as tall as the sites measured, would leave the Volume chart
            // beside it mostly empty.
            if !tapeLines.isEmpty {
                GridRow {
                    tapeCard
                        .gridCellColumns(2)
                }
            }
            GridRow {
                fuelChart
                oneRepMaxChart
            }
        }
    }

    // MARK: - Training volume

    /// A day key as the date the charts plot. Plotting the key itself made
    /// every day a category, and five weeks of categories truncated their
    /// labels to a row of "2 2 2"; a date lets Charts choose a few ticks and
    /// format them in the reader's locale.
    private static func plotted(_ dayKey: String) -> Date? {
        DayKey.date(from: dayKey)
    }

    private var volumeChart: some View {
        let points = sortedDays.compactMap { day -> (Date, Double)? in
            guard let date = Self.plotted(day.dayKey) else { return nil }
            let volume = day.sets.reduce(0.0) { total, set in
                guard !set.isWarmup else { return total }
                return total + (set.weightLb ?? 0) * Double(set.reps ?? 0)
            }
            return (date, ClientDisplay.weightValue(lb: volume, unit: unit))
        }
        return LiftCard(title: String(localized: "Training Volume")) {
            Chart(points, id: \.0) { point in
                BarMark(x: .value("Day", point.0, unit: .day), y: .value("Volume (\(unit))", point.1))
                    .foregroundStyle(Theme.accent)
            }
            .frame(height: 180)
            .fillsGridCell()
        }
    }

    // MARK: - Fuel vs. goal

    private var fuelChart: some View {
        let points = sortedDays.compactMap { day -> (Date, Double)? in
            guard let date = Self.plotted(day.dayKey) else { return nil }
            if let calories = day.foodCalories { return (date, calories) }
            guard !day.foodEntries.isEmpty else { return nil }
            let total = day.foodEntries.reduce(0.0) { $0 + $1.calories }
            return (date, total)
        }
        return LiftCard(title: String(localized: "Fuel")) {
            VStack(alignment: .leading, spacing: 12) {
                Chart {
                    ForEach(points, id: \.0) { point in
                        LineMark(x: .value("Day", point.0, unit: .day), y: .value("Calories", point.1))
                            .foregroundStyle(Theme.accent)
                    }
                    if let goal = client.goal {
                        // Reference line, not the data itself: hairline keeps it
                        // legible as "the goal" without competing with the
                        // accent-colored data line, matching how MacroProgressRow
                        // uses hairline for its background track.
                        RuleMark(y: .value("Goal", goal.calories))
                            .foregroundStyle(Theme.hairline)
                    }
                }
                .frame(height: 180)
                nutrientSummary
            }
            .fillsGridCell()
        }
    }

    // MARK: - Saturated fat, sugar and sodium

    /// The newest day that recorded any of the three, and the week and four-week
    /// averages. Tracked, never targeted: no goal line, no bar, no colour. Absent
    /// entirely for a client who has never recorded one.
    @ViewBuilder
    private var nutrientSummary: some View {
        let latest = sortedDays.last { $0.nutrientTotals != nil }
        let days = sortedDays.map { (dayKey: $0.dayKey, totals: $0.nutrientTotals) }
        let today = DayKey.string(from: .now)
        let week = NutrientDisplay.averages(days, windowDays: 7, endKey: today)
        let month = NutrientDisplay.averages(days, windowDays: 28, endKey: today)

        if let latest {
            VStack(alignment: .leading, spacing: 10) {
                Divider().overlay(Theme.hairline)
                nutrientBlock(title: latest.dayKey,
                              lines: NutrientDisplay.dayLines(latest.nutrientTotals))
                if !week.isEmpty {
                    nutrientBlock(title: String(localized: "Last 7 days"), lines: week.map { NutrientDisplay.averageLine($0) })
                }
                if !month.isEmpty {
                    nutrientBlock(title: String(localized: "Last 4 weeks"), lines: month.map { NutrientDisplay.averageLine($0) })
                }
            }
        }
    }

    private func nutrientBlock(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
            }
        }
    }

    // MARK: - Bodyweight trend

    private var bodyweightChart: some View {
        let points = sortedDays.compactMap { day -> (Date, Double)? in
            guard let weight = day.bodyweightLb, let date = Self.plotted(day.dayKey) else { return nil }
            return (date, ClientDisplay.weightValue(lb: weight, unit: unit))
        }
        return LiftCard(title: String(localized: "Bodyweight")) {
            Chart(points, id: \.0) { point in
                LineMark(x: .value("Day", point.0, unit: .day), y: .value("Weight (\(unit))", point.1))
                    .foregroundStyle(Theme.accent)
                PointMark(x: .value("Day", point.0, unit: .day), y: .value("Weight (\(unit))", point.1))
                    .foregroundStyle(Theme.accent)
            }
            // Fitted to the weights, as LIFT's own body weight chart is: from
            // zero, a few pounds of change over a month is a flat line.
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 180)
            .fillsGridCell()
        }
    }

    // MARK: - Tape measurements

    /// The latest reading per site and the earliest beside it, in the client's
    /// unit (`TapeDisplay.lines`). A client sends a few readings a month, so
    /// reading every day for them is cheap.
    private var tapeLines: [String] {
        TapeDisplay.lines(of: client.trainingDays, unit: unit)
    }

    /// Beside body weight, only when a day the client sent has tape. **Shown,
    /// never graded**: plain lines in the ordinary text style, with nothing
    /// saying which way a measurement went, and no roster column anywhere.
    @ViewBuilder
    private var tapeCard: some View {
        let lines = tapeLines
        if !lines.isEmpty {
            LiftCard(title: String(localized: "Tape measurements")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Per-lift estimated 1RM (Epley formula, matching LIFT's own convention)

    /// One card, one chart per lift -- and for a lift a client logs a limb at
    /// a time, **two lines, never merged**, with the gap between them stated
    /// underneath.
    ///
    /// Every number here comes from `LiftProgression`, which has no view in it
    /// and is unit tested. The view asks for the series and the imbalance and
    /// draws what it is given, so the rule about what a trainer is told about
    /// a client's body lives somewhere it can be checked.
    private var oneRepMaxChart: some View {
        let lifts = LiftProgression.byLift(in: sortedDays)

        return LiftCard(title: String(localized: "Estimated 1RM")) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(lifts) { lift in
                    let plotted = lift.plottedSeries
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ClientDisplay.liftDisplayName(key: lift.exerciseKey))
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                        // A line needs two sessions (`plottedSeries`). Say so,
                        // in Coach web's words, rather than leave an empty box.
                        if plotted.isEmpty {
                            Text("Not enough logged yet to chart.")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        } else {
                            Chart {
                                ForEach(plotted) { line in
                                    ForEach(line.points.compactMap { point in
                                        Self.plotted(point.dayKey).map { (date: $0, point: point) }
                                    }, id: \.point.dayKey) { dated in
                                        let point = dated.point
                                        LineMark(
                                            x: .value("Day", dated.date, unit: .day),
                                            y: .value("Est. 1RM (\(unit))",
                                                      ClientDisplay.weightValue(
                                                        lb: point.estimatedOneRepMaxLb, unit: unit)),
                                            series: .value("Side", line.label))
                                        .foregroundStyle(by: .value("Side", line.label))
                                    }
                                }
                            }
                            // Built from the lines actually drawn, not from all
                            // three possible ones: a fixed domain puts "Both" in
                            // the legend of a lift that has no two-sided sets. A
                            // lift whose client turned per-side logging on halfway
                            // through really does draw all three, and two of them
                            // must not be the same colour.
                            .chartForegroundStyleScale(
                                domain: plotted.map(\.label),
                                range: plotted.map {
                                    colour(for: $0.side, sided: lift.hasSides)
                                })
                            // One line needs no legend; it only earns its space
                            // when there is something to tell apart.
                            .chartLegend(plotted.count > 1 ? .visible : .hidden)
                            .frame(height: 100)
                        }
                        // Only when the lift has both limbs, as Coach web's
                        // card does: a client who has only ever logged one
                        // side gets no standing count of what they have not
                        // done.
                        if let imbalance = lift.imbalance { imbalanceBlock(imbalance) }
                    }
                }
            }
            .fillsGridCell()
        }
    }

    /// **Tracked and shown, never targeted** -- the same discipline saturated
    /// fat, sugar and sodium are held to. No threshold, no colour, no prompt
    /// to fix anything: a gap of a few per cent is ordinary, the app is not
    /// qualified to say what one client's means, and the trainer reading this
    /// is.
    ///
    /// Both lines are `LiftImbalance`'s own, which is a port of Coach web's
    /// `imbalanceLines` word for word -- a coach who reads this sentence in
    /// the browser must read the same sentence here.
    @ViewBuilder
    private func imbalanceBlock(_ imbalance: LiftImbalance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Imbalance")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(imbalance.headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            Text(imbalance.detail)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    /// Left and right get colours of their own. An unmarked series -- sets
    /// logged before the client turned per-side logging on -- is muted when it
    /// sits beside them, and keeps the accent every other chart on this page
    /// uses when it is the only line. Coach web's `seriesColour` rule exactly,
    /// and the reason it exists is that Both and Left were otherwise the same
    /// red.
    private func colour(for side: SetSide?, sided: Bool) -> Color {
        switch side {
        case .left:  return Theme.accent
        case .right: return Theme.accentSecondary
        case nil:    return sided ? Theme.textSecondary : Theme.accent
        }
    }

    // MARK: - Outdoor

    /// Miles or kilometres, following the client's weight unit as LIFT does.
    private var distanceUnit: String { OutdoorDisplay.distanceUnit(weightUnit: unit) }

    /// Days with a run, walk or hike, newest first -- the ten most recent.
    private var recentOutdoorDays: [TrainingDay] {
        Array(sortedDays.reversed()
            .filter { !OutdoorDisplay.activities($0.outdoor).isEmpty }
            .prefix(10))
    }

    /// Shown only when there is something in it, as on the web.
    ///
    /// `wide` puts the route and the bests side by side, with a taller route.
    @ViewBuilder
    private func outdoorSection(wide: Bool) -> some View {
        let route = client.lastRoute
        let points = OutdoorDisplay.routePoints(route)
        let bests = OutdoorDisplay.bests(client.outdoorBests)
        let recent = recentOutdoorDays

        if points != nil || bests != nil || !recent.isEmpty {
            Text("Outdoor")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 4)

            if wide, let route, let points, let bests {
                // The route beside the numbers, and the recent list under the
                // bests rather than one long line stretched across the page.
                Grid(alignment: .topLeading, horizontalSpacing: AdaptiveLayout.gutter) {
                    GridRow {
                        routeCard(route, points: points, mapHeight: 280)
                        VStack(alignment: .leading, spacing: AdaptiveLayout.gutter) {
                            bestsCard(bests)
                            if !recent.isEmpty { recentCard(recent) }
                        }
                    }
                }
            } else {
                if let route, let points {
                    routeCard(route, points: points, mapHeight: wide ? 280 : 180)
                }
                if let bests {
                    bestsCard(bests)
                }
                if !recent.isEmpty {
                    recentCard(recent)
                }
            }
        }
    }

    private func recentCard(_ recent: [TrainingDay]) -> some View {
        LiftCard(title: String(localized: "Recent")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(recent) { day in
                    ForEach(Array(OutdoorDisplay.activities(day.outdoor).enumerated()), id: \.offset) { _, activity in
                        HStack {
                            Text("\(OutdoorDisplay.shortDayText(day.dayKey)) · \(OutdoorDisplay.typeLabel(activity.type) ?? "")")
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text(OutdoorDisplay.activityLine(activity, unit: distanceUnit))
                                .foregroundStyle(Theme.textSecondary)
                                .monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
            }
        }
    }

    private func routeCard(_ route: WireLastRoute, points: [OutdoorShareCoordinate],
                           mapHeight: CGFloat) -> some View {
        let stats = OutdoorDisplay.routeStats(route, unit: distanceUnit)
        return LiftCard(title: String(localized: "Last route")) {
            VStack(alignment: .leading, spacing: 10) {
                // The streets under the route when the coach has downloaded
                // them, the plain line when not. Drawn from this device's
                // files; looking at it asks for nothing.
                RouteMap(points: points)
                    .frame(height: mapHeight)

                RouteStreetsOffer(points: points, presenting: $presentingStreets)

                HStack {
                    Text(OutdoorDisplay.typeLabel(route.type) ?? "")
                        .foregroundStyle(Theme.textPrimary)
                    Text(Date(timeIntervalSince1970: TimeInterval(route.startedAtEpochSec))
                        .formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))

                HStack(spacing: 0) {
                    outdoorStat("Distance", stats.distance)
                    outdoorStat("Time", stats.time)
                    outdoorStat("Pace", stats.pace)
                }

                Text(OutdoorDisplay.trimNote)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .sheet(isPresented: $presentingStreets) {
                RouteStreetsSheet(points: points, clientName: client.name) {
                    presentingStreets = false
                }
            }
            .fillsGridCell()
        }
    }

    private func bestsCard(_ bests: [WireOutdoorBest]) -> some View {
        LiftCard(title: String(localized: "Personal bests")) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(bests, id: \.type) { best in
                    let stats = OutdoorDisplay.bestStats(best, unit: distanceUnit)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(OutdoorDisplay.bestHeading(best))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        HStack(spacing: 0) {
                            outdoorStat("Farthest", stats.farthest)
                            outdoorStat("Longest", stats.longest)
                            outdoorStat("Fastest pace", stats.fastest)
                        }
                    }
                }
            }
            .fillsGridCell()
        }
    }

    private func outdoorStat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Week table

    private var weekTable: some View {
        LiftCard(title: String(localized: "Weeks")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sortedDays) { day in
                    HStack {
                        Text(day.dayKey).foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if let name = day.sessionName { Text(name).foregroundStyle(Theme.textSecondary) }
                    }
                    .font(.caption)
                }
            }
            .fillsGridCell()
        }
    }

    // MARK: - Session log

    private var sessionLog: some View {
        LiftCard(title: String(localized: "Sessions")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sessionDays.reversed()) { day in
                    // The date leads, always. A day named "Push Day" used to
                    // lose its date entirely, leaving no way to tell when it
                    // happened without expanding it.
                    let outdoor = OutdoorDisplay.activities(day.outdoor)
                    DisclosureGroup {
                        ForEach(day.sets) { set in
                            // "185 lb × 5 L @ RPE 8" -- a per-side set says
                            // which side; effort reads as Connect says.
                            Text(ClientDisplay.loggedSetText(set, unit: unit, effort: effort))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(Array(outdoor.enumerated()), id: \.offset) { _, activity in
                            Text("\(OutdoorDisplay.typeLabel(activity.type) ?? ""): \(OutdoorDisplay.activityLine(activity, unit: distanceUnit))")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(NutrientDisplay.dayLines(day.nutrientTotals), id: \.self) { line in
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(day.dayKey)
                            if let name = day.sessionName {
                                Text(name).font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            if !outdoor.isEmpty {
                                Text(OutdoorDisplay.daySummary(outdoor, unit: distanceUnit))
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .tint(Theme.accentText)
                }
            }
            .fillsGridCell()
        }
    }
}
