import XCTest
import SwiftData
import LiftCore
@testable import Coach

/// The shopping list by aisle (ReciMe plan 2, and the execution plan's
/// "Phase B deltas"): derived and added lines grouped under the kit's ten
/// aisles, the switch, and Share/Print following it. The matcher itself is
/// the kit's, tested there against `aisles-cases.json`; these pin what Coach
/// does with its answer, per client.
final class ShoppingAislesTests: XCTestCase {

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func recipe(_ name: String, servings: Double = 1, lines: [String],
                        in context: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: servings)
        context.insert(recipe)
        for (i, line) in lines.enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: i)
            ingredient.recipe = recipe
            context.insert(ingredient)
        }
        return recipe
    }

    private func meal(_ recipe: Recipe, in context: ModelContext) throws -> PlannedMeal {
        let meal = PlannedMeal(recipe: recipe, mealType: .dinner,
                               plannedFor: try XCTUnwrap(DayKey.date(from: "2026-11-30")))
        context.insert(meal)
        return meal
    }

    private func rows(_ ctx: ModelContext, meals: [PlannedMeal], recipes: [Recipe],
                      for clientID: String = "ana") throws -> [ShoppingRow] {
        ClientShoppingList.rows(
            derived: ClientShoppingList.planLines(
                from: meals, recipes: Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) })),
            items: try ctx.fetch(FetchDescriptor<ClientShoppingItem>()),
            notes: try ctx.fetch(FetchDescriptor<ClientShoppingNote>()),
            checks: try ctx.fetch(FetchDescriptor<ClientShoppingCheck>()),
            clientID: clientID)
    }

    // MARK: - Where a line files

    func testAddedAndDerivedOfOneNameShareAnAisle() throws {
        let ctx = try context()
        let thighs = recipe("Thighs", lines: ["600 g chicken thigh"], in: ctx)
        let planned = try meal(thighs, in: ctx)
        ClientShoppingList.add("Chicken thigh, 600 g", clientID: "ana", in: ctx)
        try ctx.save()

        let list = try rows(ctx, meals: [planned], recipes: [thighs])
        XCTAssertEqual(list.map(\.aisle), [.meat, .meat])
        let meat = try XCTUnwrap(ClientShoppingList.sections(list, grouped: true).first { $0.aisle == .meat })
        // Adjacent, the plan's line first.
        XCTAssertEqual(meat.rows.map(\.source), [.derived, list[1].source])
        XCTAssertEqual(meat.rows.first?.name, "chicken thigh")

        // Ticks stay independent: ticking the added line leaves the derived one.
        ClientShoppingList.toggle(list[1], clientID: "ana", in: ctx)
        try ctx.save()
        XCTAssertEqual(try rows(ctx, meals: [planned], recipes: [thighs]).map(\.checked), [false, true])
    }

    func testACanUnitIsCanned() throws {
        let ctx = try context()
        let sauce = recipe("Sauce", lines: ["1 can tomatoes", "2 tomatoes"], in: ctx)
        let planned = try meal(sauce, in: ctx)
        try ctx.save()
        // One line for "tomatoes", and a can on any contributing ingredient
        // files the whole line under Canned & jarred, never Produce.
        let list = try rows(ctx, meals: [planned], recipes: [sauce])
        XCTAssertEqual(list.map(\.name), ["tomatoes"])
        XCTAssertEqual(list.map(\.aisle), [.canned])

        // "1 can (14 oz) tomatoes" keeps the size in its item, so it is a line
        // of its own -- and still canned, by its unit.
        let tin = recipe("Tin", lines: ["1 can (14 oz) tomatoes"], in: ctx)
        let tinMeal = try meal(tin, in: ctx)
        try ctx.save()
        XCTAssertEqual(try rows(ctx, meals: [tinMeal], recipes: [tin]).map(\.aisle), [.canned])
    }

    func testAnAddedItemWithNoParsedItemIsOther() throws {
        let ctx = try context()
        ClientShoppingList.add("paper towels", clientID: "ana", in: ctx)
        try ctx.save()
        XCTAssertEqual(try rows(ctx, meals: [], recipes: []).map(\.aisle), [.other])
    }

    // MARK: - Grouping changes no number

    func testGroupingKeepsTicksAndAmounts() throws {
        let ctx = try context()
        let dinner = recipe("Dinner", servings: 2,
                            lines: ["500 g ground beef", "2 cups rice", "1 cup milk", "Salt to taste"], in: ctx)
        let planned = try meal(dinner, in: ctx)
        ClientShoppingList.add("2 lemons", clientID: "ana", in: ctx)
        try ctx.save()
        let flat = try rows(ctx, meals: [planned], recipes: [dinner])
        ClientShoppingList.toggle(flat[0], clientID: "ana", in: ctx)
        try ctx.save()

        let ticked = try rows(ctx, meals: [planned], recipes: [dinner])
        let grouped = ClientShoppingList.sections(ticked, grouped: true).flatMap(\.rows)
        // Every line once, each with the same tick, amounts and unparsed text.
        XCTAssertEqual(Set(grouped.map(\.id)), Set(ticked.map(\.id)))
        XCTAssertEqual(grouped.count, ticked.count)
        for row in grouped {
            let same = try XCTUnwrap(ticked.first { $0.id == row.id })
            XCTAssertEqual(row, same)
        }
        // Headings in the kit's order, and none for an empty aisle.
        let aisles = ClientShoppingList.sections(ticked, grouped: true).compactMap(\.aisle)
        XCTAssertEqual(aisles, ShoppingAisle.allCases.filter { aisles.contains($0) })
        XCTAssertEqual(Set(aisles).count, aisles.count)
        // Off is the list as it always was: one section, no heading.
        let off = ClientShoppingList.sections(ticked, grouped: false)
        XCTAssertEqual(off.count, 1)
        XCTAssertNil(off[0].aisle)
        XCTAssertEqual(off[0].rows, ticked)
    }

    func testNoteStaysWithItsLineWhenGrouped() throws {
        let ctx = try context()
        let salad = recipe("Salad", lines: ["300 g spinach", "100 g feta cheese"], in: ctx)
        let planned = try meal(salad, in: ctx)
        try ctx.save()
        let list = try rows(ctx, meals: [planned], recipes: [salad])
        let spinach = try XCTUnwrap(list.first { $0.name == "spinach" })
        ClientShoppingList.setNote("baby leaves", on: spinach, clientID: "ana", in: ctx)
        try ctx.save()

        let grouped = ClientShoppingList.sections(try rows(ctx, meals: [planned], recipes: [salad]), grouped: true)
        let produce = try XCTUnwrap(grouped.first { $0.aisle == .produce })
        XCTAssertEqual(produce.rows.map(\.name), ["spinach"])
        XCTAssertEqual(produce.rows.first?.note, "baby leaves")
        XCTAssertNil(grouped.flatMap(\.rows).first { $0.name != "spinach" }?.note)
    }

    // MARK: - Share and Print

    func testSharedTextFollowsTheSwitch() throws {
        let ctx = try context()
        let salad = recipe("Salad", lines: ["300 g spinach", "2 lemons", "100 g feta cheese"], in: ctx)
        let planned = try meal(salad, in: ctx)
        ClientShoppingList.add("paper towels", clientID: "ana", in: ctx)
        try ctx.save()
        let list = try rows(ctx, meals: [planned], recipes: [salad])
        let lemons = try XCTUnwrap(list.first { $0.name == "lemons" })
        ClientShoppingList.setNote("unwaxed", on: lemons, clientID: "ana", in: ctx)
        try ctx.save()
        let noted = try rows(ctx, meals: [planned], recipes: [salad])

        XCTAssertEqual(ClientShoppingList.text(noted, grouped: true), """
            Shopping list
            Produce
              [ ] lemons, 2
                  note: unwaxed
              [ ] spinach, 300 g
            Dairy & eggs
              [ ] feta cheese, 100 g
            Other
              [ ] paper towels
            """)
        XCTAssertEqual(ClientShoppingList.text(noted, grouped: false), """
            Shopping list
            [ ] feta cheese, 100 g
            [ ] lemons, 2
                note: unwaxed
            [ ] paper towels
            [ ] spinach, 300 g
            """)
    }

    // MARK: - Coach: one client's list

    func testGroupingLeavesTicksPerClient() throws {
        let ctx = try context()
        ClientShoppingList.add("2 lemons", clientID: "ana", in: ctx)
        ClientShoppingList.add("2 lemons", clientID: "ben", in: ctx)
        ClientShoppingList.add("1 lb ground beef", clientID: "ben", in: ctx)
        try ctx.save()
        let ana = try rows(ctx, meals: [], recipes: [], for: "ana")
        ClientShoppingList.toggle(ana[0], clientID: "ana", in: ctx)
        try ctx.save()

        let anaGrouped = ClientShoppingList.sections(try rows(ctx, meals: [], recipes: [], for: "ana"),
                                                     grouped: true)
        XCTAssertEqual(anaGrouped.map(\.aisle), [.produce])
        XCTAssertEqual(anaGrouped[0].rows.map(\.checked), [true])

        // The other client's list, grouped, with their own ticks: none.
        let benGrouped = ClientShoppingList.sections(try rows(ctx, meals: [], recipes: [], for: "ben"),
                                                     grouped: true)
        XCTAssertEqual(benGrouped.map(\.aisle), [.produce, .meat])
        XCTAssertEqual(benGrouped.flatMap(\.rows).map(\.checked), [false, false])
        XCTAssertEqual(benGrouped.flatMap(\.rows).map(\.name), ["2 lemons", "1 lb ground beef"])
    }
}
