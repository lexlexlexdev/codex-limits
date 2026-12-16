import AppKit
import ServiceManagement
import LimitsCore

@MainActor
final class SettingsController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    let monitor: UsageMonitor
    private var draft: Settings
    private var dirty = false
    private var removedSlots = Set<String>()
    private var expanded = Set<String>()
    private let sections = NSSegmentedControl(labels: ["Providers", "Menu Bar", "General"],
                                              trackingMode: .selectOne, target: nil, action: nil)
    private let scroll = NSScrollView()
    private let host = FlippedView()
    private let page = UI.stack([], spacing: 12)
    private let message = UI.label("", size: 11, color: .secondaryLabelColor)
    private let save = NSButton(title: "Apply Changes", target: nil, action: nil)
    private let revert = NSButton(title: "Revert", target: nil, action: nil)
    private let preview = UI.stack()
    private var statuses: [String: NSTextField] = [:]
    private var loginButtons: [String: NSButton] = [:]
    private var displayRows: [NSView] = []
    private let width: CGFloat = 546
    private var inner: CGFloat { width - 32 }

    init(monitor: UsageMonitor) {
        self.monitor = monitor
        draft = monitor.settings
        let height = min(580, (NSScreen.main?.visibleFrame.height ?? 800) - 60)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 598, height: height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Codex Limits Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        updateStatus()
    }

    private func build() {
        guard let container = window?.contentView else { return }
        sections.selectedSegment = 0
        sections.controlSize = .large
        sections.target = self
        sections.action = #selector(selectSection)
        sections.setAccessibilityLabel("Settings section")
        for (index, symbol) in ["square.stack.3d.up", "menubar.rectangle", "gearshape"].enumerated() {
            sections.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), forSegment: index)
            sections.setWidth(145, forSegment: index)
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = host
        page.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(page)
        message.maximumNumberOfLines = 2
        message.lineBreakMode = .byTruncatingTail
        message.preferredMaxLayoutWidth = 300
        save.target = self
        save.action = #selector(applyProviders)
        save.keyEquivalent = "\r"
        revert.target = self
        revert.action = #selector(discard)
        let footer = UI.stack([message, UI.spacer(), revert, save], vertical: false)
        let divider = UI.divider()
        for view in [sections, scroll, divider, footer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            sections.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            sections.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            scroll.topAnchor.constraint(equalTo: sections.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: divider.topAnchor),
            page.topAnchor.constraint(equalTo: host.topAnchor, constant: 14),
            page.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            page.widthAnchor.constraint(equalToConstant: width),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -54),
            footer.centerYAnchor.constraint(equalTo: container.bottomAnchor, constant: -27),
            footer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 26),
            footer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -26)
        ])
        container.layoutSubtreeIfNeeded()
        render()
    }

    @objc private func selectSection() {
        window?.makeFirstResponder(nil)
        render(resetScroll: true)
    }

    private func render(resetScroll: Bool = false) {
        window?.makeFirstResponder(nil)
        statuses.removeAll()
        loginButtons.removeAll()
        displayRows.removeAll()
        for view in page.arrangedSubviews { view.removeFromSuperview() }
        message.textColor = .secondaryLabelColor
        message.stringValue = ""
        switch sections.selectedSegment {
        case 0: providers()
        case 1: menuBar()
        default: general()
        }
        updateStatus()
        host.setFrameSize(NSSize(width: scroll.contentSize.width, height: ceil(page.fittingSize.height) + 32))
        host.layoutSubtreeIfNeeded()
        if resetScroll { scroll.contentView.scroll(to: .zero) }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func group(_ title: String? = nil) -> NSStackView {
        let box = NSBox()
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        box.fillColor = .controlBackgroundColor
        box.borderColor = .separatorColor
        box.borderWidth = 0.5
        box.cornerRadius = 12
        box.widthAnchor.constraint(equalToConstant: width).isActive = true
        page.addArrangedSubview(box)
        let stack = UI.stack([], spacing: 11)
        if let title { stack.addArrangedSubview(UI.label(title, size: 13, weight: .semibold)) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -14)
        ])
        return stack
    }

    private func line(_ views: NSView...) -> NSStackView {
        let row = UI.stack(views, vertical: false, spacing: 10)
        row.widthAnchor.constraint(equalToConstant: inner).isActive = true
        return row
    }

    private func button(_ title: String, _ action: Selector, tag: Int = 0) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.tag = tag
        button.bezelStyle = .rounded
        return button
    }

    private func toggle(_ id: String, _ title: String, _ on: Bool) -> NSSwitch {
        let control = NSSwitch()
        control.identifier = NSUserInterfaceItemIdentifier(id)
        control.setAccessibilityLabel(title)
        control.state = on ? .on : .off
        control.target = self
        control.action = #selector(switched(_:))
        control.controlSize = .small
        return control
    }

    private func field(_ id: String, _ value: String, _ label: String, width: CGFloat? = nil) -> NSTextField {
        let field = NSTextField(string: value)
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.setAccessibilityLabel(label)
        field.delegate = self
        field.font = .systemFont(ofSize: 12)
        field.lineBreakMode = .byTruncatingMiddle
        field.usesSingleLineMode = true
        if let width { field.widthAnchor.constraint(equalToConstant: width).isActive = true }
        else { field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        return field
    }

    private func disclosure(_ id: String, in group: NSStackView) -> Bool {
        let open = expanded.contains(id)
        let control = button("Advanced", #selector(disclose(_:)))
        control.identifier = NSUserInterfaceItemIdentifier(id)
        control.isBordered = false
        control.font = .systemFont(ofSize: 12, weight: .medium)
        control.contentTintColor = .secondaryLabelColor
        control.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        control.imagePosition = .imageLeading
        control.setAccessibilityLabel(open ? "Hide advanced settings" : "Show advanced settings")
        group.addArrangedSubview(control)
        return open
    }

    @objc private func disclose(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if !expanded.insert(id).inserted { expanded.remove(id) }
        render()
    }

    private func status(_ id: String) -> NSTextField {
        let label = UI.label("", size: 11, color: .secondaryLabelColor)
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        statuses[id] = label
        return label
    }

    private func provider(_ id: String, _ name: String, _ icon: String, _ color: NSColor, _ enabled: Bool) -> NSStackView {
        let card = group()
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        image.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        image.contentTintColor = color
        image.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let title = UI.label(name, size: 14, weight: .semibold)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        card.addArrangedSubview(line(image, title, UI.spacer(), status(id), toggle(id, "Monitor " + name, enabled)))
        return card
    }

    private func pathRow(_ title: String, _ id: String, _ value: String, index: Int = 0) -> NSView {
        let caption = UI.label(title)
        caption.widthAnchor.constraint(equalToConstant: 100).isActive = true
        let path = field(id, value, title)
        path.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        path.toolTip = value
        path.tag = index
        let choose = button("Choose…", #selector(choosePath(_:)), tag: index)
        choose.identifier = NSUserInterfaceItemIdentifier(id)
        return line(caption, path, choose)
    }

    private func providers() {
        let codex = provider("codex", "Codex", "terminal", .systemBlue, draft.codexEnabled)
        if draft.codexEnabled {
            for (index, account) in draft.accounts.enumerated() {
                let name = field("name", account.name, "Account name", width: 130)
                name.tag = index
                let login = button("Sign in…", #selector(signIn(_:)), tag: index)
                loginButtons[account.slot] = login
                let remove = button("", #selector(removeAccount(_:)), tag: index)
                remove.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove account")
                remove.isBordered = false
                remove.contentTintColor = .secondaryLabelColor
                remove.toolTip = "Remove " + account.name
                codex.addArrangedSubview(line(name, status(account.slot), UI.spacer(), login, remove))
            }
            codex.addArrangedSubview(button("Add Account", #selector(addAccount)))
            if disclosure("codex", in: codex) {
                codex.addArrangedSubview(pathRow("Codex CLI", "binary", draft.codexPath))
                let note = UI.label("Each account has its own folder. Only choose a folder reserved for Codex Limits.", size: 11, color: .secondaryLabelColor)
                note.preferredMaxLayoutWidth = inner
                codex.addArrangedSubview(note)
                for (index, account) in draft.accounts.enumerated() {
                    codex.addArrangedSubview(pathRow(account.name, "home", account.home, index: index))
                }
            }
        }
        let claude = provider("claude", "Claude Code", "sun.max", .systemOrange, draft.claudeCode.enabled)
        if draft.claudeCode.enabled, disclosure("claude", in: claude) {
            claude.addArrangedSubview(line(UI.label("Use login keychain"), UI.spacer(), toggle("keychain", "Use login keychain", draft.claudeCode.useKeychain)))
            if draft.claudeCode.useKeychain {
                claude.addArrangedSubview(line(UI.label("Service name"), field("service", draft.claudeCode.keychainService, "Service name")))
            }
            claude.addArrangedSubview(pathRow("Credentials", "credentials", draft.claudeCode.credentialsFile))
        }
        let command = provider("command", "Command Code", "chevron.left.forwardslash.chevron.right", .systemPurple, draft.commandCode.enabled)
        if draft.commandCode.enabled, disclosure("command", in: command) {
            command.addArrangedSubview(pathRow("auth.json", "auth", draft.commandCode.authFile))
        }
        let agy = provider("agy", "Antigravity", "sparkles", .systemTeal, draft.antigravityEnabled)
        if draft.antigravityEnabled {
            agy.addArrangedSubview(UI.label("Uses your agy login and the refresh interval in General.", size: 11, color: .secondaryLabelColor))
        }
    }

    // MARK: - Menu bar

    private func menuBar() {
        refreshPreview()
        page.addArrangedSubview(preview)
        let ids = monitor.settings.displayIDs
        let card = group("Display")
        if ids.isEmpty {
            card.addArrangedSubview(UI.label("Enable a provider in Providers to show usage here.", color: .secondaryLabelColor))
        }
        for (index, id) in ids.enumerated() {
            let name = monitor.settings.accounts.first { $0.slot == id }?.name
                ?? ["command": "Command Code", "claude": "Claude Code", "agy": "Antigravity"][id] ?? id
            let item = draft.menuBar[item: id]
            let grip = ReorderHandle(frame: .zero)
            grip.onDrag = { [weak self] point, finished in self?.drag(from: index, point: point, finished: finished) }
            let menu = NSMenu()
            for (title, offset) in [("Move Up", -1), ("Move Down", 1)] where ids.indices.contains(index + offset) {
                let move = menu.addItem(withTitle: title, action: #selector(moveItem(_:)), keyEquivalent: "")
                move.target = self
                move.tag = index
                move.representedObject = offset
            }
            grip.menu = menu
            grip.isHidden = ids.count < 2
            let visible = NSButton(checkboxWithTitle: name, target: self, action: #selector(changeVisibility(_:)))
            visible.identifier = NSUserInterfaceItemIdentifier(id)
            visible.toolTip = id == "agy" ? "Show Gemini usage" : "Show \(name) in the menu bar"
            visible.cell?.lineBreakMode = .byTruncatingTail
            visible.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let label = field("label-" + id, item.label, "\(name) menu bar label", width: 94)
            label.placeholderString = ["command": "cmd", "claude": "Claude", "agy": "AGY"][id] ?? id
            label.isEnabled = item.visible && draft.menuBar.showLabels
            visible.state = item.visible ? .on : .off
            let metric = NSSegmentedControl(labels: ["5h", "Weekly", "Both"], trackingMode: .selectOne,
                                            target: self, action: #selector(changeMetric(_:)))
            metric.selectedSegment = UsageMetric.allCases.firstIndex(of: item.metric) ?? 0
            metric.identifier = NSUserInterfaceItemIdentifier(id)
            metric.setAccessibilityLabel("\(name) usage window")
            metric.isEnabled = item.visible
            for segment in 0..<3 { metric.setWidth(58, forSegment: segment) }
            let row = line(grip, visible, UI.spacer(), label, metric)
            displayRows.append(row)
            card.addArrangedSubview(row)
        }
        if ids.count > 1 {
            card.addArrangedSubview(UI.label("Drag rows to change their order. Labels can be up to 12 characters.", size: 11, color: .secondaryLabelColor))
        }
        let appearance = group("Appearance")
        let preferences = draft.menuBar
        for (id, title, on) in [("icon", "Show icon", preferences.showIcon),
                                ("labels", "Show labels", preferences.showLabels),
                                ("errors", "Mark stale or failed updates with !", preferences.showErrorMarker)] {
            appearance.addArrangedSubview(line(UI.label(title, size: 13), UI.spacer(), toggle(id, title, on)))
        }
        if !monitor.settings.monitoredAccounts.isEmpty, disclosure("display", in: appearance) {
            let count = NSPopUpButton(frame: .zero, pullsDown: false)
            count.addItems(withTitles: MenuBarPreferences.accountRange.map(String.init))
            count.selectItem(at: preferences.maxCodexAccounts - 1)
            count.target = self
            count.action = #selector(changeLimit(_:))
            appearance.addArrangedSubview(line(UI.label("Maximum Codex accounts"), UI.spacer(), count))
            appearance.addArrangedSubview(line(UI.label("Show extra accounts as +N"), UI.spacer(),
                                               toggle("overflow", "Show extra accounts", preferences.showOverflow)))
        }
    }

    private func refreshPreview() {
        guard sections.selectedSegment == 1 else { return }
        let title = monitor.menuBarTitle(preview: draft.menuBar).title
        if (preview.arrangedSubviews.first as? MenuBarPreviewView)?.title == title { return }
        preview.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let strip = MenuBarPreviewView(title: title, width: width)
        strip.toolTip = title
        preview.addArrangedSubview(strip)
    }

    @objc private func changeVisibility(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        draft.menuBar[item: id].visible = sender.state == .on
        persistDisplay()
        render()
    }

    @objc private func changeMetric(_ sender: NSSegmentedControl) {
        guard let id = sender.identifier?.rawValue, UsageMetric.allCases.indices.contains(sender.selectedSegment) else { return }
        draft.menuBar[item: id].metric = UsageMetric.allCases[sender.selectedSegment]
        persistDisplay()
    }

    @objc private func changeLimit(_ sender: NSPopUpButton) {
        draft.menuBar.maxCodexAccounts = sender.indexOfSelectedItem + 1
        persistDisplay()
    }

    private func drag(from: Int, point: NSPoint, finished: Bool) {
        guard displayRows.indices.contains(from) else { return }
        let y = host.convert(point, from: nil).y
        let centers = displayRows.map { $0.convert($0.bounds, to: host).midY }
        guard let to = centers.indices.min(by: { abs(centers[$0] - y) < abs(centers[$1] - y) }) else { return }
        for (index, row) in displayRows.enumerated() {
            row.wantsLayer = true
            row.layer?.cornerRadius = 5
            row.layer?.backgroundColor = !finished && index == to ? NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor : nil
        }
        if finished { move(from: from, to: to) }
    }

    @objc private func moveItem(_ sender: NSMenuItem) {
        guard let delta = sender.representedObject as? Int else { return }
        move(from: sender.tag, to: sender.tag + delta)
    }

    private func move(from: Int, to: Int) {
        draft.menuBar.move(from: from, to: to, active: monitor.settings.displayIDs)
        persistDisplay()
        render()
    }

    private func general() {
        let app = group("General")
        let interval = NSPopUpButton(frame: .zero, pullsDown: false)
        interval.addItems(withTitles: (1...60).map { $0 == 1 ? "1 minute" : "\($0) minutes" })
        interval.selectItem(at: draft.refreshMinutes - 1)
        interval.target = self
        interval.action = #selector(changeInterval(_:))
        interval.setAccessibilityLabel("Refresh interval")
        app.addArrangedSubview(line(UI.label("Refresh interval", size: 13), UI.spacer(), interval))
        app.addArrangedSubview(line(UI.label("Launch at login", size: 13), UI.spacer(),
                                    toggle("launch", "Launch at login", SMAppService.mainApp.status == .enabled)))
        let about = group()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        about.addArrangedSubview(line(UI.label("Codex Limits", size: 13, weight: .medium),
                                     UI.label(version, color: .secondaryLabelColor), UI.spacer(),
                                     button("Quit Codex Limits", #selector(quit))))
    }

    @objc private func changeInterval(_ sender: NSPopUpButton) {
        draft.refreshMinutes = sender.indexOfSelectedItem + 1
        persistDisplay()
    }

    @objc private func switched(_ sender: NSSwitch) {
        let on = sender.state == .on
        switch sender.identifier?.rawValue {
        case "codex":
            draft.codexEnabled = on
            if on && draft.accounts.isEmpty { draft.addAccount(root: monitor.store.root) }
            if on && draft.codexPath.isEmpty { draft.codexPath = CodexExecutable.discover() }
        case "command": draft.commandCode.enabled = on
        case "claude": draft.claudeCode.enabled = on
        case "agy": draft.antigravityEnabled = on
        case "keychain": draft.claudeCode.useKeychain = on
        case "launch":
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch {
                sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
                report(error)
            }
            return
        case "icon": draft.menuBar.showIcon = on
        case "labels": draft.menuBar.showLabels = on
        case "errors": draft.menuBar.showErrorMarker = on
        case "overflow": draft.menuBar.showOverflow = on
        default: return
        }
        if sections.selectedSegment == 0 { dirty = true } else { persistDisplay() }
        render()
    }

    // MARK: - Saving and connection state

    private func persistDisplay() {
        do {
            try monitor.savePreferences(menuBar: draft.menuBar, minutes: draft.refreshMinutes)
            draft.menuBar = monitor.settings.menuBar
        } catch {
            draft.menuBar = monitor.settings.menuBar
            draft.refreshMinutes = monitor.settings.refreshMinutes
            report(error)
        }
    }

    private func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t save settings"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    @objc private func applyProviders() {
        window?.makeFirstResponder(nil)
        var settings = draft
        for old in monitor.settings.accounts where removedSlots.contains(old.slot) {
            settings.menuBar.removeSlot(old.slot)
        }
        if settings.codexEnabled && !settings.accounts.isEmpty {
            guard let path = CodexExecutable.nativePath(settings.codexPath) else {
                expanded.insert("codex")
                render()
                report(ClientFailure.configuration("Choose the Codex CLI under Codex → Advanced."))
                return
            }
            if settings.codexPath != monitor.settings.codexPath { settings.codexPath = path }
        }
        do {
            try monitor.apply(settings)
            dirty = false
            removedSlots.removeAll()
            draft = monitor.settings
            render()
        } catch { report(error) }
    }

    @objc private func discard() {
        window?.makeFirstResponder(nil)
        draft = monitor.settings
        dirty = false
        removedSlots.removeAll()
        render()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.makeFirstResponder(nil)
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Apply provider changes?"
        alert.informativeText = "Menu bar and general preferences have already been saved."
        alert.addButton(withTitle: "Apply Changes")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        switch alert.runModal() {
        case .alertFirstButtonReturn: applyProviders(); return !dirty
        case .alertThirdButtonReturn: discard(); return true
        default: return false
        }
    }

    func updateStatus() {
        let providers = sections.selectedSegment == 0
        save.isHidden = !providers && !dirty
        revert.isHidden = !dirty
        save.isEnabled = dirty && !monitor.isBusy
        message.stringValue = dirty ? "Apply provider changes to start monitoring." :
            providers ? "Turning off a provider keeps its accounts." : "Changes are saved automatically."
        refreshPreview()
        guard providers else { return }
        func show(_ id: String, _ text: String, error: String? = nil) {
            guard let label = statuses[id] else { return }
            label.stringValue = error ?? text
            label.toolTip = error ?? text
            label.textColor = error == nil ? .secondaryLabelColor : .systemOrange
        }
        let saved = monitor.settings
        if draft.codexEnabled {
            if draft.codexPath.isEmpty {
                show("codex", "", error: "Choose the Codex CLI in Advanced")
            } else {
                show("codex", saved.codexEnabled ? "\(monitor.connectedCount) connected" : "Pending")
            }
            for account in draft.accounts {
                let slot = account.slot
                let state = monitor.states[slot]
                let ready = saved.monitoredAccounts.contains { $0.slot == slot && $0.home == account.home }
                    && saved.codexPath == draft.codexPath
                loginButtons[slot]?.isEnabled = ready && !monitor.isBusy
                loginButtons[slot]?.title = state?.loginInProgress == true ? "Signing in…" : "Sign in…"
                if ready {
                    show(slot, state?.snapshot?.email ?? (monitor.isRefreshing ? "Checking…" : "Sign in to connect"), error: state?.error)
                } else { show(slot, "Apply changes first") }
            }
        }
        if draft.claudeCode.enabled {
            if draft.claudeCode != saved.claudeCode { show("claude", "Pending") }
            else { show("claude", monitor.claudeCodeConnected ? "Connected" : monitor.claudeCode.notConnected ? "Sign in with claude" : "Checking…", error: monitor.claudeCode.error) }
        }
        if draft.commandCode.enabled {
            if draft.commandCode != saved.commandCode { show("command", "Pending") }
            else { show("command", monitor.commandCode.snapshot?.userName ?? (monitor.commandCode.notConnected ? "Run cmd login" : "Checking…"), error: monitor.commandCode.error) }
        }
        if draft.antigravityEnabled {
            if !saved.antigravityEnabled { show("agy", "Pending") }
            else { show("agy", monitor.antigravity == nil ? "Checking…" : "Connected", error: monitor.antigravityError) }
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let id = field.identifier?.rawValue else { return }
        if id.hasPrefix("label-") {
            let value = String(field.stringValue.prefix(12))
            if value != field.stringValue { field.stringValue = value }
            draft.menuBar[item: String(id.dropFirst(6))].label = value
            refreshPreview()
        } else {
            editProvider(id, index: field.tag, value: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let id = field.identifier?.rawValue, id.hasPrefix("label-") else { return }
        persistDisplay()
        field.stringValue = draft.menuBar[item: String(id.dropFirst(6))].label
    }

    private func editProvider(_ id: String, index: Int, value: String) {
        switch id {
        case "name": draft.accounts[index].name = value
        case "home": draft.accounts[index].home = value
        case "binary": draft.codexPath = value
        case "auth": draft.commandCode.authFile = value
        case "service": draft.claudeCode.keychainService = value
        case "credentials": draft.claudeCode.credentialsFile = value
        default: return
        }
        dirty = true
        updateStatus()
    }

    @objc private func addAccount() {
        draft.addAccount(root: monitor.store.root)
        dirty = true
        render()
        if let slot = draft.accounts.last?.slot, let button = loginButtons[slot] { button.scrollToVisible(button.bounds) }
    }

    @objc private func removeAccount(_ sender: NSButton) {
        guard draft.accounts.indices.contains(sender.tag) else { return }
        let account = draft.accounts[sender.tag]
        let alert = NSAlert()
        alert.messageText = "Remove \(account.name)?"
        alert.informativeText = "After you apply changes, monitoring stops. The account folder and credentials stay on this Mac."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        removedSlots.insert(account.slot)
        draft.accounts.remove(at: sender.tag)
        dirty = true
        render()
    }

    @objc private func signIn(_ sender: NSButton) {
        guard draft.accounts.indices.contains(sender.tag) else { return }
        let account = draft.accounts[sender.tag]
        guard monitor.settings.monitoredAccounts.contains(where: { $0.slot == account.slot && $0.home == account.home }),
              draft.codexPath == monitor.settings.codexPath else { return }
        let alert = NSAlert()
        alert.messageText = "Sign in to \(account.name)?"
        alert.informativeText = "Codex will open your browser. Signing in can replace this account’s saved login. Use a different ChatGPT account for each entry."
        alert.addButton(withTitle: "Sign In")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { monitor.login(slot: account.slot) }
    }

    @objc private func choosePath(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = id == "home"
        panel.canChooseFiles = id != "home"
        panel.canCreateDirectories = id == "home"
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if id == "home" {
            let alert = NSAlert()
            alert.messageText = "Reserve this folder for Codex Limits?"
            alert.informativeText = "Stop using this folder in other Codex clients before continuing."
            alert.addButton(withTitle: "Use Folder")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        editProvider(id, index: sender.tag, value: url.path)
        render()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

@MainActor
private final class ReorderHandle: NSImageView {
    var onDrag: ((NSPoint, Bool) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Reorder")
        contentTintColor = .secondaryLabelColor
        toolTip = "Drag to reorder or right-click for more options"
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { NSCursor.closedHand.push() }
    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        onDrag?(event.locationInWindow, false)
    }
    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        onDrag?(event.locationInWindow, true)
    }
}
