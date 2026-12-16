import Foundation

public struct MenuBarItem: Equatable, Sendable {
    public var label: String
    public var visible: Bool
    public var metric: UsageMetric
}

extension MenuBarPreferences {
    public subscript(item id: String) -> MenuBarItem {
        get {
            switch id {
            case "command": return MenuBarItem(label: commandCodeLabel, visible: showCommandCode, metric: commandCodeMetric)
            case "claude": return MenuBarItem(label: claudeCodeLabel, visible: showClaudeCode, metric: claudeMetric)
            case "agy": return MenuBarItem(label: antigravityLabel, visible: showAntigravity, metric: antigravityMetric)
            default:
                return MenuBarItem(label: accountLabels[id] ?? "", visible: !hiddenCodexSlots.contains(id),
                                   metric: accountMetrics[id] ?? codexMetric)
            }
        }
        set {
            switch id {
            case "command":
                commandCodeLabel = newValue.label
                showCommandCode = newValue.visible
                commandCodeMetric = newValue.metric
            case "claude":
                claudeCodeLabel = newValue.label
                showClaudeCode = newValue.visible
                claudeMetric = newValue.metric
            case "agy":
                antigravityLabel = newValue.label
                showAntigravity = newValue.visible
                antigravityMetric = newValue.metric
            default:
                accountLabels[id] = newValue.label
                accountMetrics[id] = newValue.metric
                hiddenCodexSlots.removeAll { $0 == id }
                if !newValue.visible { hiddenCodexSlots.append(id) }
            }
        }
    }

    public mutating func move(from: Int, to: Int, active: [String]) {
        guard active.indices.contains(from), active.indices.contains(to), from != to else { return }
        var reordered = active
        reordered.insert(reordered.remove(at: from), at: to)
        // A disabled provider keeps its position when it is switched on again.
        var replacements = reordered.makeIterator()
        let visible = Set(active)
        displayOrder = (displayOrder + active.filter { !displayOrder.contains($0) }).map {
            visible.contains($0) ? replacements.next() ?? $0 : $0
        }
    }
}
