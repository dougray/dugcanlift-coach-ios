import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Coach

/// Connect's "Show effort as RIR" (spec item 27). Every place Coach prints
/// effort goes through the kit's `Effort`; only the words change, never a
/// stored or sent value. `effort-cases.json` and its `.sha256` are the kit's
/// bytes; never regenerate them.
final class EffortDisplayTests: XCTestCase {

    private func fixtureURL(_ name: String, _ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext))
    }

    private struct Cases: Decodable {
        struct Display: Decodable { let rpe: Double; let scale, text, inline, labeled: String }
        struct Typed: Decodable { let typed: Double; let scale: String; let expect: Double? }
        let display: [Display]
        let typed: [Typed]
    }

    private let enUS = Locale(identifier: "en_US")

    // MARK: - The kit's cases, as Coach reads them

    func testTheCasesAreTheKitsBytes() throws {
        let pinned = try String(contentsOf: fixtureURL("effort-cases", "sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("effort-cases", "json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled effort-cases.json does not match effort-cases.sha256. Copy
            dugcanlift-kit/data/effort-cases.json AND effort-cases.sha256 over together.
            """)
    }

    func testEveryCaseReadsAsTheFixtureSays() throws {
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: fixtureURL("effort-cases", "json")))
        XCTAssertFalse(cases.display.isEmpty)
        for c in cases.display {
            let scale = EffortSetting.scale(c.scale)
            XCTAssertEqual(Effort.inline(rpe: c.rpe, scale: scale), c.inline, "\(c.rpe) \(c.scale)")
            XCTAssertEqual(Effort.labeled(rpe: c.rpe, scale: scale), c.labeled, "\(c.rpe) \(c.scale)")
            // The editor field shows the same number the text says.
            XCTAssertEqual(EffortSetting.fieldValue(rpe: c.rpe, scale: scale), Double(c.text))
        }
        for c in cases.typed {
            XCTAssertEqual(EffortSetting.storedRPE(typed: c.typed, scale: EffortSetting.scale(c.scale)),
                           c.expect, "typed \(c.typed) \(c.scale)")
        }
    }

    // MARK: - The setting

    func testOffByDefaultAndReadLeniently() {
        XCTAssertEqual(EffortSetting.scale(nil), .rpe)
        XCTAssertEqual(EffortSetting.scale(""), .rpe)
        XCTAssertEqual(EffortSetting.scale("RIR"), .rpe, "only the stored spelling is RIR")
        XCTAssertEqual(EffortSetting.scale("rir"), .rir)
        XCTAssertEqual(EffortSetting.key, "effort", "Coach Android's key")
    }

    func testTheWordsAreCoachWebs() {
        XCTAssertEqual(EffortSetting.toggleLabel, "Show effort as RIR")
        XCTAssertEqual(EffortSetting.footer,
                       "RIR is reps in reserve: how many more they could have done. Coach shows it as "
                       + "10 − RPE and still saves and sends RPE, so you and your clients read the same log.")
    }

    // MARK: - Every place Coach prints effort

    func testALoggedSetSaysRPEOrRIR() {
        let set = ExerciseSet(exerciseName: "Back Squat", equipment: "Barbell", weightLb: 225, reps: 5, rpe: 8)
        XCTAssertEqual(ClientDisplay.loggedSetText(set, unit: "lb", effort: .rpe), "Back Squat: 225 lb × 5 @ RPE 8")
        XCTAssertEqual(ClientDisplay.loggedSetText(set, unit: "lb", effort: .rir), "Back Squat: 225 lb × 5 @ RIR 2")
        let left = ExerciseSet(exerciseName: "Split Squat", weightLb: 50, reps: 8, rpe: 8.5, side: .left)
        XCTAssertEqual(ClientDisplay.loggedSetText(left, unit: "lb", effort: .rir), "Split Squat: 50 lb × 8 L @ RIR 1.5")
        let none = ExerciseSet(exerciseName: "Back Squat", weightLb: 225, reps: 5)
        XCTAssertEqual(ClientDisplay.loggedSetText(none, unit: "lb", effort: .rir), "Back Squat: 225 lb × 5")
        let odd = ExerciseSet(exerciseName: "Back Squat", weightLb: 225, reps: 5, rpe: 10.5)
        XCTAssertEqual(ClientDisplay.loggedSetText(odd, unit: "lb", effort: .rir), "Back Squat: 225 lb × 5 @ RPE 10.5",
                       "outside 0 to 10 keeps its RPE, so nothing is invented")
    }

    func testAPrescriptionSaysAtOrRIR() {
        let set = RoutinePrescribedSet(orderIndex: 0, targetWeightKg: PlanLinkEncoder.lbToKg(225),
                                       targetReps: 5, targetRPE: 8)
        XCTAssertEqual(PrescriptionText.numbers(set, locale: enUS), "225 × 5 · @8")
        XCTAssertEqual(PrescriptionText.numbers(set, locale: enUS, effort: .rir), "225 × 5 · RIR 2")
        XCTAssertEqual(PrescriptionText.text(set, side: .left, kind: .drop, locale: enUS, effort: .rir),
                       "225 × 5 · RIR 2 L drop")
    }

    func testBookedRowsSayAtOrRIR() {
        let set = PlanAndLog.SetValues(weightLb: 225, reps: 5, rpe: 8.5)
        XCTAssertEqual(PlanAndLog.setText(set, unit: "lb", locale: enUS), "225 × 5 · @8.5")
        XCTAssertEqual(PlanAndLog.setText(set, unit: "lb", locale: enUS, effort: .rir), "225 × 5 · RIR 1.5")
        XCTAssertEqual(PlanAndLog.spokenSetText(set, unit: "lb", locale: enUS, effort: .rir), "225 by 5, RIR 1.5")
        XCTAssertEqual(PlanAndLog.setGroups([set], unit: "lb", locale: enUS, effort: .rir).first?.text,
                       "225 × 5 · RIR 1.5")
    }

    func testThePrintoutFollowsTheSetting() throws {
        let context = ModelContext(try ModelContainer(for: Schema(CoachSchema.models),
                                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let routine = Routine(name: "Lower A")
        context.insert(routine)
        let squat = RoutineExercise(name: "Back Squat", equipment: "Barbell", orderIndex: 0)
        squat.routine = routine
        context.insert(squat)
        squat.prescribedSets = (0..<3).map { index in
            let set = RoutinePrescribedSet(orderIndex: index, targetWeightKg: PlanLinkEncoder.lbToKg(225),
                                           targetReps: 5, targetRPE: 8)
            context.insert(set)
            return set
        }
        let sessions = [ScheduledSession(clientID: "c1", dayKey: "2026-10-26", routineID: routine.id)]
        func prescription(_ effort: EffortScale) -> String? {
            PlanPrintout.days(weekDays: PlanWeek(startDayKey: "2026-10-26").days, sessions: sessions,
                              routines: [routine], sides: PrescriptionSides(), types: PrescriptionTypes(),
                              effort: effort).first?.workouts.first?.exercises.first?.prescription
        }
        XCTAssertEqual(prescription(.rpe), "3 × 225 × 5 · @8")
        XCTAssertEqual(prescription(.rir), "3 × 225 × 5 · RIR 2")
    }

    // MARK: - Only the words change

    /// RIR never changes a stored or sent value: the editor stores RPE, and no
    /// encoder, backup or importer so much as names the setting.
    func testATypedRIRStoresRPE() {
        XCTAssertEqual(EffortSetting.storedRPE(typed: 2, scale: .rir), 8)
        XCTAssertEqual(EffortSetting.storedRPE(typed: 8, scale: .rpe), 8)
        XCTAssertNil(EffortSetting.storedRPE(typed: 11, scale: .rir), "refused, like any invalid number")
        XCTAssertNil(EffortSetting.storedRPE(typed: nil, scale: .rir), "blank stays blank")
        XCTAssertEqual(EffortSetting.fieldValue(rpe: 8, scale: .rir), 2)
        XCTAssertNil(EffortSetting.fieldValue(rpe: nil, scale: .rir))
    }

    func testNoEncoderBackupOrImporterReadsTheSetting() throws {
        let shared = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Shared")
        for file in ["PlanLinkEncoder.swift", "BackupCodec.swift", "ShareLinkImporter.swift",
                     "WebLibraryImporter.swift", "SentPlan.swift"] {
            let text = try String(contentsOf: shared.appendingPathComponent(file), encoding: .utf8)
            for word in ["Effort", "EffortSetting", "\"effort\""] {
                XCTAssertFalse(text.contains(word), "\(file) names \(word)")
            }
        }
    }
}
