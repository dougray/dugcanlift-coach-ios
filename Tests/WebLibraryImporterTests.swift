import XCTest
import SwiftData
import LiftCore
@testable import Coach

final class WebLibraryImporterTests: XCTestCase {

    private func context() throws -> ModelContext {
        let schema = Schema(CoachSchema.models)
        return ModelContext(try ModelContainer(
            for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    /// Kept per label so two calls inside one test hand back the *same* suite.
    private var suites: [String: UserDefaults] = [:]

    /// A fresh, isolated `UserDefaults` suite -- never `.standard`, which in a
    /// test hosted by the Coach app is the *installed app's* own preference
    /// domain on the simulator: an import there writes `cookPlanOwners`
    /// entries for meals that exist only in a test's in-memory store into the
    /// app a coach actually uses. Cleared before use and removed again when the
    /// test ends, so nothing leaks in either direction. Every `importLibrary`
    /// call in this file passes one; none may fall back to the default.
    private func isolatedDefaults(_ label: String = #function) -> UserDefaults {
        let name = "WebLibraryImporterTests." + label.replacingOccurrences(of: "()", with: "")
        if let existing = suites[name] { return existing }
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        suites[name] = suite
        return suite
    }

    private let v2 = """
    { "v": 2, "clients": [], "settings": { "name": "Doug" },
      "recipes": [ { "id": "r1", "name": "Beef Chilli", "servings": 4,
        "ingredients": [ { "rawText": "500 g lean beef mince", "item": "lean beef mince",
                           "qty": 500, "unit": "g", "grams": 500 } ],
        "steps": ["Brown the mince."],
        "nutritionPerServing": { "calories": 438, "proteinG": 36, "carbsG": 31,
                                 "fatG": 19, "fiberG": 9 } } ],
      "plans": [ { "id": "p1", "clientId": "a1b2c3d4", "recipeId": "r1",
                   "recipeName": "Beef Chilli", "date": "2026-09-14",
                   "meal": "DINNER", "servings": 2 } ],
      "workouts": [ { "id": "w1", "name": "Lower A", "exercises": [
        { "name": "Back Squat", "equipment": "Barbell", "note": "Belt on the last set.",
          "sets": [ { "weightLb": 225, "reps": 5, "rpe": null,
                      "durationSec": null, "distanceM": null } ] } ] } ],
      "sessions": [ { "id": "k1", "clientId": "a1b2c3d4", "date": "2026-09-14",
                      "workoutId": "w1", "workoutName": "Lower A" } ] }
    """

    func testImportsRecipesWithTheirIngredientsAndMacros() throws {
        let ctx = try context()
        let summary = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx,
                                                           defaults: isolatedDefaults())
        XCTAssertEqual(summary.recipes, 1)

        let recipe = try XCTUnwrap(try ctx.fetch(FetchDescriptor<Recipe>()).first)
        XCTAssertEqual(recipe.name, "Beef Chilli")
        XCTAssertEqual(recipe.servings, 4)
        XCTAssertEqual(recipe.nutritionPerServing?.calories, 438)
        XCTAssertEqual((recipe.ingredients ?? []).first?.rawText, "500 g lean beef mince")
    }

    /// Coach web writes `totalWeightGrams`. Dropping it here would lose a
    /// weight a coach entered in the browser the moment they moved to iOS.
    func testAWebRecipesWeightImports() throws {
        let body = """
        { "v": 2, "clients": [], "recipes": [ { "id": "r5", "name": "Weighed", "servings": 4,
          "ingredients": [], "steps": [], "totalWeightGrams": 1200 } ] }
        """
        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(body.utf8), into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(try XCTUnwrap(try ctx.fetch(FetchDescriptor<Recipe>()).first).totalWeightGrams, 1200)
    }

    /// BACKUP-FORMAT.md `nutritionPerServing` carries saturated fat, sugar and
    /// sodium per serving. A value that is not a number is unknown, and must
    /// not refuse a library that imported fine before these fields existed.
    func testAWebRecipesSaturatedFatSugarAndSodiumImport() throws {
        let body = """
        { "v": 2, "clients": [], "recipes": [
          { "id": "r6", "name": "Salty", "servings": 2, "ingredients": [], "steps": [],
            "nutritionPerServing": { "calories": 300, "proteinG": 20, "carbsG": 30, "fatG": 10,
                                     "saturatedFatG": 4.5, "sugarG": 6, "sodiumMg": 900 } },
          { "id": "r7", "name": "Hand edited", "servings": 1, "ingredients": [], "steps": [],
            "nutritionPerServing": { "calories": 300, "proteinG": 20, "carbsG": 30, "fatG": 10,
                                     "sodiumMg": "540 mg" } } ] }
        """
        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(body.utf8), into: ctx, defaults: isolatedDefaults())
        let byName = Dictionary(uniqueKeysWithValues: try ctx.fetch(FetchDescriptor<Recipe>()).map { ($0.name, $0) })
        let salty = try XCTUnwrap(byName["Salty"]?.nutritionPerServing)
        XCTAssertEqual(salty.saturatedFatG, 4.5)
        XCTAssertEqual(salty.sugarG, 6)
        XCTAssertEqual(salty.sodiumMg, 900)
        let edited = try XCTUnwrap(byName["Hand edited"]?.nutritionPerServing)
        XCTAssertNil(edited.sodiumMg)
        XCTAssertEqual(edited.calories, 300)
    }

    func testARecipeWithNoMacrosImportsAsNilNotZero() throws {
        let body = """
        { "v": 2, "clients": [], "recipes": [ { "id": "r9", "name": "Mystery", "servings": 1,
          "ingredients": [], "steps": [], "nutritionPerServing": null } ] }
        """
        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(body.utf8), into: ctx, defaults: isolatedDefaults())
        let recipe = try XCTUnwrap(try ctx.fetch(FetchDescriptor<Recipe>()).first)
        XCTAssertNil(recipe.nutritionPerServing,
                     "a zero would log as a zero-calorie dinner on the client's phone")
    }

    func testWorkoutWeightsConvertFromPoundsToKilograms() throws {
        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx, defaults: isolatedDefaults())
        let routine = try XCTUnwrap(try ctx.fetch(FetchDescriptor<Routine>()).first)
        let set = try XCTUnwrap(routine.orderedExercises.first?.orderedSets.first)
        XCTAssertEqual(try XCTUnwrap(set.targetWeightKg), 102.058, accuracy: 0.01,
                       "the web store is pounds; RoutinePrescribedSet is kilograms")
        XCTAssertEqual(set.targetReps, 5)
        XCTAssertNil(set.targetRPE, "a blank prescription must not become zero")
    }

    func testScheduledSessionsKeepTheirClientAndDay() throws {
        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx, defaults: isolatedDefaults())
        let session = try XCTUnwrap(try ctx.fetch(FetchDescriptor<ScheduledSession>()).first)
        XCTAssertEqual(session.clientID, "a1b2c3d4")
        XCTAssertEqual(session.dayKey, "2026-09-14")
    }

    func testAV1FileLeavesTheLibraryAlone() throws {
        let ctx = try context()
        ctx.insert(Recipe(name: "Already here", servings: 2))
        try ctx.save()

        let summary = try WebLibraryImporter.importLibrary(
            from: Data("{\"v\":1,\"clients\":[],\"settings\":{}}".utf8), into: ctx,
            defaults: isolatedDefaults())
        XCTAssertEqual(summary.recipes, 0)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Recipe>()).count, 1,
                       "absent must stay absent, not wipe what is on the phone")
    }

    func testImportingTheSameFileTwiceDoesNotDuplicate() throws {
        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx, defaults: isolatedDefaults())
        let second = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx,
                                                          defaults: isolatedDefaults())
        XCTAssertEqual(second.recipes, 0, "merge is by id, additively")
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Recipe>()).count, 1)
    }

    func testAFileThatIsNotACoachBackupThrows() {
        XCTAssertThrowsError(try WebLibraryImporter.importLibrary(
            from: Data("{\"hello\":true}".utf8), into: try context(),
            defaults: isolatedDefaults()))
    }

    // MARK: - Meal ownership (fix round 1, Finding 1)

    func testImportingPlannedMealsRecordsTheirOwner() throws {
        let defaults = isolatedDefaults()

        let ctx = try context()
        let summary = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx, defaults: defaults)
        XCTAssertEqual(summary.meals, 1)

        let meal = try XCTUnwrap(try ctx.fetch(FetchDescriptor<PlannedMeal>()).first)
        let owners = MealOwners.load(from: defaults)
        XCTAssertEqual(owners[meal.id.uuidString], "a1b2c3d4",
                       "an imported meal with no owner entry is stored but invisible to every client")
    }

    func testReimportingTheSameFileDoesNotDuplicateMealOwnership() throws {
        let defaults = isolatedDefaults()

        let ctx = try context()
        _ = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx, defaults: defaults)
        let second = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx, defaults: defaults)
        XCTAssertEqual(second.meals, 0, "merge is by id, additively")

        let meal = try XCTUnwrap(try ctx.fetch(FetchDescriptor<PlannedMeal>()).first)
        let owners = MealOwners.load(from: defaults)
        XCTAssertEqual(owners.count, 1)
        XCTAssertEqual(owners[meal.id.uuidString], "a1b2c3d4")
    }

    // MARK: - Shopping lists (BACKUP-FORMAT.md, "The Coach backup's shopping list")

    private let itemA = "6f1c2a9e-0000-4000-8000-00000000000a"
    private let itemB = "0b7d4e31-0000-4000-8000-00000000000b"

    private func webShopping(items: String, notes: String) -> Data {
        Data("""
        { "v": 2, "clients": [{ "id": "ana" }],
          "shoppingItems": [\(items)],
          "shoppingNotes": [\(notes)] }
        """.utf8)
    }

    private func clients(_ ids: [String], in ctx: ModelContext) {
        for id in ids { ctx.insert(Client(id: id, name: id, displayUnit: "lb", platform: nil)) }
    }

    func testAWebBackupsShoppingItemsAndNotesImportForAClientOnTheDevice() throws {
        let ctx = try context()
        clients(["ana"], in: ctx)
        try ctx.save()
        let data = webShopping(items: """
            { "id": "\(itemA.uppercased())", "text": "Chicken thigh, 600 g", "note": "skin on",
              "addedAt": 1764460800000, "clientId": "ana" },
            { "id": "\(itemB)", "text": "Birthday candles", "clientId": "ana" }
            """, notes: """
            { "key": "greek yogurt", "text": "the 0% one", "clientId": "ana" }
            """)
        let before = Date.now
        let summary = try WebLibraryImporter.importLibrary(from: data, into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(summary.shoppingItems, 2)
        XCTAssertEqual(summary.shoppingNotes, 1)
        XCTAssertFalse(summary.isEmpty, "a file carrying only a list is not \"no library\"")

        let items = try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).sorted { $0.text < $1.text }
        XCTAssertEqual(items.map(\.text), ["Birthday candles", "Chicken thigh, 600 g"])
        XCTAssertEqual(items.map(\.clientID), ["ana", "ana"])
        XCTAssertEqual(items[1].id, UUID(uuidString: itemA), "an id is read whatever its case")
        XCTAssertEqual(items[1].note, "skin on")
        XCTAssertEqual(items[1].addedAt, Date(timeIntervalSince1970: 1_764_460_800))
        XCTAssertNil(items[0].note)
        XCTAssertGreaterThanOrEqual(items[0].addedAt, before, "a missing addedAt is the time of the import")

        let notes = try ctx.fetch(FetchDescriptor<ClientShoppingNote>())
        XCTAssertEqual(notes.map(\.itemKey), ["greek yogurt"])
        XCTAssertEqual(notes.map(\.text), ["the 0% one"])
        XCTAssertEqual(notes.map(\.clientID), ["ana"])
    }

    func testTheDevicesCopyWinsAndNothingIsDeleted() throws {
        let ctx = try context()
        clients(["ana"], in: ctx)
        let mine = try XCTUnwrap(UUID(uuidString: itemA))
        ctx.insert(ClientShoppingItem(id: mine, clientID: "ana", text: "Chicken thigh, 1 kg"))
        ctx.insert(ClientShoppingItem(clientID: "ana", text: "Made since the backup"))
        ctx.insert(ClientShoppingNote(clientID: "ana", itemKey: "greek yogurt", text: "any brand"))
        ctx.insert(ClientShoppingNote(clientID: "ana", itemKey: "lemons", text: "unwaxed"))
        try ctx.save()

        let data = webShopping(items: """
            { "id": "\(itemA)", "text": "Chicken thigh, 600 g", "clientId": "ana" }
            """, notes: """
            { "key": "greek yogurt", "text": "the 0% one", "clientId": "ana" }
            """)
        let summary = try WebLibraryImporter.importLibrary(from: data, into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(summary.shoppingItems, 0)
        XCTAssertEqual(summary.shoppingNotes, 0)

        let items = try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text).sorted()
        XCTAssertEqual(items, ["Chicken thigh, 1 kg", "Made since the backup"])
        let notes = try ctx.fetch(FetchDescriptor<ClientShoppingNote>())
            .sorted { $0.itemKey < $1.itemKey }.map(\.text)
        XCTAssertEqual(notes, ["any brand", "unwaxed"])

        // Importing twice adds nothing the second time.
        _ = try WebLibraryImporter.importLibrary(from: data, into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 2)
    }

    func testJunkRowsAreSkippedNotAFailedImport() throws {
        let ctx = try context()
        clients(["ana"], in: ctx)
        try ctx.save()
        let data = webShopping(items: """
            { "text": "No id", "clientId": "ana" },
            { "id": "\(itemA)", "text": "   ", "clientId": "ana" },
            { "id": "\(itemB)", "text": "Oat milk", "clientId": "ana" },
            "junk"
            """, notes: """
            { "key": "", "text": "no key", "clientId": "ana" },
            { "key": "lemons", "text": "", "clientId": "ana" },
            { "key": "lemons", "text": "unwaxed", "clientId": "ana" }
            """)
        let summary = try WebLibraryImporter.importLibrary(from: data, into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(summary.shoppingItems, 1)
        XCTAssertEqual(summary.shoppingNotes, 1)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text), ["Oat milk"])
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingNote>()).map(\.text), ["unwaxed"])
    }

    /// The roster is not imported from a web file, so a list for a client
    /// this device does not have is skipped, and the post-restore sweep runs:
    /// an item, note or `added:` tick for nobody does not survive the import.
    func testAListForAClientNotOnTheDeviceIsSkippedAndTheSweepRuns() throws {
        let ctx = try context()
        clients(["ana"], in: ctx)
        let orphan = ClientShoppingItem(clientID: "gone", text: "Left behind")
        ctx.insert(orphan)
        ctx.insert(ClientShoppingNote(clientID: "gone", itemKey: "lemons", text: "unwaxed"))
        ctx.insert(ClientShoppingCheck(clientID: "gone", itemKey: ClientShoppingList.tickKey(orphan.id)))
        ctx.insert(ClientShoppingCheck(clientID: "ana", itemKey: "lemons"))
        try ctx.save()

        let data = webShopping(items: """
            { "id": "\(itemA)", "text": "For Ben", "clientId": "ben" },
            { "id": "\(itemB)", "text": "For Ana", "clientId": "ana" },
            { "id": "\(UUID().uuidString)", "text": "For nobody" }
            """, notes: """
            { "key": "eggs", "text": "free range", "clientId": "ben" }
            """)
        let summary = try WebLibraryImporter.importLibrary(from: data, into: ctx, defaults: isolatedDefaults())
        XCTAssertEqual(summary.shoppingItems, 1)
        XCTAssertEqual(summary.shoppingNotes, 0)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingItem>()).map(\.text), ["For Ana"])
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 0)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ClientShoppingCheck>()).map(\.clientID), ["ana"],
                       "the orphan's added: tick goes; a derived tick stays, as a restore leaves it")
    }

    func testAWebFileWithoutShoppingListsChangesNothing() throws {
        let ctx = try context()
        clients(["ana"], in: ctx)
        ctx.insert(ClientShoppingItem(clientID: "ana", text: "Oat milk"))
        ctx.insert(ClientShoppingNote(clientID: "ana", itemKey: "lemons", text: "unwaxed"))
        try ctx.save()
        let summary = try WebLibraryImporter.importLibrary(from: Data(v2.utf8), into: ctx,
                                                           defaults: isolatedDefaults())
        XCTAssertEqual(summary.shoppingItems, 0)
        XCTAssertEqual(summary.shoppingNotes, 0)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingItem>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ClientShoppingNote>()), 1)
    }
}
