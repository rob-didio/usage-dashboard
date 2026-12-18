import Foundation

// A provider reports an account-wide percentage, not charges per thread.
// Group only matching cached usage in the interval covered by that reading.
struct UsageWindow: Equatable {
    let instance, driver, id, reset, checked, start, end: String

    static func current(_ providers: [Provider]) -> [Self] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let seconds = ISO8601DateFormatter()
        func parse(_ s: String) -> Date? { iso.date(from:s) ?? seconds.date(from:s) }
        var windows = [Self]()
        for p in providers where p.state == "ready" {
            guard let limits = p.usageLimits, let checked = parse(limits.checkedAt) else { continue }
            for w in limits.windows where w.usedPercent > 0 {
                guard let reset = w.resetsAt, let date = parse(reset),
                      let duration = w.windowDurationMins, duration > 0, duration <= 525600 else { continue }
                let start = date.addingTimeInterval(-60 * Double(duration))
                guard start <= checked, checked < date else { continue }
                windows.append(Self(instance:p.instanceId, driver:p.driver, id:w.id, reset:reset,
                                    checked:limits.checkedAt, start:iso.string(from:start), end:iso.string(from:checked)))
            }
        }
        return windows
    }

    func matches(instance: String, driver: String, model: String) -> Bool {
        guard self.instance == instance, self.driver == driver else { return false }
        let name = model.lowercased()
        if driver == "antigravity" {
            if id.hasPrefix("gemini-") { return name.contains("gemini") }
            if id.hasPrefix("3p-") { return name.contains("claude") || name.contains("gpt") }
            return false
        }
        if driver == "claudeAgent" {
            for family in ["fable", "opus", "sonnet", "haiku"] where id.contains(family) {
                return name.contains(family)
            }
            return ["five_hour","seven_day"].contains(id)
        }
        return driver == "codex" && ["primary","secondary"].contains(id)
    }
}

struct ThreadShare: Encodable {
    let title: String
    var tokens = 0
    var cost: Double? = 0

    mutating func add(_ count: Int, _ charge: Double?) {
        tokens += count
        if let sum = cost, let charge { cost = sum + charge } else { cost = nil }
    }
}

// These count records, never quota units. Even a complete set of cached
// turns doesn't establish what fraction of account usage they represent.
struct TurnCoverage: Encodable {
    var counted = 0
    var partial = 0
    var unavailable = 0
    var unfinished = 0
}

struct WindowUsage: Encodable {
    let instance, id, reset, checked: String
    let threads: [ThreadShare]
    let coverage: TurnCoverage?

    init(_ window: UsageWindow, shares: [String:ThreadShare], coverage: TurnCoverage) {
        instance = window.instance
        id = window.id
        reset = window.reset
        checked = window.checked
        self.coverage = window.driver == "antigravity" ? coverage : nil
        // Group by stable thread ID before stripping identifiers for the view.
        threads = shares.keys.sorted().compactMap { shares[$0] }
    }
}
