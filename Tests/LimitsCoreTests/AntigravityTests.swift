import XCTest
@testable import LimitsCore

final class AntigravityTests: XCTestCase {
    func testDisplayOrdersEachGroupWithoutLosingUnknownWindowsOrResetDates() throws {
        let json = usage.replacingOccurrences(of: #"{"window":"weekly","remaining_fraction":0.613"#, with: """
            {"window":"monthly","remaining_fraction":0.8},{"window":"daily","remaining_fraction":0.7},
            {"window":"weekly","remaining_fraction":0.613
            """)
        let snapshot = try AntigravityClient.parse(Data(json.utf8))
        let rows = try XCTUnwrap(snapshot.gemini?.displayBuckets)
        XCTAssertEqual(rows.map(\.window), ["5h", "weekly", "monthly", "daily"])
        XCTAssertEqual(rows.map(\.remaining), [0, 61, 80, 70])
        XCTAssertEqual(rows.first?.reset, snapshot.gemini?.buckets.last?.reset)
        XCTAssertEqual(snapshot.groups.first?.displayBuckets.map(\.window), ["weekly"])
    }

    private let usage = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
        {"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":1}]},
        {"name":"Gemini Models","buckets":[
            {"window":"weekly","remaining_fraction":0.613,"reset_time":"2026-12-20T09:22:07Z"},
            {"window":"5h","remaining_fraction":0,"reset_time":"2026-12-16T08:01:54.123Z"}
        ]}
    ]}}}
    """

    func testUsageGroups() throws {
        let snapshot = try AntigravityClient.parse(Data(usage.utf8))
        XCTAssertEqual(snapshot.groups.count, 2)
        XCTAssertNil(snapshot.groups[0].buckets[0].reset)
        XCTAssertEqual(snapshot.groups[0].buckets[0].remaining, 100)
        let buckets = try XCTUnwrap(snapshot.gemini?.buckets)
        XCTAssertEqual(buckets.map(\.remaining), [61, 0])
        XCTAssertEqual(buckets.compactMap(\.reset).count, 2)
    }

    func testMalformedAndFailedResponses() {
        for json in ["{}", usage.replacingOccurrences(of: "SUCCESS", with: "ERROR"),
                     usage.replacingOccurrences(of: "0.613", with: "61"),
                     usage.replacingOccurrences(of: "usage", with: "login")] {
            XCTAssertThrowsError(try AntigravityClient.parse(Data(json.utf8)))
        }
    }

    func testOptInAndMenuPreferences() throws {
        let old = #"{"accounts":[],"codexPath":"","refreshMinutes":5,"menuBar":{}}"#
        var settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        XCTAssertFalse(settings.antigravityEnabled)
        settings.antigravityEnabled = true
        settings.menuBar.antigravityMetric = .weekly
        let saved = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(saved.antigravityEnabled)
        let state = ProviderMenuBarState(fiveHour: 10, weekly: 60, failed: false)
        func entries(_ preferences: MenuBarPreferences) -> [MenuBarEntry] {
            MenuBarText.entries(codex: [], commandCode: nil, claude: nil, antigravity: state, preferences: preferences)
        }
        XCTAssertEqual(entries(saved.menuBar), [MenuBarEntry(label: "AGY", fiveHour: 10, weekly: 60, metric: .weekly)])
        settings.menuBar.showAntigravity = false
        XCTAssertTrue(entries(settings.menuBar).isEmpty)
    }

    func testCLIArgumentsAndTimeout() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func script(_ body: String) throws {
            try ("#!/bin/sh\n" + body).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        try script("""
        [ "$#" = 2 ] && [ "$1" = usage ] && [ "$2" = --json ] || exit 1
        echo '\(usage)'
        """)
        XCTAssertEqual(try AntigravityClient.run(executable: file).groups.count, 2)
        try script("exec /bin/sleep 5")
        XCTAssertThrowsError(try AntigravityClient.run(executable: file, timeout: 0.1))
    }
}
