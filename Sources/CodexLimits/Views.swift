import AppKit
import LimitsCore

@MainActor
enum UI {
    static func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    static func stack(_ views: [NSView] = [], vertical: Bool = true, spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .leading : .centerY
        stack.spacing = spacing
        return stack
    }
    static func spacer() -> NSView {
        let view = NSView(); view.setContentHuggingPriority(.defaultLow, for: .horizontal); return view
    }
    static func divider() -> NSView {
        let box = NSBox(); box.boxType = .separator
        box.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return box
    }
    static func providerHeader(_ name: String, badge: String?, status: String, stale: Bool, plan: String? = nil) -> NSStackView {
        var views: [NSView] = []
        if let badge, badge.caseInsensitiveCompare(name) != .orderedSame {
            views.append(label(badge, size: 13, weight: .bold, color: .controlAccentColor))
        }
        views.append(label(name, size: 13, weight: .semibold))
        views.append(spacer())
        if let plan, !plan.isEmpty { views.append(label(plan, size: 10, color: .secondaryLabelColor)) }
        let state = label(status, size: 10, color: stale ? .systemOrange : .secondaryLabelColor)
        state.setContentCompressionResistancePriority(.required, for: .horizontal)
        views.append(state)
        let header = stack(views, vertical: false)
        header.widthAnchor.constraint(equalToConstant: 312).isActive = true
        return header
    }

    enum Window {
        case fiveHour, weekly, other(String)

        var title: String {
            switch self {
            case .fiveHour: return "5-hour"
            case .weekly: return "Weekly"
            case .other(let title): return title
            }
        }
    }

    static func quota(_ window: Window, remaining: Int?, reset: Date? = nil) -> NSStackView {
        let titleWidth: CGFloat = 82
        let title = label(window.title, size: 11)
        title.widthAnchor.constraint(equalToConstant: titleWidth).isActive = true
        let number = label(MenuBarEntry.percentText(remaining))
        number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        number.alignment = .right
        number.widthAnchor.constraint(equalToConstant: 46).isActive = true
        let row = stack([title, AllowanceBar(remaining: remaining), number], vertical: false)
        let result = stack([row], spacing: 3)
        result.widthAnchor.constraint(equalToConstant: 312).isActive = true
        if let reset {
            let text: String
            if reset <= Date() { text = "Awaiting updated quota" }
            else if case .fiveHour = window { text = "Resets in \(DisplayTime.relative(until: reset))" }
            else { text = "Resets \(DisplayTime.absolute(reset))" }
            let note = label(text, size: 10, color: .secondaryLabelColor)
            note.toolTip = "\(DisplayTime.absolute(reset)) (\(TimeZone.current.abbreviation() ?? "local time"))"
            let indent = spacer()
            indent.widthAnchor.constraint(equalToConstant: titleWidth).isActive = true
            result.addArrangedSubview(stack([indent, note], vertical: false))
        }
        return result
    }

    static func button(_ title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.bezelStyle = .inline
        button.font = .systemFont(ofSize: 12)
        return button
    }
}

// Renders the exact menu bar title the status item currently shows, on a menu
// bar–colored strip, so the effect of each display option is visible before saving.
// Scroll documents anchor their content at the top only when flipped.
@MainActor
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class MenuBarPreviewView: NSView {
    let title: String
    init(title: String, width: CGFloat = 312) {
        self.title = title
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("menu-bar-preview")
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        widthAnchor.constraint(equalToConstant: width).isActive = true
        setAccessibilityElement(true)
        setAccessibilityLabel("Menu bar preview: \(title)")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let strip = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.controlBackgroundColor.setFill()
        strip.fill()
        NSColor.separatorColor.setStroke()
        strip.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.labelColor
        ]
        let text = title as NSString
        let size = text.size(withAttributes: attributes)
        let clip = NSRect(x: max(10, floor((bounds.width - size.width) / 2)), y: (bounds.height - size.height) / 2, width: max(0, bounds.width - 20), height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: clip).addClip()
        text.draw(at: NSPoint(x: clip.minX, y: clip.minY), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class AllowanceBar: NSView {
    let remaining: Int?
    init(remaining: Int?) {
        self.remaining = remaining
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: 6).isActive = true
        widthAnchor.constraint(equalToConstant: 168).isActive = true
        setAccessibilityElement(true)
        setAccessibilityLabel(remaining.map { "\($0) percent remaining" } ?? "Allowance unavailable")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        guard let remaining, remaining > 0 else { return }
        (remaining < 10 ? NSColor.systemRed : remaining < 25 ? .systemOrange : .controlAccentColor).setFill()
        let fill = NSRect(x: 0, y: 0, width: bounds.width * CGFloat(remaining) / 100, height: bounds.height)
        NSBezierPath(roundedRect: fill, xRadius: 3, yRadius: 3).fill()
    }
}

@MainActor
final class ResetButton: NSButton {
    let slot: String
    let creditId: String
    init(slot: String, creditId: String, title: String, target: AnyObject, action: Selector) {
        self.slot = slot; self.creditId = creditId
        super.init(frame: .zero)
        self.title = title; self.target = target; self.action = action
        bezelStyle = .inline; font = .systemFont(ofSize: 11)
        setAccessibilityLabel("Apply banked reset, \(title). Confirmation required.")
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
final class AccountView: NSStackView {
    init(configuration: AccountConfiguration, state: UsageMonitor.State, expanded: Bool, canRedeem: Bool, label: String? = nil, toggleTarget: AnyObject, toggleAction: Selector, redeemAction: Selector) {
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 8
        widthAnchor.constraint(equalToConstant: 312).isActive = true
        let stale = state.error != nil
        let status = state.resetInProgress ? "Reset pending…" : state.loginInProgress ? "Signing in…" : stale ? "Needs attention" : state.snapshot != nil ? "Connected" : "Not connected"
        addArrangedSubview(UI.providerHeader(configuration.name, badge: label ?? configuration.slot, status: status, stale: stale))
        let usage = state.snapshot?.usage
        if let snapshot = state.snapshot {
            addArrangedSubview(UI.label(snapshot.email, size: 10, color: .secondaryLabelColor))
        }
        let limits = usage?.codex
        addArrangedSubview(UI.quota(.fiveHour, remaining: limits?.fiveHour?.remaining, reset: limits?.fiveHour?.resetDate))
        addArrangedSubview(UI.quota(.weekly, remaining: limits?.weekly?.remaining, reset: limits?.weekly?.resetDate))
        if let error = state.error {
            let label = UI.label(error + (state.snapshot == nil ? "" : " Last successful data shown."), size: 10, color: .systemOrange)
            label.preferredMaxLayoutWidth = 312
            addArrangedSubview(label)
        }
        if let message = state.resetMessage {
            let label = UI.label(message, size: 10, color: .secondaryLabelColor)
            label.preferredMaxLayoutWidth = 312
            addArrangedSubview(label)
        }
        let resets = usage?.rateLimitResetCredits
        if let resets, resets.availableCount == 0 {
            addArrangedSubview(UI.label("Available resets · 0", size: 11, color: .secondaryLabelColor))
        } else if let resets {
            let toggle = UI.button("\(expanded ? "▾" : "▸") Available resets · \(resets.availableCount)", target: toggleTarget, action: toggleAction)
            toggle.identifier = NSUserInterfaceItemIdentifier(configuration.slot)
            toggle.setAccessibilityLabel("Available banked resets, \(resets.availableCount), \(expanded ? "expanded" : "collapsed")")
            toggle.isBordered = false
            toggle.alignment = .left
            toggle.contentTintColor = .secondaryLabelColor
            addArrangedSubview(UI.stack([toggle, UI.spacer()], vertical: false))
            if expanded {
                if let rows = resets.sortedAvailable {
                    for reset in rows {
                        let color: NSColor
                        switch reset.warning(now: Date()) {
                        case .urgent, .expired: color = .systemRed
                        case .soon: color = .systemOrange
                        case .normal: color = .secondaryLabelColor
                        }
                        let expiration = reset.expiration.map { DisplayTime.absolute($0) } ?? "No expiration"
                        let lifetime = reset.expiration.map { DisplayTime.relative(until: $0) + ($0 > Date() ? " left" : "") } ?? ""
                        let apply = ResetButton(slot: configuration.slot, creditId: reset.id, title: "↺ " + expiration, target: toggleTarget, action: redeemAction)
                        apply.attributedTitle = NSAttributedString(string: apply.title, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: color])
                        apply.isEnabled = canRedeem && !stale && !reset.id.isEmpty && state.snapshot?.usage.accountId?.isEmpty == false && reset.warning(now: Date()) != .expired
                        apply.toolTip = apply.isEnabled ? "Apply this specific banked reset after confirmation. Weekly reset date may change." : "Refresh and verify account identity before applying a non-expired reset, or use Open Usage."
                        let row = UI.stack([apply, UI.spacer(), UI.label(lifetime, size: 10, color: color)], vertical: false, spacing: 6)
                        row.widthAnchor.constraint(equalToConstant: 312).isActive = true
                        row.toolTip = reset.title ?? "Banked Codex reset (not a quota-window reset)"
                        addArrangedSubview(row)
                    }
                    if rows.count < resets.availableCount {
                        addArrangedSubview(UI.label("\(resets.availableCount - rows.count) reset expiration details unavailable", size: 10, color: .secondaryLabelColor))
                    }
                } else {
                    addArrangedSubview(UI.label("Individual expiration details unavailable", size: 10, color: .secondaryLabelColor))
                }
            }
        } else {
            addArrangedSubview(UI.label("Available resets · unavailable", size: 11, color: .secondaryLabelColor))
        }
        for child in arrangedSubviews { child.widthAnchor.constraint(equalTo: widthAnchor).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
final class CommandCodeView: NSStackView {
    init(configuration: CommandCodeConfiguration, state: UsageMonitor.CommandCodeState, label: String = "Command Code") {
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 8
        widthAnchor.constraint(equalToConstant: 312).isActive = true
        identifier = NSUserInterfaceItemIdentifier("command-code")
        let stale = state.error != nil
        let notConnected = state.notConnected || (state.snapshot == nil && state.error == nil && !configuration.hasCredential)
        let status: String
        if stale { status = "Needs attention" }
        else if state.snapshot != nil { status = "Connected" }
        else if notConnected { status = "Not connected" }
        else { status = "Checking…" }
        let snapshot = state.snapshot
        addArrangedSubview(UI.providerHeader("Command Code", badge: label, status: status, stale: stale, plan: snapshot?.planName))
        if let snapshot {
            let identity = [snapshot.userName, snapshot.orgLogin.map { "@\($0)" }].compactMap { $0 }.joined(separator: " · ")
            addArrangedSubview(UI.label(identity, size: 10, color: .secondaryLabelColor))
            if let limits = snapshot.windowLimits, limits.limited {
                if let window = limits.fiveHour {
                    addArrangedSubview(UI.quota(.fiveHour, remaining: window.remaining, reset: window.resetAt))
                }
                if let window = limits.weekly {
                    addArrangedSubview(UI.quota(.weekly, remaining: window.remaining, reset: window.resetAt))
                }
                addMonthly(snapshot)
            } else {
                addMonthly(snapshot)
                if snapshot.windowLimits != nil {
                    addDetail("No 5-hour or weekly caps on this account")
                } else {
                    addDetail("Window caps unavailable")
                }
            }
            if let credits = snapshot.credits, credits.extraRemaining > 0 {
                addDetail("Extra credits · " + Self.money(credits.extraRemaining) + " (not capped)")
            }
            var periodParts: [String] = []
            if let cost = snapshot.totalCost, cost > 0 { periodParts.append(Self.money(cost) + " spent") }
            if let count = snapshot.totalCount, count > 0 { periodParts.append("\(count) requests") }
            if !periodParts.isEmpty { addDetail(periodParts.joined(separator: " · ")) }
            for warning in snapshot.warnings {
                addDetail(warning)
            }
        } else {
            let explanation = notConnected
                ? "Not signed in. Run `cmd login` in Terminal, then refresh."
                : state.error ?? "Usage is being checked."
            let label = UI.label(explanation, size: 10, color: notConnected ? .secondaryLabelColor : .systemOrange)
            label.preferredMaxLayoutWidth = 312
            addArrangedSubview(label)
            addDetail("Uses Command Code’s own auth.json read-only; the key is never saved or logged.")
        }
        if let error = state.error, snapshot != nil {
            let label = UI.label(error + " Last successful data shown.", size: 10, color: .systemOrange)
            label.preferredMaxLayoutWidth = 312
            addArrangedSubview(label)
        }
        setAccessibilityLabel("Command Code, \(status)")
        for child in arrangedSubviews { child.widthAnchor.constraint(equalTo: widthAnchor).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func addMonthly(_ snapshot: CommandCodeSnapshot) {
        addArrangedSubview(UI.quota(.other("Monthly"), remaining: snapshot.monthlyRemainingPercent))
        if let end = snapshot.currentPeriodEnd {
            let days = snapshot.daysUntilRenewal()
            let renewal = days == 0 ? "Renews today" : "Renews in \(days ?? 0)d"
            addDetail("\(renewal) · \(DisplayTime.absolute(end))")
        } else {
            addDetail("Renewal date unavailable")
        }
    }

    private func addDetail(_ text: String) {
        let label = UI.label(text, size: 10, color: .secondaryLabelColor)
        label.preferredMaxLayoutWidth = 312
        addArrangedSubview(label)
    }

    private static func money(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }
}

@MainActor
final class ClaudeCodeView: NSStackView {
    init(configuration: ClaudeCodeConfiguration, state: UsageMonitor.ClaudeCodeState, label: String = "Claude Code") {
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 8
        widthAnchor.constraint(equalToConstant: 312).isActive = true
        identifier = NSUserInterfaceItemIdentifier("claude-code")
        let stale = state.error != nil
        let notConnected = state.notConnected || (state.snapshot == nil && state.error == nil && !configuration.hasCredential)
        let status: String
        if stale { status = "Needs attention" }
        else if state.snapshot != nil { status = "Connected" }
        else if notConnected { status = "Not connected" }
        else { status = "Checking…" }
        let snapshot = state.snapshot
        addArrangedSubview(UI.providerHeader("Claude Code", badge: label, status: status, stale: stale, plan: snapshot?.planName))
        if let snapshot {
            let windows: [(UI.Window, ClaudeWindow?)] = [
                (.fiveHour, snapshot.fiveHour), (.weekly, snapshot.weekly),
                (.other("Weekly Opus"), snapshot.weeklyOpus), (.other("Weekly Sonnet"), snapshot.weeklySonnet)
            ]
            if windows.allSatisfy({ $0.1 == nil }) {
                addDetail("No 5-hour or weekly windows reported for this plan")
            }
            for (kind, window) in windows {
                guard let window else { continue }
                addArrangedSubview(UI.quota(kind, remaining: window.remaining, reset: window.resetsAt))
            }
            if let extra = snapshot.extraUsage, extra.configured {
                let used = extra.usedCredits.map { Self.money($0) }
                let limit = extra.monthlyLimit.map { Self.money($0) }
                switch (used, limit) {
                case let (used?, limit?): addDetail("Extra usage · \(used) of \(limit) this month")
                case let (used?, nil): addDetail("Extra usage · \(used) this month")
                case let (nil, limit?): addDetail("Extra usage · \(limit) monthly limit")
                default: addDetail("Extra usage enabled")
                }
            }
        } else {
            let explanation = notConnected
                ? "Not signed in. Run `claude` and sign in with a Claude subscription, then refresh."
                : state.error ?? "Usage is being checked."
            let label = UI.label(explanation, size: 10, color: notConnected ? .secondaryLabelColor : .systemOrange)
            label.preferredMaxLayoutWidth = 312
            addArrangedSubview(label)
            addDetail("Reads Claude Code’s saved sign-in read-only; it never refreshes or rewrites the token.")
        }
        if let error = state.error, snapshot != nil {
            let label = UI.label(error + " Last successful data shown.", size: 10, color: .systemOrange)
            label.preferredMaxLayoutWidth = 312
            addArrangedSubview(label)
        }
        setAccessibilityLabel("Claude Code, \(status)")
        for child in arrangedSubviews { child.widthAnchor.constraint(equalTo: widthAnchor).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func addDetail(_ text: String) {
        let label = UI.label(text, size: 10, color: .secondaryLabelColor)
        label.preferredMaxLayoutWidth = 312
        addArrangedSubview(label)
    }

    private static func money(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }
}
