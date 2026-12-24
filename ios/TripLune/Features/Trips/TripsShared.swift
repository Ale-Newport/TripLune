import MapKit
import SwiftData
import SwiftUI
import UserNotifications

// MARK: - Sections, plan modes, filters

enum TripSection: String, CaseIterable, Identifiable, Hashable {
    case overview, plan, map, bookings, money, memories
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"; case .plan: "Plan"; case .map: "Map"; case .bookings: "Bookings"
        case .money: "Money"; case .memories: "Memories"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "rectangle.grid.1x2"; case .plan: "list.bullet.rectangle"; case .map: "map"
        case .bookings: "ticket"; case .money: "creditcard"; case .memories: "photo.on.rectangle"
        }
    }
}

enum PlanMode: String, CaseIterable, Identifiable, Hashable {
    case list, day, week, month, timeline, cities
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .list: "Itinerary"; case .day: "Day"; case .week: "Week"; case .month: "Month"
        case .timeline: "Timeline"; case .cities: "Cities"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"; case .day: "calendar.day.timeline.left"; case .week: "rectangle.split.3x1"
        case .month: "calendar"; case .timeline: "timeline.selection"; case .cities: "building.2"
        }
    }
}

/// Coarse categories used by filters on the plan, calendar and map (same colours and icons everywhere).
enum KindGroup: String, CaseIterable, Identifiable, Hashable {
    case transport, stay, activities, food, nightlife, shopping, rest, other
    var id: String { rawValue }

    var kinds: [EventKind] {
        switch self {
        case .transport: [.flight, .train, .bus, .ferry, .cruise, .car_rental, .transfer, .drive]
        case .stay: [.stay]
        case .activities: [.activity, .tour]
        case .food: [.restaurant]
        case .nightlife: [.nightlife]
        case .shopping: [.shopping]
        case .rest: [.rest]
        case .other: [.insurance, .note, .other]
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .transport: "Transport"; case .stay: "Stays"; case .activities: "Activities"; case .food: "Food & drink"
        case .nightlife: "Nightlife"; case .shopping: "Shopping"; case .rest: "Free time"; case .other: "Notes & other"
        }
    }

    var symbol: String { kinds[0].symbol }
    var color: Color { kinds[0].color }

    static func of(_ kind: EventKind) -> KindGroup {
        allCases.first { $0.kinds.contains(kind) } ?? .other
    }
}

/// Shared selection between the itinerary, calendar and map of one trip (owned by `TripDetailView`).
@Observable
final class TripSelection {
    var section: TripSection = .overview
    /// The highlighted event (map marker ↔ itinerary row).
    var eventID: UUID?
    /// Day used by the map filter and the day calendar.
    var day: DayKey?
    /// Set to scroll the itinerary to an event once the plan is visible.
    var revealInPlan: UUID?
    /// Set to scroll the itinerary to a day.
    var revealDay: DayKey?
    var planMode: PlanMode = .list
    var kindGroups: Set<KindGroup> = []
    var search = ""

    var isFiltering: Bool { !kindGroups.isEmpty || !search.trimmingCharacters(in: .whitespaces).isEmpty }

    func matches(_ e: TripEvent) -> Bool {
        if !kindGroups.isEmpty, !kindGroups.contains(.of(e.kind)) { return false }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return e.title.localizedCaseInsensitiveContains(q)
            || (e.location?.name.localizedCaseInsensitiveContains(q) ?? false)
            || (e.location?.address?.localizedCaseInsensitiveContains(q) ?? false)
            || e.notes.localizedCaseInsensitiveContains(q)
            || e.details.localizedCaseInsensitiveContains(q)
    }

    func show(_ event: TripEvent, in section: TripSection) {
        eventID = event.id
        if let k = event.dayKey { day = k }
        if section == .plan { revealInPlan = event.id }
        self.section = section
    }
}

// MARK: - Formatting & lookups

enum TripsUI {
    static func flag(_ countryCode: String?) -> String {
        guard let cc = countryCode?.uppercased(), cc.count == 2 else { return "" }
        let scalars = cc.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }
        return String(String.UnicodeScalarView(scalars))
    }

    static func statusLabel(_ s: TripStatus) -> LocalizedStringKey {
        switch s {
        case .idea: "Idea"; case .planning: "Planning"; case .booked: "Booked"; case .active: "Travelling"
        case .completed: "Completed"; case .archived: "Archived"
        }
    }

    static func statusSymbol(_ s: TripStatus) -> String {
        switch s {
        case .idea: "lightbulb"; case .planning: "pencil.and.list.clipboard"; case .booked: "checkmark.seal.fill"
        case .active: "airplane.departure"; case .completed: "flag.checkered"; case .archived: "archivebox"
        }
    }

    static func statusColor(_ s: TripStatus) -> Color {
        switch s {
        case .idea: .secondary; case .planning: Lune.accent; case .booked: Lune.lagoon; case .active: Lune.coral
        case .completed: Lune.gold; case .archived: .gray
        }
    }

    static func gradient(hue: Double) -> LinearGradient {
        LinearGradient(colors: [Lune.tripColor(hue: hue), Lune.tripColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1)).opacity(0.9),
                                Color(red: 0.12, green: 0.23, blue: 0.37)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func dateRange(_ start: Date, _ end: Date?) -> String {
        guard let end, Calendar.current.startOfDay(for: end) > Calendar.current.startOfDay(for: start) else {
            return start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        }
        return (start..<end).formatted(.interval.day().month(.abbreviated).year())
    }

    static func monthName(_ month: Int) -> String {
        let symbols = Calendar.current.standaloneMonthSymbols
        return symbols.indices.contains(month - 1) ? symbols[month - 1] : ""
    }

    static func datesText(_ trip: Trip) -> String {
        if let s = trip.startDate { return dateRange(s, trip.endDate) }
        if let m = trip.flexibleMonth {
            let nights = trip.flexibleNights.map { String(localized: "\($0) nights") }
            return [String(localized: "Flexible"), monthName(m), nights].compactMap { $0 }.joined(separator: " · ")
        }
        if let n = trip.flexibleNights { return String(localized: "Flexible · \(n) nights") }
        return String(localized: "Dates to decide")
    }

    /// (day, of) while the trip is happening.
    static func dayOfTrip(_ trip: Trip, now: Date = .now) -> (day: Int, of: Int)? {
        guard trip.phase(now: now) == .active, let s = trip.startDate else { return nil }
        let cal = Calendar.current
        let day = (cal.dateComponents([.day], from: cal.startOfDay(for: s), to: cal.startOfDay(for: now)).day ?? 0) + 1
        return (day, max(trip.days.count, day))
    }

    static func daysUntil(_ trip: Trip, now: Date = .now) -> Int? {
        guard trip.phase(now: now) == .upcoming, let s = trip.startDate else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: s)).day
    }

    static func time(_ date: Date, _ tz: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = tz
        return date.formatted(style)
    }

    static func dayTitle(_ key: DayKey, style: Date.FormatStyle = .dateTime.weekday(.wide).day().month(.abbreviated)) -> String {
        key.start(in: .current).formatted(style)
    }

    /// "09:30–11:00" in the event's own time zone, with the zone abbreviation when it differs from the device's.
    static func timeText(_ e: TripEvent) -> String? {
        guard let s = e.startAt else { return nil }
        if e.allDay { return String(localized: "All day") }
        let tz = e.timeZone
        var text = time(s, tz)
        if let end = e.effectiveEnd, end > s { text += "–" + time(end, tz) }
        if tz.secondsFromGMT(for: s) != TimeZone.current.secondsFromGMT(for: s), let abbr = tz.abbreviation(for: s) {
            text += " " + abbr
        }
        return text
    }

    static func duration(minutes: Int) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = minutes >= 60 ? [.hours, .minutes] : [.minutes]
        return Duration.seconds(minutes * 60).formatted(.units(allowed: units, width: .abbreviated))
    }

    static func durationMinutes(_ e: TripEvent) -> Int? {
        if let s = e.startAt, let end = e.effectiveEnd { return Int(end.timeIntervalSince(s) / 60) }
        return e.durationMinutes
    }

    static func canEdit(_ trip: Trip) -> Bool { trip.myRole != "viewer" }

    static func cover(for trip: Trip) -> ImageInfo? {
        if let c = trip.cover {
            if c.kind == "none" { return nil }  // the user chose the plain trip colour
            if c.url != nil { return c }
        }
        guard let first = trip.liveStops.first else { return nil }
        if let img = first.image, img.url != nil { return img }
        return DestinationInfoService.shared.cached(first.name)?.image
    }

    nonisolated static func point(_ place: PlaceRef?) -> ItineraryLogic.Point? {
        guard let lat = place?.lat, let lon = place?.lon else { return nil }
        return .init(lat: lat, lon: lon)
    }

    static func coordinate(_ place: PlaceRef?) -> CLLocationCoordinate2D? {
        guard let lat = place?.lat, let lon = place?.lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    static func coordinate(_ stop: Stop) -> CLLocationCoordinate2D? {
        guard let lat = stop.lat, let lon = stop.lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    static func nights(_ stop: Stop) -> Int? {
        guard let a = stop.arriveDate, let d = stop.departDate else { return nil }
        return max(0, DayKey(a).days(to: DayKey(d)))
    }

    /// Every day shown in the itinerary: the trip's dates plus any day an item falls on.
    static func dayKeys(for trip: Trip, events: [TripEvent]) -> [DayKey] {
        var keys = Set(trip.days.map { DayKey($0) })
        for e in events { if let k = e.dayKey { keys.insert(k) } }
        return keys.sorted()
    }

    /// Stops covering a day (two on travel days: the one you leave and the one you arrive at).
    static func stops(on day: DayKey, in trip: Trip) -> [Stop] {
        trip.liveStops.filter { s in
            guard let a = s.arriveDate else { return false }
            let ak = DayKey(a)
            let dk = s.departDate.map { DayKey($0) } ?? ak
            return ak <= day && day <= dk
        }
    }

    static func stop(for day: DayKey, in trip: Trip) -> Stop? {
        let stops = trip.liveStops
        guard !stops.isEmpty else { return nil }
        if let latest = self.stops(on: day, in: trip).max(by: { $0.position < $1.position }) { return latest }
        if stops.count == 1 { return stops[0] }
        if let first = stops.first?.arriveDate, day < DayKey(first) { return stops.first }
        return stops.last { $0.arriveDate != nil } ?? stops.first
    }

    static func cityLine(_ day: DayKey, in trip: Trip) -> String? {
        let on = stops(on: day, in: trip).sorted { $0.position < $1.position }
        if on.count >= 2 { return on.map(\.name).joined(separator: " → ") }
        return stop(for: day, in: trip)?.name
    }

    static func timeZone(for day: DayKey?, in trip: Trip) -> TimeZone {
        let stop = day.flatMap { Self.stop(for: $0, in: trip) } ?? trip.liveStops.first
        return stop?.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    static func conflicts(_ trip: Trip) -> [ItineraryLogic.Conflict] {
        ItineraryLogic.detectConflicts(trip.liveEvents.map(\.planItem), pace: trip.pace)
            .sorted { $0.severity > $1.severity }
    }

    static func openInMaps(_ place: PlaceRef, directions: Bool = false) {
        if let c = coordinate(place) {
            let item = MKMapItem(location: CLLocation(latitude: c.latitude, longitude: c.longitude), address: nil)
            item.name = place.name
            item.openInMaps(launchOptions: directions ? [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault] : nil)
        } else {
            let q = [place.name, place.address].compactMap { $0 }.joined(separator: ", ")
            var comps = URLComponents(string: "https://maps.apple.com/")!
            comps.queryItems = [URLQueryItem(name: directions ? "daddr" : "q", value: q)]
            if let url = comps.url { UIApplication.shared.open(url) }
        }
    }

    static func legSymbol(_ mode: String) -> String {
        switch mode {
        case "walk": "figure.walk"
        case "transit": "tram.fill"
        case "drive": "car.fill"
        default: "arrow.triangle.turn.up.right.diamond"
        }
    }
}

extension TripEvent {
    var dayKey: DayKey? { startAt.map { DayKey($0, timeZone: timeZone) } }

    var planItem: ItineraryLogic.Item {
        ItineraryLogic.Item(id: id, kind: kind, title: title, start: startAt, end: endAt, durationMinutes: durationMinutes,
                            allDay: allDay, status: status, flexibility: flexibility, location: TripsUI.point(location),
                            endLocation: TripsUI.point(endLocation), timeZone: timeZone, legToNextMinutes: travelToNext?.minutes)
    }
}

// MARK: - Mutations

/// Persists itinerary edits and keeps sync, reminders and widgets up to date.
enum TripMutations {
    static func commit(_ trip: Trip?, context: ModelContext, itinerary: Bool = true) {
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        if itinerary, let trip { Task { await NotificationService.reschedule(for: trip) } }
        WidgetBridge.refresh(context: context)
    }

    static func setTimes(_ e: TripEvent, start: Date, end: Date) {
        guard e.startAt != start || e.endAt != end else { return }
        e.startAt = start
        e.endAt = end
        e.durationMinutes = max(1, Int(end.timeIntervalSince(start) / 60))
        e.touch("time", "durationMinutes")
    }

    static func delete(_ e: TripEvent, context: ModelContext) {
        let trip = e.trip
        e.remove(from: context)
        commit(trip, context: context)
    }

    @discardableResult
    static func duplicate(_ e: TripEvent, context: ModelContext) -> TripEvent {
        let copy = TripEvent(kind: e.kind, title: e.title, location: e.location,
                             status: [.confirmed, .in_progress].contains(e.status) ? .pending : e.status)
        copy.details = e.details
        copy.timezone = e.timezone
        copy.allDay = e.allDay
        copy.durationMinutes = e.durationMinutes
        copy.endLocation = e.endLocation
        copy.priceAmount = e.priceAmount
        copy.priceCurrency = e.priceCurrency
        copy.priority = e.priority
        copy.flexibilityRaw = e.flexibilityRaw
        copy.indoor = e.indoor
        copy.links = e.links
        copy.notes = e.notes
        copy.participantIDs = e.participantIDs
        copy.alternatives = e.alternatives
        copy.images = e.images
        copy.stopID = e.stopID
        if let s = e.startAt, let end = e.effectiveEnd {
            let d = end.timeIntervalSince(s)
            copy.startAt = e.allDay ? s : end
            copy.endAt = e.allDay ? end : end.addingTimeInterval(d)
        }
        copy.trip = e.trip
        context.insert(copy)
        commit(e.trip, context: context)
        return copy
    }

    /// Moves an item to another day (or reorders it within its day when `before` is given). Keeps its duration and
    /// time of day where possible and shifts neighbours sensibly. Returns false when nothing could be done.
    @discardableResult
    static func move(_ event: TripEvent, to day: DayKey, before target: TripEvent? = nil, in trip: Trip,
                     context: ModelContext) -> Bool {
        let stop = TripsUI.stop(for: day, in: trip)
        let tz = event.timezone.flatMap(TimeZone.init(identifier:))
            ?? stop?.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
        let sameDay = event.dayKey == day

        // Multi-day stays and all-day items: shift by whole days.
        if let s = event.startAt, event.kind == .stay || event.allDay {
            guard let old = event.dayKey, old != day else { return false }
            let delta = old.days(to: day)
            let cal = DayKey.calendar(tz)
            let newStart = cal.date(byAdding: .day, value: delta, to: s) ?? s
            let newEnd = event.effectiveEnd.flatMap { cal.date(byAdding: .day, value: delta, to: $0) } ?? newStart
            setTimes(event, start: newStart, end: newEnd)
            assignStop(event, stop)
            commit(trip, context: context)
            return true
        }

        if event.flexibility == .fixed, sameDay { return false }
        let duration = event.startAt.flatMap { s in event.effectiveEnd.map { $0.timeIntervalSince(s) } }
            ?? TimeInterval((event.durationMinutes ?? 60) * 60)
        let others = trip.liveEvents.filter {
            $0.id != event.id && $0.dayKey == day && $0.kind != .stay && !$0.allDay && $0.status != .cancelled
        }
        if event.timezone == nil, stop?.timezone != nil { event.timezone = stop?.timezone }
        let ordered = others.sorted(by: TripEvent.chronological)

        if let target, target.id != event.id, let index = ordered.firstIndex(where: { $0.id == target.id }), let targetStart = target.startAt {
            // "Put it right before this item": it ends where the target starts (or right after the previous item),
            // and later items only move if they now overlap.
            var slot = targetStart.addingTimeInterval(-duration)
            if index > 0, let previousEnd = ordered[index - 1].effectiveEnd, slot < previousEnd { slot = previousEnd }
            var items = ordered.map(\.planItem)
            var moving = event.planItem
            moving.start = slot
            moving.end = slot.addingTimeInterval(duration)
            moving.flexibility = .flexible
            items.insert(moving, at: index)
            let times = ItineraryLogic.retime(items)
            for e in ordered + [event] {
                if let t = times[e.id] { setTimes(e, start: t.start, end: t.end) }
            }
        } else {
            let desired: Date
            if let s = event.startAt {
                desired = sameDay
                    ? (ordered.compactMap(\.effectiveEnd).max().map { ItineraryLogic.roundUp($0, minutes: 15) } ?? s)  // to the end of its day
                    : ItineraryLogic.shift(s, to: day, timeZone: tz)  // same time of day
            } else {
                desired = day.start(in: tz).addingTimeInterval(10 * 3600)  // an idea gets scheduled from 10:00
            }
            let busy = ordered.compactMap { o -> DateInterval? in
                guard let s = o.startAt, let e = o.effectiveEnd, e > s else { return nil }
                return DateInterval(start: s, end: e)
            }
            let dayEnd = day.adding(days: 1).start(in: tz).addingTimeInterval(-60)
            let start = event.flexibility == .fixed
                ? desired
                : ItineraryLogic.firstFreeStart(desired: desired, duration: duration, busy: busy, latestEnd: dayEnd)
            setTimes(event, start: start, end: start.addingTimeInterval(duration))
        }
        assignStop(event, stop)
        commit(trip, context: context)
        return true
    }

    /// Back to the undated ideas list.
    static func unschedule(_ e: TripEvent, context: ModelContext) {
        if let s = e.startAt, let end = e.effectiveEnd { e.durationMinutes = max(15, Int(end.timeIntervalSince(s) / 60)) }
        e.startAt = nil
        e.endAt = nil
        e.touch("time", "durationMinutes")
        commit(e.trip, context: context)
    }

    private static func assignStop(_ e: TripEvent, _ stop: Stop?) {
        guard let stop, e.stopID != stop.id, !e.kind.isTransport else { return }
        e.stopID = stop.id
        e.touch("stop")
    }

    static func cancelNotifications(tripID: UUID) async {
        let center = UNUserNotificationCenter.current()
        let prefix = "trip-\(tripID.uuidString)"
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    static func deleteTrip(_ trip: Trip, context: ModelContext) {
        let id = trip.id  // the model may be gone by the time the task runs
        Task { await cancelNotifications(tripID: id) }
        trip.remove(from: context)
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        WidgetBridge.refresh(context: context)
    }

    static func setArchived(_ trip: Trip, _ archived: Bool, context: ModelContext) {
        if archived {
            trip.status = .archived
        } else {
            trip.status = trip.phase() == .past ? .completed : .planning
        }
        commit(trip, context: context, itinerary: false)
    }
}

// MARK: - Cover

/// Trip cover: the user's own image, the trip's cover photo, the first stop's real photo (Wikipedia/Commons) or a
/// gradient in the trip's colour.
struct TripCoverView: View {
    let trip: Trip

    var body: some View {
        ZStack {
            TripsUI.gradient(hue: trip.themeHue)
            if let data = trip.coverImageData, let ui = UIImage(data: data) {
                FillImage(image: ui)
            } else if let url = TripsUI.cover(for: trip)?.url.flatMap(URL.init(string:)) {
                RemoteImage(url: url)
            } else {
                Image(systemName: "suitcase.rolling.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.22))
            }
        }
        .accessibilityHidden(true)
        .task(id: trip.liveStops.first?.name) {
            guard trip.cover == nil, trip.coverImageData == nil, let name = trip.liveStops.first?.name else { return }
            _ = await DestinationInfoService.shared.info(for: name)
        }
    }
}

// MARK: - Weather per stop

/// Loads weather for each stop of a trip: live forecast near the dates, typical climate further out (when the
/// server provides it) and the last cached forecast offline. The source is always shown next to the numbers.
@Observable
final class TripWeather {
    enum Source {
        case forecast, typical, cached
        var label: LocalizedStringKey {
            switch self { case .forecast: "Forecast"; case .typical: "Typical"; case .cached: "Cached" }
        }
    }

    struct Entry {
        var report: WeatherReport
        var source: Source
    }

    private(set) var byStop: [UUID: Entry] = [:]
    private(set) var isLoading = false
    private var loadedKey: String?

    func load(for trip: Trip) async {
        guard trip.phase() != .past else { return }
        let stops = trip.liveStops.filter { $0.lat != nil && $0.lon != nil }
        let key = stops.map { "\($0.id)\($0.lat ?? 0)\($0.lon ?? 0)" }.joined() + "\(trip.startDate?.timeIntervalSince1970 ?? 0)"
        guard key != loadedKey, !stops.isEmpty else { return }
        loadedKey = key
        isLoading = true
        defer { isLoading = false }
        let service = WeatherService.shared
        let soon = trip.startDate.map { $0.timeIntervalSinceNow < 14 * 86400 } ?? true
        for stop in stops {
            guard let lat = stop.lat, let lon = stop.lon else { continue }
            if byStop[stop.id] == nil, let cached = service.cached(lat: lat, lon: lon) {
                byStop[stop.id] = Entry(report: cached, source: .cached)
            }
            do {
                let report: WeatherReport
                if soon || !SyncEngine.shared.isEnabled {
                    report = try await service.report(lat: lat, lon: lon)
                } else {
                    report = try await service.report(lat: lat, lon: lon, start: stop.arriveDate ?? trip.startDate,
                                                      end: stop.departDate ?? trip.endDate)
                }
                byStop[stop.id] = Entry(report: report, source: report.kind == "climate" ? .typical : .forecast)
            } catch {
                // Keep whatever is cached; the label says so.
            }
        }
    }

    func day(_ key: DayKey, stop: Stop?) -> (weather: DayWeather, source: Source)? {
        guard let stop, let entry = byStop[stop.id],
              let d = entry.report.daily.first(where: { $0.date.hasPrefix(key.description) }) else { return nil }
        return (d, entry.source)
    }
}

// MARK: - Conflicts banner

struct ConflictsBanner: View {
    let conflicts: [ItineraryLogic.Conflict]
    var onSelect: (ItineraryLogic.Conflict) -> Void
    @State private var expanded = false

    private var worst: ItineraryLogic.Conflict.Severity { conflicts.map(\.severity).max() ?? .info }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(duration: 0.35)) { expanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: ConflictStyle.symbol(worst))
                        .font(.title3)
                        .foregroundStyle(ConflictStyle.color(worst))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("^[\(conflicts.count) thing](inflect: true) to check").font(.headline)
                        Text(conflicts.first?.message ?? "").font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(expanded ? nil : 1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(expanded ? "Hides the list" : "Shows every issue"))

            if expanded {
                ForEach(conflicts) { c in
                    Button { onSelect(c) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: ConflictStyle.symbol(c.severity)).foregroundStyle(ConflictStyle.color(c.severity))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.message).font(.subheadline)
                                Text(c.suggestion).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Shows the item in the plan"))
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(Lune.Space.l)
        .background(ConflictStyle.color(worst).opacity(0.1), in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lune.Radius.l, style: .continuous).strokeBorder(ConflictStyle.color(worst).opacity(0.25)))
    }
}

enum ConflictStyle {
    static func color(_ s: ItineraryLogic.Conflict.Severity) -> Color {
        switch s { case .error: Lune.danger; case .warning: Lune.warning; case .info: Lune.gold }
    }
    static func symbol(_ s: ItineraryLogic.Conflict.Severity) -> String {
        switch s { case .error: "exclamationmark.octagon.fill"; case .warning: "exclamationmark.triangle.fill"; case .info: "info.circle.fill" }
    }
}

// MARK: - Server requirement

/// Explains why an online feature needs a TripLune account and links to Profile.
struct ServerRequiredView: View {
    let feature: LocalizedStringKey
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { APIClient.shared.baseURL != nil && APIClient.shared.isSignedIn }

    var body: some View {
        ContentUnavailableView {
            Label("Sign in to continue", systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(feature)
            Text("Your trips keep working offline on this device; this part needs your TripLune account.")
        } actions: {
            Button("Open Profile") {
                dismiss()
                appState.tab = .profile
            }
            .buttonStyle(.luneProminent)
        }
    }
}
