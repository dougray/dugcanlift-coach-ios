import XCTest
import CryptoKit
import SwiftData
import LiftCore
@testable import Coach

/// Tape measurements (spec item 25): a day's `tm` from a share link, a backup
/// day's `tape`, and the client page's card. `tape-sites.json` and its
/// `.sha256` are the kit's bytes; never regenerate them.
final class TapeTests: XCTestCase {

    private var suites: [String: UserDefaults] = [:]

    /// No test call takes the default `defaults:` -- see CLAUDE.md.
    private func isolatedDefaults(_ label: String = #function) -> UserDefaults {
        let name = "TapeTests." + label.replacingOccurrences(of: "()", with: "")
        if let existing = suites[name] { return existing }
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        addTeardownBlock { suite.removePersistentDomain(forName: name) }
        suites[name] = suite
        return suite
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema(CoachSchema.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: schema, configurations: [config]))
    }

    /// "Nov 28", pinned to en_US only so a test can assert a string; the app
    /// uses the reader's locale (`OutdoorDisplay.shortDayText`).
    private static func date(_ key: String) -> String {
        guard let date = DayKey.date(from: key) else { return key }
        return date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US")))
    }

    private func fixtureURL(_ name: String, _ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext))
    }

    // MARK: - The kit's site table

    private struct Sites: Decodable {
        struct Site: Decodable { let backup, label, wire: String }
        struct Conversion: Decodable { let centimeters, inches: Double }
        let sites: [Site]
        let conversions: [Conversion]
    }

    func testTheSiteTableIsTheKitsBytes() throws {
        let pinned = try String(contentsOf: fixtureURL("tape-sites", "sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actual = SHA256.hash(data: try Data(contentsOf: fixtureURL("tape-sites", "json")))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(actual, pinned, """
            The bundled tape-sites.json does not match tape-sites.sha256. Copy
            dugcanlift-kit/data/tape-sites.json AND tape-sites.sha256 over together.
            """)
    }

    func testTheKitsSitesAreTheTablesInOrder() throws {
        let sites = try JSONDecoder().decode(Sites.self, from: Data(contentsOf: fixtureURL("tape-sites", "json")))
        XCTAssertEqual(TapeSite.allCases.map(\.rawValue), sites.sites.map(\.backup))
        XCTAssertEqual(TapeSite.allCases.map(\.label), sites.sites.map(\.label))
        XCTAssertEqual(TapeSite.allCases.map(\.wireCode), sites.sites.map(\.wire))
    }

    /// The client typed centimeters, the wire carries inches to 0.01, and a
    /// kilogram reader must see the centimeters they typed, to the tenth.
    func testACentimeterReaderSeesWhatWasMeasured() throws {
        let sites = try JSONDecoder().decode(Sites.self, from: Data(contentsOf: fixtureURL("tape-sites", "json")))
        XCTAssertFalse(sites.conversions.isEmpty)
        for c in sites.conversions {
            XCTAssertEqual(ClientDisplay.tapeText(inches: c.inches, unit: "kg"),
                           "\(TapeDisplay.rounded(c.centimeters, places: 1)) cm", "\(c.centimeters) cm")
        }
    }

    func testInchesReadAsSentAndCentimetersTrimmed() {
        XCTAssertEqual(ClientDisplay.tapeText(inches: 32.5, unit: "lb"), "32.5 in")
        XCTAssertEqual(ClientDisplay.tapeText(inches: 15, unit: "lb"), "15 in")
        XCTAssertEqual(ClientDisplay.tapeText(inches: 14.75, unit: "lb"), "14.75 in")
        XCTAssertEqual(ClientDisplay.tapeText(inches: 32.01, unit: "kg"), "81.3 cm")
        XCTAssertEqual(ClientDisplay.tapeText(inches: 25, unit: "kg"), "63.5 cm")
        XCTAssertEqual(ClientDisplay.tapeText(inches: 30.71, unit: "kg"), "78 cm", "no trailing .0")
    }

    // MARK: - Reading `tm`

    /// A payload around days written as JSON, so `tm` goes through the kit's
    /// own lenient decoder exactly as a link's would.
    private func payload(days: String) throws -> ShareLinkPayload {
        let json = """
        {"v":1,"c":{"i":"t4p3","n":"Sam Tape","u":"lb","p":"web"},"r":"2026-11-01","t":"2026-11-30",
         "z":1764460800,"x":["Back Squat|Barbell"],"d":[\(days)]}
        """
        return try JSONDecoder().decode(ShareLinkPayload.self, from: Data(json.utf8))
    }

    private func onlyClient(_ context: ModelContext) throws -> Client {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Client>()).first)
    }

    func testTmIsStoredInchesAsSent() throws {
        let context = try makeContext()
        try ShareLinkImporter.importPayload(
            try payload(days: #"{"k":0,"bw":180,"tm":{"wa":32.5,"la":14.75,"ra":15}}"#), into: context)
        let day = try XCTUnwrap(try onlyClient(context).trainingDays.first)
        XCTAssertEqual(day.tape, [.waist: 32.5, .leftArm: 14.75, .rightArm: 15])
        XCTAssertEqual(day.bodyweightLb, 180)
    }

    func testAMalformedTmDropsOnlyItself() throws {
        for tm in [#"[1,2]"#, #""wa""#, "3", "true", "{}", #"{"zz":10,"la":0,"wa":-1,"ra":"15"}"#] {
            let context = try makeContext()
            try ShareLinkImporter.importPayload(
                try payload(days: #"{"k":0,"bw":180,"w":[[0,[[225,5]]]],"tm":"# + tm + "}"), into: context)
            let day = try XCTUnwrap(try onlyClient(context).trainingDays.first, tm)
            XCTAssertEqual(day.tape, [:], tm)
            XCTAssertNil(day.tapeData, "\(tm): nothing left is stored as nil")
            XCTAssertEqual(day.bodyweightLb, 180, tm)
            XCTAssertEqual(day.sets.count, 1, "\(tm): the day's training stays")
        }
    }

    func testAnUnknownCodeDropsOnlyItself() throws {
        let context = try makeContext()
        try ShareLinkImporter.importPayload(
            try payload(days: #"{"k":0,"tm":{"wa":32.5,"elbow":9,"hi":0}}"#), into: context)
        XCTAssertEqual(try onlyClient(context).trainingDays.first?.tape, [.waist: 32.5])
    }

    /// A day holding only tape is still a day: it counts as the client
    /// reporting in for "days since", as a body-weight-only day does, but it
    /// is not a session and is in no count.
    func testATapeOnlyDayIsADayButNotASession() throws {
        let context = try makeContext()
        let today = DayKey.string(from: .now)
        let json = """
        {"v":1,"c":{"i":"t4p3","n":"Sam Tape","u":"lb","p":"web"},"r":"\(today)","t":"\(today)",
         "z":1764460800,"x":[],"d":[{"k":0,"tm":{"n":15.25}}]}
        """
        try ShareLinkImporter.importPayload(
            try JSONDecoder().decode(ShareLinkPayload.self, from: Data(json.utf8)), into: context)
        let client = try onlyClient(context)
        XCTAssertEqual(client.trainingDays.count, 1)
        XCTAssertEqual(client.trainingDays.first?.tape, [.neck: 15.25])
        XCTAssertEqual(client.daysSinceLastLoggedDay, 0, "reporting in")
        XCTAssertTrue(ClientDisplay.sessionDays(client.trainingDays).isEmpty, "not a session")
        XCTAssertTrue(PlanAndLog.loggedDays(of: client)[today].map { $0.exercises.isEmpty } ?? false,
                      "no training to count")
    }

    func testDaysAreReplacedWholeSoADeletedReadingGoes() throws {
        let context = try makeContext()
        try ShareLinkImporter.importPayload(try payload(days: #"{"k":0,"tm":{"wa":32.5}}"#), into: context)
        try ShareLinkImporter.importPayload(try payload(days: #"{"k":0,"bw":180}"#), into: context)
        let days = try onlyClient(context).trainingDays
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.tape, [:])
    }

    // MARK: - The card

    private typealias Day = (dayKey: String, tape: [TapeSite: Double])

    func testTheCardSaysTheLatestAndTheEarliestInSiteOrder() {
        let days: [Day] = [
            ("2026-11-28", [.waist: 32.5, .neck: 15.25]),
            ("2026-10-03", [.waist: 33.5, .leftArm: 14.5]),
            ("2026-11-01", [:]),
        ]
        XCTAssertEqual(TapeDisplay.lines(days, unit: "lb", dateText: Self.date), [
            "Neck 15.25 in · Nov 28",
            "Waist 32.5 in · Nov 28 (33.5 in · Oct 3)",
            "Left arm 14.5 in · Oct 3",
        ])
    }

    func testTheCardReadsCentimetersForAKilogramClient() {
        let days: [Day] = [("2026-11-28", [.waist: 32.01]), ("2026-10-03", [.waist: 33.5])]
        XCTAssertEqual(TapeDisplay.lines(days, unit: "kg", dateText: Self.date),
                       ["Waist 81.3 cm · Nov 28 (85.1 cm · Oct 3)"])
    }

    func testNoTapeIsNoCard() {
        XCTAssertEqual(TapeDisplay.lines([("2026-11-01", [:])], unit: "lb"), [])
        XCTAssertEqual(TapeDisplay.lines([], unit: "lb"), [])
    }

    /// Shown, never graded: nothing in the words says which way a measurement
    /// went, and nothing in the card's view code colors it.
    func testNothingInTheTapeCardGrades() throws {
        let days: [Day] = [
            ("2026-12-01", [.waist: 31, .leftArm: 15.5, .hips: 40]),
            ("2026-11-01", [.waist: 33.5, .leftArm: 14.5, .hips: 39]),
        ]
        for unit in ["lb", "kg"] {
            let said = TapeDisplay.lines(days, unit: unit, dateText: Self.date).joined(separator: "\n")
            for word in ["lost", "gained", "down", " up", "better", "worse", "+", "−", "↑", "↓", "▲", "▼",
                         "-", "%", "goal", "target"] {
                XCTAssertFalse(said.contains(word), "\(unit): the card says \"\(word)\"")
            }
        }

        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let page = try String(contentsOf: sources.appendingPathComponent("App/ClientDetailView.swift"), encoding: .utf8)
        let start = try XCTUnwrap(page.range(of: "private var tapeCard: some View"), "no tapeCard")
        let end = try XCTUnwrap(page.range(of: "// MARK:", range: start.upperBound..<page.endIndex))
        let card = String(page[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(card.contains("TapeDisplay") || card.contains("tapeLines"))
        for word in ["accent", ".red", ".green", "Color(", "arrow", "delta", "warn"] {
            XCTAssertFalse(card.contains(word), "the tape card's code names \"\(word)\"")
        }
        let roster = try String(contentsOf: sources.appendingPathComponent("App/RosterView.swift"), encoding: .utf8)
        XCTAssertFalse(roster.lowercased().contains("tape"), "tape has no roster column")
    }

    // MARK: - Backup

    func testABackupCarriesADaysTapeUnderTheBackupNames() throws {
        let context = try makeContext()
        try ShareLinkImporter.importPayload(
            try payload(days: #"{"k":0,"tm":{"wa":32.5,"la":14.75}},{"k":1,"bw":181}"#), into: context)
        let data = try BackupCodec.export(from: context, defaults: isolatedDefaults())

        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let days = try XCTUnwrap(((json["clients"] as? [[String: Any]])?.first?["days"]) as? [[String: Any]])
        let measured = try XCTUnwrap(days.first { $0["dayKey"] as? String == "2026-11-01" })
        XCTAssertEqual(measured["tape"] as? [String: Double], ["waist": 32.5, "leftArm": 14.75])
        let plain = try XCTUnwrap(days.first { $0["dayKey"] as? String == "2026-11-02" })
        XCTAssertNil(plain["tape"], "omitted when none, never {}")

        let restored = try makeContext()
        try BackupCodec.restore(from: data, into: restored, defaults: isolatedDefaults())
        let day = try XCTUnwrap(try onlyClient(restored).trainingDays.first { $0.dayKey == "2026-11-01" })
        XCTAssertEqual(day.tape, [.waist: 32.5, .leftArm: 14.75])
    }

    func testABackupsJunkTapeIsSkippedNeverFatal() throws {
        let json = """
        {"v":2,"clients":[{"id":"t4p3","name":"Sam Tape","displayUnit":"lb","days":[
          {"dayKey":"2026-11-01","sets":[],"foodEntries":[],"bodyweightLb":180,
           "tape":{"waist":32.5,"wa":30,"elbow":9,"hips":0,"neck":"15","chest":40,"leftArm":true}},
          {"dayKey":"2026-11-02","sets":[],"foodEntries":[],"bodyweightLb":181,"tape":[32.5]},
          {"dayKey":"2026-11-03","sets":[],"foodEntries":[],"bodyweightLb":182,"tape":"waist"},
          {"dayKey":"2026-11-04","sets":[],"foodEntries":[],"bodyweightLb":183,"tape":null}
        ]}]}
        """
        let context = try makeContext()
        try BackupCodec.restore(from: Data(json.utf8), into: context, defaults: isolatedDefaults())
        let days = try onlyClient(context).trainingDays.sorted { $0.dayKey < $1.dayKey }
        XCTAssertEqual(days.map(\.bodyweightLb), [180, 181, 182, 183])
        XCTAssertEqual(days.map(\.tape), [[.waist: 32.5, .chest: 40], [:], [:], [:]])
    }

    func testABackupWrittenBeforeTapeRestoresUnchanged() throws {
        let json = """
        {"v":2,"clients":[{"id":"t4p3","name":"Sam Tape","displayUnit":"lb","days":[
          {"dayKey":"2026-11-01","sets":[],"foodEntries":[],"bodyweightLb":180}
        ]}]}
        """
        let context = try makeContext()
        try BackupCodec.restore(from: Data(json.utf8), into: context, defaults: isolatedDefaults())
        let day = try XCTUnwrap(try onlyClient(context).trainingDays.first)
        XCTAssertEqual(day.bodyweightLb, 180)
        XCTAssertNil(day.tapeData)
    }
}

/// Coach reads what a client's app sends, not only what Coach writes itself.
/// `tape-share-link.txt` and `tape-share-expected.json` were written once by
/// LIFT web's encoder and copied from Coach web unchanged, as Coach Android
/// copied them. Never regenerate them from Swift.
final class TapeShareInteropTests: XCTestCase {

    private struct Expected: Decodable {
        struct Day: Decodable {
            let k: Int
            let date: String
            let tm: [String: Double]
            let tape: [String: Double]
            let bw: Double?
        }
        let r: String
        let days: [Day]
    }

    private func fixtureURL(_ name: String, _ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext))
    }

    private func imported() throws -> (Client, Expected) {
        let link = try String(contentsOf: fixtureURL("tape-share-link", "txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = try JSONDecoder().decode(
            Expected.self, from: Data(contentsOf: fixtureURL("tape-share-expected", "json")))
        let schema = Schema(CoachSchema.models)
        let context = ModelContext(try ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]))
        let payload = try ShareLinkImporter.importLink(link, into: context)
        XCTAssertEqual(payload.r, expected.r)
        return (try XCTUnwrap(try context.fetch(FetchDescriptor<Client>()).first), expected)
    }

    private static func date(_ key: String) -> String {
        guard let date = DayKey.date(from: key) else { return key }
        return date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US")))
    }

    func testEveryDayWithTapeArrivesWithExactlyItsReadings() throws {
        let (client, expected) = try imported()
        for e in expected.days {
            XCTAssertEqual(DayKey.adding(days: e.k, to: expected.r), e.date)
            let day = try XCTUnwrap(client.trainingDays.first { $0.dayKey == e.date }, "no day \(e.date)")
            let byName = Dictionary(uniqueKeysWithValues: day.tape.map { ($0.key.rawValue, $0.value) })
            XCTAssertEqual(byName, e.tape, e.date)
            let byCode = Dictionary(uniqueKeysWithValues: day.tape.map { ($0.key.wireCode, $0.value) })
            XCTAssertEqual(byCode, e.tm, "\(e.date): tm as sent")
            XCTAssertEqual(day.bodyweightLb, e.bw, e.bw == nil ? "\(e.date) is a tm-only day" : e.date)
        }
        XCTAssertEqual(client.trainingDays.filter { !$0.tape.isEmpty }.count, expected.days.count)
    }

    func testTheCardReadsEverySiteInOrder() throws {
        let (client, _) = try imported()
        XCTAssertEqual(TapeDisplay.lines(of: client.trainingDays, unit: "lb", dateText: Self.date), [
            "Neck 15 in · Nov 28 (15.25 in · Nov 17)",
            "Shoulders 47.25 in · Nov 28",
            "Chest 41.5 in · Nov 28",
            "Waist 32.5 in · Nov 28 (33.5 in · Nov 3)",
            "Hips 38.75 in · Nov 28 (39 in · Nov 3)",
            "Left arm 14.76 in · Nov 28 (14.5 in · Nov 3)",
            "Right arm 15 in · Nov 28 (14.75 in · Nov 3)",
            "Left forearm 11.5 in · Nov 28",
            "Right forearm 11.75 in · Nov 28",
            "Left thigh 23.62 in · Nov 28",
            "Right thigh 23.75 in · Dec 1 (23.5 in · Nov 28)",
            "Left calf 14.25 in · Nov 28",
            "Right calf 14.5 in · Nov 28",
        ])
        XCTAssertEqual(TapeDisplay.lines(of: client.trainingDays, unit: "kg", dateText: Self.date)[5],
                       "Left arm 37.5 cm · Nov 28 (36.8 cm · Nov 3)")
    }
}
