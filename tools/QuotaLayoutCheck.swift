import AppKit

// Compile alongside Views.swift and UsageMonitor.swift. No windows or network requests.
@main
struct QuotaLayoutCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        for window in [UI.Window.fiveHour, .weekly, .other("Weekly Sonnet")] {
            for reset in [Date().addingTimeInterval(3600), Date().addingTimeInterval(-60), nil] {
                let row = UI.quota(window, remaining: 65, reset: reset)
                row.setFrameSize(row.fittingSize)
                row.layoutSubtreeIfNeeded()
                precondition(row.arrangedSubviews.count == (reset == nil ? 1 : 2))
                precondition(row.frame.width == 312 && row.frame.height > 0)
            }
        }
        print("Quota layout passed for upcoming, expired and missing reset dates.")
    }
}
