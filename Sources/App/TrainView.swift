import SwiftUI
import SwiftData
import LiftCore

struct TrainView: View {
    /// Connect's "Show effort as RIR": "@8" or "RIR 2" on the workout cards.
    @AppStorage(EffortSetting.key) private var effortRaw = EffortScale.rpe.rawValue
    private var effort: EffortScale { EffortSetting.scale(effortRaw) }
    @Environment(\.modelContext) private var context
    @Query(sort: \Routine.createdAt, order: .reverse) private var routines: [Routine]
    @Query(sort: \Client.name) private var clients: [Client]
    @Query private var sessions: [ScheduledSession]
    @Query private var eachSideRows: [EachSideExercise]
    @Query private var sideRows: [PrescribedSetSide]
    @Query private var groupRows: [ExerciseGroup]
    @Query private var kindRows: [PrescribedSetKind]
    @State private var editing: Routine?
    @State private var confirmingDelete: Routine?
    @State private var section: Section = .workouts

    // Owned here, not by `TrainPlanView`, so switching to Workouts and back
    // to Plan does not lose the picked client -- see that view's doc comment.
    // Scene storage rather than @State: switching the top tabs tears this
    // whole view down, and @State went with it, so the picked client reset
    // every time the coach looked at another tab. Shared by Cook and Train, so
    // planning one client's meals and then their training keeps the same pick.
    @SceneStorage("planClientID") private var planClientID: String = ""
    @State private var planWeekStart: String = DayKey.today
    @State private var planShareLink: String = ""

    /// Matches how the PWA's Train tab splits the same two jobs: a library of
    /// templates to build, and a client's week to book them onto and send.
    private enum Section: String, CaseIterable, Identifiable {
        case workouts = "Workouts"
        case plan = "Plan"
        var id: String { rawValue }

        var title: String {
            self == .workouts ? String(localized: "Workouts") : String(localized: "Plan")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                // Capped so the segments do not spread across an iPad;
                // narrower than any iPhone, so no change there.
                .frame(maxWidth: AdaptiveLayout.readableWidth)
                .padding()
                .tint(Theme.accentText)

                switch section {
                case .workouts: library
                case .plan: TrainPlanView(clientID: $planClientID, weekStart: $planWeekStart,
                                          shareLink: $planShareLink)
                }
            }
            .coachScreen()
            .background(Theme.background)
            // The tab row above already names this screen, and the browser build
            // goes straight from its tabs into the content.
            .navigationBarTitleDisplayMode(.inline)
            .regularWidthTitle(String(localized: "Train"))
            .focusedSceneValue(\.coachNewItem, section == .workouts
                               ? CoachNewItem(title: String(localized: "New Workout"), action: newWorkout) : nil)
            .sheet(item: $editing) { WorkoutEditorView(routine: $0).liftAppearance() }
            .alert(confirmingDelete.map { String(localized: "Delete \($0.name)?") } ?? "",
                   isPresented: Binding(get: { confirmingDelete != nil },
                                        set: { if !$0 { confirmingDelete = nil } }),
                   presenting: confirmingDelete) { routine in
                Button("Delete", role: .destructive) {
                    ScheduledSession.deleteRoutineAndSessions(routine, from: sessions, in: context)
                    confirmingDelete = nil
                }
                Button("Keep", role: .cancel) { confirmingDelete = nil }
            } message: { routine in
                Text(ScheduledSession.deleteWarning(
                    bookings: ScheduledSession.bookingCount(of: routine, in: sessions)))
            }
        }
    }

    private var library: some View {
        let sides = PrescriptionSides(eachSideRows: eachSideRows, sideRows: sideRows)
        let types = PrescriptionTypes(groupRows: groupRows, kindRows: kindRows)
        return AdaptiveScrollPage { width in
            let columns = AdaptiveLayout.columns(for: width, maxColumns: 3)
            if routines.isEmpty {
                LiftCard(title: String(localized: "Workouts")) {
                    Text("No workouts yet. Build one and you can schedule it across a client's week as often as you like.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            // Above the grid when there is one, for the reason Cook's library
            // does the same.
            if columns > 1 { HStack(spacing: 28) { libraryActions; Spacer(minLength: 0) } }

            if !routines.isEmpty {
                AdaptiveGrid(routines, columns: columns) { routine in
                    LiftCard(title: routine.name) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(summary(of: routine))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            // A superset or circuit is named once, above
                            // its first member, and each member carries its
                            // place in it: "Superset A", then "A1 · …",
                            // "A2 · …" -- as Coach web's workout list does.
                            let exercises = routine.orderedExercises
                            let labels = types.labels(exercises)
                            ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                                let label = labels[index]
                                if let label, label.first {
                                    Text(label.group)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.accentText)
                                }
                                Text((label.map { "\($0.member) · " } ?? "")
                                     + "\(exercise.displayName) — "
                                     + PrescriptionText.summary(exercise, sides: sides, types: types,
                                                                effort: effort))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Spacer(minLength: 0)
                            HStack {
                                Button("Edit") { editing = routine }
                                    .tint(Theme.accentText)
                                // A copy to make a variation from: its sides,
                                // supersets and set kinds come with it, under
                                // its own ids, and its editor opens on it.
                                Button(Duplication.title) { duplicate(routine) }
                                    .tint(Theme.accentText)
                                    .padding(.leading, 18)
                                    .accessibilityLabel(Duplication.accessibilityLabel(routine.name))
                                Spacer()
                                // Confirms first, saying how many booked
                                // days it empties, as Coach web and Android
                                // do; the delete itself sweeps this routine's
                                // `ScheduledSession` rows in the same action --
                                // see `ScheduledSession.deleteRoutineAndSessions`.
                                // Also the way to discard a "New workout"
                                // stub left behind by dismissing the editor
                                // without changing anything.
                                Button("Delete", role: .destructive) {
                                    confirmingDelete = routine
                                }
                            }
                        }
                        .fillsGridCell()
                    }
                }
            }

            if columns == 1 { libraryActions }
        }
    }

    @ViewBuilder
    private var libraryActions: some View {
        Button("New workout", action: newWorkout)
            .tint(Theme.accentText)

        // The only route to a "here is the programme, nothing
        // booked yet" send. `link()`/`fragment()` inline only
        // templates a session actually books, so a coach with
        // nothing booked yet had no way to send a library at all --
        // PLAN-FORMAT allows it (testALibrarySendCarriesWorkouts-
        // WithNoSessions), but no screen could reach that call.
        // Sends every current template; the constraints allow zero,
        // one, or many workouts with no sessions, and picking a
        // subset is more UI than this needs.
        if !routines.isEmpty {
            Menu("Send program") {
                if clients.isEmpty {
                    Text("No clients yet")
                } else {
                    ForEach(clients) { client in
                        // Not recorded as a sent plan: a programme books no
                        // day at all, so it would show as no group on the
                        // Booked card while taking one of the 26 rows kept per
                        // client. The week's send is the one that is recorded
                        // (`TrainPlanView`), which is where Coach Android
                        // records too.
                        ShareLink(item: programmeLink(for: client)) {
                            Text(client.name)
                        }
                    }
                }
            }
            .tint(Theme.accentText)
        }
    }

    private func newWorkout() {
        section = .workouts
        let routine = Routine(name: String(localized: "New workout"))
        context.insert(routine)
        editing = routine
    }

    /// Saved at once and opened in the editor, as "New workout" is: Cancel
    /// there keeps the copy, and Delete on its card removes it.
    private func duplicate(_ routine: Routine) {
        guard let copy = try? Duplication.duplicate(routine, in: context) else { return }
        editing = copy
    }

    private func programmeLink(for client: Client) -> String {
        let fragment = PlanLinkEncoder.fragment(
            routines: routines, sessions: [], lifterID: client.id,
            coachName: PlanLinkEncoder.coachName(UserDefaults.standard.string(forKey: "coachName")))
        return "https://www.dugcanlift.com/lift/#" + fragment
    }

    private func summary(of routine: Routine) -> String {
        let exercises = routine.orderedExercises
        let sets = exercises.reduce(0) { $0 + $1.orderedSets.count }
        return String(localized: "\(exercises.count) exercises") + " · " + String(localized: "\(sets) sets")
    }
}
