import Foundation
import LiftCore

/// Cook → Dough's inputs and the rules for changing them, as a value type with
/// no view in it, for the reason `MacroFields` is one: a rule in a view's
/// `@State` cannot be tested, and these decide the grams a coach bakes with.
///
/// The maths, the style table and every string the section prints are the
/// kit's (`DoughFormula`, `DoughStyles`); this holds only what the screen
/// lets a coach change, and how. The rules are the ones the two web builds
/// settled, which every build follows:
///
/// - **A style** resets pieces, piece weight, diameter and percentages to that
///   style's own, and keeps the yeast type and fermentation.
/// - **A yeast type or fermentation** keeps any edited water, salt, oil and
///   sugar, and sets yeast back to the style's figure converted for the new
///   choice. An edited yeast figure does not carry across.
/// - **"Use the style's percentages"** clears every edit.
/// - **A blank, junk or negative percentage reads as 0.** Water, salt and
///   yeast stay in the table at 0%; oil and sugar hide at 0 (the kit's rows).
/// - **Typing a piece weight clears the diameter**, which was only an offer.
///
/// Grams are canonical. The coach's `recipeWeightUnit` changes only what is
/// shown and typed, so switching it converts through grams and never
/// relabels a number. Nothing here is stored: the section starts from
/// Neapolitan's defaults whenever Coach does.
struct DoughForm: Equatable {
    /// What the kit's formula reads. `pieceGrams` is always grams.
    private(set) var input: DoughInput
    /// The pizza diameter picked, in inches. nil once a weight is typed, and
    /// for a style with no diameter.
    private(set) var diameter: Int?

    static let pieces = 1...24

    init(style: DoughStyle = DoughStyles.all[0],
         yeastType: DoughYeastType = .instant, fermentation: DoughFermentation = .sameDay) {
        input = DoughInput(style: style, pieces: style.defaultPieces, pieceGrams: style.defaultPieceGrams,
                           yeastType: yeastType, fermentation: fermentation)
        diameter = style.defaultDiameter
    }

    var style: DoughStyle { input.style }

    // MARK: - Picks

    mutating func pick(style: DoughStyle) {
        self = DoughForm(style: style, yeastType: input.yeastType, fermentation: input.fermentation)
    }

    mutating func pick(yeastType: DoughYeastType) {
        input.yeastType = yeastType
        resetEditedYeast()
    }

    mutating func pick(fermentation: DoughFermentation) {
        input.fermentation = fermentation
        resetEditedYeast()
    }

    /// Sets the piece weight to the diameter's suggestion. A style with no
    /// diameter (pan, loaf) ignores it.
    mutating func pick(diameter inches: Int) {
        guard let grams = DoughStyles.suggestedPieceGrams(style, diameter: inches) else { return }
        input.pieceGrams = grams
        diameter = inches
    }

    /// Clamped to 1...24, the range the screen offers.
    mutating func setPieces(_ count: Int) {
        input.pieces = min(max(count, Self.pieces.lowerBound), Self.pieces.upperBound)
    }

    /// The piece weight as typed, in the coach's unit. Only a finite number
    /// above 0 is taken, and taking it unpicks the diameter; anything else
    /// leaves the dough as it was and returns false, so the field can be
    /// written back from the state once it settles.
    ///
    /// Read with `OptionalNumberField.value(from:)`, the locale-aware parser,
    /// because `pieceWeightText` writes it with that parser's own formatter
    /// (the Cook rule on pairing them).
    @discardableResult
    mutating func typePieceWeight(_ text: String, unit: DoughUnit,
                                  locale: Locale = .autoupdatingCurrent) -> Bool {
        guard let value = OptionalNumberField.value(from: text, locale: locale),
              value.isFinite, value > 0 else { return false }
        input.pieceGrams = unit == .ounces ? DoughFormula.gramsFromOunces(value) : value
        diameter = nil
        return true
    }

    /// The five "Edit percentages" fields, all read at once whichever was
    /// typed in, each a blank, junk or negative as 0.
    mutating func typePercents(_ fields: PercentFields, locale: Locale = .autoupdatingCurrent) {
        func read(_ text: String) -> Double {
            guard let value = OptionalNumberField.value(from: text, locale: locale),
                  value.isFinite, value > 0 else { return 0 }
            return value
        }
        input.percents = DoughPercents(hydration: read(fields.hydration), salt: read(fields.salt),
                                       oil: read(fields.oil), sugar: read(fields.sugar),
                                       yeast: read(fields.yeast))
    }

    /// "Use the style's percentages": every edit goes.
    mutating func useStylePercents() {
        input.percents = nil
    }

    var hasEditedPercents: Bool { input.percents != nil }

    /// The style's instant same-day yeast, converted for type then
    /// fermentation, in the kit's order of operations.
    static func convertedYeast(_ style: DoughStyle, _ type: DoughYeastType,
                               _ fermentation: DoughFermentation) -> Double {
        style.yeast * type.factor * fermentation.factor
    }

    private mutating func resetEditedYeast() {
        guard var edited = input.percents else { return }
        edited.yeast = Self.convertedYeast(style, input.yeastType, input.fermentation)
        input.percents = edited
    }

    // MARK: - What the fields show

    /// The piece weight in the coach's unit, to 0.01, written by
    /// `OptionalNumberField.string(from:)` so `typePieceWeight` reads it back.
    func pieceWeightText(unit: DoughUnit, locale: Locale = .autoupdatingCurrent) -> String {
        let shown = unit == .ounces ? DoughFormula.ouncesFromGrams(input.pieceGrams) : input.pieceGrams
        return OptionalNumberField.string(from: (shown * 100).rounded() / 100, locale: locale)
    }

    /// The five percentages the table is using, to 0.0001, for the fields.
    func percentFields(locale: Locale = .autoupdatingCurrent) -> PercentFields {
        let p = input.effectivePercents
        func text(_ value: Double) -> String {
            OptionalNumberField.string(from: (value * 10_000).rounded() / 10_000, locale: locale)
        }
        return PercentFields(hydration: text(p.hydration), salt: text(p.salt), oil: text(p.oil),
                             sugar: text(p.sugar), yeast: text(p.yeast))
    }

    /// The five fields' text, in the table's order.
    struct PercentFields: Equatable {
        var hydration = ""
        var salt = ""
        var oil = ""
        var sugar = ""
        var yeast = ""
    }
}

extension DoughUnit {
    /// Coach stores `recipeWeightUnit` as a `ServingUnit` raw value ("grams",
    /// "ounces"), not the kit's "g"/"oz", so the preference is read through
    /// this rather than `DoughUnit(rawValue:)`, which would never match.
    init(_ unit: ServingUnit) {
        self = unit == .ounces ? .ounces : .grams
    }
}
