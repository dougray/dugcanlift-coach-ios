import XCTest
import SwiftData
import LiftCore
@testable import Coach

/// The client log's five models exactly as `main` (9a8e78e) declared them,
/// before `TrainingDay.tapeData`. SwiftData identifies an entity by its class's
/// simple name, so these write the same entities an installed Coach holds; only
/// the one optional property is missing. Never used outside this test.
enum BeforeTape {
    @Model final class Client {
        @Attribute(.unique) var id: String
        var name: String
        var displayUnit: String
        var platform: String?
        var lastImportedAt: Date
        var outdoorBestsData: Data?
        var lastRouteData: Data?
        var exportedAtEpochSec: Int?
        var coveredFrom: String?
        var coveredTo: String?
        @Relationship(deleteRule: .cascade, inverse: \Goal.client) var goal: Goal?
        @Relationship(deleteRule: .cascade, inverse: \TrainingDay.client) var trainingDays: [TrainingDay] = []
        init(id: String, name: String) {
            self.id = id
            self.name = name
            self.displayUnit = "lb"
            self.platform = "web"
            self.lastImportedAt = .now
        }
    }

    @Model final class Goal {
        var client: Client?
        var calories: Int
        var proteinG: Int
        var fatG: Int
        var carbsG: Int
        var fiberG: Int
        init(calories: Int) {
            self.calories = calories
            proteinG = 160
            fatG = 60
            carbsG = 200
            fiberG = 30
        }
    }

    @Model final class TrainingDay {
        var client: Client?
        var dayKey: String
        var sessionName: String?
        var focus: String?
        var bodyweightLb: Double?
        var steps: Int?
        var foodCalories: Double?
        var foodProteinG: Double?
        var foodFatG: Double?
        var foodCarbsG: Double?
        var foodFiberG: Double?
        var outdoorData: Data?
        var nutrientTotalsData: Data?
        @Relationship(deleteRule: .cascade, inverse: \ExerciseSet.day) var sets: [ExerciseSet] = []
        @Relationship(deleteRule: .cascade, inverse: \ClientFoodEntry.day) var foodEntries: [ClientFoodEntry] = []
        init(dayKey: String, bodyweightLb: Double?) {
            self.dayKey = dayKey
            self.bodyweightLb = bodyweightLb
        }
    }

    @Model final class ExerciseSet {
        var day: TrainingDay?
        var exerciseName: String
        var equipment: String?
        var weightLb: Double?
        var reps: Int?
        var rpe: Double?
        var durationSec: Double?
        var distanceMeters: Double?
        var isWarmup: Bool
        var sideRaw: String?
        var orderIndex: Int?
        init(name: String, weightLb: Double, reps: Int, rpe: Double?, orderIndex: Int) {
            exerciseName = name
            equipment = "Barbell"
            self.weightLb = weightLb
            self.reps = reps
            self.rpe = rpe
            isWarmup = false
            self.orderIndex = orderIndex
        }
    }

    @Model final class ClientFoodEntry {
        var day: TrainingDay?
        var foodName: String
        var servings: Double
        var calories: Double
        var proteinG: Double
        var fatG: Double
        var carbsG: Double
        var fiberG: Double
        var meal: Int
        var nutrientDetailsData: Data?
        init(foodName: String, calories: Double) {
            self.foodName = foodName
            servings = 1
            self.calories = calories
            proteinG = 10
            fatG = 5
            carbsG = 20
            fiberG = 3
            meal = 1
        }
    }

    static let replaced: [any PersistentModel.Type] = [
        Coach.Client.self, Coach.Goal.self, Coach.TrainingDay.self, Coach.ExerciseSet.self,
        Coach.ClientFoodEntry.self,
    ]

    /// Coach's schema with the five client-log models as they were.
    static var models: [any PersistentModel.Type] {
        [Client.self, Goal.self, TrainingDay.self, ExerciseSet.self, ClientFoodEntry.self]
            + CoachSchema.models.filter { model in !replaced.contains { ObjectIdentifier($0) == ObjectIdentifier(model) } }
    }
}

/// `TrainingDay.tapeData` is optional with no default, so a store written
/// before it must open with every row and value and the new column nil -- a
/// lightweight migration. This writes such a store on disk and opens it with
/// the app's schema, as an update over an installed Coach does.
final class TapeMigrationTests: XCTestCase {

    func testAStoreWrittenBeforeTapeOpensWithEveryRow() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TapeMigration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Coach.store")

        do {
            let container = try ModelContainer(for: Schema(BeforeTape.models),
                                               configurations: ModelConfiguration(url: url))
            let context = ModelContext(container)
            for (index, id) in ["a1b2c3d4", "e5f6a7b8"].enumerated() {
                let client = BeforeTape.Client(id: id, name: "Client \(index + 1)")
                context.insert(client)
                let goal = BeforeTape.Goal(calories: 2200 + index)
                context.insert(goal)
                client.goal = goal
                for offset in 0..<4 {
                    let day = BeforeTape.TrainingDay(dayKey: "2026-11-0\(offset + 1)",
                                                     bodyweightLb: 180 + Double(offset))
                    context.insert(day)
                    client.trainingDays.append(day)
                    for setIndex in 0..<5 {
                        let set = BeforeTape.ExerciseSet(name: "Back Squat", weightLb: 225,
                                                         reps: 5, rpe: 8, orderIndex: setIndex)
                        context.insert(set)
                        day.sets.append(set)
                    }
                    let food = BeforeTape.ClientFoodEntry(foodName: "Oats", calories: 150)
                    context.insert(food)
                    day.foodEntries.append(food)
                }
            }
            try context.save()
        }

        let container = try ModelContainer(for: Schema(CoachSchema.models),
                                           configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Client>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Goal>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TrainingDay>()), 8)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseSet>()), 40)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ClientFoodEntry>()), 8)

        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        XCTAssertTrue(days.allSatisfy { $0.tapeData == nil && $0.tape.isEmpty })
        XCTAssertEqual(Set(days.compactMap(\.bodyweightLb)), [180, 181, 182, 183])
        let sets = try context.fetch(FetchDescriptor<ExerciseSet>())
        XCTAssertTrue(sets.allSatisfy { $0.weightLb == 225 && $0.reps == 5 && $0.rpe == 8 })
        let clients = try context.fetch(FetchDescriptor<Client>(sortBy: [SortDescriptor(\.id)]))
        XCTAssertEqual(clients.map { $0.goal?.calories }, [2200, 2201])
        XCTAssertEqual(clients.map { $0.trainingDays.count }, [4, 4])

        // And the new column takes a reading.
        let day = try XCTUnwrap(days.first)
        day.tape = [.waist: 32.5]
        try context.save()
        XCTAssertEqual(day.tape, [.waist: 32.5])
    }
}
