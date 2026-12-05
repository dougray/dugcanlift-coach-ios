import Foundation
import LiftCore

/// What the coach booked, beside what the client logged.
///
/// Coach holds both halves -- it wrote the plan and it decoded the log -- and
/// joined them nowhere, so a coach could not see that Friday never happened,
/// or that the split squats came in at five reps on the left when eight were
/// asked for. This is the join.
///
/// A value type with no view in it, for the reason `ClientRemoval`,
/// `LinkImportMacros` and `LiftProgression` are: this decides whether a coach
/// is told something true. **Coach web's `plan-log.js` is the reference
/// implementation**, as `sides.js` and `prescriptions.js` are; this is a port
/// of it, and `Tests/Fixtures/plan-log-expected.json` is web's own fixture,
/// shared by all three Coach builds and never regenerated from Swift.
///
/// **Training is compared; meals are not matched.** A booked meal is a recipe
/// in a slot on a day. What comes back is a day's food entries -- free-typed
/// foods, barcode scans, a recipe logged as a meal -- with no id joining them
/// to anything, names drawn from the client's own food dictionary, and
/// itemisation a choice the client makes per send. Coach therefore says what
/// it booked and what the log holds at that meal, and never that the two are
/// the same dish. Matching a booked recipe to a logged entry by name would be
/// right most of the time, and the times it was wrong it would tell a coach
/// their client ate something they did not -- the one error this card exists
/// to avoid. `mealNote` says so on screen, once, permanently.
///
/// **Counting is allowed; grading is not.** This says how many days were
/// booked and how many were logged, side by side, and stops. There is no
/// score, no percentage, no colour on an absence, no roster column, nothing
/// carried across weeks and nothing comparing one client to another. The words
/// are `not logged`, never "missed" or "skipped": a client may have trained
/// and not sent, been ill, or been told to rest, and Coach cannot tell those
/// apart. `outside the log they sent` is a fourth state and exists so the
/// third is never claimed wrongly. The word "adherence" never reaches a
/// screen. `lines(_:)` exists so both of those are testable as strings.
///
/// **Nothing new travels.** SHARE-FORMAT and PLAN-FORMAT are unchanged; this
/// works from what Coach sent and the log the client already chose to send, so
/// it reads every LIFT build in the field, including ones that will never
/// update, and one a client never opened. The cost, stated: a session lifted
/// the day after it was booked is a booked day with nothing logged plus a
/// session of its own. They sit next to each other on screen where a coach can
/// read what happened, and Coach claims no connection between them -- that
/// join is the trainer's to make.
enum PlanAndLog {

    /// Permanently under the card, whatever is above it: Coach knows what it
    /// put on a share sheet and nothing after that.
    static let footer = String(localized: "This is what you shared. Whether it arrived, and whether they opened it, only they know.")

    /// The one line that keeps the meal rows honest, shown once under a card
    /// that has any, permanently.
    ///
    /// A booked meal is a dish in a slot. A logged day is a list of foods,
    /// named out of the client's own food dictionary, with no id joining the
    /// two. Coach therefore prints what it booked and what the log holds at
    /// that slot, side by side, and stops -- the same move the day rows make
    /// with `not logged` above `not booked`. The join is the trainer's, and
    /// this says so.
    static let mealNote = String(localized: "A meal row says what the log holds at that meal. Whether it was this dish, only they know.")

    /// PLAN-FORMAT's `m.s`: 0 breakfast, 1 lunch, 2 dinner, 3 snack. The same
    /// four words, in the same order, that SHARE-FORMAT's `f` meal position
    /// indexes -- which is the only reason a booked slot and a logged entry
    /// can be put on the same line at all.
    static let mealSlots = [String(localized: "Breakfast"), String(localized: "Lunch"),
                            String(localized: "Dinner"), String(localized: "Snack")]

    // MARK: - What goes in

    /// One prescribed or logged set, in the same shape -- PLAN-FORMAT's set
    /// tuple and SHARE-FORMAT's are deliberately the same six fields "so
    /// nothing has to be transposed to compare what was asked for against what
    /// was done", and this is what that sentence was written for.
    struct SetValues: Equatable {
        var weightLb: Double?
        var reps: Double?
        var rpe: Double?
        var durationSec: Double?
        var distanceM: Double?
        var side: SetSide?
        var isWarmup: Bool

        init(weightLb: Double? = nil, reps: Double? = nil, rpe: Double? = nil,
             durationSec: Double? = nil, distanceM: Double? = nil,
             side: SetSide? = nil, isWarmup: Bool = false) {
            self.weightLb = weightLb
            self.reps = reps
            self.rpe = rpe
            self.durationSec = durationSec
            self.distanceM = distanceM
            self.side = side
            self.isWarmup = isWarmup
        }
    }

    /// A lift on either side of the join, its sets pooled.
    struct Exercise: Equatable {
        var key: String
        var name: String
        var equipment: String
        var eachSide: Bool
        var sets: [SetValues]
    }

    /// One food the client logged: what they called it, and which meal they
    /// stamped it with.
    ///
    /// `slot` is nil for an entry tied to no meal -- SHARE-FORMAT's `f` meal
    /// position outside `mealSlots`, which Coach web reads as the empty
    /// string. Printed, never compared against a booked dish.
    struct LoggedFood: Equatable {
        var name: String
        var slot: Int?

        init(name: String, slot: Int?) {
            self.name = name
            self.slot = slot
        }
    }

    /// A day's `ft` -- the five totals the client sent without saying what was
    /// in them. Only whether any of them is above zero is ever read here: it
    /// separates "they sent totals and not items" from "nothing at all", and
    /// SHARE-FORMAT writes a day opened and left empty as `[0,0,0,0,0]`.
    struct FoodTotals: Equatable {
        var calories: Double?
        var proteinG: Double?
        var fatG: Double?
        var carbsG: Double?
        var fiberG: Double?

        init(calories: Double? = nil, proteinG: Double? = nil, fatG: Double? = nil,
             carbsG: Double? = nil, fiberG: Double? = nil) {
            self.calories = calories
            self.proteinG = proteinG
            self.fatG = fatG
            self.carbsG = carbsG
            self.fiberG = fiberG
        }

        var recordedSomething: Bool {
            [calories, proteinG, fatG, carbsG, fiberG].contains { ($0 ?? 0) > 0 }
        }
    }

    /// A day the client logged, as the store holds it.
    struct LoggedDay: Equatable {
        var name: String
        var exercises: [Exercise]
        /// The day's itemised foods, empty when the client sent totals alone.
        var food: [LoggedFood]
        /// The day's totals, whatever the itemisation. nil when the day
        /// records none.
        var foodTotals: FoodTotals?

        init(name: String = "", exercises: [Exercise],
             food: [LoggedFood] = [], foodTotals: FoodTotals? = nil) {
            self.name = name
            self.exercises = exercises
            self.food = food
            self.foodTotals = foodTotals
        }
    }

    /// A day one sent plan books.
    ///
    /// Training pools where a payload books two sessions on one date --
    /// SHARE-FORMAT gives a day one `w` array, so the log has already merged
    /// two sessions into one before Coach sees it, and the asked side has to
    /// be read the same way. Meals do not pool: two dishes at one dinner are
    /// two dishes, and a coach who booked both wants to see both.
    ///
    /// `r`/`m` and `w`/`k` are independent (PLAN-FORMAT). A day may book meals
    /// with no training, training with no meals, or both, and a library send
    /// -- `r` or `w` with nothing scheduled -- books no day at all.
    struct Booking: Equatable {
        var date: String
        var name: String
        /// Whether this day booked a session at all. A day that booked none
        /// gets no training verdict: `not logged` against a day nobody was
        /// asked to train would be Coach inventing a booking to hold against
        /// a client.
        var workout: Bool
        var exercises: [Exercise]
        var meals: [MealBooking]

        init(date: String, name: String, workout: Bool,
             exercises: [Exercise], meals: [MealBooking] = []) {
            self.date = date
            self.name = name
            self.workout = workout
            self.exercises = exercises
            self.meals = meals
        }
    }

    /// A `SentPlan` as this rule reads one: its id, when it went, and the
    /// payload. Taking the decoded payload rather than the model keeps
    /// SwiftData out of the rule.
    struct StoredPlan {
        var id: String
        var clientID: String
        var sentAtEpochSec: Int
        var payload: PlanPayload

        init(id: String, clientID: String, sentAtEpochSec: Int, payload: PlanPayload) {
            self.id = id
            self.clientID = clientID
            self.sentAtEpochSec = sentAtEpochSec
            self.payload = payload
        }
    }

    // MARK: - What comes out

    /// `meals` is a day that booked food and no session: it carries no
    /// training verdict at all, because there was no session to log.
    enum DayState: String, Equatable { case logged, notLogged, outside, notBooked, meals }
    enum ExerciseState: String, Equatable { case logged, notLogged }

    /// What Coach can see of a day's food at all, which is three different
    /// things and not two:
    ///
    ///   - `items`  the client itemised: Coach can see each entry and the meal
    ///     it was stamped with, so it can say what the log holds at a slot.
    ///   - `totals` the client sent the day's totals and not what was in them.
    ///     Itemisation is a choice made per send (SHARE-FORMAT's `f` is
    ///     optional), so this is a client's privacy choice and not an absence
    ///     -- calling a booked dinner `not logged` here would contradict it.
    ///   - `none`   nothing at all, including a day opened and left empty,
    ///     which SHARE-FORMAT writes as `ft: [0,0,0,0,0]`.
    enum FoodState: String, Equatable { case items, totals, none }

    struct DayFood: Equatable {
        var state: FoodState
        var items: [LoggedFood]
    }

    /// One booked meal, as Coach's own record of it: the slot it was booked
    /// into, the dish, and how much of it. All three are what the coach wrote,
    /// so all three can be said without reservation. Macros are deliberately
    /// not here -- see `mealNote`.
    ///
    /// `logged` is what the log holds at that slot, or nil when nothing can be
    /// said per slot: a day Coach cannot see inside, or a booking whose slot
    /// the payload did not give. It is never a claim that the two are the same
    /// dish.
    struct MealBooking: Equatable {
        /// The wire's slot index, or -1 for one Coach cannot read, which sorts
        /// last rather than being dropped.
        var slot: Int
        var slotLabel: String?
        var name: String
        var servings: Double
        var title: String
        var logged: String?
        /// The booked row and the logged row stay two announcements, as they
        /// are two statements: joining them would claim the join this card
        /// exists to refuse.
        var spokenTitle: String { PlanAndLog.plainly(title) }
        var spokenLogged: String? { logged.map(PlanAndLog.plainly) }
    }

    /// One side's sets -- "L 40 × 8 · 40 × 8 · 40 × 5" -- or one unlabelled
    /// group when nothing is sided.
    struct SetGroup: Equatable {
        var label: String
        var text: String
        /// The same sets, said: `×` read as "by" and the separators as commas.
        var spoken: String = ""
    }

    /// An Asked or a Logged row. `suffix` carries "each side", which is a
    /// clause on the ask and not a set of its own: a view that draws the
    /// groups and forgets the clause prints a plan asking for half of what it
    /// asks for.
    struct SetRow: Equatable {
        var label: String
        var groups: [SetGroup]
        var suffix: String
        var text: String
        /// The label **and** the groups in one string: read apart, "Asked" and
        /// a list of numbers are two announcements with no relationship.
        var spoken: String = ""
    }

    struct ExerciseRow: Equatable {
        var key: String
        /// The lift on its own, for a heading that is about the lift and not
        /// about one day of it.
        var lift: String
        var title: String
        var state: ExerciseState
        var substitution: String?
        var sideLine: String?
        /// `sideLine` said: "L 3/3 · R 2/3" is a column heading read literally.
        var spokenSideLine: String?
        var countLine: String?
        var asked: SetRow?
        var logged: SetRow?

        /// The whole block as one announcement.
        ///
        /// **The two rows are a comparison, and read apart they are two lists
        /// of numbers with nothing between them.** One element carrying the
        /// lift and both rows is what makes the relationship audible: a reader
        /// hears what was asked and what came back in one breath, under the
        /// name of the lift they are about.
        var spoken: String {
            ([PlanAndLog.plainly(title)] + spokenDetailParts).joined(separator: ". ")
        }

        /// The same sentence without the lift's name, for a view that already
        /// announces the name and would otherwise say it twice.
        var spokenDetail: String { spokenDetailParts.joined(separator: ". ") }

        private var spokenDetailParts: [String] {
            [spokenSideLine,
             countLine.map(PlanAndLog.plainly),
             asked?.spoken,
             logged?.spoken,
             substitution.map(PlanAndLog.plainly)]
                .compactMap { $0 }.filter { !$0.isEmpty }
        }
    }

    /// A lift the log has and the plan does not: its name and how many working
    /// sets it carried, counted against nothing.
    struct AlsoLoggedRow: Equatable {
        var key: String
        var title: String
        var text: String
        var spoken: String { PlanAndLog.plainly(text) }
    }

    /// The days and the meals a send booked, and nothing else. `training` is
    /// how many of `booked` booked a session: `logged 2` under `Booked 5 days`
    /// would read as two of five when three of them booked no training at all.
    /// The meal count carries no logged figure beside it, because there is not
    /// one -- see `mealNote`.
    struct Counts: Equatable {
        var booked = 0
        var training = 0
        var logged = 0
        var notLogged = 0
        var outside = 0
        var other = 0
        var meals = 0
    }

    struct DayRow: Equatable {
        var key: String
        var state: DayState
        var name: String
        var text: String
        /// `text` said: four clauses separated by ` · ` are four fragments to
        /// a screen reader, and a day row is one thing a coach reads.
        var spoken: String = ""
        var exercises: [ExerciseRow]
        var alsoLogged: [AlsoLoggedRow]
        /// What this day booked to eat, and what the log holds at each of
        /// those meals. Two separate statements, never one.
        var meals: [MealBooking]
        /// What Coach can see of this day's food, said once above the meal
        /// rows. It is here so `Nothing logged at lunch` cannot be read as
        /// `they ate nothing`: a day with seven foods on it, none of them
        /// stamped lunch, says both facts one above the other.
        var foodContext: String?
        /// `foodContext` said.
        var spokenFoodContext: String? { foodContext.map(PlanAndLog.plainly) }
        /// What this day booked, whatever became of it. The day view does not
        /// draw these on a day nobody logged -- the row above already says so,
        /// and reciting the prescription under it turns a fact into a list of
        /// what someone did not do. The by-lift view does need them: a lift
        /// shown only on the weeks it was logged reads steadier than it was.
        var booked: [ExerciseRow]
    }

    /// One send, as its own head line reads it.
    ///
    /// **Two sends are two records.** Coach iPhone sends a client two links --
    /// Train's `w`/`k` and Cook's `r`/`m` -- so a week a coach booked to train
    /// and to eat files two `SentPlan` rows, each a real thing that left the
    /// phone on its own date carrying its own days. A head line describes the
    /// send it belongs to and no other: its own range, the days it booked, the
    /// meals it booked, and what became of the days *it* booked. Nothing here
    /// is ever a sum across sends.
    struct Send: Equatable {
        var id: String
        var sentAt: Int
        var from: String
        var to: String
        var range: String
        var counts: Counts
        var head: String
        /// `head` with the range said as a range: "21–23 Sep" is a dash and an
        /// abbreviation aloud.
        var spokenHead: String = ""
    }

    /// The sends a coach reads together, and one row per date across all of
    /// them.
    ///
    /// **A day is the unit a coach reads.** Coach web sends one link carrying
    /// training and meals together, so a booked Tuesday has always been one
    /// row there. On iPhone and Android that same Tuesday arrives as two
    /// sends, and the card grouped per send: `Tue 22 Sep · Upper B · logged`
    /// under one head line and `Tue 22 Sep · 2 meals booked` under another,
    /// each reading quieter than the day really was. Sends whose booked spans
    /// overlap are therefore drawn together, one row per date, carrying what
    /// every one of them booked for it.
    ///
    /// **The sends themselves are not merged.** `sends` keeps each one's own
    /// head line, its own range and its own counts, newest first. Folding one
    /// send's dates into another send's group instead would leave a head line
    /// saying `Booked 4 days` above rows it does not account for, which is the
    /// kind of quiet lie this card exists to avoid. The invariant that
    /// replaces it: **every row under a group is counted by at least one head
    /// line above it, and every head line counts only days its own send
    /// booked.**
    struct Group: Equatable {
        /// Newest send first, the order the card reads in.
        var sends: [Send]
        /// The first and last day any of these sends booked.
        var from: String
        var to: String
        var days: [DayRow]

        /// Stable for a list: the sends that made this group, in the order
        /// they read. A group of one is that send's id, as it always was.
        var id: String { sends.map(\.id).joined(separator: "+") }
    }

    struct LiftEntry: Equatable {
        var key: String
        var when: String
        /// `when` said: "13 Oct" is an abbreviation aloud.
        var spokenWhen: String = ""
        var exercise: ExerciseRow
    }

    struct Lift: Equatable {
        var key: String
        var title: String
        var entries: [LiftEntry]
        /// `title` said -- a lift heading carries " · each side", which is a
        /// clause and not a character.
        var spokenTitle: String { PlanAndLog.plainly(title) }
    }

    struct Result: Equatable {
        var groups: [Group]
        var byLift: [Lift]
        /// What a meal row does not claim, said once under a card that has
        /// one. nil when there is no meal row for it to be about, so a
        /// training-only card is byte for byte what it was.
        var mealFooter: String?
        var footer: String

        init(groups: [Group], byLift: [Lift], mealFooter: String? = nil, footer: String) {
            self.groups = groups
            self.byLift = byLift
            self.mealFooter = mealFooter
            self.footer = footer
        }
    }

    // MARK: - The join

    /// Every sent plan against the log.
    ///
    /// Days join on client and date. **Nothing else, and no window.** A client
    /// who does Friday's work on Saturday is the case everyone asks about, and
    /// the honest answer is that Coach cannot know they did: the card puts the
    /// two facts on the same seven days and says nothing about cause.
    ///
    /// The eight weeks are the Weeks table's own window, so the card and the
    /// table look at the same stretch. A send's range is the first and last
    /// day *it* booked -- not a calendar week, because a coach sends the days
    /// they book -- and a group is every send whose range overlaps another's,
    /// drawn as one list of days. See `Group`: a date booked by Train's send
    /// and by Cook's send is one row, and each send keeps its own head line
    /// above it.
    static func compare(clientID: String,
                        sentPlans: [StoredPlan],
                        days: [String: LoggedDay],
                        coverage: CoveredRange?,
                        unit: String,
                        today: String,
                        weeks: Int = 8,
                        locale: Locale = .current,
                        effort: EffortScale = .rpe) -> Result {
        let from = DayKey.adding(days: -(7 * weeks - 1), to: today) ?? today

        /// One send's bookings inside the window. A send that booked no day in
        /// it -- a library send, or one older than the window -- is no group.
        struct Sent {
            var plan: StoredPlan
            var booked: [Booking]
            var first: String
            var last: String
        }

        // This client's rows, newest first -- the order the card reads in.
        let sent: [Sent] = sentPlans.filter { $0.clientID == clientID }
            .sorted { $0.sentAtEpochSec > $1.sentAtEpochSec }
            .compactMap { plan in
                let booked = bookings(in: plan.payload)
                    .filter { $0.date >= from && $0.date <= today }
                guard let first = booked.first?.date, let last = booked.last?.date
                else { return nil }
                return Sent(plan: plan, booked: booked, first: first, last: last)
            }

        var groups: [Group] = []
        for cluster in clusters(of: sent.map { (first: $0.first, last: $0.last) }) {
            // `sent` is already newest first, so ascending indices keep that.
            let members = cluster.sorted().map { sent[$0] }
            let span = (first: members.map(\.first).min() ?? "",
                        last: members.map(\.last).max() ?? "")

            // What the group booked for each date. A coach who booked
            // Tuesday's session in one link and Tuesday's dinners in another
            // booked one Tuesday.
            var byDate: [String: [Booking]] = [:]
            var trainedDates: Set<String> = []
            for member in members {
                for booking in member.booked {
                    byDate[booking.date, default: []].append(booking)
                    if booking.workout { trainedDates.insert(booking.date) }
                }
            }

            // A day inside a send's span that was trained and that **no send
            // in the group booked a session for**. Shown beside the bookings,
            // saying nothing about cause: a session lifted the day after the
            // one it was booked for looks exactly like this, and so does a
            // session the client added themselves.
            //
            // Counted per send, over that send's own span and only when that
            // send booked training at all -- a food plan booked no session for
            // a logged one to be a displaced version of, and holding up a
            // client's own training under it as `not booked` would be Coach
            // holding up work nobody set out to book. Two sends whose spans
            // both hold the day each count it, because each is saying
            // something true about its own week; the day itself is one row.
            //
            // The test is training, not booking. Cook's send books meals on
            // every day of the week, so a stray session would otherwise land
            // on a date already booked for dinner and vanish -- the row would
            // read `1 meal booked` and say nothing about the session at all.
            var other: [Int] = Array(repeating: 0, count: members.count)
            var unbookedTraining: Set<String> = []
            for (index, member) in members.enumerated()
            where member.booked.contains(where: \.workout) {
                for key in days.keys.sorted() {
                    guard key >= member.first, key <= member.last,
                          !trainedDates.contains(key),
                          let day = days[key], hasTraining(day) else { continue }
                    other[index] += 1
                    unbookedTraining.insert(key)
                }
            }

            // The verdict is the day's, read once from what the group booked
            // for it and what the log holds. Each send's counts then read it
            // back for the days that send booked.
            var states: [String: DayState] = [:]
            var rows: [DayRow] = Set(byDate.keys).union(unbookedTraining).sorted()
                .map { date in merge(byDate[date] ?? [emptyBooking(on: date)]) }
                .map { booking in
                    let day = days[booking.date]
                    let isCovered = coverage?.covers(booking.date) ?? false
                    let state: DayState
                    if !booking.workout && booking.meals.isEmpty {
                        // A date no send booked at all, swept in above.
                        state = .notBooked
                    } else if !isCovered {
                        state = .outside
                    } else if booking.workout {
                        state = hasTraining(day) ? .logged : .notLogged
                    } else if unbookedTraining.contains(booking.date) {
                        // Booked to eat and trained anyway. The meals are
                        // still this day's, and so is the session -- one row
                        // says both, rather than the session being swallowed
                        // by the dinner booked over it.
                        state = .notBooked
                    } else {
                        // A day that booked no training gets no training
                        // verdict: `not logged` against a day nobody was asked
                        // to train would be Coach inventing a booking to hold
                        // against a client.
                        state = .meals
                    }
                    states[booking.date] = state

                    // A session nobody booked is named by the log, because
                    // there is no booking to name it.
                    let name = state == .notBooked ? (day?.name ?? "") : booking.name
                    let word = self.word(for: state)
                    let joined: (exercises: [ExerciseRow], alsoLogged: [AlsoLoggedRow])
                    switch state {
                    case .logged:
                        joined = join(asked: booking.exercises, logged: working(in: day),
                                      unit: unit, locale: locale, effort: effort)
                    case .notBooked:
                        joined = ([], working(in: day).filter { !$0.sets.isEmpty }
                            .map(alsoLoggedRow))
                    default:
                        joined = ([], [])
                    }
                    let food = isCovered ? foodIn(day) : nil
                    let meals: [MealBooking] = booking.meals.map { meal in
                        var out = meal
                        out.logged = food.flatMap { slotLine(meal, in: $0) }
                        return out
                    }
                    let mealsClause = meals.isEmpty
                        ? "" : mealsBooked(meals.count)
                    // The training word hugs the session it judges; the meal
                    // clause follows it. A day that booked only meals has no
                    // session for it to hug, so what is left -- `outside the
                    // log they sent`, or nothing -- goes last instead.
                    let head = name.isEmpty
                        ? [dayLabel(booking.date, locale: locale), mealsClause, word]
                        : [dayLabel(booking.date, locale: locale), name, word, mealsClause]
                    return DayRow(
                        key: booking.date,
                        state: state,
                        name: name,
                        text: head.filter { !$0.isEmpty }.joined(separator: " · "),
                        // The same clauses, in the same order, with the date
                        // said in words -- one sentence rather than four
                        // fragments. Built here beside `text` rather than from
                        // it, so a clause can never be in one and not the other.
                        spoken: said([spokenDayLabel(booking.date, locale: locale)]
                            + head.dropFirst()),
                        exercises: joined.exercises,
                        alsoLogged: joined.alsoLogged,
                        meals: meals,
                        foodContext: meals.isEmpty ? nil : food.map(foodContext),
                        booked: state == .logged ? [] : booking.exercises.map {
                            pairRow(asked: $0, logged: nil, unit: unit, substituted: false,
                                    absentWord: word, locale: locale, effort: effort)
                        })
                }
            rows.sort { $0.key < $1.key }

            let sends: [Send] = members.enumerated().map { index, member in
                var counts = Counts()
                counts.booked = member.booked.count
                counts.other = other[index]
                for booking in member.booked {
                    if booking.workout { counts.training += 1 }
                    counts.meals += booking.meals.count
                    switch states[booking.date] {
                    case .outside: counts.outside += 1
                    // What became of a day this send booked a session on. A
                    // session another send booked is that send's to count.
                    case .logged where booking.workout: counts.logged += 1
                    case .notLogged where booking.workout: counts.notLogged += 1
                    default: break
                    }
                }
                let range = rangeText(from: member.first, to: member.last, locale: locale)
                return Send(id: member.plan.id, sentAt: member.plan.sentAtEpochSec,
                            from: member.first, to: member.last, range: range,
                            counts: counts, head: headLine(range: range, counts: counts),
                            spokenHead: plainly(headLine(
                                range: spokenRange(from: member.first, to: member.last,
                                                   locale: locale),
                                counts: counts)))
            }

            groups.append(Group(sends: sends, from: span.first, to: span.last, days: rows))
        }

        // Only when there is a meal row for it to be about. A training-only
        // card is byte for byte what it was.
        let anyMeal = groups.contains { group in group.sends.contains { $0.counts.meals > 0 } }
        return Result(groups: groups, byLift: byLift(groups, locale: locale),
                      mealFooter: anyMeal ? mealNote : nil, footer: footer)
    }

    /// A date the group booked nothing for, carried through the same path as a
    /// booked one so a day is built in one place and not two.
    private static func emptyBooking(on date: String) -> Booking {
        Booking(date: date, name: "", workout: false, exercises: [], meals: [])
    }

    /// The sends whose booked spans overlap, as indices into `spans`.
    ///
    /// Two sends that book the same stretch of days are one week to a coach,
    /// even though they left the phone as two links, so their days are drawn
    /// as one list. Two that book different weeks are two weeks and stay
    /// apart -- the card has always read a week at a time and still does.
    ///
    /// Touching is not overlapping: Train booking Mon-Fri and Cook booking the
    /// Saturday after are two stretches, and a group is only ever the days a
    /// coach reads together.
    static func clusters(of spans: [(first: String, last: String)]) -> [[Int]] {
        let order = spans.indices.sorted {
            spans[$0].first == spans[$1].first
                ? spans[$0].last < spans[$1].last
                : spans[$0].first < spans[$1].first
        }
        var out: [[Int]] = []
        var reach = ""
        for index in order {
            if !out.isEmpty, spans[index].first <= reach {
                out[out.count - 1].append(index)
                reach = max(reach, spans[index].last)
            } else {
                out.append([index])
                reach = spans[index].last
            }
        }
        // A group reads newest send first, so the groups do too: the cluster
        // holding the newest send is the one at the top of the card.
        return out.sorted { ($0.min() ?? 0) < ($1.min() ?? 0) }
    }

    /// Two sends booking the same date are one day.
    ///
    /// **Training pools**, exactly as two sessions booked on one date inside a
    /// single payload already pool -- SHARE-FORMAT gives a day one `w` array,
    /// so the log has already merged two sessions into one before Coach sees
    /// it, and the asked side has to be read the same way. A plan edited and
    /// re-sent for the same day is therefore one row whose Asked rows carry
    /// both prescriptions: Coach knows both links went out and cannot know
    /// which one the client opened, so it shows what was asked across them and
    /// picks no winner. An identical re-send never reaches here -- `SentPlan`
    /// replaces a send whose payload hashes the same.
    ///
    /// **Meals do not pool**: two dishes at one dinner are two dishes, and a
    /// coach who booked both wants to see both.
    ///
    /// A session name repeated across sends is said once. Inside one payload,
    /// two sessions of a name are two sessions a coach booked twice and both
    /// are named; across sends it is one session re-sent, and `Upper B · Upper
    /// B` would read as a mistake rather than as a fact.
    ///
    /// One booking merges to itself, unchanged, so a client sent one link a
    /// week reads byte for byte as they always have.
    static func merge(_ list: [Booking]) -> Booking {
        guard let first = list.first else {
            return Booking(date: "", name: "", workout: false, exercises: [], meals: [])
        }
        guard list.count > 1 else { return first }

        var names: [String] = []
        for name in list.map(\.name) where !name.isEmpty && !names.contains(name) {
            names.append(name)
        }
        // Breakfast, lunch, dinner, snack, whichever link carried which -- the
        // order a day is eaten in, as one payload's own meals are already
        // sorted. A slot Coach cannot read sorts last rather than being
        // dropped.
        let meals = list.flatMap(\.meals).enumerated()
            .sorted { left, right in
                let a = left.element.slot < 0 ? 9 : left.element.slot
                let b = right.element.slot < 0 ? 9 : right.element.slot
                return a == b ? left.offset < right.offset : a < b
            }
            .map(\.element)
        return Booking(date: first.date,
                       name: names.joined(separator: " · "),
                       workout: list.contains(where: \.workout),
                       exercises: pooled(list.flatMap(\.exercises)),
                       meals: meals)
    }

    /// The same lines grouped the other way: each prescribed lift across the
    /// sent weeks, its asked and logged rows stacked by date. Same rules, same
    /// strings -- a regrouping of what `compare` already decided, not a second
    /// opinion about it, and it still carries nothing across weeks beyond
    /// putting the days under one heading.
    private static func byLift(_ groups: [Group], locale: Locale) -> [Lift] {
        var order: [String] = []
        var byKey: [String: Lift] = [:]
        for group in groups {
            for day in group.days {
                for exercise in day.exercises + day.booked {
                    if byKey[exercise.key] == nil {
                        byKey[exercise.key] = Lift(key: exercise.key, title: "", entries: [])
                        order.append(exercise.key)
                    }
                    byKey[exercise.key]?.entries.append(
                        LiftEntry(key: day.key, when: dayMonth(day.key, locale: locale),
                                  spokenWhen: spokenDayMonth(day.key, locale: locale),
                                  exercise: exercise))
                }
            }
        }
        return order.compactMap { key in
            guard var lift = byKey[key] else { return nil }
            lift.entries.sort { $0.key < $1.key }
            // The heading is the lift, without the per-day clause: whether one
            // day of it was logged belongs to that day and not to the lift.
            lift.title = lift.entries.first?.exercise.lift ?? ""
            return lift
        }
    }

    // MARK: - Reading a sent payload

    /// Every day a payload books, in date order.
    static func bookings(in payload: PlanPayload) -> [Booking] {
        let workouts = payload.w ?? []
        let recipes = payload.r ?? []
        var names: [String: [String]] = [:]
        var exercises: [String: [Exercise]] = [:]
        var meals: [String: [MealBooking]] = [:]
        var trained: Set<String> = []
        var dates: Set<String> = []

        for entry in payload.k ?? [] {
            guard workouts.indices.contains(entry.x) else { continue }
            let workout = workouts[entry.x]
            dates.insert(entry.d)
            trained.insert(entry.d)
            let name = workout.n.isEmpty ? String(localized: "Session") : workout.n
            names[entry.d, default: []].append(name)
            exercises[entry.d, default: []].append(contentsOf: workout.e.map(asked))
        }

        for entry in payload.m ?? [] {
            // A booking whose recipe is not inlined indexes nothing, exactly
            // as a session whose `x` misses `w` does. Skipped, not guessed at.
            guard recipes.indices.contains(entry.x) else { continue }
            dates.insert(entry.d)
            let label = mealSlots.indices.contains(entry.s) ? mealSlots[entry.s] : nil
            meals[entry.d, default: []].append(mealBooking(
                slot: label == nil ? -1 : entry.s, label: label,
                name: recipes[entry.x].n.isEmpty ? String(localized: "Recipe") : recipes[entry.x].n,
                servings: entry.q > 0 ? entry.q : 1))
        }

        return dates.sorted().map { date in
            // Breakfast, lunch, dinner, snack -- the order a day is eaten in,
            // not the order the coach happened to book them. A slot Coach
            // cannot read sorts last rather than being dropped.
            let ordered = (meals[date] ?? []).enumerated()
                .sorted { left, right in
                    let a = left.element.slot < 0 ? 9 : left.element.slot
                    let b = right.element.slot < 0 ? 9 : right.element.slot
                    return a == b ? left.offset < right.offset : a < b
                }
                .map(\.element)
            return Booking(date: date, name: (names[date] ?? []).joined(separator: " · "),
                           workout: trained.contains(date),
                           exercises: pooled(exercises[date] ?? []), meals: ordered)
        }
    }

    private static func mealBooking(slot: Int, label: String?, name: String,
                                    servings: Double) -> MealBooking {
        MealBooking(
            slot: slot, slotLabel: label, name: name, servings: servings,
            title: [label, name, servingsText(servings)]
                .compactMap { $0 }.joined(separator: " · "),
            logged: nil)
    }

    /// One prescribed exercise off the wire.
    private static func asked(_ wire: PlanWorkoutExercise) -> Exercise {
        let name = wire.n.isEmpty ? "Exercise" : wire.n
        let equipment = wire.q ?? ""
        return Exercise(
            key: matchKey(name: name, equipment: equipment),
            name: name, equipment: equipment,
            eachSide: wire.isEachSide,
            sets: wire.s.map { tuple in
                SetValues(weightLb: value(0, tuple), reps: value(1, tuple), rpe: value(2, tuple),
                          durationSec: value(3, tuple), distanceM: value(4, tuple),
                          // Masked, never compared -- the kit's own reader.
                          side: PlanSetFlags.sideBits(of: tuple).flatMap {
                              $0 == 1 ? .left : $0 == 2 ? .right : nil
                          },
                          isWarmup: false)
            })
    }

    private static func value(_ index: Int, _ tuple: [Double?]) -> Double? {
        index < tuple.count ? tuple[index] : nil
    }

    /// A logged day's exercises with its warmups dropped. Warmups are excluded
    /// on both sides -- masked, never compared, because a left-side warmup
    /// arrives as 3 and `flags == 1` would read it as a working set -- and a
    /// plan never prescribes one.
    private static func working(in day: LoggedDay?) -> [Exercise] {
        pooled((day?.exercises ?? []).map { exercise in
            var stripped = exercise
            stripped.sets = exercise.sets.filter { !$0.isWarmup }
            return stripped
        })
    }

    /// Exercises pooled by name and equipment, keeping first-seen order. The
    /// same key prescribed twice in a day, or logged twice in a day, is one
    /// lift of more sets.
    private static func pooled(_ list: [Exercise]) -> [Exercise] {
        var order: [String] = []
        var byKey: [String: Exercise] = [:]
        for exercise in list {
            if byKey[exercise.key] == nil {
                byKey[exercise.key] = Exercise(key: exercise.key, name: exercise.name,
                                               equipment: exercise.equipment,
                                               eachSide: exercise.eachSide, sets: [])
                order.append(exercise.key)
            }
            // Each side is a property of the lift, not of one booking of it:
            // if either says each side, the sets pooled under it are each side.
            if exercise.eachSide { byKey[exercise.key]?.eachSide = true }
            byKey[exercise.key]?.sets.append(contentsOf: exercise.sets)
        }
        return order.compactMap { byKey[$0] }
    }

    private static func hasTraining(_ day: LoggedDay?) -> Bool {
        !(day?.exercises.isEmpty ?? true)
    }

    // MARK: - Reading a day's food

    /// What a day's log can say about food at all. Three states, not two --
    /// see `FoodState`.
    static func foodIn(_ day: LoggedDay?) -> DayFood {
        let items = day?.food ?? []
        if !items.isEmpty { return DayFood(state: .items, items: items) }
        return DayFood(state: day?.foodTotals?.recordedSomething == true ? .totals : .none,
                       items: [])
    }

    /// What Coach can see of a day's food, said once above that day's meal
    /// rows. `not tied to a meal` is the same guard for an entry the client's
    /// app recorded with no slot.
    static func foodContext(_ food: DayFood) -> String {
        switch food.state {
        case .totals: return String(localized: "Food logged that day, not itemized")
        case .none: return String(localized: "No food logged that day")
        case .items:
            let loose = food.items.filter { $0.slot == nil }.count
            let head = String(localized: "\(food.items.count) foods logged that day")
            return loose > 0 ? String(localized: "\(head) · \(loose) not tied to a meal") : head
        }
    }

    /// What the log holds at one slot -- the entries the client stamped with
    /// it, named as they wrote them.
    ///
    /// Names are printed, never compared. A coach reading `Beef Chilli` under
    /// a booked `Beef Chilli` has made the join themselves, from the same two
    /// facts Coach has, and can see when it is not there; Coach asserting the
    /// match would be right most nights and, the nights it was wrong, would
    /// tell a coach their client ate something they did not.
    ///
    /// nil when nothing can be said per slot: a day Coach cannot see inside,
    /// or a booking whose slot the payload did not give.
    static func slotLine(_ meal: MealBooking, in food: DayFood) -> String? {
        guard food.state == .items, let label = meal.slotLabel else { return nil }
        let place = label.lowercased()
        let mine = food.items.filter { $0.slot == meal.slot }
        guard !mine.isEmpty else { return String(localized: "Nothing logged at \(place)") }
        let names = mine.map(\.name).joined(separator: " · ")
        return String(localized: "Logged at \(place) · \(names)")
    }

    // MARK: - Joining one day

    /// The prescribed and the logged exercises of one day, joined.
    ///
    /// Two passes, in this order, so an exact match always wins:
    ///   1. name and equipment -- a cable pulldown and a machine pulldown are
    ///      not the same lift and a coach prescribing one of them meant it.
    ///   2. name alone, over what is left on each side: the equipment
    ///      substitution, paired and labelled.
    /// Never by position: a client who skips the second exercise would shift
    /// every pairing after it.
    private static func join(asked: [Exercise], logged: [Exercise], unit: String,
                             locale: Locale, effort: EffortScale) -> (exercises: [ExerciseRow], alsoLogged: [AlsoLoggedRow]) {
        var remaining = logged
        func take(_ matches: (Exercise) -> Bool) -> Exercise? {
            guard let index = remaining.firstIndex(where: matches) else { return nil }
            return remaining.remove(at: index)
        }

        var pairs: [(asked: Exercise, logged: Exercise?, substituted: Bool)] = asked.map { exercise in
            let match = take { candidate in candidate.key == exercise.key }
            return (exercise, match, false)
        }
        for index in pairs.indices where pairs[index].logged == nil {
            let wanted = nameKey(pairs[index].asked.name)
            if let match = take({ nameKey($0.name) == wanted }) {
                pairs[index].logged = match
                pairs[index].substituted = true
            }
        }

        return (
            exercises: pairs.map {
                pairRow(asked: $0.asked, logged: $0.logged, unit: unit,
                        substituted: $0.substituted, absentWord: String(localized: "not logged"), locale: locale,
                        effort: effort)
            },
            // Working sets are the claim everywhere else here, so a lift
            // nobody asked for that came back as warmups alone is not
            // "0 sets" on screen.
            alsoLogged: remaining.filter { !$0.sets.isEmpty }.map(alsoLoggedRow))
    }

    private static func alsoLoggedRow(_ exercise: Exercise) -> AlsoLoggedRow {
        AlsoLoggedRow(key: exercise.key, title: title(exercise),
                      text: title(exercise) + " · " + setsText(exercise.sets.count))
    }

    /// One lift's asked row above its logged row.
    ///
    /// `absentWord` is what a lift with nothing logged against it says: "not
    /// logged" on a day the client sent, "outside the log they sent" on a day
    /// they did not. The second exists so the first is never claimed wrongly.
    private static func pairRow(asked: Exercise, logged: Exercise?, unit: String,
                                substituted: Bool, absentWord: String, locale: Locale,
                                effort: EffortScale) -> ExerciseRow {
        let side = sideLine(asked: asked, logged: logged)
        let askedSets = asked.sets
        let loggedSets = logged?.sets ?? []
        let lift = asked.eachSide ? String(localized: "\(title(asked)) · each side") : title(asked)

        var row = ExerciseRow(
            key: asked.key, lift: lift, title: lift,
            state: logged == nil ? .notLogged : .logged,
            substitution: substituted && logged != nil
                ? String(localized: "Asked \(equipmentWord(asked.equipment)) · logged \(equipmentWord(logged?.equipment ?? ""))")
                : nil,
            sideLine: side,
            spokenSideLine: spokenSideLine(asked: asked, logged: logged),
            countLine: nil,
            // A lift with nothing logged against it is one line and no rows:
            // the day row above already says the session was not logged, and
            // repeating the prescription under every lift of a missed day
            // turns a fact into a recital of what someone did not do.
            asked: logged != nil && !askedSets.isEmpty
                ? setRow(label: String(localized: "Asked", comment: "Booked card: the row of what the coach prescribed"),
                         sets: askedSets, unit: unit,
                         suffix: asked.eachSide ? String(localized: " each side", comment: "Booked card: appended to an asked row, leading space kept") : "",
                         locale: locale, effort: effort)
                : nil,
            logged: logged != nil
                ? setRow(label: String(localized: "Logged", comment: "Booked card: the row of what the client logged"),
                         sets: loggedSets, unit: unit, suffix: "", locale: locale,
                         effort: effort)
                : nil)

        // How many were asked for and how many came back, when they differ and
        // there is no side line already saying it per side.
        if logged != nil, side == nil, askedSets.count != loggedSets.count {
            let asked = setsText(askedSets.count)
            row.countLine = String(localized: "Asked \(asked) · logged \(loggedSets.count)")
        }
        if logged == nil { row.title += " · " + absentWord }
        return row
    }

    private static func setRow(label: String, sets: [SetValues], unit: String,
                               suffix: String, locale: Locale, effort: EffortScale) -> SetRow {
        let groups = setGroups(sets, unit: unit, locale: locale, effort: effort)
        return SetRow(label: label, groups: groups, suffix: suffix,
                      text: groupsText(groups) + suffix,
                      spoken: label + " " + groupsSpoken(groups) + suffix)
    }

    /// The side counts LIFT already shows in its own header: "L 3/3 · R 2/3",
    /// the logged count over what the prescription asks for. Over is shown as
    /// over -- "L 4/3", never capped. An each-side exercise's ask is twice its
    /// tuples, which `PrescribedTargets` already works out. An exercise with no
    /// side on either half gets no line at all.
    ///
    /// Printed, not judged. Coach does no arithmetic on the difference between
    /// the two numbers; "three reps short on the left every time" is what a
    /// coach reads off the two rows, not a number this computes.
    private static func sideLine(asked: Exercise, logged: Exercise?) -> String? {
        let targets = PrescribedTargets(sides: asked.sets.map(\.side), eachSide: asked.eachSide)
        let counts = PrescribedTargets(sides: (logged?.sets ?? []).map(\.side), eachSide: false)
        guard targets.left != 0 || targets.right != 0 || counts.left != 0 || counts.right != 0
        else { return nil }
        var text = String(localized: "L \(counts.left)/\(targets.left) · R \(counts.right)/\(targets.right)",
                          comment: "Booked card side counts: logged over asked, left then right")
        // Sets logged with no side are still real work. Saying so beats
        // leaving them out.
        if counts.both > 0 { text = String(localized: "\(text) · \(counts.both) both") }
        return text
    }

    /// `sideLine`, said, from the same two counts -- never by picking the
    /// drawn line apart. "L 3/3 · R 2/3" read literally is a letter, a slash
    /// and the name of a character, on the one line of the card that says what
    /// one side of a person's body did.
    private static func spokenSideLine(asked: Exercise, logged: Exercise?) -> String? {
        let targets = PrescribedTargets(sides: asked.sets.map(\.side), eachSide: asked.eachSide)
        let counts = PrescribedTargets(sides: (logged?.sets ?? []).map(\.side), eachSide: false)
        guard targets.left != 0 || targets.right != 0 || counts.left != 0 || counts.right != 0
        else { return nil }
        var text = String(localized: "left \(counts.left) of \(targets.left), right \(counts.right) of \(targets.right)")
        if counts.both > 0 { text = String(localized: "\(text), \(counts.both) both") }
        return text
    }

    // MARK: - How a set reads

    /// Sets as one group per side, or a single unlabelled group when nothing
    /// is sided. Sets are listed, never paired one to one with the asked row:
    /// if they did three of four sets, Coach cannot say which one they
    /// dropped, so it does not.
    static func setGroups(_ sets: [SetValues], unit: String, locale: Locale = .current,
                          effort: EffortScale = .rpe) -> [SetGroup] {
        guard sets.contains(where: { $0.side != nil }) else {
            return sets.isEmpty ? []
                : [SetGroup(label: "",
                            text: sets.map { setText($0, unit: unit, locale: locale, effort: effort) }
                                .joined(separator: " · "),
                            spoken: sets.map { spokenSetText($0, unit: unit, locale: locale, effort: effort) }
                                .joined(separator: ", "))]
        }
        var groups: [SetGroup] = []
        for side in [SetSide.left, SetSide.right, nil] {
            let mine = sets.filter { $0.side == side }
            guard !mine.isEmpty else { continue }
            groups.append(SetGroup(
                label: side?.shortLabel ?? String(localized: "Both"),
                text: mine.map { setText($0, unit: unit, locale: locale, effort: effort) }.joined(separator: " · "),
                spoken: mine.map { spokenSetText($0, unit: unit, locale: locale, effort: effort) }
                    .joined(separator: ", ")))
        }
        return groups
    }

    static func groupsText(_ groups: [SetGroup]) -> String {
        groups.map { ($0.label.isEmpty ? "" : $0.label + " ") + $0.text }.joined(separator: "   ")
    }

    /// The groups said, one limb after the other. A semicolon between them,
    /// because the sets inside a group are already separated by commas and
    /// "right" has to land as a new column.
    static func groupsSpoken(_ groups: [SetGroup]) -> String {
        groups.map { ($0.label.isEmpty ? "" : sideWord($0.label) + " ") + $0.spoken }
            .joined(separator: "; ")
    }

    /// One set, asked or logged, in the same shape.
    ///
    /// **Both rows come from pounds** -- the stored payload's and the wire's
    /// -- converted once here through `ClientDisplay`. Never from a
    /// `RoutinePrescribedSet`, which stores kilograms: an asked row in kg above
    /// a logged row in lb would be two units in one card, silently and 2.2x
    /// wrong.
    ///
    /// **Blank stays blank.** `[null, 5]` is "5 reps", never "0 × 5".
    static func setText(_ set: SetValues, unit: String, locale: Locale = .current,
                        effort: EffortScale = .rpe) -> String {
        var bits: [String] = []
        if let weight = set.weightLb, let reps = set.reps {
            bits.append("\(weightText(weight, unit: unit, locale: locale)) × \(number(reps))")
        } else if let reps = set.reps {
            bits.append(String(localized: "\(number(reps)) reps"))
        } else if let weight = set.weightLb {
            bits.append("\(weightText(weight, unit: unit, locale: locale)) \(unit)")
        }
        if let distance = set.distanceM {
            bits.append("\(rounded(distance, locale: locale)) m")
        }
        if let seconds = set.durationSec {
            let minutes = Int((seconds / 60).rounded(.down))
            bits.append(minutes > 0
                ? String(format: "%d:%02d", minutes, Int(seconds) % 60)
                : "\(number(seconds))s")
        }
        // "@8", or "RIR 2" when Connect shows effort as RIR: the kit's
        // `Effort`, as Coach web's `plan-log.js` prints it. The stored payload
        // and the wire stay RPE either way.
        if let rpe = set.rpe { bits.append(Effort.inline(rpe: rpe, scale: effort)) }
        return bits.isEmpty ? String(localized: "as written") : bits.joined(separator: " · ")
    }

    /// The same set, said. `×` is the only difference that matters: read
    /// literally it is the name of a character, and "225 by 5" is what a
    /// trainer says out loud anyway.
    static func spokenSetText(_ set: SetValues, unit: String, locale: Locale = .current,
                              effort: EffortScale = .rpe) -> String {
        var bits: [String] = []
        if let weight = set.weightLb, let reps = set.reps {
            bits.append(String(localized: "\(weightText(weight, unit: unit, locale: locale)) by \(number(reps))",
                               comment: "A set read aloud: \"225 by 5\""))
        } else if let reps = set.reps {
            bits.append(String(localized: "\(number(reps)) reps"))
        } else if let weight = set.weightLb {
            bits.append("\(weightText(weight, unit: unit, locale: locale)) \(unit)")
        }
        if let distance = set.distanceM {
            bits.append("\(rounded(distance, locale: locale)) m")
        }
        if let seconds = set.durationSec {
            let minutes = Int((seconds / 60).rounded(.down))
            bits.append(minutes > 0
                ? String(format: "%d:%02d", minutes, Int(seconds) % 60)
                : "\(number(seconds))s")
        }
        // "@8", or "RIR 2" when Connect shows effort as RIR: the kit's
        // `Effort`, as Coach web's `plan-log.js` prints it. The stored payload
        // and the wire stay RPE either way.
        if let rpe = set.rpe { bits.append(Effort.inline(rpe: rpe, scale: effort)) }
        return bits.isEmpty ? String(localized: "as written") : bits.joined(separator: ", ")
    }

    /// A stored pound weight in the client's own unit, rounded to a whole
    /// number as Coach web rounds it. `ClientDisplay` owns the conversion;
    /// nothing converted ever reaches storage or a comparison.
    private static func weightText(_ lb: Double, unit: String, locale: Locale) -> String {
        rounded(ClientDisplay.weightValue(lb: lb, unit: unit), locale: locale)
    }

    /// `Math.round(n).toLocaleString()` -- grouped in the reader's own locale,
    /// because that is what the browser does with `undefined`.
    private static func rounded(_ value: Double, locale: Locale) -> String {
        guard value.isFinite else { return "0" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value.rounded())) ?? "\(Int(value.rounded()))"
    }

    /// A number as JavaScript prints one: no decimal point when it has none.
    /// Reps, RPE and seconds come off the wire as numbers and are printed, not
    /// rounded -- 4.5 reps is what the client logged.
    private static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    // MARK: - Words

    private static func title(_ exercise: Exercise) -> String {
        exercise.equipment.isEmpty ? exercise.name : "\(exercise.name) (\(exercise.equipment))"
    }

    private static func equipmentWord(_ equipment: String) -> String {
        equipment.isEmpty ? String(localized: "no equipment") : equipment
    }

    // MARK: - How a line reads aloud
    //
    // Every line on this card is written with ` · ` between its clauses, which
    // is a comma that takes no vertical space. Aloud it is not a comma:
    // VoiceOver either names the character or passes over it, and either way
    // "Mon 21 Sep · Lower A · logged" arrives as three unrelated fragments.
    // So every line that reaches a screen also carries a spoken form, composed
    // here from the same parts the written one is composed from -- never by a
    // regex over the finished string, which would have to guess whether the
    // `x` in a name the client typed is a multiplication sign.
    //
    // ` · ` becomes a comma, `×` becomes "by", `L`/`R` become "left"/"right",
    // `3/3` becomes "3 of 3", and an abbreviated date becomes the words a
    // person says. **Nothing else.** No word is added that the card does not
    // draw, and `not logged` is as flat aloud as it is on screen.
    //
    // Here rather than in `BookedCardView`, for the reason everything else on
    // this card is here: a sentence a coach reads is a rule, and a rule in a
    // view's `@State` cannot be tested.

    /// ` · ` is the only thing this may touch -- for the lines this type no
    /// longer has the parts of by the time a view asks.
    static func plainly(_ text: String?) -> String {
        (text ?? "").replacingOccurrences(of: " · ", with: ", ")
    }

    private static func said(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "Monday 21 September" -- `dayLabel` in the words a person says. The
    /// locale is the reader's, as everywhere else here.
    static func spokenDayLabel(_ key: String, locale: Locale = .current) -> String {
        guard let weekday = text(key, locale: locale, style: .fullWeekday),
              let month = text(key, locale: locale, style: .fullMonth),
              let day = dayNumber(key) else { return key }
        return String(localized: "\(weekday) \(day) \(month)", comment: "A day read aloud: weekday, day, month")
    }

    /// "21 to 23 September", "28 September to 4 October", "12 October" for one
    /// day. The en dash in `rangeText` is a range sighted and a dash aloud.
    static func spokenRange(from: String, to: String, locale: Locale = .current) -> String {
        guard let left = parts(from), let right = parts(to),
              let leftMonth = text(from, locale: locale, style: .fullMonth),
              let rightMonth = text(to, locale: locale, style: .fullMonth)
        else { return rangeText(from: from, to: to, locale: locale) }
        if from == to { return String(localized: "\(left.day) \(leftMonth)", comment: "A date read aloud: day, month") }
        if left.year == right.year, left.month == right.month {
            return String(localized: "\(left.day) to \(right.day) \(rightMonth)")
        }
        return String(localized: "\(left.day) \(leftMonth) to \(right.day) \(rightMonth)")
    }

    /// "L" and "R" are a column heading, not a word.
    private static func sideWord(_ label: String) -> String {
        if label == SetSide.left.shortLabel { return String(localized: "left") }
        if label == SetSide.right.shortLabel { return String(localized: "right") }
        return label.lowercased()
    }

    // Each counted phrase is one String Catalog entry with plural variants.
    private static func setsText(_ count: Int) -> String { String(localized: "\(count) sets") }
    private static func mealsBooked(_ count: Int) -> String { String(localized: "\(count) meals booked") }

    /// A serving count is a number the coach wrote and may be a half, so it
    /// prints as JavaScript prints one: "1 serving", "2 servings",
    /// "1.5 servings".
    private static func servingsText(_ value: Double) -> String {
        let count = number(value)
        return value == 1 ? String(localized: "\(count) serving") : String(localized: "\(count) servings")
    }

    /// A day that booked only meals has no training verdict at all -- the
    /// empty string, so the clause it would have occupied is simply absent.
    private static func word(for state: DayState) -> String {
        switch state {
        case .logged: return String(localized: "logged")
        case .notLogged: return String(localized: "not logged")
        case .outside: return String(localized: "outside the log they sent")
        case .notBooked: return String(localized: "not booked")
        case .meals: return ""
        }
    }

    /// The head of one send.
    ///
    /// A send with no meals reads exactly as it always has -- `Booked 4 days,
    /// 12–17 Oct · logged 2` -- so a training week's line, and the fixture
    /// that pins it, are unchanged.
    ///
    /// A send with meals says how many it booked, and then names what the
    /// `logged` figure counts: `logged 2` under `Booked 5 days` would read as
    /// two days of five when three of them booked no training at all.
    static func headLine(range: String, counts: Counts) -> String {
        var head = String(localized: "Booked \(counts.booked) days") + ", \(range)"
        if counts.meals > 0 {
            head += " · " + mealsBooked(counts.meals)
        }
        if counts.outside == counts.booked { return head + " · " + String(localized: "no log covering them") }
        if counts.meals == 0 {
            head += " · " + String(localized: "logged \(counts.logged)")
        } else if counts.training > 0 {
            let training = String(localized: "\(counts.training) training days")
            head += " · " + String(localized: "\(training), \(counts.logged) logged")
        }
        if counts.outside > 0 { head += " · " + String(localized: "\(counts.outside) outside the log they sent") }
        if counts.other > 0 {
            head += " · " + String(localized: "\(counts.other) other days logged")
        }
        return head
    }

    // MARK: - Keys

    /// The join key: `ClientDisplay.exerciseKey`'s own spelling -- name and
    /// equipment, because a cable pulldown and a machine pulldown are not the
    /// same lift and a coach prescribing one of them meant it -- folded for
    /// matching, as Coach web folds it.
    static func matchKey(name: String, equipment: String) -> String {
        ClientDisplay.exerciseKey(name: name.trimmingCharacters(in: .whitespaces),
                                  equipment: equipment.trimmingCharacters(in: .whitespaces))
            .lowercased()
    }

    private static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).lowercased()
    }

    // MARK: - Dates

    /// "Mon 13 Oct" -- a day row carries its month, so a row read on its own,
    /// or beside a row from the week before, says which day it is without the
    /// head line above it having to be read again. Day-then-month for the
    /// reason `dayMonth` is.
    static func dayLabel(_ key: String, locale: Locale = .current) -> String {
        guard let weekday = text(key, locale: locale, style: .weekday) else { return key }
        return "\(weekday) \(dayMonth(key, locale: locale))"
    }

    /// "13 October" -- `dayMonth` in the words a person says.
    static func spokenDayMonth(_ key: String, locale: Locale = .current) -> String {
        guard let month = text(key, locale: locale, style: .fullMonth),
              let day = dayNumber(key) else { return key }
        return "\(day) \(month)"
    }

    /// "13 Oct" -- for the by-lift view, where rows cross weeks. Written
    /// day-then-month by hand rather than through a locale's own ordering,
    /// because "12–18 Oct" has to read as a range and a US ordering would put
    /// the month in the middle of it. Coach web does the same.
    static func dayMonth(_ key: String, locale: Locale = .current) -> String {
        guard let month = text(key, locale: locale, style: .month), let day = dayNumber(key)
        else { return key }
        return "\(day) \(month)"
    }

    /// "12–18 Oct", "28 Sep–4 Oct", "12 Oct" for a single day.
    static func rangeText(from: String, to: String, locale: Locale = .current) -> String {
        if from == to { return dayMonth(from, locale: locale) }
        let left = parts(from), right = parts(to)
        if let left, let right, left.year == right.year, left.month == right.month,
           let day = dayNumber(from) {
            return "\(day)–\(dayMonth(to, locale: locale))"
        }
        return "\(dayMonth(from, locale: locale))–\(dayMonth(to, locale: locale))"
    }

    private enum DateStyle { case weekday, month, fullWeekday, fullMonth }

    /// Formatted in the reader's own locale, because that is what Coach web's
    /// `toLocaleDateString(undefined, ...)` does. Noon UTC with the style's
    /// time zone pinned to match, as `RoadFoodDates` already does: a day key
    /// is a calendar day and not an instant.
    private static func text(_ key: String, locale: Locale, style: DateStyle) -> String? {
        guard let parts = parts(key) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: DateComponents(
            year: parts.year, month: parts.month, day: parts.day, hour: 12)) else { return nil }
        var format = Date.FormatStyle(date: .omitted, time: .omitted)
        switch style {
        case .weekday: format = format.weekday(.abbreviated)
        case .month: format = format.month(.abbreviated)
        case .fullWeekday: format = format.weekday(.wide)
        case .fullMonth: format = format.month(.wide)
        }
        format = format.locale(locale)
        format.timeZone = calendar.timeZone
        return date.formatted(format)
    }

    private static func dayNumber(_ key: String) -> Int? { parts(key)?.day }

    private static func parts(_ key: String) -> (year: Int, month: Int, day: Int)? {
        let pieces = key.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, let year = Int(pieces[0]), let month = Int(pieces[1]),
              let day = Int(pieces[2]), (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return (year, month, day)
    }

    // MARK: - Every sentence, flattened

    /// Every sentence this card can produce, in the order a coach reads them.
    /// The line-discipline tests run over this rather than over a view, so a
    /// string that judges a client fails a test the day it is written rather
    /// than the day someone notices it on screen.
    static func lines(_ result: Result) -> [String] {
        var out: [String] = []
        for group in result.groups {
            // One head line per send, each describing its own send, above the
            // days they were read together on -- see `Group`.
            out.append(contentsOf: group.sends.map(\.head))
            for day in group.days {
                out.append(day.text)
                for exercise in day.exercises {
                    out.append(contentsOf: exerciseLines(exercise, sayTitle: true))
                }
                if !day.alsoLogged.isEmpty {
                    out.append(String(localized: "Also logged"))
                    out.append(contentsOf: day.alsoLogged.map(\.text))
                }
                // Meals last, under the training they sit beside, in the order
                // a day is eaten. Every sentence they can produce runs through
                // here, so the line-discipline tests cover them exactly as
                // they cover a lift.
                if !day.meals.isEmpty {
                    out.append(String(localized: "Meals"))
                    if let context = day.foodContext { out.append(context) }
                    for meal in day.meals {
                        out.append(meal.title)
                        if let logged = meal.logged { out.append(logged) }
                    }
                }
            }
        }
        // The other way round. The same lines under a lift's heading rather
        // than a day's, so the second view is pinned by the same tests as the
        // first rather than being the one place a sentence could slip through.
        if !result.byLift.isEmpty {
            out.append(String(localized: "By lift"))
            for lift in result.byLift {
                out.append(lift.title)
                for entry in lift.entries {
                    out.append(entry.when)
                    out.append(contentsOf: exerciseLines(entry.exercise,
                                                         sayTitle: entry.exercise.state != .logged))
                }
            }
        }
        if !out.isEmpty, let mealFooter = result.mealFooter { out.append(mealFooter) }
        if !out.isEmpty { out.append(result.footer) }
        return out
    }

    /// Every sentence a screen reader can be handed, in the order it is read
    /// -- `lines`, said.
    ///
    /// Its own list rather than a widening of `lines`, which is checked
    /// against `plan-log-expected.json`, the fixture all three Coach builds
    /// share. This exists so the line-discipline tests -- nothing here tells a
    /// coach what to do, nothing here aggregates a client into a score -- run
    /// over what is announced as well as over what is drawn. An accessibility
    /// label is a sentence a coach reads, and it is held to the same rule.
    static func spokenLines(_ result: Result) -> [String] {
        var out: [String] = []
        for group in result.groups {
            out.append(contentsOf: group.sends.map(\.spokenHead))
            for day in group.days {
                out.append(day.spoken)
                out.append(contentsOf: day.exercises.map(\.spoken))
                if !day.alsoLogged.isEmpty {
                    out.append(String(localized: "Also logged"))
                    out.append(contentsOf: day.alsoLogged.map(\.spoken))
                }
                if !day.meals.isEmpty {
                    out.append(String(localized: "Meals"))
                    if let context = day.spokenFoodContext { out.append(context) }
                    for meal in day.meals {
                        out.append(meal.spokenTitle)
                        if let logged = meal.spokenLogged { out.append(logged) }
                    }
                }
            }
        }
        if !result.byLift.isEmpty {
            out.append(String(localized: "By lift"))
            for lift in result.byLift {
                out.append(lift.spokenTitle)
                for entry in lift.entries {
                    out.append(entry.spokenWhen)
                    out.append(entry.exercise.spoken)
                }

            }
        }
        if !out.isEmpty, let mealFooter = result.mealFooter { out.append(mealFooter) }
        if !out.isEmpty { out.append(result.footer) }
        return out
    }

    private static func exerciseLines(_ exercise: ExerciseRow, sayTitle: Bool) -> [String] {
        var out: [String] = []
        if sayTitle { out.append(exercise.title) }
        if let side = exercise.sideLine { out.append(side) }
        if let count = exercise.countLine { out.append(count) }
        if let asked = exercise.asked { out.append(asked.label + " " + asked.text) }
        if let logged = exercise.logged { out.append(logged.label + " " + logged.text) }
        // Under the pair, as it sits on screen: the substitution line says
        // what the two rows above it are, and reads as nonsense above them.
        if let substitution = exercise.substitution { out.append(substitution) }
        return out
    }
}
