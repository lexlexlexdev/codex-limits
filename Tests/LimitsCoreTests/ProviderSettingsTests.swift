import XCTest
@testable import LimitsCore

final class ProviderSettingsTests: XCTestCase {
    private func legacy() throws -> Settings {
        let data = Data("""
        {"accounts":[{"slot":"A","name":"One","home":"/isolated/one"},
                     {"slot":"B","name":"Two","home":"/isolated/two"}],
         "codexPath":"/usr/bin/true","refreshMinutes":1,
         "commandCode":{"enabled":false,"authFile":"~/cmd/auth.json"},
         "claudeCode":{"enabled":false,"useKeychain":false,"keychainService":"","credentialsFile":""},
         "menuBar":{"codexMetric":"weekly","accountLabels":{"A":"lex","B":"dim"}}}
        """.utf8)
        return try JSONDecoder().decode(Settings.self, from: data)
    }

    func testLegacySettingsAndMonitoringSwitch() throws {
        var settings = try legacy()
        XCTAssertTrue(settings.codexEnabled)
        XCTAssertEqual(settings.displayIDs, ["A", "B"])
        XCTAssertEqual(settings.menuBar[item: "A"].metric, .weekly)
        XCTAssertEqual(settings.refreshMinutes, 1)
        settings.codexEnabled = false
        settings.codexPath = ""
        XCTAssertNoThrow(try settings.validate())
        settings.antigravityEnabled = true
        let saved = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.displayIDs, ["agy"])
        XCTAssertEqual(saved.accounts.map(\.home), ["/isolated/one", "/isolated/two"])
        XCTAssertEqual(saved.menuBar.accountLabels, ["A":"lex", "B":"dim"])
    }

    func testIndependentMetricsAndOrderingRoundTrip() throws {
        var settings = try legacy()
        settings.antigravityEnabled = true
        settings.menuBar[item: "B"].metric = .both
        settings.menuBar[item: "agy"].label = "Gemini"
        let ids = settings.displayIDs
        settings.menuBar.move(from: 2, to: 1, active: ids)
        let saved = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.displayIDs, ["A", "agy", "B"])
        let state = ProviderMenuBarState(fiveHour: 10, weekly: 90)
        let codex = saved.accounts.map { CodexMenuBarState(slot: $0.slot, state: state) }
        let entries = MenuBarText.entries(codex: codex, commandCode: nil, claude: nil,
                                          antigravity: state, preferences: saved.menuBar)
        XCTAssertEqual(entries.map(\.label), ["lex", "Gemini", "dim"])
        XCTAssertEqual(entries.map(\.value), ["90%", "10%", "10%/90%"])
    }

    func testMoveWithDisabledProviderAndHiddenSlot() throws {
        var settings = try legacy()
        settings.menuBar.displayOrder = ["B", "agy", "A"]
        settings.menuBar[item: "A"].visible = false
        let ids = settings.displayIDs
        XCTAssertEqual(ids, ["B", "A"])
        settings.menuBar.move(from: 0, to: 1, active: ids)
        settings.antigravityEnabled = true
        XCTAssertEqual(settings.displayIDs, ["A", "agy", "B"])
        XCTAssertFalse(settings.menuBar[item: "A"].visible)
        settings.menuBar.removeSlot("A")
        XCTAssertTrue(settings.menuBar[item: "A"].visible)
        XCTAssertNil(settings.menuBar.accountMetrics["A"])
        XCTAssertNil(settings.menuBar.accountLabels["A"])
        XCTAssertEqual(settings.menuBar.displayOrder, ["agy", "B"])
    }

    func testOverflowAfterReorderOnlyCountsCodex() throws {
        var prefs = try legacy().menuBar
        prefs.displayOrder = ["B", "agy", "A"]
        prefs.maxCodexAccounts = 1
        let state = ProviderMenuBarState(fiveHour: 40)
        let codex = ["A","B"].map { CodexMenuBarState(slot: $0, state: state) }
        let entries = MenuBarText.entries(codex: codex, commandCode: nil, claude: nil,
                                          antigravity: state, preferences: prefs)
        XCTAssertEqual(entries.map(\.label), ["dim", "AGY", nil])
        XCTAssertEqual(entries.last?.value, "+1")
    }

    func testMissingExecutableRediscoveredWithoutMovingAccounts() throws {
        var settings = try legacy()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        settings.codexPath = "/missing/codex"
        try JSONEncoder().encode(settings).write(to: root.appendingPathComponent("settings.json"))
        let loaded = try SettingsStore(root: root).load(defaultCodex: "/usr/bin/true")
        XCTAssertEqual(loaded.codexPath, "/usr/bin/true")
        XCTAssertEqual(loaded.accounts.map(\.home), settings.accounts.map(\.home))
    }

    func testAntigravityUsesSelectedIntervalAndBacksOff() {
        XCTAssertEqual(AntigravityClient.pollDelay(interval: 60, failures: 0), 60)
        XCTAssertEqual(AntigravityClient.pollDelay(interval: 60, failures: 1), 120)
        XCTAssertEqual(AntigravityClient.pollDelay(interval: 60, failures: 2), 240)
        XCTAssertEqual(AntigravityClient.pollDelay(interval: 60, failures: 50), 3600)
        XCTAssertEqual(AntigravityClient.pollDelay(interval: 1800, failures: 0), 1800)
    }
}
