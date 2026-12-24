import Foundation

/// A calendar date (no time) used to group itinerary items by the local day they happen on.
nonisolated struct DayKey: Hashable, Comparable, Sendable, Identifiable, CustomStringConvertible {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ date: Date, timeZone: TimeZone = .current) {
        let c = DayKey.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        year = c.year ?? 1970
        month = c.month ?? 1
        day = c.day ?? 1
    }

    /// Parses "yyyy-MM-dd".
    init?(string: String) {
        let parts = string.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    var id: String { description }
    var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Midnight of this day in the given time zone.
    func start(in timeZone: TimeZone = .current) -> Date {
        DayKey.calendar(timeZone).date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    func adding(days n: Int) -> DayKey {
        let gmt = TimeZone(secondsFromGMT: 0)!
        let d = DayKey.calendar(gmt).date(byAdding: .day, value: n, to: start(in: gmt)) ?? start(in: gmt)
        return DayKey(d, timeZone: gmt)
    }

    func days(to other: DayKey) -> Int {
        let gmt = TimeZone(secondsFromGMT: 0)!
        return DayKey.calendar(gmt).dateComponents([.day], from: start(in: gmt), to: other.start(in: gmt)).day ?? 0
    }

    static func < (a: DayKey, b: DayKey) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }
}

/// Deterministic itinerary logic (ported from the backend's `app/services/itinerary.py`): conflict detection,
/// route ordering, re-timing after drag & drop and calendar export. Pure functions over value types so they can be
/// unit tested and run anywhere.
nonisolated enum ItineraryLogic {
    struct Point: Hashable, Sendable {
        var lat: Double
        var lon: Double
    }

    struct Item: Identifiable, Hashable, Sendable {
        var id: UUID
        var kind: EventKind
        var title: String
        var start: Date?
        var end: Date?
        var durationMinutes: Int? = nil
        var allDay = false
        var status: BookingStatus = .proposal
        var flexibility: Flexibility = .flexible
        var location: Point? = nil
        var endLocation: Point? = nil
        var timeZone: TimeZone = .current
        /// Known travel time to the item that follows (e.g. from MapKit).
        var legToNextMinutes: Int? = nil

        var effectiveEnd: Date? {
            if let end { return end }
            guard let start else { return nil }
            return start.addingTimeInterval(TimeInterval((durationMinutes ?? 60) * 60))
        }
        var duration: TimeInterval {
            guard let start, let e = effectiveEnd else { return TimeInterval((durationMinutes ?? 60) * 60) }
            return max(0, e.timeIntervalSince(start))
        }
        var dayKey: DayKey? { start.map { DayKey($0, timeZone: timeZone) } }
    }

    struct Leg: Hashable, Sendable {
        enum Mode: String, Sendable { case walk, transit, drive }
        var mode: Mode
        var minutes: Int
        var meters: Double
    }

    struct Conflict: Identifiable, Hashable, Sendable {
        enum Kind: String, Sendable { case overlap, travelTime, overloadedDay }
        enum Severity: Int, Comparable, Sendable {
            case info, warning, error
            static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
        }
        var kind: Kind
        var severity: Severity
        var eventIDs: [UUID]
        var message: String
        var suggestion: String
        var id: String { kind.rawValue + ":" + eventIDs.map(\.uuidString).joined(separator: ",") }
    }

    // MARK: Geometry & travel estimates

    static func meters(_ a: Point, _ b: Point) -> Double {
        let r = 6_371_008.8
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    /// Same detour factors and speeds as the backend's routing estimates (always labelled as estimates in the UI).
    static func estimate(_ a: Point, _ b: Point, mode: Leg.Mode) -> Leg {
        let (factor, kmh): (Double, Double) = switch mode {
        case .walk: (1.3, 4.5)
        case .transit: (1.4, 18)
        case .drive: (1.35, 24)
        }
        let m = meters(a, b) * factor
        var minutes = m / 1000 / kmh * 60
        if mode == .transit { minutes += 6 }  // average wait
        return Leg(mode: mode, minutes: max(1, Int(minutes.rounded())), meters: m)
    }

    /// Walk short hops, public transport or a car otherwise (port of `best_city_mode`).
    static func bestCityLeg(_ a: Point, _ b: Point, avoidWalking: Bool = false) -> Leg {
        let walk = estimate(a, b, mode: .walk)
        if walk.minutes <= (avoidWalking ? 8 : 20) { return walk }
        let transit = estimate(a, b, mode: .transit)
        let drive = estimate(a, b, mode: .drive)
        return transit.minutes <= drive.minutes + 10 ? transit : drive
    }

    // MARK: Conflicts

    static let flightBufferMinutes = 150
    /// Beyond this distance a city-mode estimate is meaningless (there is probably a transport item missing).
    static let maxCityLegMeters = 150_000.0

    static func paceSlots(_ pace: Pace) -> Int {
        switch pace { case .relaxed: 3; case .balanced: 4; case .intense: 6 }
    }

    private static let busyKinds: Set<EventKind> = [.activity, .tour, .restaurant, .nightlife, .shopping]

    static func detectConflicts(_ items: [Item], pace: Pace) -> [Conflict] {
        let timed = items.filter { $0.start != nil && $0.status != .cancelled }.sorted { $0.start! < $1.start! }
        var out: [Conflict] = []
        for i in timed.indices {
            let a = timed[i]
            guard let aEnd = a.effectiveEnd else { continue }
            var j = i + 1
            while j < timed.count {
                let b = timed[j]
                let bStart = b.start!
                if bStart >= aEnd {
                    let gap = bStart.timeIntervalSince(aEnd) / 60
                    let aKnowsEnd = !a.kind.isTransport || a.endLocation != nil
                    if aKnowsEnd, let pa = a.endLocation ?? a.location, let pb = b.location, a.kind != .stay, b.kind != .stay,
                       meters(pa, pb) <= maxCityLegMeters {
                        var leg = bestCityLeg(pa, pb)
                        if j == i + 1, let known = a.legToNextMinutes { leg.minutes = known }
                        var needed = leg.minutes
                        if b.kind == .flight { needed += flightBufferMinutes }
                        if gap + 1 < Double(needed) {
                            let message = b.kind == .flight
                                ? String(localized: "Only \(Int(gap)) min between “\(a.title)” and “\(b.title)”; about \(needed) min needed (\(modeName(leg.mode)) + airport check-in).")
                                : String(localized: "Only \(Int(gap)) min between “\(a.title)” and “\(b.title)”; about \(needed) min needed (\(modeName(leg.mode))).")
                            out.append(Conflict(kind: .travelTime, severity: gap < Double(needed) * 0.5 ? .error : .warning,
                                                eventIDs: [a.id, b.id], message: message,
                                                suggestion: String(localized: "Move the later item or allow more time.")))
                        }
                    }
                    break
                }
                if a.kind == .stay || b.kind == .stay || a.allDay || b.allDay { j += 1; continue }
                out.append(Conflict(kind: .overlap, severity: .error, eventIDs: [a.id, b.id],
                                    message: String(localized: "“\(a.title)” overlaps with “\(b.title)”."),
                                    suggestion: String(localized: "Shift one of them or mark one as optional.")))
                j += 1
            }
        }
        // Overloaded days relative to the chosen pace (optional items don't count).
        var byDay: [DayKey: [Item]] = [:]
        for e in timed where busyKinds.contains(e.kind) && e.flexibility != .optional {
            if let key = e.dayKey { byDay[key, default: []].append(e) }
        }
        let limit = paceSlots(pace) + 2
        for (day, list) in byDay.sorted(by: { $0.key < $1.key }) where list.count > limit {
            let dayText = day.start(in: .current).formatted(.dateTime.weekday(.wide).day().month(.wide))
            out.append(Conflict(kind: .overloadedDay, severity: .info, eventIDs: list.map(\.id),
                                message: String(localized: "\(dayText) has \(list.count) activities — more than a \(paceName(pace)) pace usually allows."),
                                suggestion: String(localized: "Mark some as optional or spread them over other days.")))
        }
        return out
    }

    static func modeName(_ mode: Leg.Mode) -> String {
        switch mode {
        case .walk: String(localized: "walking")
        case .transit: String(localized: "public transport")
        case .drive: String(localized: "by car")
        }
    }

    static func paceName(_ pace: Pace) -> String {
        switch pace {
        case .relaxed: String(localized: "relaxed")
        case .balanced: String(localized: "balanced")
        case .intense: String(localized: "packed")
        }
    }

    // MARK: Route ordering ("Optimise day")

    /// Nearest-neighbour tour from `start`, improved with 2-opt (fine for a day's worth of stops).
    static func orderRoute(_ items: [Item], from start: Point?) -> [Item] {
        let located = items.filter { $0.location != nil }
        guard located.count > 2 || (located.count == 2 && start != nil) else { return items }
        var remaining = located
        var route: [Item] = []
        var current: Point
        if let start {
            current = start
        } else {
            let first = remaining.removeFirst()
            route.append(first)
            current = first.location!
        }
        while !remaining.isEmpty {
            let idx = remaining.indices.min { meters(current, remaining[$0].location!) < meters(current, remaining[$1].location!) }!
            let next = remaining.remove(at: idx)
            route.append(next)
            current = next.location!
        }
        var best = routeLength(route, from: start)
        var improved = true
        var rounds = 0
        while improved, rounds < 50 {
            improved = false
            rounds += 1
            for i in 0..<max(0, route.count - 1) {
                for j in (i + 2)...route.count {
                    var candidate = route
                    candidate[i..<j].reverse()
                    let len = routeLength(candidate, from: start)
                    if len + 1 < best {
                        route = candidate
                        best = len
                        improved = true
                    }
                }
            }
        }
        return route
    }

    static func routeLength(_ items: [Item], from start: Point?) -> Double {
        let pts = items.compactMap(\.location)
        guard !pts.isEmpty else { return 0 }
        var total = start.map { meters($0, pts[0]) } ?? 0
        for k in 0..<(pts.count - 1) { total += meters(pts[k], pts[k + 1]) }
        return total
    }

    struct Slot: Identifiable, Hashable, Sendable {
        var id: UUID
        var oldStart: Date
        var newStart: Date
        var newEnd: Date
    }

    struct OptimisePlan: Sendable {
        var slots: [Slot]
        var metersBefore: Double
        var metersAfter: Double
        var orderChanged: Bool
        var timesChanged: Bool { slots.contains { abs($0.newStart.timeIntervalSince($0.oldStart)) >= 60 } }
    }

    /// Reorders a day's flexible, located items to shorten travel. Fixed-time items (and transport, stays, all-day
    /// items) keep their times; flexible ones are laid out from the earliest flexible start with estimated travel
    /// time between them, skipping over fixed items.
    static func optimiseDay(_ items: [Item], from origin: Point?) -> OptimisePlan? {
        let timed = items.filter { $0.start != nil && !$0.allDay && $0.kind != .stay && $0.status != .cancelled }
            .sorted { $0.start! < $1.start! }
        let movable = timed.filter { $0.flexibility != .fixed && $0.location != nil && !$0.kind.isTransport }
        guard movable.count >= 2, var cursor = movable.compactMap(\.start).min() else { return nil }
        let movableIDs = Set(movable.map(\.id))
        let fixed = timed.filter { !movableIDs.contains($0.id) }
        let ordered = orderRoute(movable, from: origin)
        var slots: [Slot] = []
        var previous: Item?
        for item in ordered {
            let duration = max(item.duration, 15 * 60)
            if let previous, let pa = previous.location, let pb = item.location {
                cursor = cursor.addingTimeInterval(TimeInterval(bestCityLeg(pa, pb).minutes * 60))
            }
            var start = roundUp(cursor, minutes: 5)
            var guardCount = 0
            while guardCount < 30, let blocking = fixed.first(where: { f in
                guard let fs = f.start, let fe = f.effectiveEnd else { return false }
                return start < fe && start.addingTimeInterval(duration) > fs
            }) {
                start = roundUp(blocking.effectiveEnd!, minutes: 5)
                guardCount += 1
            }
            slots.append(Slot(id: item.id, oldStart: item.start!, newStart: start, newEnd: start.addingTimeInterval(duration)))
            cursor = start.addingTimeInterval(duration)
            previous = item
        }
        return OptimisePlan(slots: slots, metersBefore: routeLength(movable, from: origin),
                            metersAfter: routeLength(ordered, from: origin),
                            orderChanged: ordered.map(\.id) != movable.map(\.id))
    }

    static func roundUp(_ date: Date, minutes: Int) -> Date {
        let step = Double(minutes * 60)
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / step).rounded(.up) * step)
    }

    static func round(_ date: Date, toMinutes minutes: Int) -> Date {
        let step = Double(minutes * 60)
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / step).rounded() * step)
    }

    // MARK: Drag & drop re-timing

    /// New times for a day's timed items after the user changed their order. Flexible items take over the existing
    /// start-time slots in the new order (keeping their own duration) and are pushed later when they would overlap
    /// the previous item or a fixed-time item. Fixed items never move.
    static func retime(_ ordered: [Item]) -> [UUID: DateInterval] {
        let fixed = ordered.filter { $0.flexibility == .fixed && $0.start != nil }
        var slots = ordered.filter { $0.flexibility != .fixed }.compactMap(\.start).sorted()
        var result: [UUID: DateInterval] = [:]
        var previousEnd: Date?
        for item in ordered {
            if item.flexibility == .fixed {
                if let e = item.effectiveEnd { previousEnd = max(previousEnd ?? e, e) }
                continue
            }
            guard !slots.isEmpty else { break }
            var start = slots.removeFirst()
            if let p = previousEnd, start < p { start = p }
            let duration = item.duration
            var guardCount = 0
            while guardCount < 30, let blocking = fixed.first(where: { f in
                guard let fs = f.start, let fe = f.effectiveEnd else { return false }
                return start < fe && start.addingTimeInterval(duration) > fs
            }) {
                start = blocking.effectiveEnd!
                guardCount += 1
            }
            start = roundUp(start, minutes: 5)
            result[item.id] = DateInterval(start: start, duration: duration)
            previousEnd = start.addingTimeInterval(duration)
        }
        return result
    }

    /// Same local time of day on another calendar day.
    static func shift(_ date: Date, to day: DayKey, timeZone: TimeZone) -> Date {
        let cal = DayKey.calendar(timeZone)
        let t = cal.dateComponents([.hour, .minute, .second], from: date)
        return cal.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: t.hour, minute: t.minute,
                                             second: t.second)) ?? date
    }

    /// The first start at or after `desired` that doesn't overlap `busy`; falls back to `desired` if nothing fits
    /// before `latestEnd` (the conflict is then shown to the user rather than silently moving the item elsewhere).
    static func firstFreeStart(desired: Date, duration: TimeInterval, busy: [DateInterval], latestEnd: Date) -> Date {
        var start = desired
        var guardCount = 0
        while guardCount < 40, let blocking = busy.first(where: { start < $0.end && start.addingTimeInterval(duration) > $0.start }) {
            start = roundUp(blocking.end, minutes: 5)
            guardCount += 1
        }
        return start.addingTimeInterval(duration) <= latestEnd ? start : desired
    }

    // MARK: Stops

    /// Splits `total` nights across `count` stops as evenly as possible (earlier stops get the remainder).
    static func splitNights(_ total: Int, across count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let t = max(0, total)
        return (0..<count).map { t / count + ($0 < t % count ? 1 : 0) }
    }

    // MARK: Calendar export (.ics)

    struct ICSEvent: Sendable {
        var uid: String
        var title: String
        var start: Date
        var end: Date
        var allDay = false
        var timeZone: TimeZone = .current
        var location: String?
        var point: Point?
        var notes: String?
        var url: String?
    }

    static func ics(name: String, events: [ICSEvent], now: Date = .now) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//TripLune//Itinerary//EN", "CALSCALE:GREGORIAN",
                     "METHOD:PUBLISH", "X-WR-CALNAME:\(escape(name))"]
        for e in events {
            lines.append("BEGIN:VEVENT")
            lines.append("UID:\(e.uid)")
            lines.append("DTSTAMP:\(utc(now))")
            if e.allDay {
                let first = DayKey(e.start, timeZone: e.timeZone)
                let last = DayKey(max(e.start, e.end.addingTimeInterval(-1)), timeZone: e.timeZone)
                lines.append("DTSTART;VALUE=DATE:\(compact(first))")
                lines.append("DTEND;VALUE=DATE:\(compact(last.adding(days: 1)))")
            } else {
                lines.append("DTSTART:\(utc(e.start))")
                lines.append("DTEND:\(utc(max(e.end, e.start.addingTimeInterval(60))))")
            }
            lines.append("SUMMARY:\(escape(e.title))")
            if let l = e.location, !l.isEmpty { lines.append("LOCATION:\(escape(l))") }
            if let p = e.point { lines.append(String(format: "GEO:%.6f;%.6f", p.lat, p.lon)) }
            if let n = e.notes, !n.isEmpty { lines.append("DESCRIPTION:\(escape(n))") }
            if let u = e.url, !u.isEmpty { lines.append("URL:\(u)") }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// RFC 5545 line folding: at most 75 octets per line, continuation lines start with a space.
    static func fold(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var out = ""
        var current = ""
        var limit = 75
        for ch in line {
            if current.utf8.count + String(ch).utf8.count > limit {
                out += current + "\r\n "
                current = ""
                limit = 74
            }
            current.append(ch)
        }
        return out + current
    }

    private static func utc(_ d: Date) -> String {
        let c = DayKey.calendar(TimeZone(secondsFromGMT: 0)!).dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    private static func compact(_ k: DayKey) -> String { String(format: "%04d%02d%02d", k.year, k.month, k.day) }
}
