import UIKit

/// Prints plain text -- a recipe or a dough, exactly as its Share sends it --
/// through the system print dialog, which also offers Save to Files as a PDF.
///
/// No PDF code and no file, unlike `PlanPrintout`: a recipe is lines of text,
/// and `UISimpleTextPrintFormatter` flows them onto as many pages as they
/// need. Printing is not a send and records nothing.
@MainActor
enum TextPrinting {

    /// Half an inch in from each edge of the page.
    static let pageInsets = UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36)

    static func present(title: String, text: String) {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = title
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printFormatter = formatter(for: text)
        controller.present(animated: true)
    }

    static func formatter(for text: String) -> UISimpleTextPrintFormatter {
        let formatter = UISimpleTextPrintFormatter(text: text)
        formatter.font = .systemFont(ofSize: 12)
        formatter.color = .black
        formatter.perPageContentInsets = pageInsets
        return formatter
    }
}
