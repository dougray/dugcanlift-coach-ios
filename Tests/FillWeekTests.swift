import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Coach

/// "Fill this week" (spec section 19, "Behavior to pin in tests" 1-5). The
/// search is the kit's `FillWeek`; Coach's half is the input (the plan
/// client's own goal, this client's meals, the recipes' current figures) and
/// the review, which books nothing until "Add N meals to the plan".
final class FillWeekTests: XCTestCase {

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private var suites: [String: UserDefaults] = [:]

    /// Never `.standard` (CLAUDE.md, "A test that takes the default
    /// `defaults:` writes into the shipped app").
    private func isolatedDefaults(_ label: String = #function) -> UserDefaults {
        let name = "FillWeekTests." + label.replacingOccurrences(of: "()", with: "")
        if let existing = suites[name] { return existing }
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        suites[name] = suite
        return suite
    }

    private let week = PlanWeek(startDayKey: "2026-12-07").days

    private func recipe(_ name: String, _ kcal: Double, p: Double = 0, c: Double = 0, f: Double = 0,
                        in ctx: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: 4,
                            nutritionPerServing: NutritionFacts(calories: kcal, proteinG: p, carbsG: c, fatG: f))
        ctx.insert(recipe)
        return recipe
    }

    private func client(_ id: String, _ name: String, goal: (Int, Int, Int, Int)?, in ctx: ModelContext) -> Client {
        let client = Client(id: id, name: name, displayUnit: "lb", platform: nil)
        ctx.insert(client)
        if let goal {
            let g = Goal(client: client, calories: goal.0, proteinG: goal.1, fatG: goal.3, carbsG: goal.2, fiberG: 30)
            ctx.insert(g)
            client.goal = g
        }
        return client
    }

    private func meal(_ recipe: Recipe, _ day: String, _ slot: MealType, servings: Double = 1,
                      in ctx: ModelContext) throws -> PlannedMeal {
        let meal = PlannedMeal(recipe: recipe, mealType: slot, plannedFor: try XCTUnwrap(DayKey.date(from: day)),
                               servings: servings)
        ctx.insert(meal)
        return meal
    }

    // MARK: - When it is offered

    func testNoGoalDisablesFill() throws {
        let ctx = try context()
        let recipes = [recipe("Chili", 500, in: ctx)]
        let none = client("jordan", "Jordan", goal: nil, in: ctx)
        let zero = client("sam", "Sam", goal: (0, 150, 200, 60), in: ctx)
        let clients = [none, zero]

        XCTAssertEqual(FillWeekInput.availability(clientID: "jordan", clients: clients, recipes: recipes),
                       .disabled("Jordan hasn't sent a goal, so there is nothing to aim at."))
        XCTAssertEqual(FillWeekInput.availability(clientID: "sam", clients: clients, recipes: recipes),
                       .disabled("Sam hasn't sent a goal, so there is nothing to aim at."))
        // No client picked: the plan's own "Pick a client" state, no button.
        XCTAssertEqual(FillWeekInput.availability(clientID: "", clients: clients, recipes: recipes), .hidden)
    }

    func testNoRecipeWithMacrosDisablesFill() throws {
        let ctx = try context()
        let ana = client("ana", "Ana", goal: (2000, 150, 200, 60), in: ctx)
        let bare = Recipe(name: "Toast")
        let zeros = recipe("Water", 0, in: ctx)
        ctx.insert(bare)
        XCTAssertEqual(FillWeekInput.availability(clientID: "ana", clients: [ana], recipes: [bare, zeros]),
                       .disabled("None of your recipes has macros yet."))
        XCTAssertEqual(FillWeekInput.availability(clientID: "ana", clients: [ana], recipes: []),
                       .disabled("None of your recipes has macros yet."))
        XCTAssertEqual(FillWeekInput.availability(clientID: "ana", clients: [ana],
                                                  recipes: [bare, recipe("Chili", 500, in: ctx)]), .enabled)
    }

    func testSwitchingClientsChangesTheGoal() throws {
        let ctx = try context()
        let chili = recipe("Chili", 500, p: 40, c: 40, f: 20, in: ctx)
        let ana = client("ana", "Ana", goal: (600, 0, 0, 0), in: ctx)
        let ben = client("ben", "Ben", goal: (1000, 0, 0, 0), in: ctx)
        let clients = [ana, ben]

        func pick(for id: String) -> FillWeek.Result {
            FillWeek.suggest(FillWeekInput.request(
                today: "2026-12-07", days: ["2026-12-07"], slots: [.dinner],
                goal: PlanDayFigures.goal(clientID: id, in: clients), chip: nil, recipes: [chili], tags: [:],
                mine: []))
        }
        XCTAssertEqual(pick(for: "ana").picks.map(\.servings), [1])
        XCTAssertEqual(pick(for: "ben").picks.map(\.servings), [2])
    }

    // MARK: - The input

    func testDaysBeforeTodayAreSkipped() throws {
        let ctx = try context()
        let chili = recipe("Chili", 500, in: ctx)
        let result = FillWeek.suggest(FillWeekInput.request(
            today: "2026-12-09", days: week, slots: [.dinner], goal: .init(calories: 500, proteinG: 0, carbsG: 0, fatG: 0),
            chip: nil, recipes: [chili, recipe("Soup", 500, in: ctx), recipe("Stew", 500, in: ctx)],
            tags: [:], mine: []))
        XCTAssertEqual(result.daysSkipped, 2)
        XCTAssertFalse(result.picks.contains { $0.day < "2026-12-09" })
        XCTAssertTrue(FillWeek.summary(result).contains("2 days before today were skipped."))
    }

    func testOnlyThisClientsMealsInTheWeekCount() throws {
        let ctx = try context()
        let chili = recipe("Chili", 500, in: ctx)
        let mine = [try meal(chili, "2026-12-07", .dinner, in: ctx)]
        let request = FillWeekInput.request(
            today: "2026-12-07", days: ["2026-12-07"], slots: [.dinner], goal: nil, chip: nil,
            recipes: [chili], tags: [chili.id: ["dinner"]], mine: mine + [try meal(chili, "2026-12-20", .lunch, in: ctx)])
        XCTAssertEqual(request.planned, [FillWeek.Planned(day: "2026-12-07", slot: "dinner",
                                                          recipeID: chili.id.uuidString,
                                                          figures: .init(calories: 500, proteinG: 0, carbsG: 0, fatG: 0))])
        XCTAssertEqual(request.recipes.first?.tags, ["dinner"])
    }

    func testARecipeWithoutMacrosIsNeverPicked() throws {
        let ctx = try context()
        let bare = Recipe(name: "Aardvark stew")
        ctx.insert(bare)
        let zeros = recipe("Air", 0, in: ctx)
        let chili = recipe("Chili", 900, in: ctx)
        let result = FillWeek.suggest(FillWeekInput.request(
            today: "2026-12-07", days: week, slots: MealType.allCases,
            goal: .init(calories: 400, proteinG: 0, carbsG: 0, fatG: 0),
            chip: nil, recipes: [bare, zeros, chili], tags: [:], mine: []))
        XCTAssertFalse(result.picks.contains { $0.recipeID == bare.id.uuidString || $0.recipeID == zeros.id.uuidString })
        XCTAssertEqual(result.recipesWithoutMacros, 2)
        XCTAssertTrue(FillWeek.summary(result).contains("2 recipes have no macros, so they were not used."))
    }

    func testFillRemembersSlotsOnTheDevice() {
        let defaults = isolatedDefaults()
        XCTAssertEqual(FillWeekInput.slots(in: defaults), [.breakfast, .lunch, .dinner])
        FillWeekInput.save([.snack, .breakfast], to: defaults)
        XCTAssertEqual(defaults.array(forKey: "fillWeekSlots") as? [String], ["breakfast", "snack"])
        XCTAssertEqual(FillWeekInput.slots(in: defaults), [.breakfast, .snack])
        FillWeekInput.save([], to: defaults)
        XCTAssertEqual(FillWeekInput.slots(in: defaults), [], "none on is remembered; Suggest is then disabled")
        defaults.set("junk", forKey: "fillWeekSlots")
        XCTAssertEqual(FillWeekInput.slots(in: defaults), [.breakfast, .lunch, .dinner])
    }

    // MARK: - The review

    private struct Week {
        let ctx: ModelContext
        let ana: Client
        let oats: Recipe, chili: Recipe, bowl: Recipe
        let planned: PlannedMeal
        let review: FillWeekReview
    }

    private func reviewed() throws -> Week {
        let ctx = try context()
        let ana = client("ana", "Ana", goal: (1800, 140, 180, 60), in: ctx)
        let oats = recipe("Overnight oats", 400, p: 20, c: 60, f: 10, in: ctx)
        let chili = recipe("Turkey chili", 520, p: 42, c: 38, f: 18, in: ctx)
        let bowl = recipe("Chicken burrito bowl", 640, p: 48, c: 70, f: 16, in: ctx)
        let planned = try meal(oats, "2026-12-08", .breakfast, in: ctx)
        try ctx.save()
        let result = FillWeek.suggest(FillWeekInput.request(
            today: "2026-12-07", days: week, slots: [.breakfast, .lunch, .dinner],
            goal: PlanDayFigures.goal(of: ana), chip: nil, recipes: [oats, chili, bowl], tags: [:],
            mine: [planned]))
        return Week(ctx: ctx, ana: ana, oats: oats, chili: chili, bowl: bowl, planned: planned,
                    review: FillWeekReview(result: result))
    }

    func testFillBooksNothingUntilAdd() throws {
        let w = try reviewed()
        let defaults = isolatedDefaults()
        var review = w.review
        XCTAssertFalse(review.suggestions.isEmpty)
        // Edits in the review touch nothing in the store.
        let first = try XCTUnwrap(review.suggestions.first)
        review.setServings(3, for: first.id)
        review.change(first.id, to: w.chili.id)
        review.remove(try XCTUnwrap(review.suggestions.last).id)
        XCTAssertFalse(w.ctx.hasChanges)
        XCTAssertEqual(try w.ctx.fetchCount(FetchDescriptor<PlannedMeal>()), 1)
        XCTAssertNil(defaults.data(forKey: MealOwners.key))

        let count = try review.book(clientID: "ana", recipes: PlanDayFigures.byID([w.oats, w.chili, w.bowl]),
                                    in: w.ctx, defaults: defaults)
        XCTAssertEqual(count, review.suggestions.count)
        let meals = try w.ctx.fetch(FetchDescriptor<PlannedMeal>())
        XCTAssertEqual(meals.count, 1 + count)
        let owners = MealOwners.load(from: defaults)
        XCTAssertEqual(owners.count, count, "every new meal gets its owner")
        XCTAssertTrue(meals.filter { $0.id != w.planned.id }.allSatisfy { owners[$0.id.uuidString] == "ana" })
        let changed = try XCTUnwrap(meals.first { $0.dayKey == first.day && $0.mealType == first.slot })
        XCTAssertEqual(changed.recipeID, w.chili.id)
        XCTAssertEqual(changed.servings, 3)
        XCTAssertFalse(w.ctx.hasChanges, "one save")
    }

    func testReviewLinesAreDayTotalsOfPlannedPlusSuggested() throws {
        let w = try reviewed()
        let defaults = isolatedDefaults()
        var review = w.review
        let byID = PlanDayFigures.byID([w.oats, w.chili, w.bowl])
        let goal = PlanDayFigures.goal(of: w.ana)
        // An edit before adding is in the lines.
        if let tuesday = review.suggestions(on: "2026-12-08").first {
            review.setServings(1.5, for: tuesday.id)
        }
        let before = Dictionary(uniqueKeysWithValues: review.days.map {
            ($0, review.lines(on: $0, mine: [w.planned], recipes: byID, goal: goal))
        })
        XCTAssertTrue(before["2026-12-08"]?.first?.hasSuffix("of 1800 kcal") ?? false)

        try review.book(clientID: "ana", recipes: byID, in: w.ctx, defaults: defaults)
        let mine = try w.ctx.fetch(FetchDescriptor<PlannedMeal>())
        for day in review.days {
            XCTAssertEqual(before[day], PlanDayFigures.lines(on: day, in: mine, recipes: byID, goal: goal), day)
        }
    }

    func testAddTitleCountsWhatIsLeft() throws {
        var review = try reviewed().review
        XCTAssertEqual(FillWeekInput.addTitle(1), "Add 1 meal to the plan")
        XCTAssertEqual(FillWeekInput.addTitle(18), "Add 18 meals to the plan")
        XCTAssertEqual(review.addTitle, FillWeekInput.addTitle(review.suggestions.count))
        for suggestion in review.suggestions { review.remove(suggestion.id) }
        XCTAssertNil(review.addTitle, "with nothing left the add button is hidden")
        XCTAssertFalse(review.days.isEmpty, "the days stay, with their totals")
    }

    /// Spec "Anti-goals": Fill never pretends to more than it does.
    func testFillWordsNeverGrade() throws {
        let w = try reviewed()
        let banned = ["best", "optimal", "perfect", "balanced", "match", "%"]
        var words = FillWeekInput.rules + w.review.summary + [
            FillWeekInput.title, FillWeekInput.mealsToFill, FillWeekInput.recipesTitle, FillWeekInput.suggestTitle,
            FillWeekInput.alreadyPlanned, FillWeekInput.noMacrosLine, FillWeekInput.addTitle(18),
            FillWeekInput.intro(clientName: "Jordan"), FillWeekInput.noGoalLine(clientName: "Jordan"),
        ]
        words += FillWeek.summary(.init(picks: [], slotsAsked: 3, leftNoRecipe: 2, leftGoalReached: 1,
                                        recipesWithoutMacros: 1, daysSkipped: 2))
        for line in words {
            for word in banned {
                XCTAssertFalse(line.lowercased().contains(word), "\"\(line)\" says \(word)")
            }
        }
        XCTAssertEqual(FillWeekInput.intro(clientName: "Jordan"),
                       "Picks from your recipes to come close to Jordan's goal each day. "
                       + "Nothing is planned until you add it.")
    }

    // MARK: - The kit's cases

    private func fixtureURL(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "fill-week-cases", withExtension: ext),
                      "fill-week-cases.\(ext) is not in the test bundle")
    }

    func testTheBundledFillCasesAreTheKitsBytes() throws {
        let pinned = try String(contentsOf: fixtureURL("sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled fill-week-cases.json does not match its .sha256. Copy \
            dugcanlift-kit/data/fill-week-cases.json AND .sha256 over together.
            """)
    }

    private struct Cases: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id, today: String
            let days, slots: [String]
            let goal: Figures?
            let chip: String?
            let recipes: [CaseRecipe]
            let planned: [Planned]
            let expect: Expect
        }
        struct CaseRecipe: Decodable { let id, name: String; let perServing: Figures?; let tags: [String] }
        struct Planned: Decodable { let day, slot, recipeId: String; let figures: Figures? }
        struct Pick: Decodable { let day, slot, recipeId: String; let servings: Double }
        struct Expect: Decodable { let picks: [Pick]; let summary: [String] }
        /// A number, or "NaN" / "Infinity" / "-Infinity", which JSON cannot hold.
        struct Figure: Decodable {
            let value: Double
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let d = try? c.decode(Double.self) { value = d; return }
                switch try c.decode(String.self) {
                case "NaN": value = .nan
                case "Infinity": value = .infinity
                case "-Infinity": value = -.infinity
                case let other: throw DecodingError.dataCorruptedError(in: c, debugDescription: other)
                }
            }
        }
        struct Figures: Decodable {
            let calories, proteinG, carbsG, fatG: Figure
            var value: PlanDayTotals.Figures {
                .init(calories: calories.value, proteinG: proteinG.value, carbsG: carbsG.value, fatG: fatG.value)
            }
        }
    }

    /// Every case gives its exact picks and summary through the kit Coach is
    /// built against, and its review's add button counts those picks.
    func testFillCasesFromTheKitFixture() throws {
        let fixture = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: fixtureURL("json")))
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 24)
        for test in fixture.cases {
            let result = FillWeek.suggest(FillWeek.Request(
                today: test.today, days: test.days, slots: test.slots, goal: test.goal?.value, chip: test.chip,
                recipes: test.recipes.map { .init(id: $0.id, name: $0.name, perServing: $0.perServing?.value, tags: $0.tags) },
                planned: test.planned.map { .init(day: $0.day, slot: $0.slot, recipeID: $0.recipeId, figures: $0.figures?.value) }))
            XCTAssertEqual(result.picks, test.expect.picks.map {
                FillWeek.Pick(day: $0.day, slot: $0.slot, recipeID: $0.recipeId, servings: $0.servings)
            }, test.id)
            XCTAssertEqual(FillWeek.summary(result), test.expect.summary, test.id)
        }
    }
}
