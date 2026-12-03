import XCTest
import SwiftData
import LiftCore
@testable import Coach

/// Recipe tags in Coach (ReciMe plan 3, Tasks 2-3): the `recipeTags` side-car,
/// the editor's draft, the delete sweep, the backup and the web import. The
/// rule itself (normalize, union, chips) is the kit's `RecipeTags`, tested
/// there; these pin what Coach stores and carries.
final class RecipeTagsTests: XCTestCase {

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private var suites: [String: UserDefaults] = [:]

    /// Never `.standard`: the tests are hosted by the Coach app, so the default
    /// would be the installed app's own preferences (CLAUDE.md, "A test that
    /// takes the default `defaults:` writes into the shipped app").
    private func isolatedDefaults(_ label: String = #function) -> UserDefaults {
        let name = "RecipeTagsTests." + label.replacingOccurrences(of: "()", with: "")
        if let existing = suites[name] { return existing }
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        suites[name] = suite
        return suite
    }

    private let dinnerID = UUID(uuidString: "8E1C4C2A-0000-0000-0000-0000000000D1")!

    private func recipe(_ name: String = "Chili", id: UUID? = nil, in context: ModelContext) -> Recipe {
        let recipe = Recipe(name: name, servings: 4)
        if let id { recipe.id = id }
        context.insert(recipe)
        let ingredient = IngredientParser.parse("500 g ground beef", sortOrder: 0)
        ingredient.recipe = recipe
        context.insert(ingredient)
        return recipe
    }

    // MARK: - The side-car

    func testSetNormalizesAndEmptyRemovesTheKey() {
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        store.set(["  dinner\n", " ", "Dinner", "meal prep"], for: dinnerID)
        XCTAssertEqual(store.tags(for: dinnerID), ["dinner", "meal prep"])

        store.set([], for: dinnerID)
        XCTAssertEqual(store.tags(for: dinnerID), [])
        // No key at all, never `[]` and never an empty object.
        XCTAssertNil(defaults.object(forKey: RecipeTagStore.storageKey))
    }

    func testJunkInTheSideCarReadsAsNoTags() {
        let defaults = isolatedDefaults()
        defaults.set(Data("not json".utf8), forKey: RecipeTagStore.storageKey)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [:])

        defaults.set(Data(#"{"not-a-uuid":["x"],"\#(dinnerID.uuidString)":["quick",3,null],"\#(UUID().uuidString)":"dinner"}"#.utf8),
                     forKey: RecipeTagStore.storageKey)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [dinnerID: ["quick"]])
    }

    func testCancelWritesNothing() {
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        store.set(["dinner"], for: dinnerID)

        // Editing stages a draft; nothing reaches the store until Done.
        var draft = TagsDraft(store.tags(for: dinnerID))
        draft.typed = "quick"
        draft.add()
        draft.remove("dinner")
        XCTAssertEqual(draft.tags, ["quick"])
        XCTAssertEqual(store.tags(for: dinnerID), ["dinner"])

        draft.save(for: dinnerID, in: store)
        XCTAssertEqual(store.tags(for: dinnerID), ["quick"])
    }

    func testTheEditorFieldStopsAtFortyCharactersAndTheRuleNeverCuts() {
        var draft = TagsDraft()
        draft.typed = String(repeating: "a", count: 55)
        XCTAssertEqual(draft.typed.count, RecipeTagStore.editorLimit)

        // A longer tag arriving from elsewhere is kept whole.
        let long = String(repeating: "b", count: 55)
        let store = RecipeTagStore(defaults: isolatedDefaults())
        store.set([long], for: dinnerID)
        XCTAssertEqual(store.tags(for: dinnerID), [long])
    }

    func testTheDraftAddsOneSpellingAndSuggestsWhatIsNotThere() {
        var draft = TagsDraft(["Dinner"])
        draft.typed = "dinner"
        draft.add()
        XCTAssertEqual(draft.tags, ["Dinner"])
        XCTAssertEqual(draft.typed, "")

        draft.typed = "pr"
        XCTAssertEqual(draft.suggestions(chips: ["meal prep", "Dinner", "high protein"]),
                       ["meal prep", "high protein"])
    }

    // MARK: - Delete

    func testDeletingARecipeSweepsItsTags() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let store = RecipeTagStore(defaults: defaults)
        let chili = recipe(in: ctx)
        let salad = recipe("Salad", in: ctx)
        try ctx.save()
        store.set(["dinner"], for: chili.id)
        store.set(["lunch"], for: salad.id)

        CookView.delete(chili, in: ctx, defaults: defaults)

        XCTAssertEqual(store.all(), [salad.id: ["lunch"]])
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Recipe>()).map(\.name), ["Salad"])
    }

    // MARK: - Backup

    func testExportWritesTagsAndOmitsEmpty() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let tagged = recipe("Chili", in: ctx)
        _ = recipe("Salad", in: ctx)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["Dinner", "meal prep"], for: tagged.id)

        let data = try BackupCodec.export(from: ctx, defaults: defaults)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let recipes = try XCTUnwrap(json["recipes"] as? [[String: Any]])
        let byName = Dictionary(uniqueKeysWithValues: recipes.map { ($0["name"] as! String, $0) })
        XCTAssertEqual(byName["Chili"]?["tags"] as? [String], ["Dinner", "meal prep"])
        XCTAssertNil(byName["Salad"]?["tags"], "no key when a recipe has no tags, never []")
    }

    func testRestoreUnionsIgnoringCase() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        _ = recipe(id: dinnerID, in: ctx)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["Dinner"], for: dinnerID)

        try BackupCodec.restore(from: file(tags: #"["dinner", "meal prep"]"#), into: ctx, defaults: defaults)

        XCTAssertEqual(RecipeTagStore(defaults: defaults).tags(for: dinnerID), ["Dinner", "meal prep"])
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Recipe>()).count, 1)
    }

    func testRestoreTakesTagsForANewRecipe() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        try BackupCodec.restore(from: file(tags: #"["quick", "Quick", "  dinner "]"#), into: ctx, defaults: defaults)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).tags(for: dinnerID), ["quick", "dinner"])
    }

    func testAFileWithoutTagsChangesNothing() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        _ = recipe(id: dinnerID, in: ctx)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["Dinner"], for: dinnerID)

        try BackupCodec.restore(from: file(tags: nil), into: ctx, defaults: defaults)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).all(), [dinnerID: ["Dinner"]])

        // And with nothing on the device, a file without tags writes no key.
        let fresh = isolatedDefaults("fresh")
        try BackupCodec.restore(from: file(tags: nil), into: try context(), defaults: fresh)
        XCTAssertNil(fresh.object(forKey: RecipeTagStore.storageKey))
    }

    func testLenientTagsInAFile() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        try BackupCodec.restore(from: file(tags: #"[1, "quick", null, {"a": 1}, ["x"], true]"#),
                                into: ctx, defaults: defaults)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).tags(for: dinnerID), ["quick"])

        // Not an array: no tags, and the recipe still restores.
        let other = isolatedDefaults("notAnArray")
        let ctx2 = try context()
        try BackupCodec.restore(from: file(tags: #""dinner""#), into: ctx2, defaults: other)
        XCTAssertEqual(try ctx2.fetch(FetchDescriptor<Recipe>()).count, 1)
        XCTAssertEqual(RecipeTagStore(defaults: other).all(), [:])
    }

    func testTagsRoundTripThroughABackup() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let chili = recipe(in: ctx)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["Dinner", "high protein"], for: chili.id)
        let data = try BackupCodec.export(from: ctx, defaults: defaults)

        let restored = isolatedDefaults("restored")
        try BackupCodec.restore(from: data, into: try context(), defaults: restored)
        XCTAssertEqual(RecipeTagStore(defaults: restored).tags(for: chili.id), ["Dinner", "high protein"])
    }

    /// A Coach backup with one recipe (`dinnerID`), tagged as given, or with no
    /// `tags` key when nil.
    private func file(tags: String?) -> Data {
        let tagsKey = tags.map { #", "tags": \#($0)"# } ?? ""
        return Data("""
        { "v": 2, "clients": [], "recipes": [ { "id": "\(dinnerID.uuidString)", "name": "Chili",
          "servings": 4, "steps": [], "ingredients": ["500 g ground beef"]\(tagsKey) } ] }
        """.utf8)
    }

    // MARK: - Web import

    func testWebImportReadsTags() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let existing = recipe(id: dinnerID, in: ctx)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["Dinner"], for: existing.id)
        let newID = UUID(uuidString: "8E1C4C2A-0000-0000-0000-0000000000D2")!

        let web = Data("""
        { "v": 2, "clients": [], "recipes": [
          { "id": "\(dinnerID.uuidString)", "name": "Chili", "servings": 4,
            "ingredients": [{"rawText": "500 g ground beef"}], "tags": ["dinner", "meal prep"] },
          { "id": "\(newID.uuidString)", "name": "Oats", "servings": 1,
            "ingredients": [{"rawText": "80 g oats"}], "tags": [7, "breakfast"] },
          { "id": "\(UUID().uuidString)", "name": "Toast", "servings": 1, "tags": "junk" } ] }
        """.utf8)
        let summary = try WebLibraryImporter.importLibrary(from: web, into: ctx, defaults: defaults)

        XCTAssertEqual(summary.recipes, 2)
        let store = RecipeTagStore(defaults: defaults)
        XCTAssertEqual(store.tags(for: dinnerID), ["Dinner", "meal prep"])
        XCTAssertEqual(store.tags(for: newID), ["breakfast"])
        XCTAssertEqual(store.all().count, 2)
    }

    // MARK: - Never a number

    func testATagNeverReachesAPlanLink() throws {
        let ctx = try context()
        let chili = recipe(in: ctx)
        try ctx.save()
        let untagged = PlanLinkEncoder.fragment(recipes: [chili], lifterID: "a1b2c3d4", coachName: "Coach")

        let defaults = isolatedDefaults()
        RecipeTagStore(defaults: defaults).set(["dinner", "meal prep"], for: chili.id)
        let tagged = PlanLinkEncoder.fragment(recipes: [chili], lifterID: "a1b2c3d4", coachName: "Coach")

        XCTAssertEqual(tagged, untagged)
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Shared/PlanLinkEncoder.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains("RecipeTagStore"), "the plan encoder must never read tags")
        XCTAssertFalse(source.contains("recipeTags"))
    }
}
