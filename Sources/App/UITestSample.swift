#if DEBUG
import Foundation
import SwiftData
import LiftCore

/// Debug builds only: `-coachUITestSample` on launch opens Coach on an
/// in-memory store holding sample data, for `CoachUITests` (Move without a
/// drag, and the screenshots a PR carries). Never compiled into a release
/// build, and never on without the argument, so a coach's store is never
/// touched: the store is in memory, and the preferences it writes are its own
/// keys cleared first on the simulator running the test.
enum UITestSample {
    static let argument = "-coachUITestSample"

    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// The keys the sample writes, cleared at launch so each run starts the same.
    private static let keys = [MealOwners.key, RecipeTagStore.storageKey, FillWeekInput.slotsKey,
                               "planClientID"]

    /// The on-disk store a debug build opens without the argument: the same
    /// store, at the same place, as `modelContainer(for:)` opens.
    static let live: ModelContainer = {
        // swiftlint:disable:next force_try
        try! ModelContainer(for: Schema(CoachSchema.models))
    }()

    /// Built once: the scene's body may be evaluated more than once.
    static let shared: ModelContainer = container()

    private static func container() -> ModelContainer {
        // swiftlint:disable:next force_try
        let container = try! ModelContainer(for: Schema(CoachSchema.models),
                                            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let defaults = UserDefaults.standard
        for key in keys { defaults.removeObject(forKey: key) }
        seed(ModelContext(container), defaults: defaults)
        return container
    }

    private static func seed(_ ctx: ModelContext, defaults: UserDefaults) {
        func client(_ id: String, _ name: String, _ goal: (Int, Int, Int, Int)?) {
            let c = Client(id: id, name: name, displayUnit: "lb", platform: "ios")
            ctx.insert(c)
            if let goal {
                let g = Goal(client: c, calories: goal.0, proteinG: goal.1, fatG: goal.3, carbsG: goal.2, fiberG: 30)
                ctx.insert(g)
                c.goal = g
            }
        }
        client("jordan01", "Jordan Reyes", (1800, 140, 180, 60))
        client("sam00002", "Sam Ortiz", nil)

        var tags: [UUID: [String]] = [:]
        @discardableResult
        func recipe(_ name: String, _ servings: Double, _ m: (Double, Double, Double, Double)?,
                    _ t: [String], _ lines: [String]) -> Recipe {
            let r = Recipe(name: name, servings: servings, steps: ["Prep everything.", "Cook it through.", "Serve."],
                           nutritionPerServing: m.map {
                               NutritionFacts(calories: $0.0, proteinG: $0.1, carbsG: $0.2, fatG: $0.3)
                           })
            ctx.insert(r)
            for (i, line) in lines.enumerated() {
                let ingredient = IngredientParser.parse(line, sortOrder: i)
                ingredient.recipe = r
                ctx.insert(ingredient)
            }
            if !t.isEmpty { tags[r.id] = t }
            return r
        }
        let oats = recipe("Overnight oats", 1, (420, 24, 58, 11), ["breakfast"],
                          ["80 g rolled oats", "200 g greek yogurt", "100 g blueberries"])
        recipe("Egg and spinach scramble", 1, (360, 28, 8, 24), ["breakfast"], ["3 eggs", "60 g spinach"])
        recipe("Chicken burrito bowl", 4, (610, 46, 68, 15), ["lunch", "high protein"],
               ["600 g chicken breast", "300 g rice", "1 can black beans", "2 onions"])
        recipe("Tuna salad wrap", 2, (480, 38, 42, 16), ["lunch"], ["2 cans tuna", "2 tortillas"])
        recipe("Turkey chili", 6, (520, 42, 38, 18), ["dinner", "high protein"],
               ["900 g turkey mince", "2 cans kidney beans", "2 onions", "2 tbsp chili powder"])
        recipe("Salmon rice bowl", 2, (640, 40, 62, 22), ["dinner"], ["2 salmon fillets", "200 g rice"])
        recipe("Lentil soup", 4, (380, 22, 56, 7), ["dinner"], ["300 g red lentils", "2 onions", "2 carrots"])
        recipe("Protein smoothie", 1, (310, 32, 34, 6), ["snack"], ["1 banana", "30 g whey protein"])
        recipe("Roast turkey", 8, (450, 52, 2, 24), ["Thanksgiving"], ["5000 g turkey", "2 onions", "50 g butter"])
        recipe("Cornbread stuffing", 6, (330, 7, 44, 14), ["Thanksgiving"],
               ["400 g cornbread", "1 onions", "2 celery sticks"])
        recipe("Cranberry sauce", 8, nil, ["Thanksgiving"], ["340 g cranberries", "150 g sugar"])

        // Tomorrow's breakfast, already planned for Jordan.
        if let tomorrow = DayKey.adding(days: 1, to: DayKey.today), let date = DayKey.date(from: tomorrow) {
            let meal = PlannedMeal(recipe: oats, mealType: .breakfast, plannedFor: date)
            ctx.insert(meal)
            MealOwners.save([meal.id.uuidString: "jordan01"], to: defaults)
        }

        // A superset, an each-side exercise with a left drop set, a drop set.
        let routine = Routine(name: "Push A")
        ctx.insert(routine)
        let specs: [(String, String, [(Double, Int)])] = [
            ("Dumbbell Bench Press", "Dumbbell", [(60, 10), (60, 10), (60, 8)]),
            ("Single Arm Cable Fly", "Cable", [(30, 12), (20, 12)]),
            ("Lateral Raise", "Dumbbell", [(25, 15), (15, 15)]),
        ]
        for (index, spec) in specs.enumerated() {
            let exercise = RoutineExercise(name: spec.0, equipment: spec.1, orderIndex: index)
            ctx.insert(exercise)
            exercise.routine = routine
            for (order, set) in spec.2.enumerated() {
                let row = RoutinePrescribedSet(orderIndex: order, targetWeightKg: PlanLinkEncoder.lbToKg(set.0),
                                               targetReps: set.1)
                ctx.insert(row)
                row.exercise = exercise
            }
        }
        try? ctx.save()
        let exercises = routine.orderedExercises
        PrescriptionTypes.setGroupedWithNext(true, at: 0, in: routine, context: ctx)
        PrescriptionSides.setEachSide(true, for: exercises[1].id, in: ctx)
        PrescriptionSides.setSide(.left, for: exercises[1].orderedSets[1].id, in: ctx)
        PrescriptionTypes.setKind(.drop, for: exercises[1].orderedSets[1].id, in: ctx)
        PrescriptionTypes.setKind(.drop, for: exercises[2].orderedSets[1].id, in: ctx)
        try? ctx.save()

        let store = RecipeTagStore(defaults: defaults)
        for (id, t) in tags { store.set(t, for: id) }
    }
}
#endif
