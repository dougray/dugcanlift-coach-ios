import XCTest

/// Spanish, the first translation (LIFT superproject,
/// `docs/superpowers/specs/2026-12-05-languages-design.md` and its Spanish
/// glossary). Every other test runs in English -- the scheme pins the test
/// language -- because they read English sentences; these are the only tests
/// that read Spanish.
///
/// The String Catalogs are the source: `Sources/App/Localizable.xcstrings` for
/// Coach and `Sources/ShareExtension/Localizable.xcstrings` for CoachShare.
/// Xcode marks a missing translation but does not fail the build on one, so
/// this does.
final class LocalizationTests: XCTestCase {

    private static let catalogs = ["Sources/App/Localizable.xcstrings",
                                   "Sources/ShareExtension/Localizable.xcstrings"]

    private static var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func catalog(_ path: String) throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: repo.appendingPathComponent(path))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["sourceLanguage"] as? String, "en")
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]])
    }

    /// The Spanish units of one entry: its one string, or each plural form.
    private static func spanishUnits(_ entry: [String: Any]) -> [[String: Any]] {
        guard let es = (entry["localizations"] as? [String: Any])?["es"] as? [String: Any]
        else { return [] }
        if let unit = es["stringUnit"] as? [String: Any] { return [unit] }
        let plural = (es["variations"] as? [String: Any])?["plural"] as? [String: Any] ?? [:]
        return plural.values.compactMap { ($0 as? [String: Any])?["stringUnit"] as? [String: Any] }
    }

    /// Every English key a person reads has a Spanish entry, and every Spanish
    /// entry is still marked for review: none is reviewed until a tester's OK
    /// lands.
    func testEveryEnglishKeyHasASpanishEntry() throws {
        for path in Self.catalogs {
            let strings = try Self.catalog(path)
            XCTAssertFalse(strings.isEmpty, "\(path) is empty")
            for (key, entry) in strings where entry["shouldTranslate"] as? Bool != false {
                let units = Self.spanishUnits(entry)
                XCTAssertFalse(units.isEmpty, "\(path): no Spanish for \"\(key)\"")
                for unit in units {
                    XCTAssertFalse((unit["value"] as? String ?? "").isEmpty,
                                   "\(path): empty Spanish for \"\(key)\"")
                    XCTAssertEqual(unit["state"] as? String, "needs_review",
                                   "\(path): \"\(key)\" is marked reviewed")
                }
            }
        }
    }

    /// A `String(localized:)` with a plain literal must be in the app's
    /// catalog: a sentence added in code and never extracted would reach a
    /// Spanish screen in English with nothing to say so. Interpolated ones are
    /// left to the compiler's own extraction.
    func testEveryPlainLocalizedLiteralIsInTheCatalog() throws {
        let keys = Set(try Self.catalog(Self.catalogs[0]).keys)
            .union(try Self.catalog(Self.catalogs[1]).keys)
        let sources = Self.repo.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        let literal = try NSRegularExpression(pattern: #"String\(localized:\s*"((?:[^"\\]|\\[^(])*)""#)
        var checked = 0
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in literal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                // A multi-line `"""` literal reads here as an empty one; the
                // compiler's extraction covers it.
                guard !range.isEmpty else { continue }
                let key = String(text[range])
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\u{2026}", with: "\u{2026}")
                checked += 1
                XCTAssertTrue(keys.contains(key), "\(file.lastPathComponent): \"\(key)\" is not in a catalog")
            }
        }
        XCTAssertGreaterThan(checked, 100)
    }

    private var spanish: Bundle {
        get throws {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj"),
                                     "Coach.app has no es.lproj")
            return try XCTUnwrap(Bundle(path: path))
        }
    }

    /// A screen-level string resolves to Spanish under `es`: the Roster tab,
    /// the per-limb headline, and a plural from the Booked card.
    func testScreenStringsResolveToSpanish() throws {
        let es = try spanish
        XCTAssertEqual(es.localizedString(forKey: "Roster", value: nil, table: nil), "Clientes")
        XCTAssertEqual(es.localizedString(forKey: "Sides level", value: nil, table: nil), "Lados parejos")
        XCTAssertEqual(es.localizedString(forKey: "not logged", value: nil, table: nil), "sin registrar")
        let booked = es.localizedString(forKey: "Booked %lld days", value: nil, table: nil)
        XCTAssertEqual(String.localizedStringWithFormat(booked, 1), "1 día reservado")
        XCTAssertEqual(String.localizedStringWithFormat(booked, 4), "4 días reservados")
    }

    /// English plurals come from the catalog too, so "1 day" stays "1 day".
    func testEnglishPluralsStayAsTheyWere() {
        XCTAssertEqual(String(localized: "Booked \(1) days"), "Booked 1 day")
        XCTAssertEqual(String(localized: "Booked \(3) days"), "Booked 3 days")
    }
}
