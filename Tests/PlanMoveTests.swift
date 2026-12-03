import XCTest
import SwiftData
import UniformTypeIdentifiers
import LiftCore
@testable import Coach

/// Moving a planned meal (spec section 20): only its day and meal change.
final class PlanMoveTests: XCTestCase {

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(CoachSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func chili(in ctx: ModelContext) -> Recipe {
        let recipe = Recipe(name: "Turkey chili", servings: 4,
                            nutritionPerServing: NutritionFacts(calories: 520, proteinG: 42, carbsG: 38, fatG: 18))
        ctx.insert(recipe)
        return recipe
    }

    private func meal(_ recipe: Recipe, on day: String = "2026-12-08", _ slot: MealType = .lunch,
                      servings: Double = 1.5, in ctx: ModelContext) throws -> PlannedMeal {
        let meal = PlannedMeal(recipe: recipe, mealType: slot,
                               plannedFor: try XCTUnwrap(DayKey.date(from: day)), servings: servings)
        ctx.insert(meal)
        return meal
    }

    func testMoveChangesOnlyDayAndMeal() throws {
        let ctx = try context()
        let recipe = chili(in: ctx)
        let meal = try meal(recipe, in: ctx)
        try ctx.save()
        let owners = [meal.id.uuidString: "ana"]
        let id = meal.id
        let snapshot = meal.snapshotNutrition

        XCTAssertTrue(PlanMove.move(meal, to: "2026-12-10", slot: .dinner, clientID: "ana", owners: owners))
        try ctx.save()

        let stored = try XCTUnwrap(try ctx.fetch(FetchDescriptor<PlannedMeal>()).first)
        XCTAssertEqual(stored.id, id)
        XCTAssertEqual(stored.dayKey, "2026-12-10")
        XCTAssertEqual(DayKey.make(from: stored.plannedFor), "2026-12-10", "dayKey and plannedFor move together")
        XCTAssertEqual(stored.mealType, .dinner)
        XCTAssertEqual(stored.servings, 1.5)
        XCTAssertEqual(stored.recipeID, recipe.id)
        XCTAssertEqual(stored.recipeName, "Turkey chili")
        XCTAssertEqual(stored.snapshotNutrition, snapshot)
        XCTAssertNil(stored.amountGrams)
        // The owner entry is keyed by the id, which did not change.
        XCTAssertEqual(owners[stored.id.uuidString], "ana")
    }

    func testMoveToItsOwnSlotIsANoOp() throws {
        let ctx = try context()
        let meal = try meal(chili(in: ctx), in: ctx)
        try ctx.save()
        let before = meal.plannedFor

        XCTAssertFalse(PlanMove.move(meal, to: "2026-12-08", slot: .lunch, clientID: "ana",
                                     owners: [meal.id.uuidString: "ana"]))
        XCTAssertFalse(ctx.hasChanges)
        XCTAssertEqual(meal.plannedFor, before)
    }

    func testAMoveOnAnOccupiedSlotAddsBeside() throws {
        let ctx = try context()
        let recipe = chili(in: ctx)
        let staying = try meal(recipe, on: "2026-12-10", .dinner, in: ctx)
        let moving = try meal(recipe, in: ctx)
        try ctx.save()
        let owners = [staying.id.uuidString: "ana", moving.id.uuidString: "ana"]

        XCTAssertTrue(PlanMove.move(moving, to: "2026-12-10", slot: .dinner, clientID: "ana", owners: owners))
        try ctx.save()

        let dinners = try ctx.fetch(FetchDescriptor<PlannedMeal>()).filter { $0.dayKey == "2026-12-10" }
        XCTAssertEqual(Set(dinners.map(\.id)), [staying.id, moving.id])
    }

    func testAnotherClientsMealDoesNotMove() throws {
        let ctx = try context()
        let meal = try meal(chili(in: ctx), in: ctx)
        XCTAssertFalse(PlanMove.move(meal, to: "2026-12-10", slot: .dinner, clientID: "ana",
                                     owners: [meal.id.uuidString: "ben"]))
        XCTAssertFalse(PlanMove.move(meal, to: "2026-12-10", slot: .dinner, clientID: "ana", owners: [:]))
        XCTAssertEqual(meal.dayKey, "2026-12-08")
    }

    /// The Move sheet alone, no drag: the same call the sheet's Move button
    /// makes, with the words the sheet and VoiceOver use.
    func testMoveWithoutDragging() throws {
        let ctx = try context()
        let meal = try meal(chili(in: ctx), in: ctx)
        try ctx.save()
        var sheet = MoveMealChoice(day: meal.dayKey, slot: meal.mealType)
        XCTAssertFalse(sheet.changed(from: meal), "Move starts disabled")
        sheet.slot = .dinner
        XCTAssertTrue(sheet.changed(from: meal))
        XCTAssertTrue(PlanMove.move(meal, to: sheet.day, slot: sheet.slot, clientID: "ana",
                                    owners: [meal.id.uuidString: "ana"]))
        XCTAssertEqual(meal.mealType, .dinner)
        XCTAssertEqual(PlanMove.moveTitle("Turkey chili"), "Move Turkey chili")
        let day = try XCTUnwrap(DayKey.date(from: "2026-12-08"))
        XCTAssertEqual(PlanMove.announcement("Turkey chili", day: "2026-12-08", slot: .dinner),
                       "Moved Turkey chili to \(CookFormat.dayLabel(day)), dinner.")
    }

    func testTheDragCarriesOnlyTheID() throws {
        let id = UUID()
        let data = try JSONEncoder().encode(PlannedMealDrag(id: id))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Array(object.keys), ["id"])
        XCTAssertTrue(UTType.coachPlannedMeal.isDeclared, "exported in project.yml")
        XCTAssertTrue(UTType.coachPlannedMeal.conforms(to: .data))
        XCTAssertEqual(UTType.coachPlannedMeal.identifier, "com.dugcanlift.coach.planned-meal")
    }
}
