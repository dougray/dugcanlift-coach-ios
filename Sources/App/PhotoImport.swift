import Foundation

/// "Import from a photo": what the caption editor's box and note say while a
/// picture is read, as a value with no view in it, for the reason `MacroFields`
/// is one -- the screen's states can be tested without the picker.
///
/// The reading is Apple's Vision on the device (`LiftPhotoText`); the text it
/// finds goes into the box the coach already pastes into, replacing it as
/// `PasteButton` does, and nothing after that changes: the coach taps Read it,
/// checks the split and saves, and `IngredientParser` reads every number from
/// the approved text. The picture is never stored, backed up or sent.
struct PhotoImport: Equatable {
    enum Phase: Equatable {
        case idle
        case reading
        case done(String)
        case nothingRead
    }

    private(set) var phase: Phase = .idle

    // Words (approved 2026-11-30; every build says the same).
    static let title = String(localized: "Import from a photo")
    static let reading = String(localized: "Reading the photo\u{2026}")
    static let nothingRead = String(localized: "Couldn't read any text in that photo. Try a clearer or closer one.")
    static let checkNumbers = String(localized: "Check the numbers. A photo can misread them.")

    /// The picker closed with `count` pictures. None is a cancel: the box and
    /// the note stay as they were.
    mutating func picked(count: Int) {
        guard count > 0, canPick else { return }
        phase = .reading
    }

    /// The pictures were read. Only all of them empty is a failure: a food
    /// photo picked beside its caption reads as the caption.
    mutating func finished(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        phase = trimmed.isEmpty ? .nothingRead : .done(text)
    }

    mutating func cancelled() {
        if phase == .reading { phase = .idle }
    }

    /// What replaces the box, once, when a read found text.
    var boxText: String? {
        if case .done(let text) = phase { return text }
        return nil
    }

    var note: String? {
        switch phase {
        case .idle: return nil
        case .reading: return Self.reading
        case .done: return Self.checkNumbers
        case .nothingRead: return Self.nothingRead
        }
    }

    var isReading: Bool { phase == .reading }

    /// No second pick while one is being read.
    var canPick: Bool { phase != .reading }
}
