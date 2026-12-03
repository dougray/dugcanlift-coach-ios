import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Coach

/// The shopping list a coach can write on: added items, notes, Clear ticks,
/// Add ingredients, Share/Print text and the backup -- the Phase B list every
/// Cook build carries (LIFT superproject, plans/2026-11-29-dough-and-shopping-list
/// .md), plus Coach's two per-client cases.
final class ShoppingAdditionsTests: XCTestCase {

    // MARK: - Fixture

    /// Coach's real schema, so every row is saved through what the app opens.
    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private var suites: [String: UserDefaults] = [:]

    /// Never `.standard`: the tests are hosted by the Coach app, so the
    /// default would be the installed app's own preferences (CLAUDE.md, "A
    /// test that takes the default `defaults:` writes into the shipped app").
    private func isolatedDefaults(_ label: String = #function) -> UserDefaults {
        let name = "ShoppingAdditionsTests." + label.replacingOccurrences(of: "()", with: "")
        if let existing = suites[name] { return existing }
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        suites[name] = suite
        return suite
    }

    private func recipe(_ name: String, servings: Double, lines: [String],
                        in context: ModelContext? = nil) -> Recipe {
        let recipe = Recipe(name: name, servings: servings)
        context?.insert(recipe)
        for (i, line) in lines.enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: i)
            ingredient.recipe = recipe
            context?.insert(ingredient)
        }
        return recipe
    }

    private func day() throws -> Date { try XCTUnwrap(DayKey.date(from: "2026-11-30")) }

    /// The plan's lines as the Shopping screen reads them.
    private func derived(_ meals: [PlannedMeal], _ recipes: [Recipe]) -> [ShoppingListLine] {
        ClientShoppingList.planLines(from: meals,
                                     recipes: Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) }))
    }

    private func rows(_ ctx: ModelContext, derived: [ShoppingListLine] = [],
                      for clientID: String = "ana") throws -> [ShoppingRow] {
        ClientShoppingList.rows(derived: derived,
                                items: try ctx.fetch(FetchDescriptor<ClientShoppingItem>()),
                                notes: try ctx.fetch(FetchDescriptor<ClientShoppingNote>()),
                                checks: try ctx.fetch(FetchDescriptor<ClientShoppingCheck>()),
                                clientID: clientID)
    }

    // MARK: - Added items and the plan

    func testAddedItemSurvivesPlanChange() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 4, lines: ["500 g lean beef mince"], in: ctx)
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day(), servings: 2)
        ctx.insert(meal)
        ClientShoppingList.add("Birthday candles", clientID: "ana", in: ctx)
        try ctx.save()

        XCTAssertEqual(try rows(ctx, derived: derived([meal], [chilli])).map(\.name),
                       ["Birthday candles", "lean beef mince"])

        // The plan changes: the meal goes. The added line does not go with it.
        ctx.delete(meal)
        try ctx.save()
        XCTAssertEqual(try rows(ctx, derived: []).map(\.name), ["Birthday candles"])
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 1)
    }

    func testNoteOnDerivedLineHiddenNotDeletedWhenPlanDropsIt() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 4, lines: ["500 g lean beef mince"], in: ctx)
        let two = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day(), servings: 2)
        let mince = try XCTUnwrap(try rows(ctx, derived: derived([two], [chilli])).first)
        ClientShoppingList.setNote("  ask for 5% fat  ", on: mince, clientID: "ana", in: ctx)
        try ctx.save()
        XCTAssertEqual(try rows(ctx, derived: derived([two], [chilli])).first?.note, "ask for 5% fat")

        // A plan change that keeps the line keeps the note.
        let four = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day(), servings: 4)
        XCTAssertEqual(try rows(ctx, derived: derived([four], [chilli])).first?.note, "ask for 5% fat")

        // The plan drops the line: the note is not shown, and not deleted.
        XCTAssertTrue(try rows(ctx, derived: []).isEmpty)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 1)

        // And it is back when the line is.
        XCTAssertEqual(try rows(ctx, derived: derived([two], [chilli])).first?.note, "ask for 5% fat")
        // Another client's line of the same name has no note.
        XCTAssertNil(try rows(ctx, derived: derived([two], [chilli]), for: "ben").first?.note)
    }

    func testAnEmptyNoteRemovesItOnEitherKindOfLine() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 1, lines: ["500 g lean beef mince"], in: ctx)
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day())
        ClientShoppingList.add("Foil", clientID: "ana", in: ctx)
        try ctx.save()
        for row in try rows(ctx, derived: derived([meal], [chilli])) {
            ClientShoppingList.setNote("a note", on: row, clientID: "ana", in: ctx)
        }
        try ctx.save()
        XCTAssertEqual(try rows(ctx, derived: derived([meal], [chilli])).map(\.note), ["a note", "a note"])

        for row in try rows(ctx, derived: derived([meal], [chilli])) {
            ClientShoppingList.setNote("   ", on: row, clientID: "ana", in: ctx)
        }
        try ctx.save()
        XCTAssertEqual(try rows(ctx, derived: derived([meal], [chilli])).map(\.note), [nil, nil])
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 0)
    }

    func testAnEmptyFieldAddsNothing() throws {
        let ctx = try context()
        XCTAssertNil(ClientShoppingList.add("   \n", clientID: "ana", in: ctx))
        XCTAssertNil(ClientShoppingList.add("Milk", clientID: "", in: ctx), "a list is one client's")
        try ctx.save()
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 0)
        let milk = try XCTUnwrap(ClientShoppingList.add("  Milk ", clientID: "ana", in: ctx))
        XCTAssertEqual(milk.text, "Milk")
    }

    func testRowsSortByNameThenThePlansLineThenAddedInTheOrderAdded() throws {
        let ctx = try context()
        let salad = recipe("Salad", servings: 1, lines: ["300 g spinach", "2 lemons"], in: ctx)
        let meal = PlannedMeal(recipe: salad, mealType: .lunch, plannedFor: try day())
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        ClientShoppingList.add("spinach", clientID: "ana", at: start.addingTimeInterval(60), in: ctx)
        ClientShoppingList.add("Spinach", clientID: "ana", at: start, in: ctx)
        ClientShoppingList.add("Apples", clientID: "ana", at: start, in: ctx)
        ClientShoppingList.add("Zucchini", clientID: "ana", at: start, in: ctx)
        try ctx.save()

        let list = try rows(ctx, derived: derived([meal], [salad]))
        XCTAssertEqual(list.map(\.name), ["Apples", "lemons", "spinach", "Spinach", "spinach", "Zucchini"])
        XCTAssertEqual(list.map(\.addedAt), [start, nil, nil, start, start.addingTimeInterval(60), start],
                       "the plan's spinach first, then the two added ones, earliest first")
    }

    // MARK: - Ticks

    func testTickingAddedItemDoesNotTickDerivedLineOfSameName() throws {
        let ctx = try context()
        let salad = recipe("Salad", servings: 1, lines: ["300 g spinach"], in: ctx)
        let meal = PlannedMeal(recipe: salad, mealType: .lunch, plannedFor: try day())
        let added = try XCTUnwrap(ClientShoppingList.add("spinach", clientID: "ana", in: ctx))
        try ctx.save()

        var list = try rows(ctx, derived: derived([meal], [salad]))
        let addedRow = try XCTUnwrap(list.first { $0.addedID == added.id })
        XCTAssertEqual(addedRow.tickKey, "added:" + added.id.uuidString.lowercased())
        ClientShoppingList.toggle(addedRow, clientID: "ana", in: ctx)
        try ctx.save()

        list = try rows(ctx, derived: derived([meal], [salad]))
        XCTAssertEqual(list.map(\.checked), [false, true], "the plan's spinach is not the added one")

        // And the other way round.
        ClientShoppingList.toggle(list[0], clientID: "ana", in: ctx)
        ClientShoppingList.toggle(list[1], clientID: "ana", in: ctx)
        try ctx.save()
        XCTAssertEqual(try rows(ctx, derived: derived([meal], [salad])).map(\.checked), [true, false])
    }

    func testClearTicksDeletesOnlyTickedAddedItems() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 1, lines: ["500 g lean beef mince"], in: ctx)
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day())
        ClientShoppingList.add("Candles", clientID: "ana", in: ctx)
        ClientShoppingList.add("Foil", clientID: "ana", in: ctx)
        try ctx.save()
        for row in try rows(ctx, derived: derived([meal], [chilli])) where row.name != "Foil" {
            ClientShoppingList.toggle(row, clientID: "ana", in: ctx)
        }
        try ctx.save()
        XCTAssertEqual(try rows(ctx, derived: derived([meal], [chilli])).filter(\.checked).map(\.name),
                       ["Candles", "lean beef mince"])

        ClientShoppingList.clearTicks(clientID: "ana", in: ctx)
        try ctx.save()

        let after = try rows(ctx, derived: derived([meal], [chilli]))
        XCTAssertEqual(after.map(\.name), ["Foil", "lean beef mince"],
                       "the ticked added line is bought and gone; the plan's line is only unticked")
        XCTAssertFalse(after.contains(where: \.checked))
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingCheck>()), 0)
    }

    func testClearTicksIsPerClient() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 1, lines: ["500 g lean beef mince"], in: ctx)
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day())
        for client in ["ana", "ben"] {
            ClientShoppingList.add("Candles", clientID: client, in: ctx)
            try ctx.save()
            for row in try rows(ctx, derived: derived([meal], [chilli]), for: client) {
                ClientShoppingList.toggle(row, clientID: client, in: ctx)
            }
            try ctx.save()
        }

        ClientShoppingList.clearTicks(clientID: "ana", in: ctx)
        try ctx.save()

        XCTAssertEqual(try rows(ctx, derived: derived([meal], [chilli]), for: "ana").map(\.name),
                       ["lean beef mince"])
        let bens = try rows(ctx, derived: derived([meal], [chilli]), for: "ben")
        XCTAssertEqual(bens.map(\.name), ["Candles", "lean beef mince"], "Ben's basket is not Ana's")
        XCTAssertEqual(bens.map(\.checked), [true, true])
    }

    func testRemoveTakesTheLineAndItsTick() throws {
        let ctx = try context()
        let item = try XCTUnwrap(ClientShoppingList.add("Candles", clientID: "ana", in: ctx))
        try ctx.save()
        ClientShoppingList.toggle(try XCTUnwrap(try rows(ctx).first), clientID: "ana", in: ctx)
        try ctx.save()

        // Another client cannot remove Ana's line.
        ClientShoppingList.remove(item.id, clientID: "ben", in: ctx)
        try ctx.save()
        XCTAssertEqual(try rows(ctx).count, 1)

        ClientShoppingList.remove(item.id, clientID: "ana", in: ctx)
        try ctx.save()
        XCTAssertTrue(try rows(ctx).isEmpty)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingCheck>()), 0)
    }

    // MARK: - Add ingredients

    func testAddIngredientsMatchesPlanListAtSameServings() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 4,
                            lines: ["500 g lean beef mince", "2 onions", "1 tbsp olive oil",
                                    "olive oil", "salt to taste", "1250 g chopped tomatoes"], in: ctx)
        try ctx.save()
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day(), servings: 3)
        let planned = derived([meal], [chilli]).map(ShoppingList.addedItemText)

        let count = ClientShoppingList.addIngredients(of: chilli, servings: 3, clientID: "ana", in: ctx)
        try ctx.save()

        let added = try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text).sorted()
        XCTAssertEqual(count, planned.count)
        XCTAssertEqual(added, planned.sorted())
        XCTAssertTrue(added.contains("lean beef mince, 375 g"))
        XCTAssertTrue(added.contains("chopped tomatoes, 937.5 g"))
        // An unparsed "olive oil" repeats the name, so it reads once (kit 1.19.1).
        XCTAssertTrue(added.contains("olive oil, 0.75 tbsp"))
        XCTAssertFalse(added.contains { $0.contains("+ olive oil") })

        // Twice is twice: the list never merges added lines.
        ClientShoppingList.addIngredients(of: chilli, servings: 3, clientID: "ana", in: ctx)
        try ctx.save()
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), planned.count * 2)
    }

    /// "Add all to the list" with search text and a chip: only the recipes
    /// shown, aggregated once through the kit's `build(portions:)`, as added
    /// lines that never merge with what is there.
    func testAddAllUsesTheRecipesShown() throws {
        let ctx = try context()
        let turkey = recipe("Roast turkey", servings: 8, lines: ["2 onions", "4000 g turkey"], in: ctx)
        let stuffing = recipe("Cornbread stuffing", servings: 6, lines: ["1 onions", "300 g cornbread"], in: ctx)
        let sauce = recipe("Cranberry sauce", servings: 4, lines: ["340 g cranberries"], in: ctx)
        let weeknight = recipe("Onion soup", servings: 2, lines: ["3 onions"], in: ctx)
        try ctx.save()
        let tags: [UUID: [String]] = [turkey.id: ["Thanksgiving"], stuffing.id: ["thanksgiving", "bake"],
                                      sauce.id: ["Thanksgiving"], weeknight.id: ["soup"]]

        let shown = RecipeSearch.shown([turkey, stuffing, sauce, weeknight], query: "on",
                                       chip: "Thanksgiving", tags: tags)
        // "on" matches turkey's and stuffing's onions and the soup; the chip
        // keeps the first two; the sauce has no "on".
        XCTAssertEqual(Set(shown.map(\.id)), [turkey.id, stuffing.id])

        ClientShoppingList.add("onions", clientID: "ana", in: ctx)
        let portions = shown.map { (recipe: $0, servings: $0.servings) }
        let count = ClientShoppingList.addAll(portions, clientID: "ana", in: ctx)
        try ctx.save()

        let expected = ShoppingList.build(portions: portions).map(ShoppingList.addedItemText)
        XCTAssertEqual(count, expected.count)
        XCTAssertEqual(count, 3, "one onion line for both recipes, turkey, cornbread")
        let texts = try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text)
        XCTAssertEqual(texts.sorted(), (expected + ["onions"]).sorted(),
                       "added beside the typed line, never merged with it")
        XCTAssertFalse(texts.contains { $0.contains("cranberries") })
        XCTAssertEqual(ClientShoppingList.addAllSubtitle(tag: "Thanksgiving", count: 5), "Thanksgiving · 5 recipes")
        XCTAssertEqual(ClientShoppingList.addAllSubtitle(tag: "bake", count: 1), "bake · 1 recipe")
    }

    func testAddAllNeedsAClient() throws {
        let ctx = try context()
        let soup = recipe("Onion soup", servings: 2, lines: ["3 onions"], in: ctx)
        XCTAssertEqual(ClientShoppingList.addAll([(recipe: soup, servings: 2)], clientID: "", in: ctx), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 0)
        XCTAssertEqual(ClientShoppingList.noClientsLine, "Add a client first.")
        XCTAssertEqual(ClientShoppingList.addAllTitle, "Add all to the list")
    }

    func testACountReadBackFromTheStoreIsStillACount() throws {
        let ctx = try context()
        let salad = recipe("Salad", servings: 1, lines: ["2 lemons", "3 eggs"], in: ctx)
        try ctx.save()
        // Read back through a second context, as the app's @Query does.
        let fresh = ModelContext(ctx.container)
        let stored = try XCTUnwrap(try fresh.fetch(FetchDescriptor<Recipe>()).first { $0.id == salad.id })
        // On iOS 26 the store hands back "" for "\u{0000}count" (checked
        // 2026-11-30): the string is cut at its first NUL.
        let meal = PlannedMeal(recipe: stored, mealType: .lunch, plannedFor: try day())

        let lines = derived([meal], [stored])
        XCTAssertEqual(lines.map { ShoppingAmountFormat.label($0.amounts) }, ["3", "2"])
        XCTAssertEqual(ClientShoppingList.ingredientTexts(of: stored, servings: 2), ["eggs, 6", "lemons, 4"])
    }

    func testTheWordsAreTheSharedOnes() {
        XCTAssertEqual(ClientShoppingList.addedMessage(1), "Added 1 item to the list")
        XCTAssertEqual(ClientShoppingList.addedMessage(6), "Added 6 items to the list")
        XCTAssertEqual(ClientShoppingList.addIngredientsTitle, "Add ingredients to the list")
        XCTAssertEqual(ClientShoppingList.noClientsLine, "Add a client first.")
        XCTAssertEqual(ClientShoppingList.clearTicksFootnote, "Ticked items you added are removed.")
        XCTAssertEqual(ClientShoppingList.addPlaceholder, "Add an item")
        XCTAssertEqual(ClientShoppingList.notePlaceholder, "Add a note")
    }

    // MARK: - Share and Print

    private struct TextFixture: Decodable {
        let cases: [Case]
        struct Case: Decodable {
            let id: String
            let grouped: Bool
            let sections: [Section]
            let text: String
        }
        struct Section: Decodable {
            let aisle: String?
            let lines: [Line]
        }
        struct Line: Decodable {
            let name: String
            let amounts: [String: Double]
            let unparsed: [String]
            let checked: Bool
            let note: String?
        }
    }

    private func fixtureURL(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "shopping-text-cases", withExtension: ext),
                      "Tests/Fixtures/shopping-text-cases.\(ext) is missing from the test bundle")
    }

    func testTheBundledTextFixtureIsTheKitsBytes() throws {
        let pinned = try String(contentsOf: fixtureURL("sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled shopping-text-cases.json does not match its .sha256. Copy \
            dugcanlift-kit/data/shopping-text-cases.json AND .sha256 over together.
            """)
    }

    func testShoppingTextMatchesFixture() throws {
        let fixture = try JSONDecoder().decode(TextFixture.self, from: Data(contentsOf: fixtureURL("json")))
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 7)
        for test in fixture.cases {
            if test.grouped {
                // Aisle headings wait on ReciMe; the kit's grouped text is what
                // turning them on will call.
                let sections = test.sections.map { section in
                    ShoppingListText.Section(aisle: section.aisle, lines: section.lines.map {
                        ShoppingListText.Line(name: $0.name, amounts: $0.amounts, unparsed: $0.unparsed,
                                              checked: $0.checked, note: $0.note)
                    })
                }
                XCTAssertEqual(ShoppingListText.text(sections, grouped: true), test.text, test.id)
            } else {
                // What Share and Print send: this screen's rows, in order.
                let rows = test.sections.flatMap(\.lines).enumerated().map { index, line in
                    ShoppingRow(source: .derived, tickKey: "k\(index)", name: line.name,
                                amounts: line.amounts, unparsed: line.unparsed, note: line.note,
                                addedAt: nil, checked: line.checked)
                }
                XCTAssertEqual(ClientShoppingList.text(rows), test.text, test.id)
            }
        }
    }

    func testTheSharedTextIsTheScreensRowsWithNotesAndTicks() throws {
        let ctx = try context()
        let salad = recipe("Salad", servings: 1, lines: ["300 g spinach", "2 lemons"], in: ctx)
        let meal = PlannedMeal(recipe: salad, mealType: .lunch, plannedFor: try day())
        ClientShoppingList.add("Birthday candles", clientID: "ana", in: ctx)
        try ctx.save()
        let list = try rows(ctx, derived: derived([meal], [salad]))
        ClientShoppingList.setNote("unwaxed", on: list[1], clientID: "ana", in: ctx)
        ClientShoppingList.toggle(list[1], clientID: "ana", in: ctx)
        try ctx.save()

        XCTAssertEqual(ClientShoppingList.text(try rows(ctx, derived: derived([meal], [salad]))), """
            Shopping list
            [ ] Birthday candles
            [x] lemons, 2
                note: unwaxed
            [ ] spinach, 300 g
            """)
    }

    @MainActor
    func testAListLongerThanAPagePrintsEveryLine() throws {
        let rows = (1...90).map { index in
            ShoppingRow(source: .derived, tickKey: "item \(index)", name: "Item number \(index)",
                        amounts: ["g": Double(index * 10)], unparsed: [], note: index % 10 == 0 ? "a note" : nil,
                        addedAt: nil, checked: false)
        }
        let text = ClientShoppingList.text(rows)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(TextPrinting.formatter(for: text), startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper), forKey: "printableRect")
        XCTAssertGreaterThan(renderer.numberOfPages, 1)
        XCTAssertEqual(text.split(separator: "\n").count, 1 + 90 + 9)
    }

    // MARK: - The plan link

    func testPlanLinkByteIdenticalWithNotesAndItems() throws {
        let ctx = try context()
        let chilli = recipe("Beef Chilli", servings: 4, lines: ["500 g lean beef mince"], in: ctx)
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day(), servings: 2)
        ctx.insert(meal)
        try ctx.save()
        let before = try XCTUnwrap(PlanLinkEncoder.json(recipes: [chilli], meals: [meal],
                                                        lifterID: "ana", coachName: "Doug"))

        ClientShoppingList.add("Birthday candles", clientID: "ana", in: ctx)
        ClientShoppingList.addIngredients(of: chilli, servings: 2, clientID: "ana", in: ctx)
        try ctx.save()
        for row in try rows(ctx, derived: derived([meal], [chilli])) {
            ClientShoppingList.setNote("a note", on: row, clientID: "ana", in: ctx)
            ClientShoppingList.toggle(row, clientID: "ana", in: ctx)
        }
        try ctx.save()

        let after = try XCTUnwrap(PlanLinkEncoder.json(recipes: [chilli], meals: [meal],
                                                       lifterID: "ana", coachName: "Doug"))
        XCTAssertEqual(after, before, "nothing on the shopping list is ever sent to a client")
        XCTAssertFalse(String(decoding: after, as: UTF8.self).contains("note"))
    }

    // MARK: - Backups

    private func client(_ id: String, in ctx: ModelContext) -> Client {
        let client = Client(id: id, name: id.capitalized, displayUnit: "lb", platform: "ios")
        ctx.insert(client)
        return client
    }

    func testBackupRoundTripsItemsAndNotes() throws {
        let source = try context()
        _ = client("ana", in: source)
        let chilli = recipe("Beef Chilli", servings: 1, lines: ["500 g lean beef mince"], in: source)
        let meal = PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day())
        let addedAt = Date(timeIntervalSince1970: 1_801_234_567.891)
        let item = try XCTUnwrap(ClientShoppingList.add("Birthday candles", clientID: "ana", at: addedAt,
                                                        in: source))
        item.note = "the tall ones"
        try source.save()
        let mince = try XCTUnwrap(try rows(source, derived: derived([meal], [chilli])).first { $0.addedID == nil })
        ClientShoppingList.setNote("5% fat", on: mince, clientID: "ana", in: source)
        try source.save()

        let data = try BackupCodec.export(from: source, defaults: isolatedDefaults())
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try XCTUnwrap(json["shoppingItems"] as? [[String: Any]])
        XCTAssertEqual(items.first?["id"] as? String, item.id.uuidString.lowercased())
        XCTAssertEqual(items.first?["clientId"] as? String, "ana")
        XCTAssertEqual(items.first?["addedAt"] as? Int, 1_801_234_567_891, "epoch milliseconds")
        let notes = try XCTUnwrap(json["shoppingNotes"] as? [[String: Any]])
        XCTAssertEqual(notes.first?["key"] as? String, "lean beef mince")
        XCTAssertEqual(notes.first?["clientId"] as? String, "ana")

        let destination = try context()
        try BackupCodec.restore(from: data, into: destination, defaults: isolatedDefaults())
        let restored = try XCTUnwrap(try destination.fetch(FetchDescriptor<ClientShoppingItem>()).first)
        XCTAssertEqual(restored.id, item.id)
        XCTAssertEqual(restored.clientID, "ana")
        XCTAssertEqual(restored.text, "Birthday candles")
        XCTAssertEqual(restored.note, "the tall ones")
        XCTAssertEqual(restored.addedAt.timeIntervalSince1970, 1_801_234_567.891, accuracy: 0.0005)
        let note = try XCTUnwrap(try destination.fetch(FetchDescriptor<ClientShoppingNote>()).first)
        XCTAssertEqual([note.clientID, note.itemKey, note.text], ["ana", "lean beef mince", "5% fat"])
    }

    func testAnEmptyListWritesNeitherKey() throws {
        let source = try context()
        _ = client("ana", in: source)
        try source.save()
        let data = try BackupCodec.export(from: source, defaults: isolatedDefaults())
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["shoppingItems"])
        XCTAssertNil(json["shoppingNotes"])
    }

    func testOlderBackupNeverDeletesAnItem() throws {
        let ctx = try context()
        _ = client("ana", in: ctx)
        let older = try XCTUnwrap(ClientShoppingList.add("Candles", clientID: "ana", in: ctx))
        ctx.insert(ClientShoppingNote(clientID: "ana", itemKey: "lean beef mince", text: "from the file"))
        try ctx.save()
        let file = try BackupCodec.export(from: ctx, defaults: isolatedDefaults())

        // Since the file: one item added, the old item's text and the note edited.
        let newer = try XCTUnwrap(ClientShoppingList.add("Foil", clientID: "ana", in: ctx))
        older.text = "Tall candles"
        try XCTUnwrap(try ctx.fetch(FetchDescriptor<ClientShoppingNote>()).first).text = "on this device"
        try ctx.save()

        try BackupCodec.restore(from: file, into: ctx, defaults: isolatedDefaults())

        let items = try ctx.fetch(FetchDescriptor<ClientShoppingItem>())
        XCTAssertEqual(Set(items.map(\.id)), [older.id, newer.id], "the older file deletes nothing")
        XCTAssertEqual(items.first { $0.id == older.id }?.text, "Tall candles", "the device's copy wins")
        let notes = try ctx.fetch(FetchDescriptor<ClientShoppingNote>())
        XCTAssertEqual(notes.map(\.text), ["on this device"], "merged on (key, client), the local one winning")
    }

    func testAFileWrittenBeforeAddedItemsRestoresUnchanged() throws {
        let ctx = try context()
        _ = client("ana", in: ctx)
        ClientShoppingList.add("Candles", clientID: "ana", in: ctx)
        try ctx.save()
        let file = Data("""
            { "v": 2, "clients": [ { "id": "ana", "name": "Ana", "displayUnit": "lb", "days": [] } ] }
            """.utf8)
        try BackupCodec.restore(from: file, into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text), ["Candles"])
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Client>()).map(\.id), ["ana"])
    }

    func testJunkRowsAreSkippedNotFatal() throws {
        let ctx = try context()
        let file = Data("""
            { "v": 2, "clients": [ { "id": "ana", "name": "Ana", "displayUnit": "lb", "days": [] } ],
              "shoppingItems": [
                { "text": "no id", "clientId": "ana" },
                { "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "text": "   ", "clientId": "ana" },
                { "id": 7, "text": "a number for an id", "clientId": "ana" },
                { "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "text": "Candles", "clientID": "ana" },
                { "id": "1b4e28ba-2fa1-11d2-883f-0016d3cca427", "text": "Foil", "note": "  ",
                  "clientId": "ana", "addedAt": 1801234567891.0 }
              ],
              "shoppingNotes": [
                { "key": "", "text": "no key", "clientId": "ana" },
                { "key": "lemons", "text": "", "clientId": "ana" },
                { "key": "lemons", "text": "unwaxed", "clientId": "ana" }
              ] }
            """.utf8)
        let before = Date.now
        try BackupCodec.restore(from: file, into: ctx, defaults: isolatedDefaults())

        let items = try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).sorted { $0.text < $1.text }
        XCTAssertEqual(items.map(\.text), ["Candles", "Foil"])
        XCTAssertEqual(items[0].id, UUID(uuidString: "6f9619ff-8b86-d011-b42d-00c04fc964ff"),
                       "an id is read whatever its case")
        XCTAssertGreaterThanOrEqual(items[0].addedAt, before, "no addedAt reads as the time of the restore")
        XCTAssertEqual(items[1].addedAt.timeIntervalSince1970, 1_801_234_567.891, accuracy: 0.0005)
        XCTAssertNil(items[1].note, "a blank note is no note")
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingNote>()).map(\.text), ["unwaxed"])
    }

    func testARestoreSweepsListsOfClientsNoLongerOnTheDevice() throws {
        let ctx = try context()
        _ = client("ana", in: ctx)
        _ = client("ben", in: ctx)
        let anas = try XCTUnwrap(ClientShoppingList.add("Candles", clientID: "ana", in: ctx))
        let bens = try XCTUnwrap(ClientShoppingList.add("Foil", clientID: "ben", in: ctx))
        ctx.insert(ClientShoppingNote(clientID: "ben", itemKey: "lemons", text: "unwaxed"))
        ctx.insert(ClientShoppingCheck(clientID: "ana", itemKey: ClientShoppingList.tickKey(anas.id)))
        ctx.insert(ClientShoppingCheck(clientID: "ben", itemKey: ClientShoppingList.tickKey(bens.id)))
        try ctx.save()

        // A file holding only Ana, and an item for someone it does not hold.
        let file = Data("""
            { "v": 2, "clients": [ { "id": "ana", "name": "Ana", "displayUnit": "lb", "days": [] } ],
              "shoppingItems": [ { "id": "\(UUID().uuidString)", "text": "Gone", "clientId": "cy" } ] }
            """.utf8)
        try BackupCodec.restore(from: file, into: ctx, defaults: isolatedDefaults())

        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text), ["Candles"])
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 0)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingCheck>()).map(\.clientID), ["ana"])
    }

    // MARK: - A store written before this

    func testAStoreWrittenBeforeAddedItemsOpensWithEveryRow() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShoppingAdditionsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Coach.store")
        let added: Set<ObjectIdentifier> = [ObjectIdentifier(ClientShoppingItem.self),
                                            ObjectIdentifier(ClientShoppingNote.self)]
        let before = CoachSchema.models.filter { !added.contains(ObjectIdentifier($0)) }
        XCTAssertEqual(before.count, CoachSchema.models.count - 2)

        let recipeID: UUID
        do {
            let container = try ModelContainer(for: Schema(before), configurations: ModelConfiguration(url: url))
            let ctx = ModelContext(container)
            _ = client("ana", in: ctx)
            let chilli = recipe("Beef Chilli", servings: 4, lines: ["500 g lean beef mince", "2 onions"], in: ctx)
            recipeID = chilli.id
            ctx.insert(PlannedMeal(recipe: chilli, mealType: .dinner, plannedFor: try day(), servings: 2))
            ctx.insert(ClientShoppingCheck(clientID: "ana", itemKey: "lean beef mince"))
            try ctx.save()
        }

        let container = try ModelContainer(for: Schema(CoachSchema.models), configurations: ModelConfiguration(url: url))
        let ctx = ModelContext(container)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Client>()).map(\.id), ["ana"])
        let chilli = try XCTUnwrap(try ctx.fetch(FetchDescriptor<Recipe>()).first)
        XCTAssertEqual(chilli.id, recipeID)
        XCTAssertEqual(chilli.ingredients?.count, 2)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<PlannedMeal>()), 1)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingCheck>()).map(\.itemKey), ["lean beef mince"])
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 0)

        ClientShoppingList.add("Candles", clientID: "ana", in: ctx)
        ctx.insert(ClientShoppingNote(clientID: "ana", itemKey: "onions", text: "red"))
        try ctx.save()
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 1)
    }

    func testTheSchemaNamesCannotCollideWithLiftCore() {
        let names = Set(Schema(CoachSchema.models).entities.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["ClientShoppingItem", "ClientShoppingNote"]))
        XCTAssertFalse(names.contains("AddedShoppingItem"))
        XCTAssertFalse(names.contains("ShoppingNote"))
    }
}
