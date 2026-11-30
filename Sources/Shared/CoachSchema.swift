import SwiftData
import LiftCore

/// Every `@Model` type in Coach's store, in one place.
///
/// `CoachApp` builds its container from this list, and so do the tests that
/// claim to exercise "the app's actual schema" -- they used to carry their own
/// copies, which could drift from the app without any test noticing.
enum CoachSchema {
    static let models: [any PersistentModel.Type] = [
        Client.self, Goal.self, TrainingDay.self, ExerciseSet.self,
        ClientFoodEntry.self,
        Routine.self, RoutineExercise.self, RoutinePrescribedSet.self,
        ScheduledSession.self,
        // Per-side prescriptions: Coach's own rows keyed by exercise and set
        // id, not properties on LiftKit's shared routine models -- see
        // PrescriptionSides.swift for why.
        EachSideExercise.self, PrescribedSetSide.self,
        // Set types -- supersets, circuits, drop sets, rest-pause -- the same
        // pattern, for the same reason: see PrescriptionTypes.swift. Named so
        // neither can collide with a LiftCore entity.
        ExerciseGroup.self, PrescribedSetKind.self,
        // Cook. LiftCore.FoodEntry is deliberately absent: PlannedMeal can
        // build one, but a coach plans meals rather than logging them, so
        // Coach never persists one.
        //
        // LiftCore.ShoppingListCheck is absent too, as of the per-client
        // ticks: it is keyed by item name alone, so a tick reached every
        // client. Dropping the entity drops whatever shared ticks an older
        // build stored -- one week's shop, re-tickable in seconds -- and the
        // store otherwise opens as before (checked by installing over a real
        // store holding ticks, not assumed).
        Recipe.self, RecipeIngredient.self, PlannedMeal.self,
        ClientShoppingCheck.self,
        // What a coach adds to a client's list by hand, and notes on the lines
        // the plan makes -- Coach's own rows, keyed by client as plain values,
        // named so neither can collide with a LiftCore entity. See
        // ClientShoppingList.swift.
        ClientShoppingItem.self, ClientShoppingNote.self,
        // What was actually sent, per client -- Coach's own row, like
        // ScheduledSession, so the Booked card can put the plan beside the
        // log after the templates behind it have moved on. See SentPlan.swift.
        SentPlan.self,
    ]
}
