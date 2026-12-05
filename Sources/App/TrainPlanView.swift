import SwiftUI
import SwiftData
import LiftCore

/// A client's week: which template is booked on which day, and the link that
/// sends it.
///
/// `clientID`/`weekStart`/`shareLink` are owned by `TrainView`, not this
/// view, and passed down as bindings. `TrainView`'s section switch gives
/// `.workouts` and `.plan` each their own branch, and only one branch exists
/// in the hierarchy at a time -- `@State` living here would be torn down the
/// moment a coach switches to Workouts and rebuilt from scratch on the way
/// back, silently losing the picked client.
struct TrainPlanView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Client.name) private var clients: [Client]
    @Query private var sessions: [ScheduledSession]
    @Query(sort: \Routine.name) private var routines: [Routine]

    @Binding var clientID: String
    @Binding var weekStart: String
    @Binding var shareLink: String
    /// Whether the share sheet for this week's link is up. `@State` here
    /// rather than in `TrainView`: it lives exactly as long as the sheet does.
    @State private var sharing = false
    /// The printable week, written to a temporary file when asked for.
    @State private var printout: PrintoutFile?

    private var days: [String] { PlanWeek(startDayKey: weekStart).days }

    var body: some View {
        AdaptiveScrollPage { width in
            let weekGrid = AdaptiveLayout.showsWeekGrid(width: width)
            let columns = AdaptiveLayout.columns(for: width, maxColumns: 3)

            PlanClientCard(clientID: $clientID, weekStart: $weekStart,
                           clients: clients, wide: columns > 1)

            if weekGrid {
                // The whole week at a glance, a column a day.
                AdaptiveGrid(days, id: \.self, columns: 7) { day in
                    LiftCard {
                        VStack(alignment: .leading, spacing: 8) {
                            DayColumnHeading(dayKey: day)
                            ForEach(booked(on: day)) { session in
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(name(of: session.routineID))
                                        .foregroundStyle(Theme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    Button {
                                        context.delete(session)
                                    } label: {
                                        Image(systemName: "xmark.circle")
                                            .font(.subheadline)
                                    }
                                    .accessibilityLabel("Remove \(name(of: session.routineID))")
                                    .tint(Theme.accentText)
                                }
                                .font(.caption)
                            }
                            bookMenu(on: day, title: "Book")
                                .font(.caption)
                        }
                        .fillsGridCell()
                    }
                }
            } else {
                AdaptiveGrid(days, id: \.self, columns: columns) { day in
                    LiftCard(title: day) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(booked(on: day)) { session in
                                HStack {
                                    Text(name(of: session.routineID))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    Button("Remove") { context.delete(session) }
                                        .font(.subheadline)
                                        .tint(Theme.accentText)
                                        .accessibilityLabel("Remove \(name(of: session.routineID))")
                                }
                                .font(.caption)
                            }
                            bookMenu(on: day, title: "Book a workout")
                        }
                        .fillsGridCell()
                    }
                }
            }

            if !mineSessions.isEmpty {
                // `link` is computed into state, not called inline.
                // Inline, it re-ran the filter, a JSON encode and a
                // DEFLATE on every body evaluation -- including every
                // unrelated redraw of this screen.
                //
                // Gated on there being at least one booking this week --
                // previously this appeared as soon as a client was
                // picked, and tapping it with nothing booked shipped an
                // import prompt offering nothing. A programme with no
                // bookings yet is still sendable, via "Send programme"
                // on the Workouts section instead.
                // A `Button` that records and then presents the system
                // share sheet, rather than a `ShareLink`.
                //
                // `ShareLink` has no action of its own, and the usual way to
                // get one -- a `.simultaneousGesture` beside it -- is a silent
                // dependency on how two gestures compose: if it ever stops
                // firing, the sheet still opens, the plan still goes, and
                // Coach quietly records nothing. This is the same sheet
                // `ShareLink` presents, handed the same string, with the
                // record written first. See `PlanLinkEncoder.recordSend`.
                Button("Send this week") {
                    recordSend()
                    sharing = true
                }
                .tint(Theme.accentText)
                .sheet(isPresented: $sharing) {
                    PlanShareSheet(text: shareLink)
                        .liftAppearance()
                }

                // Paper, for the client who wants it printed. Not a send:
                // nothing is recorded, because a printout is not a plan the
                // client's app received.
                Button("Print or save as PDF") { printout = writePrintout() }
                    .tint(Theme.accentText)
                    .sheet(item: $printout) { file in
                        PlanShareSheet(items: [file.url])
                            .liftAppearance()
                    }
            }
        }
        .coachScreen()
        .task(id: rebuildKey) {
            shareLink = link()
        }
        .background(Theme.background)
    }

    /// What the share link depends on. `.task(id:)` reruns when any of these
    /// changes and not otherwise.
    ///
    /// Keyed on the actual content that ends up on the wire, not counts --
    /// the old key was `sessionCount`/`routineCount`, which stayed the same
    /// across a routine rename or a weight edit, so the link kept shipping
    /// stale content, and `coachName` was not in the key at all, so setting
    /// it in Connect and coming back still sent the old name. `Routine`/
    /// `RoutinePrescribedSet` carry no modification timestamp to key on
    /// instead, so this mirrors the exact fields `link()` encodes.
    private struct RebuildKey: Equatable {
        let clientID: String
        let weekStart: String
        let coachName: String
        let bookings: [Booking]
        let templates: [Template]

        struct Booking: Equatable { let day: String; let routineID: UUID }
        struct Template: Equatable { let id: UUID; let name: String; let exercises: [Exercise] }
        struct Exercise: Equatable {
            let name: String, equipment: String, note: String?, sets: [SetValues]
        }
        struct SetValues: Equatable {
            let weightKg: Double?, reps: Int?, rpe: Double?
            let durationSec: Int?, distanceMeters: Double?
        }
    }

    private var rebuildKey: RebuildKey {
        RebuildKey(
            clientID: clientID, weekStart: weekStart, coachName: coachName,
            bookings: mineSessions.map { .init(day: $0.dayKey, routineID: $0.routineID) },
            templates: usedRoutines.map { routine in
                .init(id: routine.id, name: routine.name, exercises: routine.orderedExercises.map { exercise in
                    .init(name: exercise.name, equipment: exercise.equipment, note: exercise.note,
                          sets: exercise.orderedSets.map { set in
                              .init(weightKg: set.targetWeightKg, reps: set.targetReps, rpe: set.targetRPE,
                                    durationSec: set.targetDurationSec, distanceMeters: set.targetDistanceMeters)
                          })
                })
            })
    }

    private func bookMenu(on day: String, title: LocalizedStringKey) -> some View {
        Menu(title) {
            ForEach(routines) { routine in
                Button(routine.name) { book(routine, on: day) }
            }
        }
        .tint(Theme.accentText)
        .minimumHitTarget()
        .disabled(clientID.isEmpty)
    }

    private func booked(on day: String) -> [ScheduledSession] {
        sessions.filter { $0.clientID == clientID && $0.dayKey == day }
    }

    private func name(of routineID: UUID) -> String {
        routines.first { $0.id == routineID }?.name ?? String(localized: "Removed workout")
    }

    private func book(_ routine: Routine, on day: String) {
        context.insert(ScheduledSession(clientID: clientID, dayKey: day, routineID: routine.id))
    }

    private var coachName: String {
        PlanLinkEncoder.coachName(UserDefaults.standard.string(forKey: "coachName"))
    }

    /// This week's bookings for the picked client.
    private var mineSessions: [ScheduledSession] {
        sessions.filter { $0.clientID == clientID && days.contains($0.dayKey) }
    }

    /// Only the templates this week actually books are inlined, which is what
    /// keeps a week inside a link an email client will not mangle.
    private var usedRoutines: [Routine] {
        routines.filter { routine in mineSessions.contains { $0.routineID == routine.id } }
    }

    private func link() -> String {
        let fragment = PlanLinkEncoder.fragment(
            routines: usedRoutines, sessions: mineSessions,
            lifterID: clientID, coachName: coachName)
        return "https://www.dugcanlift.com/lift/#" + fragment
    }

    private func writePrintout() -> PrintoutFile? {
        let clientName = clients.first { $0.id == clientID }?.name ?? String(localized: "Plan")
        let days = PlanPrintout.days(weekDays: days, sessions: mineSessions, routines: routines,
                                     sides: PrescriptionSides.load(from: context),
                                     types: PrescriptionTypes.load(from: context),
                                     effort: EffortSetting.scale(
                                        UserDefaults.standard.string(forKey: EffortSetting.key)))
        let coach = UserDefaults.standard.string(forKey: "coachName")
            .flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        let data = PlanPrintout.pdf(clientName: clientName, weekStart: weekStart,
                                    coachName: coach, days: days)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(PlanPrintout.fileName(clientName: clientName, weekStart: weekStart))
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return PrintoutFile(url: url)
    }

    /// The same payload the link carries, filed against this client.
    private func recordSend() {
        PlanLinkEncoder.recordSend(routines: usedRoutines, sessions: mineSessions,
                                   lifterID: clientID, coachName: coachName, in: context)
    }
}

/// The system share sheet, presented by the button that records the send.
///
/// `UIActivityViewController` is what `ShareLink` itself puts on screen; this
/// is only the part of it Coach needs, so that the record and the sheet happen
/// in one action rather than in two gestures that have to agree.
struct PlanShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    init(text: String) { items = [text] }
    init(items: [Any]) { self.items = items }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A written printout, as an `Identifiable` for `.sheet(item:)`.
struct PrintoutFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
