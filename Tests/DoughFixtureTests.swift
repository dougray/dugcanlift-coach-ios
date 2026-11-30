import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Coach

/// Coach's Dough against `dough-cases.json`, the kit's hand-worked fixture
/// every Cook build checks: the kit's formula for the numbers and words, and
/// Coach's own `DoughSave` for the recipe it writes. Copied from
/// `dugcanlift-kit/data/` with its `.sha256`; never regenerated from Swift.
final class DoughFixtureTests: XCTestCase {

    private struct Fixture: Decodable {
        let styles: [Style]
        let diameters: [Int]
        let cases: [Case]

        struct Style: Decodable {
            let id: String
            let name: String
            let pizza: Bool
            let hydration, salt, oil, sugar, yeast: Double
            let gramsPerSquareInch: Double?
            let defaultPieces: Int
            let defaultDiameter: Int?
            let defaultPieceGrams: Double
        }

        struct Case: Decodable {
            let id: String
            let style: String
            let pieces: Int
            let pieceGrams: Double
            let unit: String
            let yeastType: String
            let fermentation: String
            let percents: Percents?
            let expect: Expect
        }

        struct Percents: Decodable {
            let hydration, salt, oil, sugar, yeast: Double
        }

        struct Expect: Decodable {
            let summary: String
            let rows: [Row]
            let text: String
            let recipe: Recipe
        }

        struct Row: Decodable, Equatable {
            let name: String
            let amount: String
            let percent: String
        }

        struct Recipe: Decodable {
            let title: String
            let servings: Double
            let totalWeightGrams: Double
            let lines: [String]
            let steps: [String]
        }
    }

    private func fixtureURL(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "dough-cases", withExtension: ext),
                      "dough-cases.\(ext) is not in the test bundle")
    }

    private func fixture() throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixtureURL("json")))
    }

    private func input(_ c: Fixture.Case) throws -> DoughInput {
        DoughInput(style: try XCTUnwrap(DoughStyles.style(id: c.style)),
                   pieces: c.pieces, pieceGrams: c.pieceGrams,
                   yeastType: try XCTUnwrap(DoughYeastType(rawValue: c.yeastType)),
                   fermentation: try XCTUnwrap(DoughFermentation(rawValue: c.fermentation)),
                   percents: c.percents.map {
                       DoughPercents(hydration: $0.hydration, salt: $0.salt, oil: $0.oil,
                                     sugar: $0.sugar, yeast: $0.yeast)
                   })
    }

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(CoachSchema.models),
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    func testFixtureChecksum() throws {
        let pinned = try String(contentsOf: fixtureURL("sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(pinned.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression),
                        "dough-cases.sha256 should be one bare sha256 and nothing else")
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled dough-cases.json does not match dough-cases.sha256.
            Copy dugcanlift-kit/data/dough-cases.json AND data/dough-cases.sha256 over together.
            Never edit either here, and never re-write the checksum by hand.
            """)
    }

    func testTheStyleTableIsTheFixtures() throws {
        let fixture = try fixture()
        XCTAssertEqual(DoughStyles.all.map(\.id), fixture.styles.map(\.id))
        XCTAssertEqual(DoughStyles.diameters, fixture.diameters)
        for (style, expected) in zip(DoughStyles.all, fixture.styles) {
            XCTAssertEqual(style.name, expected.name)
            XCTAssertEqual(style.isPizza, expected.pizza)
            XCTAssertEqual([style.hydration, style.salt, style.oil, style.sugar, style.yeast],
                           [expected.hydration, expected.salt, expected.oil, expected.sugar, expected.yeast])
            XCTAssertEqual(style.defaultPieces, expected.defaultPieces)
            XCTAssertEqual(style.defaultDiameter, expected.defaultDiameter)
            XCTAssertEqual(style.defaultPieceGrams, expected.defaultPieceGrams)
        }
    }

    func testEveryCaseReadsAsTheFixtureSays() throws {
        for c in try fixture().cases {
            let input = try input(c)
            let unit = try XCTUnwrap(DoughUnit(rawValue: c.unit))
            XCTAssertEqual(DoughFormula.summary(input, unit: unit), c.expect.summary, c.id)
            XCTAssertEqual(DoughFormula.rows(input).map {
                Fixture.Row(name: $0.name,
                            amount: DoughFormula.amountText($0.grams, unit: unit, isYeast: $0.isYeast),
                            percent: DoughFormula.percentText($0.percent, isYeast: $0.isYeast))
            }, c.expect.rows, c.id)
            XCTAssertEqual(DoughFormula.text(input, unit: unit), c.expect.text, c.id)
        }
    }

    /// Save as recipe, for every case: the recipe Coach writes is the
    /// fixture's, line for line, and each line reads back as the table's grams.
    func testSaveAsRecipeCreatesTheFixtureRecipe() throws {
        let context = try context()
        for c in try fixture().cases {
            let input = try input(c)
            let unit = try XCTUnwrap(DoughUnit(rawValue: c.unit))
            let recipe = DoughSave.recipe(from: input, unit: unit, context: context)
            let expected = c.expect.recipe
            XCTAssertEqual(recipe.name, expected.title, c.id)
            XCTAssertEqual(recipe.servings, expected.servings, c.id)
            XCTAssertEqual(try XCTUnwrap(recipe.totalWeightGrams, c.id), expected.totalWeightGrams,
                           accuracy: 0.01, c.id)
            XCTAssertEqual(recipe.steps, expected.steps, c.id)
            XCTAssertNil(recipe.nutritionPerServing, "\(c.id): flour gets no assumed nutrition")

            let ingredients = (recipe.ingredients ?? []).sorted { $0.sortOrder < $1.sortOrder }
            XCTAssertEqual(ingredients.map(\.rawText), expected.lines, c.id)
            // Each saved line reads back as the grams the table shows: the
            // table's rounded row, never a relabelled or re-rounded figure.
            let shown = DoughFormula.rows(input).compactMap { row -> Double? in
                let grams = Double(DoughFormula.amountText(row.grams, unit: .grams, isYeast: row.isYeast)
                    .replacingOccurrences(of: " g", with: "")
                    .replacingOccurrences(of: ",", with: "")) ?? -1
                return grams == 0 ? nil : grams
            }
            XCTAssertEqual(ingredients.compactMap(\.grams), shown, c.id)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Recipe>()),
                       try fixture().cases.count, "one ordinary recipe per save, all persisted")
    }
}
