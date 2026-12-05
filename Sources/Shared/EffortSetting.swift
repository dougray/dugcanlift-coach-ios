import Foundation
import LiftCore

/// Connect's "Show effort as RIR" (LIFT superproject
/// `docs/superpowers/specs/2026-12-02-train-from-alpha-progression-design.md`,
/// item 27), off by default and stored per device under `effort`, as Coach
/// Android's `EffortStore` and Coach web's `settings.effort` store it. Not in
/// the backup: it is how this coach reads, not something they made.
///
/// **Only the words change.** Every place Coach prints effort goes through the
/// kit's `Effort`: a logged set's "@ RPE 8" becomes "@ RIR 2", a prescription's
/// or a Booked row's "@8" becomes "RIR 2", and the template editor's field
/// reads RIR and stores `10 - RIR`. Storage, the backup, every link and every
/// encoder stay RPE -- `EffortDisplayTests` fails if an encoder, the backup or
/// the importer so much as names `Effort` -- so a coach's setting and a
/// client's never disagree about what was logged. An RPE outside 0 to 10 keeps
/// its RPE text in either scale (the kit's rule), so nothing is hidden or
/// invented.
enum EffortSetting {
    static let key = "effort"

    static let toggleLabel = String(localized: "Show effort as RIR")

    /// Coach web's sentence, word for word, as Coach Android's is.
    static let footer = String(localized: "RIR is reps in reserve: how many more they could have done. Coach shows it as 10 − RPE and still saves and sends RPE, so you and your clients read the same log.")

    /// The stored value read leniently: anything but "rir" is RPE, the default.
    static func scale(_ raw: String?) -> EffortScale {
        EffortScale(rawValue: raw ?? "") ?? .rpe
    }

    /// What the template editor's effort field shows for a stored RPE: the RPE,
    /// or `10 - RPE` under RIR. A number, so the field formats it in the
    /// reader's locale like every other field (`OptionalNumberField`).
    static func fieldValue(rpe: Double?, scale: EffortScale) -> Double? {
        rpe.flatMap { Double(Effort.text(rpe: $0, scale: scale)) }
    }

    /// What the editor stores for a typed value: RPE, so a typed RIR 2 stores
    /// 8. Outside 0 to 10 is refused, as any number that isn't one is.
    static func storedRPE(typed: Double?, scale: EffortScale) -> Double? {
        typed.flatMap { Effort.rpe(typed: $0, scale: scale) }
    }
}
