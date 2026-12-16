import AppKit
import Network
import LimitsCore

@MainActor
final class UsageMonitor {
    struct State {
        var snapshot: AccountSnapshot?
        var error: String?
        var retry = RetryState()
        var loginInProgress = false
        var resetInProgress = false
        var resetMessage: String?
    }
    struct CommandCodeState {
        var snapshot: CommandCodeSnapshot?
        var error: String?
        var notConnected = false
        var retry = RetryState()
    }
    struct ClaudeCodeState {
        var snapshot: ClaudeCodeSnapshot?
        var error: String?
        var notConnected = false
        var retry = RetryState()
    }
    var settings: Settings
    let store: SettingsStore
    var states: [String: State]
    var commandCode = CommandCodeState()
    var claudeCode = ClaudeCodeState()
    var antigravity: AntigravitySnapshot?
    var antigravityError: String?
    private var lastAntigravityAttempt: Date?
    private var antigravityFailures = 0
    private var nextAntigravityAttempt: Date {
        lastAntigravityAttempt?.addingTimeInterval(AntigravityClient.pollDelay(interval: interval, failures: antigravityFailures)) ?? .distantPast
    }
    var antigravityMenuState: ProviderMenuBarState {
        let buckets = antigravity?.gemini?.buckets
        return ProviderMenuBarState(
            fiveHour: buckets?.first { $0.window == "5h" }?.remaining,
            weekly: buckets?.first { $0.window == "weekly" }?.remaining,
            failed: antigravityError != nil
        )
    }
    var onChange: (() -> Void)?
    private let worker = DispatchQueue(label: "CodexLimits.rpc", qos: .utility)
    private let network = NWPathMonitor()
    private var timer: Timer?
    private var inFlight = false
    private var sleeping = false
    private var online = true
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    private var resetSlot: String?

    init(settings: Settings, store: SettingsStore, backgroundEvents: Bool = true) {
        self.settings = settings; self.store = store
        states = Dictionary(uniqueKeysWithValues: settings.monitoredAccounts.map { ($0.slot, State()) })
        guard backgroundEvents else { return }
        network.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let wasOnline = self.online
                self.online = path.status == .satisfied
                if self.online && !wasOnline { self.refreshIfStale() }
                self.schedule()
                self.onChange?()
            }
        }
        network.start(queue: DispatchQueue(label: "CodexLimits.network", qos: .utility))
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sleeping = true; self?.timer?.invalidate(); CodexClient.cancelAll(); CommandCodeClient.cancelAll(); ClaudeCodeClient.cancelAll() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sleeping = false; self?.refreshIfStale(); self?.schedule() }
        })
    }
    var interval: TimeInterval { Double(settings.refreshMinutes) * 60 }
    var isRefreshing: Bool { inFlight }
    var isBusy: Bool { inFlight || resetSlot != nil || states.values.contains(where: \.loginInProgress) }
    var isOffline: Bool { !online }
    var connectedCount: Int {
        states.values.filter { $0.snapshot != nil && $0.error == nil }.count
    }
    var commandCodeConnected: Bool { commandCode.snapshot != nil && commandCode.error == nil }
    var claudeCodeConnected: Bool { claudeCode.snapshot != nil && claudeCode.error == nil }
    // Single source of truth for the menu bar title, used by the status item and both previews.
    func menuBarTitle(preview: MenuBarPreferences? = nil) -> MenuBarTitle {
        let codex = settings.monitoredAccounts.map { account -> CodexMenuBarState in
            let state = states[account.slot]!
            let usage = state.snapshot?.usage.codex
            return CodexMenuBarState(slot: account.slot, state: ProviderMenuBarState(
                fiveHour: usage?.fiveHour?.remaining,
                weekly: usage?.weekly?.remaining,
                failed: state.error != nil
            ))
        }
        var commandCodeState: ProviderMenuBarState?
        if settings.commandCode.enabled {
            let state = commandCode
            commandCodeState = ProviderMenuBarState(
                fiveHour: state.snapshot?.windowLimits?.fiveHour?.remaining,
                weekly: state.snapshot?.windowLimits?.weekly?.remaining,
                fallback: state.snapshot?.monthlyRemainingPercent,
                failed: state.error != nil
            )
        }
        var claudeState: ProviderMenuBarState?
        if settings.claudeCode.enabled {
            let state = claudeCode
            claudeState = ProviderMenuBarState(
                fiveHour: state.snapshot?.fiveHour?.remaining,
                weekly: state.snapshot?.weekly?.remaining,
                failed: state.error != nil
            )
        }
        let preferences = preview ?? settings.menuBar
        return MenuBarText.compose(
            MenuBarText.entries(codex: codex, commandCode: commandCodeState, claude: claudeState, antigravity: settings.antigravityEnabled ? antigravityMenuState : nil, preferences: preferences),
            preferences: preferences
        )
    }
    private func commandCodeDue(now: Date = Date()) -> Bool {
        guard settings.commandCode.enabled else { return false }
        if commandCode.error != nil { return commandCode.retry.due(now: now) }
        if commandCode.notConnected { return true }
        return commandCode.snapshot.map { now.timeIntervalSince($0.fetchedAt) >= interval } ?? true
    }
    private func claudeCodeDue(now: Date = Date()) -> Bool {
        guard settings.claudeCode.enabled else { return false }
        if claudeCode.error != nil { return claudeCode.retry.due(now: now) }
        if claudeCode.notConnected { return true }
        return claudeCode.snapshot.map { now.timeIntervalSince($0.fetchedAt) >= interval } ?? true
    }
    func start() { refresh(manual: true) }
    // Appearance and cadence changes are safe during a read and don't restart providers.
    func savePreferences(menuBar: MenuBarPreferences, minutes: Int) throws {
        var next = settings
        next.menuBar = menuBar.clamped()
        next.refreshMinutes = minutes
        try store.save(next)
        settings = next
        schedule()
        onChange?()
    }
    func apply(_ newSettings: Settings) throws {
        guard !isBusy else {
            throw ClientFailure.configuration("Wait for the current refresh, sign-in, or reset confirmation to finish before saving.")
        }
        try store.save(newSettings)
        if !newSettings.antigravityEnabled {
            antigravity = nil
            antigravityError = nil
            lastAntigravityAttempt = nil
            antigravityFailures = 0
        }
        settings = newSettings; generation += 1
        states = Dictionary(uniqueKeysWithValues: settings.monitoredAccounts.map { ($0.slot, State()) })
        commandCode = CommandCodeState()
        claudeCode = ClaudeCodeState()
        refresh(manual: true)
    }
    func refreshIfStale() {
        let now = Date()
        if states.values.contains(where: { $0.snapshot.map { now.timeIntervalSince($0.fetchedAt) >= interval } ?? true })
            || commandCodeDue(now: now) || claudeCodeDue(now: now)
            || (settings.antigravityEnabled && nextAntigravityAttempt <= now) {
            refresh(manual: false)
        }
    }
    func refresh(manual: Bool, forceAntigravity: Bool = false) {
        guard !isBusy, !sleeping, online else { schedule(); return }
        do { try settings.validate() } catch {
            for account in settings.monitoredAccounts { states[account.slot]?.error = error.localizedDescription }
            if settings.commandCode.enabled { commandCode.error = error.localizedDescription }
            if settings.claudeCode.enabled { claudeCode.error = error.localizedDescription }
            if settings.antigravityEnabled { antigravityError = error.localizedDescription }
            timer?.invalidate(); onChange?(); return
        }
        let now = Date()
        let accounts = settings.monitoredAccounts.filter { account in
            let state = states[account.slot]!
            guard !state.loginInProgress else { return false }
            if manual { return true }
            if state.error != nil { return state.retry.due(now: now) }
            return state.snapshot.map { now.timeIntervalSince($0.fetchedAt) >= interval } ?? true
        }
        let shouldRefreshCommandCode = settings.commandCode.enabled && (manual || commandCodeDue(now: now))
        let shouldRefreshClaudeCode = settings.claudeCode.enabled && (manual || claudeCodeDue(now: now))
        let refreshAgy = settings.antigravityEnabled && (forceAntigravity || nextAntigravityAttempt <= now)
        guard !accounts.isEmpty || shouldRefreshCommandCode || shouldRefreshClaudeCode || refreshAgy else { schedule(); return }
        inFlight = true; timer?.invalidate(); onChange?()
        let executable = settings.codexPath, version = generation
        Task {
            for account in accounts {
                let result: Result<AccountSnapshot, ClientFailure> = await withCheckedContinuation { continuation in
                    worker.async {
                        autoreleasepool {
                            do { continuation.resume(returning: .success(try CodexClient().read(account: account, executable: executable))) }
                            catch { continuation.resume(returning: .failure(error as? ClientFailure ?? .protocolError)) }
                        }
                    }
                }
                guard version == generation else { continue }
                switch result {
                case .success(let snapshot):
                    states[account.slot]?.snapshot = snapshot
                    states[account.slot]?.error = nil
                    states[account.slot]?.retry.succeeded()
                case .failure(let error):
                    states[account.slot]?.error = error.localizedDescription
                    states[account.slot]?.retry.failed(error, now: Date(), interval: interval)
                }
                verifyIsolation()
                onChange?()
            }
            if shouldRefreshCommandCode, version == generation { await refreshCommandCode(version: version) }
            if shouldRefreshClaudeCode, version == generation { await refreshClaudeCode(version: version) }
            if refreshAgy, version == generation {
                do {
                    antigravity = try await Task.detached(priority: .utility) { try AntigravityClient.read() }.value
                    antigravityError = nil
                    antigravityFailures = 0
                } catch {
                    antigravityError = error.localizedDescription
                    antigravityFailures += 1
                }
                lastAntigravityAttempt = Date()
            }
            inFlight = false; schedule(); onChange?()
        }
    }
    private func refreshClaudeCode(version: Int) async {
        let configuration = settings.claudeCode
        guard configuration.enabled else { return }
        do {
            let snapshot = try await ClaudeCodeClient().read(configuration: configuration)
            guard version == generation, settings.claudeCode == configuration else { return }
            claudeCode.snapshot = snapshot
            claudeCode.error = nil
            claudeCode.notConnected = false
            claudeCode.retry.succeeded()
        } catch let failure as ClaudeCodeFailure {
            guard version == generation, settings.claudeCode == configuration else { return }
            if case .notConnected = failure {
                claudeCode.snapshot = nil
                claudeCode.error = nil
                claudeCode.notConnected = true
                claudeCode.retry.succeeded()
            } else {
                claudeCode.error = failure.localizedDescription
                claudeCode.notConnected = false
                if failure.isAuthentication {
                    // Claude Code owns the credential; it can be fixed outside this app.
                    claudeCode.retry.awaitingCredential(now: Date(), interval: interval)
                } else {
                    claudeCode.retry.failed(isTransient: failure.isTransient, now: Date(), interval: interval)
                }
            }
        } catch {
            guard version == generation, settings.claudeCode == configuration else { return }
            claudeCode.error = error.localizedDescription
            claudeCode.notConnected = false
            claudeCode.retry.awaitingCredential(now: Date(), interval: interval)
        }
        onChange?()
    }
    private func refreshCommandCode(version: Int) async {
        let configuration = settings.commandCode
        guard configuration.enabled else { return }
        do {
            let snapshot = try await CommandCodeClient.shared.read(authFile: configuration.authFile)
            guard version == generation, settings.commandCode == configuration else { return }
            commandCode.snapshot = snapshot
            commandCode.error = nil
            commandCode.notConnected = false
            commandCode.retry.succeeded()
        } catch let failure as CommandCodeFailure {
            guard version == generation, settings.commandCode == configuration else { return }
            if case .notConnected = failure {
                commandCode.snapshot = nil
                commandCode.error = nil
                commandCode.notConnected = true
                commandCode.retry.succeeded()
            } else {
                commandCode.error = failure.localizedDescription
                commandCode.notConnected = false
                if failure.isAuthentication {
                    // Command Code owns auth.json; `cmd login` can fix it while we run.
                    commandCode.retry.awaitingCredential(now: Date(), interval: interval)
                } else {
                    commandCode.retry.failed(isTransient: failure.isTransient, now: Date(), interval: interval)
                }
            }
        } catch {
            guard version == generation, settings.commandCode == configuration else { return }
            commandCode.error = error.localizedDescription
            commandCode.notConnected = false
            commandCode.retry.awaitingCredential(now: Date(), interval: interval)
        }
        onChange?()
    }
    private func verifyIsolation() {
        let snapshots = settings.monitoredAccounts.compactMap { account in
            states[account.slot]?.snapshot.map { (slot: account.slot, snapshot: $0) }
        }
        for (slot, message) in AccountIsolation.duplicateSlots(snapshots) {
            states[slot]?.snapshot = nil
            states[slot]?.error = message
            states[slot]?.retry.failed(.authentication(message), now: Date(), interval: interval)
        }
    }
    func login(slot: String) {
        guard !isBusy,
              let account = settings.monitoredAccounts.first(where: { $0.slot == slot }) else { return }
        do { try settings.validate() } catch { states[slot]?.error = error.localizedDescription; onChange?(); return }
        states[slot]?.loginInProgress = true; onChange?()
        timer?.invalidate()
        let executable = settings.codexPath
        worker.async { [weak self] in
            let result: Result<Void, ClientFailure>
            do {
                try CodexClient().login(account: account, executable: executable) { url in
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                }
                result = .success(())
            } catch { result = .failure(error as? ClientFailure ?? .protocolError) }
            Task { @MainActor in
                guard let self else { return }
                self.states[slot]?.loginInProgress = false
                switch result {
                case .success:
                    self.states[slot] = State()
                    self.refresh(manual: true)
                case .failure(let error):
                    self.states[slot]?.error = error.localizedDescription
                    self.states[slot]?.retry.failed(error, now: Date(), interval: self.interval)
                }
                self.schedule(); self.onChange?()
            }
        }
    }
    func beginResetConfirmation(slot: String, creditId: String) throws -> ResetSelection {
        guard !isBusy, !sleeping, online else {
            throw ResetFailure.notSubmitted("Wait for the current operation to finish and check your connection.")
        }
        try settings.validate()
        guard let account = settings.monitoredAccounts.first(where: { $0.slot == slot }),
              let state = states[slot], state.error == nil, let snapshot = state.snapshot else {
            throw ResetFailure.notSubmitted("Refresh and verify this account first.")
        }
        let selection = try ResetSelection(account: account, snapshot: snapshot, creditId: creditId)
        resetSlot = slot
        states[slot]?.resetInProgress = true
        states[slot]?.resetMessage = nil
        timer?.invalidate(); onChange?()
        return selection
    }
    func finishResetConfirmation(_ selection: ResetSelection, confirmed: Bool, completion: ((String) -> Void)? = nil) {
        guard resetSlot == selection.account.slot else { return }
        let slot = selection.account.slot
        guard confirmed, !sleeping, online else {
            states[slot]?.resetInProgress = false
            resetSlot = nil; schedule(); onChange?()
            return
        }
        let executable = settings.codexPath
        let attempts = ResetAttemptStore(root: store.root)
        worker.async { [weak self] in
            let result: Result<ResetResult, Error> = autoreleasepool {
                do {
                    guard let response = try CodexClient().redeem(selection: selection, confirmed: true, store: attempts, executable: executable) else {
                        return .failure(ResetFailure.notSubmitted("Confirmation was cancelled."))
                    }
                    return .success(response)
                } catch { return .failure(error) }
            }
            Task { @MainActor in
                guard let self else { return }
                self.states[slot]?.resetInProgress = false
                self.resetSlot = nil
                switch result {
                case .success(let response):
                    self.states[slot]?.resetMessage = response.outcome.message + (response.warning.map { " " + $0 } ?? "")
                    if let snapshot = response.snapshot {
                        self.states[slot]?.snapshot = snapshot
                        self.states[slot]?.error = nil
                        self.states[slot]?.retry.succeeded()
                        self.verifyIsolation()
                        self.schedule(); self.onChange?()
                    } else {
                        self.states[slot]?.snapshot = nil
                        self.refresh(manual: true)
                    }
                case .failure(let error):
                    self.states[slot]?.resetMessage = error.localizedDescription
                    // Recovery refreshes are read-only. Never resend the mutation here.
                    self.states[slot]?.snapshot = nil
                    self.refresh(manual: true)
                }
                self.onChange?()
                completion?(self.states[slot]?.resetMessage ?? "Check Open Usage to verify the reset result.")
            }
        }
    }
    private func schedule() {
        timer?.invalidate(); timer = nil
        guard online, !sleeping, !isBusy else { return }
        var allDates = settings.monitoredAccounts.map { account -> Date in
            let state = states[account.slot]!
            if state.error != nil { return state.retry.nextAttempt ?? .distantFuture }
            return state.snapshot?.fetchedAt.addingTimeInterval(interval) ?? Date().addingTimeInterval(interval)
        }
        if settings.commandCode.enabled {
            if commandCode.error != nil {
                allDates.append(commandCode.retry.nextAttempt ?? .distantFuture)
            } else if commandCode.notConnected {
                allDates.append(Date().addingTimeInterval(interval))
            } else {
                allDates.append(commandCode.snapshot?.fetchedAt.addingTimeInterval(interval) ?? Date())
            }
        }
        if settings.claudeCode.enabled {
            if claudeCode.error != nil {
                allDates.append(claudeCode.retry.nextAttempt ?? .distantFuture)
            } else if claudeCode.notConnected {
                allDates.append(Date().addingTimeInterval(interval))
            } else {
                allDates.append(claudeCode.snapshot?.fetchedAt.addingTimeInterval(interval) ?? Date())
            }
        }
        if settings.antigravityEnabled { allDates.append(nextAntigravityAttempt) }
        guard let date = allDates.min(), date != .distantFuture else { return }
        let timer = Timer(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh(manual: false) }
        }
        timer.tolerance = 5
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    func stop() {
        timer?.invalidate(); network.cancel()
        CodexClient.cancelAll()
        CommandCodeClient.cancelAll()
        ClaudeCodeClient.cancelAll()
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}
