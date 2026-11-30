import XCTest
import PDFKit
import LiftCore
@testable import Coach

/// Review focus 5: a recipe longer than a page runs onto the next with no line
/// lost. Printed the way the print dialog prints it -- `TextPrinting`'s
/// formatter in a page renderer on US Letter -- into a PDF, whose text is then
/// counted line by line, as `PlanPrintoutTests` reads its own PDF.
@MainActor
final class TextPrintingTests: XCTestCase {

    private func pdf(_ text: String) -> (pages: Int, document: PDFDocument?) {
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(TextPrinting.formatter(for: text), startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper), forKey: "printableRect")

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return (renderer.numberOfPages, PDFDocument(data: data as Data))
    }

    private func longRecipe() -> String {
        RecipeText.text(title: "Batch cook for the week", servings: 12,
                        ingredients: (1...60).map { "\($0 * 10) g ingredient number \($0)" },
                        steps: (1...40).map { "Step \($0): stir and keep going." },
                        perServing: nil)
    }

    func testALongRecipeRunsOntoASecondPageWithNoLineLost() throws {
        let text = longRecipe()
        let (pages, document) = pdf(text)
        XCTAssertGreaterThan(pages, 1)
        let printed = try XCTUnwrap(document?.string)
        let lines = text.split(separator: "\n").map(String.init)
        for line in lines {
            XCTAssertTrue(printed.contains(line), "lost on paper: \(line)")
        }
        XCTAssertEqual(lines.count, 1 + 1 + 1 + 60 + 1 + 40)
    }

    func testADoughFitsOnOnePage() throws {
        let text = DoughFormula.text(DoughForm().input, unit: .grams)
        let (pages, document) = pdf(text)
        XCTAssertEqual(pages, 1)
        let printed = try XCTUnwrap(document?.string)
        XCTAssertTrue(printed.contains("Neapolitan dough, 4 × 249 g"))
        XCTAssertTrue(printed.contains("Fermentation: same day, about 8 hours"))
    }
}
