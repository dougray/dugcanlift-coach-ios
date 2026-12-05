import Foundation
import SwiftData
import LiftCore

/// Duplicate a recipe or a workout to make a variation (LIFT superproject,
/// `docs/superpowers/specs/2026-12-02-cook-fill-week-drag-collections-duplicate-design.md`,
/// section 31).
///
/// The copy itself is the kit's `Recipe.duplicated(name:)` /
/// `Routine.duplicated(name:)`: a new id, `createdAt` now, every stored field
/// and every ingredient, exercise and set as new rows. The name is the kit's
/// `CopyName.next`, against every name of the same kind. What Coach adds is
/// what it keeps beside the models:
///
/// - a recipe's tags (`RecipeTagStore`), copied to the copy's id;
/// - a workout's `EachSideExercise`, `PrescribedSetSide`, `ExerciseGroup` and
///   `PrescribedSetKind` rows, written again under the copy's new exercise and
///   set ids **in the same save as the copy**, so a copy is never seen without
///   its sides and set types.
///
/// Nothing booked travels: no planned meal, `cookPlanOwners` entry, shopping
/// line, scheduled session or sent plan. A duplicate shares nothing with its
/// original, so deleting either leaves the other whole.
///
/// A value type with no view in it, for the reason `MacroFields` is one.
enum Duplication {

    static let title = String(localized: "Duplicate")

    /// "Duplicate Turkey chili": what VoiceOver says for the action.
    static func accessibilityLabel(_ name: String) -> String { String(localized: "Duplicate \(name)") }

    /// Copies a recipe and its tags, saves, and returns the copy.
    @discardableResult
    static func duplicate(_ recipe: Recipe, in context: ModelContext, defaults: UserDefaults) throws -> Recipe {
        let names = try context.fetch(FetchDescriptor<Recipe>()).map(\.name)
        let copy = recipe.duplicated(name: CopyName.next(recipe.name, existing: names))
        if copy.modelContext == nil { context.insert(copy) }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        // After the save, as a restore writes tags: a failed save leaves no
        // side-car entry naming a recipe that does not exist.
        let store = RecipeTagStore(defaults: defaults)
        let tags = store.tags(for: recipe.id)
        if !tags.isEmpty { store.set(tags, for: copy.id) }
        return copy
    }

    /// Copies a workout with its sides, groups and set kinds re-keyed to the
    /// copy's ids, in one save, and returns the copy.
    @discardableResult
    static func duplicate(_ routine: Routine, in context: ModelContext) throws -> Routine {
        let names = try context.fetch(FetchDescriptor<Routine>()).map(\.name)
        // Read before the copy exists, so only the original's rows are seen.
        let sides = PrescriptionSides.load(from: context)
        let types = PrescriptionTypes.load(from: context)
        let (copy, exerciseIDs, setIDs) = routine.duplicated(name: CopyName.next(routine.name, existing: names))
        if copy.modelContext == nil { context.insert(copy) }
        for (old, new) in exerciseIDs {
            if sides.eachSide.contains(old) { context.insert(EachSideExercise(exerciseID: new)) }
            if let group = types.groups[old] { context.insert(ExerciseGroup(exerciseID: new, group: group)) }
        }
        for (old, new) in setIDs {
            if let side = sides.sides[old] { context.insert(PrescribedSetSide(setID: new, side: side)) }
            if let kind = types.kinds[old] { context.insert(PrescribedSetKind(setID: new, kind: kind)) }
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return copy
    }
}
