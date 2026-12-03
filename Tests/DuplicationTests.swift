import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Coach

/// Duplicate a recipe and a workout (LIFT superproject,
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 31). The copy itself is the kit's `Recipe.duplicated` /
/// `Routine.duplicated`; what Coach owns is the name (the kit's `CopyName`),
/// the tags side-car, and the side and set-type rows re-keyed to the copy's
/// ids in the same save. A duplicate shares nothing with its original.
final class DuplicationTests: XCTestCase {

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private var suites: [String: UserDefaults] = [:]

    /// Never `.standard` (CLAUDE.md, "A test that takes the default
    /// `defaults:` writes into the shipped app").
    private func isolatedDefaults(_ label: String = #function) -> UserDefaults {
        let name = "DuplicationTests." + label.replacingOccurrences(of: "()", with: "")
        if let existing = suites[name] { return existing }
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        suites[name] = suite
        return suite
    }

    // MARK: - Recipes

    private func chili(in ctx: ModelContext) -> Recipe {
        var facts = NutritionFacts(calories: 520, proteinG: 42, carbsG: 38, fatG: 18)
        facts.fiberG = 9
        facts.sodiumMg = 640
        let recipe = Recipe(name: "Turkey chili", servings: 4,
                            steps: ["Brown the turkey.", "Simmer."],
                            sourceURL: URL(string: "https://example.com/chili"), sourceAuthor: "A. Cook",
                            nutritionPerServing: facts,
                            nutritionIsEstimated: true)
        recipe.prepMinutes = 10
        recipe.cookMinutes = 40
        recipe.totalWeightGrams = 1800
        recipe.sourceTranscript = "Chili, the way I make it."
        ctx.insert(recipe)
        for (i, line) in ["500 g turkey mince", "1 can beans", "2 tbsp chili powder"].enumerated() {
            let ingredient = IngredientParser.parse(line, sortOrder: i)
            ingredient.note = i == 0 ? "lean" : nil
            ingredient.recipe = recipe
            ctx.insert(ingredient)
        }
        return recipe
    }

    func testDuplicateRecipeCopiesEveryField() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let original = chili(in: ctx)
        try ctx.save()

        let copy = try Duplication.duplicate(original, in: ctx, defaults: defaults)

        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Turkey chili copy")
        XCTAssertEqual(copy.servings, 4)
        XCTAssertEqual(copy.prepMinutes, 10)
        XCTAssertEqual(copy.cookMinutes, 40)
        XCTAssertEqual(copy.steps, original.steps)
        XCTAssertEqual(copy.sourceURL, original.sourceURL)
        XCTAssertEqual(copy.sourceAuthor, original.sourceAuthor)
        XCTAssertEqual(copy.sourceTranscript, original.sourceTranscript)
        XCTAssertEqual(copy.nutritionPerServing, original.nutritionPerServing)
        XCTAssertTrue(copy.nutritionIsEstimated)
        XCTAssertEqual(copy.totalWeightGrams, 1800)

        let lines = (copy.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
        let old = (original.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(lines.map(\.rawText), old.map(\.rawText))
        XCTAssertEqual(lines.map(\.note), old.map(\.note))
        XCTAssertEqual(lines.map(\.grams), old.map(\.grams))
        // No ingredient row is shared.
        XCTAssertTrue(Set(lines.map(\.id)).isDisjoint(with: Set(old.map(\.id))))
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Recipe>()).count, 2)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<RecipeIngredient>()).count, 6)
        XCTAssertFalse(ctx.hasChanges, "the copy is saved at once")
    }

    func testDuplicateRecipeCopiesTags() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let original = chili(in: ctx)
        let untagged = Recipe(name: "Oats")
        ctx.insert(untagged)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["dinner", "Thanksgiving"], for: original.id)

        let copy = try Duplication.duplicate(original, in: ctx, defaults: defaults)
        let plain = try Duplication.duplicate(untagged, in: ctx, defaults: defaults)

        let store = RecipeTagStore(defaults: defaults)
        XCTAssertEqual(store.tags(for: copy.id), ["dinner", "Thanksgiving"])
        // A recipe with no tags has no key at all, and neither does its copy.
        XCTAssertNil(store.all()[plain.id])
    }

    func testDuplicateRecipeCopiesNoBookingOrOwner() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let original = chili(in: ctx)
        let meal = PlannedMeal(recipe: original, mealType: .dinner,
                               plannedFor: try XCTUnwrap(DayKey.date(from: "2026-12-08")))
        ctx.insert(meal)
        try ctx.save()
        MealOwners.save([meal.id.uuidString: "ana"], to: defaults)

        let copy = try Duplication.duplicate(original, in: ctx, defaults: defaults)

        let meals = try ctx.fetch(FetchDescriptor<PlannedMeal>())
        XCTAssertEqual(meals.count, 1)
        XCTAssertFalse(meals.contains { $0.recipeID == copy.id })
        XCTAssertEqual(MealOwners.load(from: defaults), [meal.id.uuidString: "ana"])
    }

    func testDeletingEitherRecipeLeavesTheOtherWhole() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let original = chili(in: ctx)
        try ctx.save()
        RecipeTagStore(defaults: defaults).set(["dinner"], for: original.id)
        let copy = try Duplication.duplicate(original, in: ctx, defaults: defaults)
        let second = try Duplication.duplicate(copy, in: ctx, defaults: defaults)
        XCTAssertEqual(second.name, "Turkey chili copy 2")

        CookView.delete(original, in: ctx, defaults: defaults)
        XCTAssertEqual((copy.ingredients ?? []).count, 3)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).tags(for: copy.id), ["dinner"])

        CookView.delete(copy, in: ctx, defaults: defaults)
        XCTAssertEqual((second.ingredients ?? []).count, 3)
        XCTAssertEqual(RecipeTagStore(defaults: defaults).tags(for: second.id), ["dinner"])
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<RecipeIngredient>()).count, 3)
    }

    // MARK: - Workouts

    /// A superset of two (the first each side, its second set left), then an
    /// exercise whose second set is a drop set.
    private func workout(in ctx: ModelContext) throws -> Routine {
        let routine = Routine(name: "Push A")
        ctx.insert(routine)
        for (index, name) in ["Dumbbell Press", "Cable Fly", "Lateral Raise"].enumerated() {
            let exercise = RoutineExercise(name: name, equipment: "Dumbbell", orderIndex: index)
            ctx.insert(exercise)
            exercise.routine = routine
            for order in 0..<2 {
                let set = RoutinePrescribedSet(orderIndex: order, targetWeightKg: 20, targetReps: 10 - order)
                ctx.insert(set)
                set.exercise = exercise
            }
        }
        try ctx.save()
        let exercises = routine.orderedExercises
        PrescriptionSides.setEachSide(true, for: exercises[0].id, in: ctx)
        PrescriptionSides.setSide(.left, for: exercises[0].orderedSets[1].id, in: ctx)
        PrescriptionTypes.setGroupedWithNext(true, at: 0, in: routine, context: ctx)
        PrescriptionTypes.setKind(.drop, for: exercises[2].orderedSets[1].id, in: ctx)
        try ctx.save()
        return routine
    }

    private func summaries(_ routine: Routine, in ctx: ModelContext) -> [String] {
        let sides = PrescriptionSides.load(from: ctx)
        let types = PrescriptionTypes.load(from: ctx)
        let exercises = routine.orderedExercises
        let labels = types.labels(exercises)
        return exercises.enumerated().map { index, exercise in
            (labels[index].map { "\($0.member) · " } ?? "") + exercise.displayName + " — "
                + PrescriptionText.summary(exercise, sides: sides, types: types)
        }
    }

    func testDuplicateRoutineCopiesSidesAndTypes() throws {
        let ctx = try context()
        let original = try workout(in: ctx)
        let before = summaries(original, in: ctx)

        let copy = try Duplication.duplicate(original, in: ctx)

        XCTAssertEqual(copy.name, "Push A copy")
        XCTAssertEqual(summaries(copy, in: ctx), before)
        let oldIDs = Set(original.orderedExercises.map(\.id) + original.orderedExercises.flatMap(\.orderedSets).map(\.id))
        let newIDs = Set(copy.orderedExercises.map(\.id) + copy.orderedExercises.flatMap(\.orderedSets).map(\.id))
        XCTAssertTrue(oldIDs.isDisjoint(with: newIDs))
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<EachSideExercise>()).count, 2)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<PrescribedSetSide>()).count, 2)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ExerciseGroup>()).count, 4)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<PrescribedSetKind>()).count, 2)
        XCTAssertFalse(ctx.hasChanges, "the rows go in the same save as the copy")
    }

    func testDuplicateKeepsSidesAndTypesAfterTheOriginalGoes() throws {
        let ctx = try context()
        let original = try workout(in: ctx)
        let before = summaries(original, in: ctx)
        let copy = try Duplication.duplicate(original, in: ctx)

        ScheduledSession.deleteRoutineAndSessions(original, from: [], in: ctx)
        try ctx.save()

        XCTAssertEqual(summaries(copy, in: ctx), before)
        let labels = PrescriptionTypes.load(from: ctx).labels(copy.orderedExercises)
        XCTAssertEqual(labels.first??.group, "Superset A")
        XCTAssertTrue(summaries(copy, in: ctx)[0].contains("each side"))
        XCTAssertTrue(summaries(copy, in: ctx)[0].contains(" L"))
        XCTAssertTrue(summaries(copy, in: ctx)[2].contains("drop"))
    }

    func testDeletingTheCopyLeavesTheOriginalsRows() throws {
        let ctx = try context()
        let original = try workout(in: ctx)
        let before = summaries(original, in: ctx)
        let copy = try Duplication.duplicate(original, in: ctx)

        ScheduledSession.deleteRoutineAndSessions(copy, from: [], in: ctx)
        try ctx.save()

        XCTAssertEqual(summaries(original, in: ctx), before)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ExerciseGroup>()).count, 2)
    }

    func testScheduledSessionsAreNotCopied() throws {
        let ctx = try context()
        let original = try workout(in: ctx)
        ctx.insert(ScheduledSession(clientID: "ana", dayKey: "2026-12-08", routineID: original.id))
        try ctx.save()

        let copy = try Duplication.duplicate(original, in: ctx)

        let sessions = try ctx.fetch(FetchDescriptor<ScheduledSession>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertFalse(sessions.contains { $0.routineID == copy.id })
    }

    // MARK: - Names

    func testDuplicateNamesFollowTheKit() throws {
        let ctx = try context()
        let defaults = isolatedDefaults()
        let original = Recipe(name: "Chili")
        ctx.insert(original)
        ctx.insert(Recipe(name: "chili COPY"))
        // Another kind's names are not "existing": a workout called
        // "Chili copy 2" does not move a recipe's number.
        ctx.insert(Routine(name: "Chili copy 2"))
        try ctx.save()

        XCTAssertEqual(try Duplication.duplicate(original, in: ctx, defaults: defaults).name, "Chili copy 2")
        XCTAssertEqual(try Duplication.duplicate(original, in: ctx, defaults: defaults).name, "Chili copy 3")

        let push = Routine(name: "  Push A ")
        ctx.insert(push)
        try ctx.save()
        XCTAssertEqual(try Duplication.duplicate(push, in: ctx).name, "Push A copy")
        XCTAssertEqual(Duplication.accessibilityLabel("Turkey chili"), "Duplicate Turkey chili")
    }

    // MARK: - The kit's copy-name cases

    private func fixtureURL(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "copy-name-cases", withExtension: ext),
                      "copy-name-cases.\(ext) is not in the test bundle")
    }

    func testTheBundledCopyNameCasesAreTheKitsBytes() throws {
        let pinned = try String(contentsOf: fixtureURL("sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled copy-name-cases.json does not match its .sha256. Copy \
            dugcanlift-kit/data/copy-name-cases.json AND .sha256 over together.
            """)
    }

    private struct NameCases: Decodable {
        let cases: [Case]
        struct Case: Decodable { let id: String; let name: String; let existing: [String]; let expect: String }
    }

    func testEveryCopyNameCase() throws {
        let fixture = try JSONDecoder().decode(NameCases.self, from: Data(contentsOf: fixtureURL("json")))
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 16)
        for test in fixture.cases {
            XCTAssertEqual(CopyName.next(test.name, existing: test.existing), test.expect, test.id)
        }
    }
}
