import Foundation

/// Finds free stretches in a day between timed plans (pure logic, unit-tested).
nonisolated enum FreeTimeFinder {
    /// Gaps of at least `minimum` seconds inside `window` that aren't covered by `busy`, starting no earlier than `now`.
    static func gaps(busy: [DateInterval], window: DateInterval, now: Date, minimum: TimeInterval = 90 * 60) -> [DateInterval] {
        let start = max(window.start, now)
        guard start < window.end else { return [] }
        let blocks: [DateInterval] = busy.compactMap { b in
            let s = max(b.start, window.start), e = min(b.end, window.end)
            return e > s ? DateInterval(start: s, end: e) : nil
        }.sorted { $0.start < $1.start }
        var cursor = start
        var out: [DateInterval] = []
        for block in blocks {
            if block.end <= cursor { continue }
            if block.start > cursor, block.start.timeIntervalSince(cursor) >= minimum {
                out.append(DateInterval(start: cursor, end: block.start))
            }
            cursor = max(cursor, block.end)
        }
        if window.end > cursor, window.end.timeIntervalSince(cursor) >= minimum {
            out.append(DateInterval(start: cursor, end: window.end))
        }
        return out
    }
}

/// "Leave by" = start − travel time − a buffer that depends on what you're going to (pure logic, unit-tested).
nonisolated enum LeaveByCalculator {
    enum Urgency: Equatable, Sendable { case relaxed, soon, now, late }

    /// Minutes to arrive before the start: airports need time for bag drop and security, stations a little.
    static func bufferMinutes(for kind: EventKind) -> Int {
        switch kind {
        case .flight: 120
        case .train, .bus, .ferry, .cruise: 15
        case .car_rental: 15
        default: 5
        }
    }

    static func leaveBy(start: Date, travelMinutes: Int, kind: EventKind) -> Date {
        start.addingTimeInterval(-TimeInterval(max(0, travelMinutes) + bufferMinutes(for: kind)) * 60)
    }

    static func urgency(leaveBy: Date, now: Date) -> Urgency {
        let minutes = leaveBy.timeIntervalSince(now) / 60
        if minutes < 0 { return .late }
        if minutes <= 5 { return .now }
        if minutes <= 30 { return .soon }
        return .relaxed
    }
}

/// Simple trip budget arithmetic (pure).
nonisolated enum BudgetMath {
    /// Remaining budget, or nil without a budget.
    static func remaining(budget: Double?, spent: Double, booked: Double) -> Double? {
        guard let budget, budget > 0 else { return nil }
        return budget - spent - booked
    }

    /// Fraction used, clamped to 0...1 for progress bars.
    static func usedFraction(budget: Double?, spent: Double, booked: Double) -> Double {
        guard let budget, budget > 0 else { return 0 }
        return min(1, max(0, (spent + booked) / budget))
    }
}
