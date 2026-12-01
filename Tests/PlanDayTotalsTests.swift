import XCTest
import SwiftData
import CryptoKit
import LiftCore
@testable import Coach

/// Day totals in Cook → Plan (LIFT superproject,
/// `docs/superpowers/specs/2026-11-30-plan-day-totals-design.md`, "Behavior to
/// pin in tests" 1-6). The lines are the kit's `PlanDayTotals`; what Coach
/// owns is where the figures come from (`PlanDayFigures`): the recipe's
/// current per-serving nutrition times servings, and the selected plan
/// client's own goal.
final class PlanDayTotalsTests: XCTestCase {

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private let day = "2026-12-01"

    private func recipe(_ name: String, _ facts: NutritionFacts?, in ctx: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: 4, nutritionPerServing: facts)
        ctx.insert(recipe)
        return recipe
    }

    private func meal(_ recipe: Recipe, _ slot: MealType, servings: Double = 1,
                      on dayKey: String? = nil, in ctx: ModelContext) throws -> PlannedMeal {
        let date = try XCTUnwrap(DayKey.date(from: dayKey ?? day))
        let meal = PlannedMeal(recipe: recipe, mealType: slot, plannedFor: date, servings: servings)
        ctx.insert(meal)
        return meal
    }

    private func client(_ id: String, goal: (Int, Int, Int, Int)?, in ctx: ModelContext) -> Client {
        let client = Client(id: id, name: id, displayUnit: "lb", platform: nil)
        ctx.insert(client)
        if let goal {
            let g = Goal(client: client, calories: goal.0, proteinG: goal.1, fatG: goal.3,
                         carbsG: goal.2, fiberG: 30)
            ctx.insert(g)
            client.goal = g
        }
        return client
    }

    // MARK: 1. Every fixture case gives its exact lines

    private struct Fixture: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id: String
            let meals: [Figures?]
            let goal: Figures?
            let lines: [String]
        }
        struct Figures: Decodable {
            let calories: Double, proteinG: Double, carbsG: Double, fatG: Double
            var kit: PlanDayTotals.Figures {
                .init(calories: calories, proteinG: proteinG, carbsG: carbsG, fatG: fatG)
            }
        }
    }

    private func fixtureURL(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "plan-day-totals-cases", withExtension: ext),
                      "Tests/Fixtures/plan-day-totals-cases.\(ext) is missing from the test bundle")
    }

    func testTheBundledFixtureIsTheKitsBytes() throws {
        let pinned = try String(contentsOf: fixtureURL("sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled plan-day-totals-cases.json does not match its .sha256. Copy \
            dugcanlift-kit/data/plan-day-totals-cases.json AND .sha256 over together.
            """)
    }

    func testEveryFixtureCaseGivesItsExactLines() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixtureURL("json")))
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 10)
        for test in fixture.cases {
            XCTAssertEqual(PlanDayTotals.lines(meals: test.meals.map { $0?.kit }, goal: test.goal?.kit),
                           test.lines, test.id)
        }
    }

    // MARK: 2. A meal without nutrition is never counted as zero

    func testAMealWithoutNutritionIsLeftOutAndSaidSo() throws {
        let ctx = try context()
        let chilli = recipe("Chilli", NutritionFacts(calories: 500, proteinG: 40, carbsG: 50, fatG: 15), in: ctx)
        let unknown = recipe("Unknown", nil, in: ctx)
        let unset = recipe("Unset", NutritionFacts(calories: 0, proteinG: 0, carbsG: 0, fatG: 0), in: ctx)
        let gone = recipe("Gone", NutritionFacts(calories: 900, proteinG: 1, carbsG: 1, fatG: 1), in: ctx)
        let meals = [try meal(chilli, .dinner, in: ctx), try meal(unknown, .breakfast, in: ctx),
                     try meal(unset, .lunch, in: ctx), try meal(gone, .snack, in: ctx)]
        // The recipe is gone: the meal is still booked, with no nutrition.
        let recipes = PlanDayFigures.byID([chilli, unknown, unset])

        XCTAssertEqual(PlanDayFigures.lines(on: day, in: meals, recipes: recipes, goal: nil), [
            "500 kcal · from 1 of 4 meals",
            "Protein 40 g · Carbs 50 g · Fat 15 g",
        ])
    }

    func testFromAppearsOnlyWhenSomeMealsLackNutrition() throws {
        let ctx = try context()
        let a = recipe("A", NutritionFacts(calories: 400, proteinG: 30, carbsG: 40, fatG: 10), in: ctx)
        let b = recipe("B", NutritionFacts(calories: 600, proteinG: 50, carbsG: 60, fatG: 20), in: ctx)
        let none = recipe("None", nil, in: ctx)
        let recipes = PlanDayFigures.byID([a, b, none])

        let full = [try meal(a, .breakfast, in: ctx), try meal(b, .dinner, servings: 2, in: ctx)]
        XCTAssertEqual(PlanDayFigures.lines(on: day, in: full, recipes: recipes, goal: nil),
                       ["1600 kcal", "Protein 130 g · Carbs 160 g · Fat 50 g"])

        let empty = [try meal(none, .lunch, in: ctx), try meal(none, .snack, in: ctx)]
        XCTAssertEqual(PlanDayFigures.lines(on: day, in: empty, recipes: recipes, goal: nil), [],
                       "a day whose meals all lack nutrition shows nothing")
        XCTAssertEqual(PlanDayFigures.lines(on: "2026-12-02", in: full, recipes: recipes, goal: nil), [],
                       "a day with no planned meals shows nothing")
    }

    // MARK: 3. No goal shows totals only

    func testAClientWithNoGoalOrAZeroCalorieGoalReadsTotalsOnly() throws {
        let ctx = try context()
        let a = recipe("A", NutritionFacts(calories: 400, proteinG: 30, carbsG: 40, fatG: 10), in: ctx)
        let meals = [try meal(a, .lunch, in: ctx)]
        let recipes = PlanDayFigures.byID([a])
        let clients = [client("none", goal: nil, in: ctx), client("zero", goal: (0, 160, 167, 49), in: ctx)]

        for id in ["none", "zero", "not-a-client", ""] {
            let goal = PlanDayFigures.goal(clientID: id, in: clients)
            XCTAssertEqual(PlanDayFigures.lines(on: day, in: meals, recipes: recipes, goal: goal),
                           ["400 kcal", "Protein 30 g · Carbs 40 g · Fat 10 g"], id)
        }
    }

    // MARK: 4. Coach reads the selected client's goal

    func testTheSelectedClientsOwnGoalIsTheOneReadAndSwitchingChangesIt() throws {
        let ctx = try context()
        let a = recipe("A", NutritionFacts(calories: 520, proteinG: 38, carbsG: 45, fatG: 18), in: ctx)
        let meals = [try meal(a, .lunch, in: ctx)]
        let recipes = PlanDayFigures.byID([a])
        let clients = [client("ana", goal: (1748, 160, 167, 49), in: ctx),
                       client("ben", goal: (2400, 180, 250, 80), in: ctx)]

        XCTAssertEqual(PlanDayFigures.goal(clientID: "ana", in: clients),
                       PlanDayTotals.Figures(calories: 1748, proteinG: 160, carbsG: 167, fatG: 49))
        XCTAssertEqual(PlanDayFigures.lines(on: day, in: meals, recipes: recipes,
                                            goal: PlanDayFigures.goal(clientID: "ana", in: clients)),
                       ["520 of 1748 kcal", "Protein 38 of 160 g · Carbs 45 of 167 g · Fat 18 of 49 g"])
        XCTAssertEqual(PlanDayFigures.lines(on: day, in: meals, recipes: recipes,
                                            goal: PlanDayFigures.goal(clientID: "ben", in: clients)),
                       ["520 of 2400 kcal", "Protein 38 of 180 g · Carbs 45 of 250 g · Fat 18 of 80 g"])
    }

    // MARK: 5. Each meal's contribution is the figure the plan link sends

    func testEachMealsFiguresAreTheRecipesCurrentNutritionTimesServingsAsSent() throws {
        let ctx = try context()
        let chilli = recipe("Chilli", NutritionFacts(calories: 438.4, proteinG: 36.25, carbsG: 31.1,
                                                     fatG: 19.05, fiberG: 9), in: ctx)
        let oats = recipe("Oats", NutritionFacts(calories: 310, proteinG: 12.5, carbsG: 54, fatG: 6.3), in: ctx)
        let meals = [try meal(chilli, .dinner, servings: 1.5, in: ctx),
                     try meal(oats, .breakfast, servings: 0.5, in: ctx)]
        try ctx.save()
        // The booking's own snapshot is not the source: the coach edits the
        // recipe after booking, and the day reads the edit, as the link does.
        chilli.nutritionPerServing = NutritionFacts(calories: 450.7, proteinG: 38.3, carbsG: 30.9,
                                                    fatG: 18.45, fiberG: 9)
        let recipes = PlanDayFigures.byID([chilli, oats])

        let figures = PlanDayFigures.meals(on: day, in: meals, recipes: recipes)
        // Slot order: breakfast, then dinner. Unrounded.
        XCTAssertEqual(figures, [
            PlanDayTotals.Figures(calories: 310 * 0.5, proteinG: 12.5 * 0.5, carbsG: 54 * 0.5, fatG: 6.3 * 0.5),
            PlanDayTotals.Figures(calories: 450.7 * 1.5, proteinG: 38.3 * 1.5, carbsG: 30.9 * 1.5,
                                  fatG: 18.45 * 1.5),
        ])

        // And it is what the plan link carries: `u` times `q`, meal by meal.
        let json = try XCTUnwrap(PlanLinkEncoder.json(recipes: [chilli, oats], meals: meals,
                                                      lifterID: "ana", coachName: "Doug"))
        let payload = try JSONDecoder().decode(PlanPayload.self, from: json)
        let sent: [PlanDayTotals.Figures?] = try XCTUnwrap(payload.m)
            .filter { $0.d == day }
            .sorted { $0.s < $1.s }
            .map { m in
                let u = try XCTUnwrap(payload.r?[m.x].u)
                return PlanDayTotals.Figures(calories: u[0] * m.q, proteinG: u[1] * m.q,
                                             carbsG: u[2] * m.q, fatG: u[3] * m.q)
            }
        XCTAssertEqual(figures, sent)
    }

    // MARK: 6. The plan link is byte-identical, and nothing new is stored

    func testTotalsChangeNoByteOfTheLinkAndStoreNothing() throws {
        let ctx = try context()
        let a = recipe("A", NutritionFacts(calories: 520, proteinG: 38, carbsG: 45, fatG: 18), in: ctx)
        let b = recipe("B", nil, in: ctx)
        let clients = [client("ana", goal: (1748, 160, 167, 49), in: ctx)]
        let meals = [try meal(a, .lunch, servings: 2, in: ctx), try meal(b, .dinner, in: ctx)]
        try ctx.save()

        let before = PlanLinkEncoder.fragment(recipes: [a, b], meals: meals, lifterID: "ana", coachName: "Doug")
        let defaultsBefore = UserDefaults.standard.dictionaryRepresentation().keys.sorted()

        let lines = PlanDayFigures.lines(on: day, in: meals, recipes: PlanDayFigures.byID([a, b]),
                                         goal: PlanDayFigures.goal(clientID: "ana", in: clients))
        XCTAssertEqual(lines.first, "1040 of 1748 kcal · from 1 of 2 meals")

        XCTAssertEqual(PlanLinkEncoder.fragment(recipes: [a, b], meals: meals, lifterID: "ana",
                                                coachName: "Doug"), before)
        XCTAssertFalse(ctx.hasChanges, "computing a day's totals writes nothing to the store")
        XCTAssertEqual(UserDefaults.standard.dictionaryRepresentation().keys.sorted(), defaultsBefore,
                       "and nothing to preferences")
        XCTAssertEqual(a.nutritionPerServing?.calories, 520)
        XCTAssertEqual(meals.map(\.servings), [2, 1])
    }
}
