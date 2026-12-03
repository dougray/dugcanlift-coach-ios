import Foundation
import LiftCore

/// A client's tape measurements: reading them leniently, and the lines of the
/// client page's "Tape measurements" card. A port of Coach web's
/// `coach/tape.js`, as Coach Android's `Tape.kt` is. Spec: LIFT superproject
/// `docs/superpowers/specs/2026-12-02-train-from-alpha-progression-design.md`,
/// item 25.
///
/// The thirteen sites, their order, words, wire codes and backup names are the
/// kit's `TapeSite`. **Inches always**, on the wire, in the store and in the
/// backup; a kilogram client reads centimeters at the point of display and
/// nowhere else -- the rule weights follow.
///
/// **Shown, never graded**: no color, no arrow, no "lost", no roster column.
/// A value type with no view in it, for the reason `MacroFields` is one: this
/// decides what a coach reads about a client's body.
enum TapeDisplay {

    /// A reading is a finite number above 0. Anything else is not one.
    static func isReading(_ value: Double) -> Bool {
        value.isFinite && value > 0
    }

    /// The readings in `raw` whose key names a site, by `site`; an unknown key
    /// or a value that is not a reading drops only itself.
    static func readings(_ raw: [String: Double], site: (String) -> TapeSite?) -> [TapeSite: Double] {
        var out: [TapeSite: Double] = [:]
        for (key, value) in raw {
            guard let found = site(key), isReading(value) else { continue }
            out[found] = value
        }
        return out
    }

    /// "32.5 in" for a pound reader; "82.6 cm", one decimal, trimmed ("78 cm"),
    /// for a kilogram one. Half away from zero on the value's shortest decimal
    /// string, as Coach web's `roundText` and the kits round.
    static func valueText(inches: Double, unit: String) -> String {
        unit == "kg"
            ? "\(rounded(TapeSite.centimeters(inches: inches), places: 1)) cm"
            : "\(rounded(inches, places: 2)) in"
    }

    /// The card: one line per site measured, in site order. "Waist 32.5 in ·
    /// Nov 28", and when an earlier reading is in the log, the earliest beside
    /// it: "Waist 32.5 in · Nov 28 (33.5 in · Oct 3)". Nothing says which way
    /// it went. Empty when no day has tape, and then there is no card.
    ///
    /// - Parameters:
    ///   - days: each stored day's key and tape
    ///   - unit: the client's display unit; "kg" reads centimeters
    ///   - dateText: a day key in words; the reader's short date by default
    static func lines(_ days: [(dayKey: String, tape: [TapeSite: Double])], unit: String,
                      dateText: (String) -> String = OutdoorDisplay.shortDayText) -> [String] {
        let measured = days.filter { !$0.tape.isEmpty }.sorted { $0.dayKey < $1.dayKey }
        return TapeSite.allCases.compactMap { site -> String? in
            let readings = measured.compactMap { day in day.tape[site].map { (day.dayKey, $0) } }
            guard let latest = readings.last else { return nil }
            var line = "\(site.label) \(valueText(inches: latest.1, unit: unit)) · \(dateText(latest.0))"
            if readings.count > 1, let first = readings.first {
                line += " (\(valueText(inches: first.1, unit: unit)) · \(dateText(first.0)))"
            }
            return line
        }
    }

    /// `lines` for a client's stored days.
    static func lines(of days: [TrainingDay], unit: String,
                      dateText: (String) -> String = OutdoorDisplay.shortDayText) -> [String] {
        lines(days.map { (dayKey: $0.dayKey, tape: $0.tape) }, unit: unit, dateText: dateText)
    }

    /// Half away from zero on the value's shortest decimal string, trailing
    /// zeros and a bare point dropped, always a `.` decimal: Coach web's
    /// `CoachDough.roundText` and the kits' rounding, so 81.3054 is "81.3" and
    /// 78.0034 is "78" in every build.
    static func rounded(_ value: Double, places: Int) -> String {
        guard value.isFinite else { return String(value) }
        if value.magnitude < 1e-100 { return "0" }
        var exact = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value)
        var result = Decimal()
        NSDecimalRound(&result, &exact, places, .plain)
        if result.isZero { return "0" }
        return NSDecimalNumber(decimal: result).stringValue
    }
}
