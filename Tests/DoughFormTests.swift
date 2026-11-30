import XCTest
import SwiftData
import LiftCore
@testable import Coach

/// The Dough section's input rules (`DoughForm`), the ones the two web builds
/// settled and every build follows.
final class DoughFormTests: XCTestCase {

    private let neapolitan = DoughStyles.style(id: "neapolitan")!
    private let newYork = DoughStyles.style(id: "newYork")!
    private let loaf = DoughStyles.style(id: "loaf")!
    private let us = Locale(identifier: "en_US")
    private let german = Locale(identifier: "de_DE")

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(CoachSchema.models),
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func fields(_ water: String, _ salt: String, _ oil: String, _ sugar: String,
                        _ yeast: String) -> DoughForm.PercentFields {
        DoughForm.PercentFields(hydration: water, salt: salt, oil: oil, sugar: sugar, yeast: yeast)
    }

    func testItStartsFromNeapolitansDefaults() {
        let form = DoughForm()
        XCTAssertEqual(form.style, neapolitan)
        XCTAssertEqual(form.input.pieces, neapolitan.defaultPieces)
        XCTAssertEqual(form.input.pieceGrams, neapolitan.defaultPieceGrams)
        XCTAssertEqual(form.diameter, neapolitan.defaultDiameter)
        XCTAssertEqual(form.input.yeastType, .instant)
        XCTAssertEqual(form.input.fermentation, .sameDay)
        XCTAssertFalse(form.hasEditedPercents)
    }

    func testChangingStyleResetsEverythingButYeastTypeAndFermentation() {
        var form = DoughForm()
        form.pick(yeastType: .fresh)
        form.pick(fermentation: .overnight)
        form.setPieces(9)
        form.typePieceWeight("300", unit: .grams, locale: us)
        form.typePercents(fields("70", "3", "1", "1", "0.5"), locale: us)

        form.pick(style: newYork)
        XCTAssertEqual(form.input.pieces, newYork.defaultPieces)
        XCTAssertEqual(form.input.pieceGrams, newYork.defaultPieceGrams)
        XCTAssertEqual(form.diameter, newYork.defaultDiameter)
        XCTAssertFalse(form.hasEditedPercents, "a style seeds every percentage")
        XCTAssertEqual(form.input.yeastType, .fresh)
        XCTAssertEqual(form.input.fermentation, .overnight)

        form.pick(style: loaf)
        XCTAssertNil(form.diameter, "a loaf has no diameter to offer")
    }

    func testChangingYeastKeepsTheEditedPercentagesAndResetsYeast() throws {
        var form = DoughForm(style: newYork)
        form.typePercents(fields("65.5", "2.25", "2.5", "0", "0.9"), locale: us)

        form.pick(yeastType: .fresh)
        var p = try XCTUnwrap(form.input.percents)
        XCTAssertEqual([p.hydration, p.salt, p.oil, p.sugar], [65.5, 2.25, 2.5, 0])
        XCTAssertEqual(p.yeast, newYork.yeast * 3, accuracy: 1e-12,
                       "an edited yeast figure does not carry across a change of type")

        form.pick(fermentation: .coldMulti)
        p = try XCTUnwrap(form.input.percents)
        XCTAssertEqual(p.hydration, 65.5)
        XCTAssertEqual(p.yeast, DoughForm.convertedYeast(newYork, .fresh, .coldMulti))
        XCTAssertEqual(p.yeast, newYork.yeast * 3 * 0.25, accuracy: 1e-12)
    }

    func testChangingYeastWithNoEditsUsesTheStylesFigure() {
        var form = DoughForm()
        form.pick(yeastType: .activeDry)
        XCTAssertFalse(form.hasEditedPercents)
        XCTAssertEqual(form.input.effectivePercents.yeast, neapolitan.yeast * 1.25, accuracy: 1e-12)
    }

    func testUseTheStylesPercentagesClearsEveryEdit() {
        var form = DoughForm()
        form.typePercents(fields("70", "3", "1", "1", "0.5"), locale: us)
        XCTAssertTrue(form.hasEditedPercents)
        form.useStylePercents()
        XCTAssertFalse(form.hasEditedPercents)
        XCTAssertEqual(form.input.effectivePercents.hydration, neapolitan.hydration)
    }

    /// Review focus 2: a cleared field is 0, never NaN or "nan%", and the
    /// table still totals T.
    func testBlankPercentReadsAsZero() throws {
        var form = DoughForm()
        form.setPieces(2)
        form.typePieceWeight("250", unit: .grams, locale: us)
        form.typePercents(fields("", "abc", "-4", "  ", ""), locale: us)
        let p = try XCTUnwrap(form.input.percents)
        XCTAssertEqual([p.hydration, p.salt, p.oil, p.sugar, p.yeast], [0, 0, 0, 0, 0])

        let rows = DoughFormula.rows(form.input)
        XCTAssertEqual(rows.map(\.name), ["Flour", "Water", "Salt", "Instant dry yeast"],
                       "water, salt and yeast stay at 0%; oil and sugar hide")
        XCTAssertEqual(rows.map(\.grams).reduce(0, +), 500, accuracy: 1e-9)
        for row in rows {
            XCTAssertTrue(row.grams.isFinite && row.grams >= 0, row.name)
            XCTAssertFalse(DoughFormula.percentText(row.percent, isYeast: row.isYeast).contains("nan"))
        }
        XCTAssertEqual(form.percentFields(locale: us), fields("0", "0", "0", "0", "0"))
    }

    func testTypingAWeightUnpicksTheDiameterAndJunkChangesNothing() {
        var form = DoughForm()
        form.pick(diameter: 14)
        XCTAssertEqual(form.diameter, 14)
        XCTAssertEqual(form.input.pieceGrams, DoughStyles.suggestedPieceGrams(neapolitan, diameter: 14))

        XCTAssertFalse(form.typePieceWeight("", unit: .grams, locale: us))
        XCTAssertFalse(form.typePieceWeight("0", unit: .grams, locale: us))
        XCTAssertFalse(form.typePieceWeight("-3", unit: .grams, locale: us))
        XCTAssertFalse(form.typePieceWeight("lots", unit: .grams, locale: us))
        XCTAssertEqual(form.diameter, 14, "nothing was taken, so the size still stands")

        XCTAssertTrue(form.typePieceWeight("280", unit: .grams, locale: us))
        XCTAssertNil(form.diameter)
        XCTAssertEqual(form.input.pieceGrams, 280)
    }

    func testADiameterIsIgnoredForAStyleWithoutOne() {
        var form = DoughForm(style: loaf)
        form.pick(diameter: 12)
        XCTAssertNil(form.diameter)
        XCTAssertEqual(form.input.pieceGrams, loaf.defaultPieceGrams)
    }

    func testPiecesStayInOneToTwentyFour() {
        var form = DoughForm()
        form.setPieces(0)
        XCTAssertEqual(form.input.pieces, 1)
        form.setPieces(25)
        XCTAssertEqual(form.input.pieces, 24)
        let rows = DoughFormula.rows(form.input)
        XCTAssertTrue(rows.allSatisfy { $0.grams.isFinite && $0.grams > 0 })
    }

    /// Grams are canonical: switching to ounces and back shows the same grams
    /// and leaves the dough alone. Relabelling would turn 425 g into 425 oz.
    func testRecipeWeightUnitConvertsThroughGrams() {
        var form = DoughForm()
        form.typePieceWeight("425", unit: .grams, locale: us)
        XCTAssertEqual(form.pieceWeightText(unit: .ounces, locale: us), "14.99")
        XCTAssertEqual(form.pieceWeightText(unit: .grams, locale: us), "425")
        XCTAssertEqual(form.input.pieceGrams, 425, "showing another unit changes nothing")

        // Typed in ounces, held in grams at the kit's exact factor.
        form.typePieceWeight("14", unit: .ounces, locale: us)
        XCTAssertEqual(form.input.pieceGrams, 396.89332375, accuracy: 1e-9)
        XCTAssertEqual(form.pieceWeightText(unit: .grams, locale: us), "396.89")
        XCTAssertEqual(form.pieceWeightText(unit: .ounces, locale: us), "14")
    }

    /// Coach stores `recipeWeightUnit` as "grams"/"ounces", which the kit's
    /// `DoughUnit(rawValue:)` ("g"/"oz") never matches: read it this way.
    func testThePreferenceIsReadThroughServingUnit() {
        XCTAssertEqual(DoughUnit(ServingUnit.grams), .grams)
        XCTAssertEqual(DoughUnit(ServingUnit.ounces), .ounces)
        XCTAssertNil(DoughUnit(rawValue: ServingUnit.ounces.rawValue))
    }

    /// Review focus 3, spec test 4: a German coach types "396,89" where an
    /// American types "396.89", and both save the same recipe, whose lines
    /// read back through `IngredientParser` as the table's grams.
    func testSavedLinesRoundTripInGerman() throws {
        let context = try context()
        var american = DoughForm(style: newYork)
        var german = DoughForm(style: newYork)
        XCTAssertTrue(american.typePieceWeight("396.89", unit: .grams, locale: us))
        XCTAssertTrue(german.typePieceWeight("396,89", unit: .grams, locale: self.german))
        american.typePercents(fields("65.5", "2.25", "2.5", "0", "0.45"), locale: us)
        german.typePercents(fields("65,5", "2,25", "2,5", "0", "0,45"), locale: self.german)
        XCTAssertEqual(american, german)
        XCTAssertEqual(german.percentFields(locale: self.german).hydration, "65,5")

        let a = DoughSave.recipe(from: american.input, unit: .grams, context: context)
        let g = DoughSave.recipe(from: german.input, unit: .grams, context: context)
        let lines = { (r: Recipe) in (r.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder } }
        XCTAssertEqual(lines(a).map(\.rawText), lines(g).map(\.rawText))
        XCTAssertFalse(lines(g).contains { $0.rawText.contains(",") },
                       "a saved line is never written with a comma, in any locale")

        let table = DoughFormula.rows(german.input)
        for (ingredient, row) in zip(lines(g), table) {
            let parsed = IngredientParser.parse(ingredient.rawText, sortOrder: 0)
            let shown = row.isYeast ? (row.grams * 10).rounded() / 10 : row.grams.rounded()
            XCTAssertEqual(try XCTUnwrap(parsed.grams, ingredient.rawText), shown, accuracy: 1e-9)
        }
    }

    func testSavingWritesAnOrdinaryRecipeWithNoMacros() throws {
        let context = try context()
        let form = DoughForm()
        let recipe = DoughSave.recipe(from: form.input, unit: .grams, context: context)
        XCTAssertEqual(recipe.name, "Neapolitan dough, 4 × 249 g")
        XCTAssertEqual(recipe.servings, 4)
        XCTAssertEqual(recipe.totalWeightGrams, 996)
        XCTAssertNil(recipe.nutritionPerServing)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).map(\.id), [recipe.id])
    }
}
