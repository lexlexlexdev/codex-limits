import Foundation
import Darwin

public struct AccountConfiguration: Codable, Equatable, Sendable {
    public var slot: String
    public var name: String
    public var home: String
    public init(slot: String, name: String, home: String) {
        self.slot = slot; self.name = name; self.home = home
    }
    enum CodingKeys: String, CodingKey { case slot, name, home }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        slot = try values.decode(String.self, forKey: .slot)
        name = try values.decode(String.self, forKey: .name)
        home = try values.decode(String.self, forKey: .home)
    }
    public var canonicalHome: String {
        URL(fileURLWithPath: (home as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
    }
    public func validateDedicatedHome() throws {
        guard home.hasPrefix("/") || home.hasPrefix("~/") else { throw ClientFailure.configuration("CODEX_HOME must be an absolute path.") }
        let shared = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex").resolvingSymlinksInPath().path
        guard canonicalHome != shared else { throw ClientFailure.configuration("The shared ~/.codex home is not allowed. Use a dedicated home to avoid refresh-token races.") }
    }
}

public struct CommandCodeConfiguration: Codable, Equatable, Sendable {
    public static let defaultAuthFile = "~/.commandcode/auth.json"
    public var enabled: Bool
    public var authFile: String
    public init(enabled: Bool = false, authFile: String = CommandCodeConfiguration.defaultAuthFile) {
        self.enabled = enabled; self.authFile = authFile
    }
    public var expandedAuthFile: String {
        URL(fileURLWithPath: (authFile as NSString).expandingTildeInPath).standardizedFileURL.path
    }
    public static func defaultAuthExists() -> Bool {
        let path = URL(fileURLWithPath: (defaultAuthFile as NSString).expandingTildeInPath).standardizedFileURL.path
        return FileManager.default.fileExists(atPath: path)
    }
    public var hasCredential: Bool {
        let token = ProcessInfo.processInfo.environment["COMMAND_CODE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !token.isEmpty || FileManager.default.fileExists(atPath: expandedAuthFile)
    }
    public func validate() throws {
        guard !authFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientFailure.configuration("Command Code auth.json path cannot be empty.")
        }
        guard authFile.hasPrefix("/") || authFile.hasPrefix("~/") else {
            throw ClientFailure.configuration("Command Code auth.json must use an absolute or ~/ path.")
        }
    }
}

public struct ClaudeCodeConfiguration: Codable, Equatable, Sendable {
    public static let defaultCredentialsFile = "~/.claude/.credentials.json"
    public var enabled: Bool
    public var useKeychain: Bool
    public var keychainService: String
    public var credentialsFile: String
    public init(
        enabled: Bool = false,
        useKeychain: Bool = true,
        keychainService: String = ClaudeCodeClient.defaultKeychainService,
        credentialsFile: String = ClaudeCodeConfiguration.defaultCredentialsFile
    ) {
        self.enabled = enabled; self.useKeychain = useKeychain
        self.keychainService = keychainService; self.credentialsFile = credentialsFile
    }
    public var expandedCredentialsFile: String {
        URL(fileURLWithPath: (credentialsFile as NSString).expandingTildeInPath).standardizedFileURL.path
    }
    public var hasCredentialsFile: Bool {
        let path = expandedCredentialsFile
        guard !path.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: path)
    }
    public static func defaultCredentialsExist() -> Bool {
        let path = URL(fileURLWithPath: (defaultCredentialsFile as NSString).expandingTildeInPath).standardizedFileURL.path
        return FileManager.default.fileExists(atPath: path)
    }
    // Whether a credential source is configured. It does not prove the source holds a
    // usable token: the first read reports a missing, empty, or expired sign-in, and that
    // state is what the card shows. Checking the keychain here would spawn a process per render.
    public var hasCredential: Bool {
        if let token = ProcessInfo.processInfo.environment["CLAUDE_CODE_OAUTH_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            return true
        }
        return hasCredentialsFile || useKeychain
    }
    // Enabled by default when Claude Code has already signed in, matching how Command Code
    // is discovered. Attribute-only lookup: it never reads the secret and runs once per
    // settings load, not per render.
    public static func defaultAvailable() -> Bool {
        defaultCredentialsExist() || KeychainCredential.exists(service: ClaudeCodeClient.defaultKeychainService)
    }
    public func validate() throws {
        guard useKeychain || !credentialsFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientFailure.configuration("Choose a Claude Code credentials file or enable the keychain lookup.")
        }
        guard useKeychain || credentialsFile.hasPrefix("/") || credentialsFile.hasPrefix("~/") else {
            throw ClientFailure.configuration("Claude Code credentials file must use an absolute or ~/ path.")
        }
    }
}

public struct Settings: Codable, Sendable {
    public var accounts: [AccountConfiguration]
    public var codexEnabled = true
    public var monitoredAccounts: [AccountConfiguration] { codexEnabled ? accounts : [] }
    public var displayIDs: [String] {
        var ids = monitoredAccounts.map(\.slot)
        if commandCode.enabled { ids.append("command") }
        if claudeCode.enabled { ids.append("claude") }
        if antigravityEnabled { ids.append("agy") }
        return menuBar.ordered(ids)
    }
    public var codexPath: String
    public var refreshMinutes: Int
    public var commandCode: CommandCodeConfiguration
    public var claudeCode: ClaudeCodeConfiguration
    public var antigravityEnabled = false
    public var menuBar: MenuBarPreferences
    public init(root: URL, codexPath: String) {
        if codexPath.isEmpty && (CommandCodeConfiguration.defaultAuthExists() || ClaudeCodeConfiguration.defaultAvailable()) {
            accounts = []
        } else {
            accounts = [AccountConfiguration(slot: "A", name: "Personal", home: root.appendingPathComponent("Accounts/A").path),
                        AccountConfiguration(slot: "B", name: "Secondary", home: root.appendingPathComponent("Accounts/B").path)]
        }
        self.codexPath = codexPath; refreshMinutes = 5
        commandCode = CommandCodeConfiguration(enabled: CommandCodeConfiguration.defaultAuthExists())
        claudeCode = ClaudeCodeConfiguration(enabled: ClaudeCodeConfiguration.defaultAvailable())
        menuBar = MenuBarPreferences()
    }
    enum CodingKeys: String, CodingKey { case accounts, codexEnabled, codexPath, refreshMinutes, commandCode, claudeCode, antigravityEnabled, menuBar }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try values.decode([AccountConfiguration].self, forKey: .accounts)
        codexEnabled = try values.decodeIfPresent(Bool.self, forKey: .codexEnabled) ?? !accounts.isEmpty
        codexPath = try values.decode(String.self, forKey: .codexPath)
        refreshMinutes = try values.decode(Int.self, forKey: .refreshMinutes)
        commandCode = try values.decodeIfPresent(CommandCodeConfiguration.self, forKey: .commandCode)
            ?? CommandCodeConfiguration(enabled: CommandCodeConfiguration.defaultAuthExists())
        claudeCode = try values.decodeIfPresent(ClaudeCodeConfiguration.self, forKey: .claudeCode)
            ?? ClaudeCodeConfiguration(enabled: ClaudeCodeConfiguration.defaultAvailable())
        antigravityEnabled = try values.decodeIfPresent(Bool.self, forKey: .antigravityEnabled) ?? false
        menuBar = (try values.decodeIfPresent(MenuBarPreferences.self, forKey: .menuBar) ?? MenuBarPreferences()).clamped()
    }
    public func validate() throws {
        try validateAccountSlots()
        guard Set(accounts.map(\.canonicalHome)).count == accounts.count else { throw ClientFailure.configuration("Accounts must use different CODEX_HOME directories.") }
        for account in accounts {
            try account.validateDedicatedHome()
            guard !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ClientFailure.configuration("Account names cannot be empty.") }
        }
        guard (1...60).contains(refreshMinutes) else { throw ClientFailure.configuration("Refresh interval must be 1–60 minutes.") }
        if !monitoredAccounts.isEmpty {
            guard codexPath.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: codexPath) else {
                throw ClientFailure.configuration("Select an executable Codex CLI binary.")
            }
        }
        if commandCode.enabled { try commandCode.validate() }
        if claudeCode.enabled { try claudeCode.validate() }
        try validateMenuBar()
    }
    public func validateMenuBar() throws {
        guard MenuBarPreferences.accountRange.contains(menuBar.maxCodexAccounts) else {
            throw ClientFailure.configuration("Menu bar account count must be 1–8.")
        }
        let slots = Set(accounts.map(\.slot))
        guard Set(menuBar.hiddenCodexSlots).isSubset(of: slots) else {
            throw ClientFailure.configuration("Menu bar hides accounts that are no longer configured.")
        }
        guard Set(menuBar.accountLabels.keys).isSubset(of: slots) else {
            throw ClientFailure.configuration("Menu bar labels refer to accounts that are no longer configured.")
        }
        let labels = menuBar.accountLabels.values + [menuBar.commandCodeLabel, menuBar.claudeCodeLabel, menuBar.antigravityLabel]
        guard labels.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).count <= 12 }) else {
            throw ClientFailure.configuration("Menu bar labels must be 12 characters or fewer.")
        }
    }
    public func validateAccountSlots() throws {
        guard Set(accounts.map(\.slot)).count == accounts.count,
              accounts.allSatisfy({ !$0.slot.isEmpty && $0.slot.allSatisfy { $0 >= "A" && $0 <= "Z" } }) else {
            throw ClientFailure.configuration("Account slots must have unique letter identifiers.")
        }
    }
    public mutating func addAccount(root: URL) {
        var number = 1
        func label(_ index: Int) -> String {
            var n = index, result = ""
            while n > 0 { n -= 1; result = String(UnicodeScalar(65 + n % 26)!) + result; n /= 26 }
            return result
        }
        let taken = Set(accounts.map(\.slot))
        while taken.contains(label(number)) { number += 1 }
        let slot = label(number)
        let home = root.appendingPathComponent("Accounts/\(slot)-\(UUID().uuidString)").path
        accounts.append(AccountConfiguration(slot: slot, name: "Account \(slot)", home: home))
    }
}

public final class SettingsStore {
    public let root: URL
    public init(root: URL) { self.root = root }
    public func load(defaultCodex: String) throws -> Settings {
        let file = root.appendingPathComponent("settings.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return Settings(root: root, codexPath: defaultCodex) }
        var loaded = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
        if !FileManager.default.isExecutableFile(atPath: loaded.codexPath), !defaultCodex.isEmpty {
            loaded.codexPath = defaultCodex
        }
        return loaded
    }
    public func save(_ settings: Settings) throws {
        try settings.validate()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = root.appendingPathComponent("settings.json")
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

// Advisory lock protects this app's short-lived sessions and login across instances.
// It cannot lock other Codex clients; configured homes must be exclusively owned.
public final class HomeLease {
    private var descriptor: Int32 = -1
    public init(home: String) throws {
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        descriptor = Darwin.open(home + "/.codex-limits.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw ClientFailure.configuration("Cannot lock this CODEX_HOME.") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor); descriptor = -1
            throw ClientFailure.configuration("This home is busy in another Codex Limits session.")
        }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    }
    deinit { if descriptor >= 0 { _ = flock(descriptor, LOCK_UN); close(descriptor) } }
}

public enum AccountIsolation {
    public static func duplicateSlots(_ snapshots: [(slot: String, snapshot: AccountSnapshot)]) -> [String: String] {
        var accepted: [(slot: String, snapshot: AccountSnapshot)] = []
        var rejected: [String: String] = [:]
        for item in snapshots {
            var duplicate: String?
            for other in accepted {
                do { try verify(other.snapshot, item.snapshot) }
                catch { duplicate = "Account \(item.slot) conflicts with \(other.slot): " + error.localizedDescription; break }
            }
            if let duplicate { rejected[item.slot] = duplicate } else { accepted.append(item) }
        }
        return rejected
    }
    public static func verify(_ first: AccountSnapshot, _ second: AccountSnapshot) throws {
        let a = first.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = second.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !a.isEmpty, !b.isEmpty else { throw ClientFailure.authentication("Account identity unavailable; independence cannot be verified.") }
        guard a != b else { throw ClientFailure.authentication("Both slots are signed into the same ChatGPT user. Sign in with a different account.") }
        if let aID = first.usage.accountId, let bID = second.usage.accountId, aID == bID {
            throw ClientFailure.authentication("Both slots use the same ChatGPT workspace/account.")
        }
    }
}
