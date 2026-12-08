import Foundation

/// Pure, testable logic for memories: distances, auto-organisation of photos and trip statistics.
/// Locations are never invented: photos without GPS stay unplaced.
nonisolated enum MemoryGeo {
    /// Great-circle distance in metres (haversine, mean Earth radius).
    static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r = 6_371_008.8
        let p1 = aLat * .pi / 180, p2 = bLat * .pi / 180
        let dp = (bLat - aLat) * .pi / 180, dl = (bLon - aLon) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(sqrt(h), sqrt(max(0, 1 - h)))
    }

    /// Total length of a path through the given coordinates, in metres.
    static func pathLength(_ points: [(lat: Double, lon: Double)]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0.lat, $1.0.lon, $1.1.lat, $1.1.lon) }
    }
}

nonisolated struct MemoryStopInfo: Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var lat: Double?
    var lon: Double?
    var countryCode: String?
    var position: Int = 0
}

nonisolated struct MemoryEventInfo: Hashable, Sendable, Identifiable {
    var id: UUID
    var title: String
    var kind: String
    var start: Date?
    var end: Date?
    var lat: Double?
    var lon: Double?
    var endLat: Double?
    var endLon: Double?
    var stopID: UUID?
    var cancelled = false
}

nonisolated struct MemoryPhotoInfo: Hashable, Sendable, Identifiable {
    var id: UUID
    var takenAt: Date?
    var lat: Double?
    var lon: Double?
}

nonisolated enum MemoryOrganizer {
    /// A photo belongs to an event when it was taken during it (± slack) less than this far away.
    static let eventRadius: Double = 1_000
    static let eventSlack: TimeInterval = 15 * 60
    /// Nearest stop, but only within a sane radius (a photo at home isn't "in" the first city).
    static let stopRadius: Double = 150_000

    nonisolated struct Placement: Hashable, Sendable {
        var stopID: UUID?
        var eventID: UUID?
        var placeName: String?
    }

    static func nearestStop(lat: Double, lon: Double, stops: [MemoryStopInfo]) -> MemoryStopInfo? {
        stops.compactMap { s -> (MemoryStopInfo, Double)? in
            guard let sl = s.lat, let so = s.lon else { return nil }
            return (s, MemoryGeo.distance(lat, lon, sl, so))
        }
        .filter { $0.1 <= stopRadius }
        .min { $0.1 < $1.1 }?.0
    }

    static func matchEvent(takenAt: Date, lat: Double, lon: Double, events: [MemoryEventInfo]) -> MemoryEventInfo? {
        events.compactMap { e -> (MemoryEventInfo, Double)? in
            guard !e.cancelled, let start = e.start, let el = e.lat, let eo = e.lon else { return nil }
            let end = e.end ?? start.addingTimeInterval(3600)
            guard takenAt >= start.addingTimeInterval(-eventSlack), takenAt <= end.addingTimeInterval(eventSlack) else { return nil }
            let d = MemoryGeo.distance(lat, lon, el, eo)
            return d < eventRadius ? (e, d) : nil
        }
        .min { $0.1 < $1.1 }?.0
    }

    /// Automatic placement. Without GPS a photo is never placed (no guessing from the itinerary).
    static func place(_ photo: MemoryPhotoInfo, stops: [MemoryStopInfo], events: [MemoryEventInfo]) -> Placement {
        guard let lat = photo.lat, let lon = photo.lon else { return Placement() }
        let stop = nearestStop(lat: lat, lon: lon, stops: stops)
        let event = photo.takenAt.flatMap { matchEvent(takenAt: $0, lat: lat, lon: lon, events: events) }
        return Placement(stopID: stop?.id, eventID: event?.id, placeName: event?.title ?? stop?.name)
    }

    /// Photos per calendar day (sorted), plus undated photos.
    static func groupByDay(_ photos: [MemoryPhotoInfo], calendar: Calendar) -> (days: [(day: Date, photos: [MemoryPhotoInfo])], undated: [MemoryPhotoInfo]) {
        var byDay: [Date: [MemoryPhotoInfo]] = [:]
        var undated: [MemoryPhotoInfo] = []
        for p in photos {
            if let t = p.takenAt { byDay[calendar.startOfDay(for: t), default: []].append(p) } else { undated.append(p) }
        }
        let days = byDay.sorted { $0.key < $1.key }.map { (day: $0.key, photos: $0.value.sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }) }
        return (days, undated)
    }

    /// Evenly spread pick of up to `limit` items, favourites first (used for the recap and collage).
    static func pick<T>(_ items: [T], limit: Int, isFavorite: (T) -> Bool) -> [T] {
        guard items.count > limit else { return items }
        let favs = items.enumerated().filter { isFavorite($0.element) }
        var chosen = Set(favs.prefix(limit).map(\.offset))
        let rest = items.indices.filter { !chosen.contains($0) }
        let needed = limit - chosen.count
        if needed > 0, !rest.isEmpty {
            let step = Double(rest.count) / Double(needed)
            for i in 0..<needed { chosen.insert(rest[min(rest.count - 1, Int(Double(i) * step + step / 2))]) }
        }
        return chosen.sorted().map { items[$0] }
    }
}

nonisolated struct MemoryTripStats: Hashable, Sendable {
    var days = 0
    var cities = 0
    var countries = 0
    var kmBetweenStops: Double = 0
    var kmBetweenEvents: Double = 0
    var photos = 0
    var flights = 0
    var trains = 0
    var journalEntries = 0
}

nonisolated enum MemoryStats {
    /// - Parameters:
    ///   - origin: optional start point (home city) prepended to the stop route.
    static func compute(days: Int, origin: (lat: Double, lon: Double)?, stops: [MemoryStopInfo], events: [MemoryEventInfo],
                        photos: Int, journalEntries: Int) -> MemoryTripStats {
        var s = MemoryTripStats()
        s.days = days
        let names = Set(stops.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
        s.cities = names.count
        s.countries = Set(stops.compactMap { $0.countryCode?.uppercased() }.filter { $0.count == 2 }).count
        var route: [(lat: Double, lon: Double)] = origin.map { [$0] } ?? []
        route += stops.sorted { $0.position < $1.position }.compactMap { s in s.lat.flatMap { lat in s.lon.map { (lat: lat, lon: $0) } } }
        s.kmBetweenStops = MemoryGeo.pathLength(route) / 1000
        let live = events.filter { !$0.cancelled }
        var path: [(lat: Double, lon: Double)] = []
        for e in live.sorted(by: { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }) where e.start != nil {
            if let lat = e.lat, let lon = e.lon { path.append((lat, lon)) }
            if let lat = e.endLat, let lon = e.endLon { path.append((lat, lon)) }
        }
        s.kmBetweenEvents = MemoryGeo.pathLength(path) / 1000
        s.photos = photos
        s.flights = live.filter { $0.kind == "flight" }.count
        s.trains = live.filter { $0.kind == "train" }.count
        s.journalEntries = journalEntries
        return s
    }
}

/// Bridges SwiftData models to the pure logic above.
enum MemoryModelBridge {
    static func stops(_ trip: Trip) -> [MemoryStopInfo] {
        trip.liveStops.map { MemoryStopInfo(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon, countryCode: $0.countryCode, position: $0.position) }
    }

    static func events(_ trip: Trip) -> [MemoryEventInfo] {
        trip.liveEvents.map {
            MemoryEventInfo(id: $0.id, title: $0.title, kind: $0.kindRaw, start: $0.startAt, end: $0.effectiveEnd,
                            lat: $0.location?.lat, lon: $0.location?.lon, endLat: $0.endLocation?.lat, endLon: $0.endLocation?.lon,
                            stopID: $0.stopID, cancelled: $0.status == .cancelled)
        }
    }

    static func stats(_ trip: Trip, includeOrigin: Bool = true) -> MemoryTripStats {
        let origin: (lat: Double, lon: Double)? = includeOrigin ? trip.originLat.flatMap { lat in trip.originLon.map { (lat: lat, lon: $0) } } : nil
        return MemoryStats.compute(days: trip.days.count, origin: origin, stops: stops(trip), events: events(trip),
                                   photos: trip.photos.filter { !$0.isHidden }.count, journalEntries: trip.journal.count)
    }

    /// Re-run automatic placement for every photo the user hasn't placed by hand.
    static func organise(_ trip: Trip) {
        let stops = stops(trip), events = events(trip)
        for p in trip.photos where p.locationSource != "manual" {
            let placement = MemoryOrganizer.place(MemoryPhotoInfo(id: p.id, takenAt: p.takenAt, lat: p.lat, lon: p.lon),
                                                  stops: stops, events: events)
            if p.stopID != placement.stopID { p.stopID = placement.stopID }
            if p.eventID != placement.eventID { p.eventID = placement.eventID }
            if p.placeName != placement.placeName { p.placeName = placement.placeName }
        }
    }

    /// Time zone used to group a trip's moments into days (the first stop's, else the device's).
    static func calendar(for trip: Trip) -> Calendar {
        var cal = Calendar.current
        if let tz = trip.liveStops.compactMap({ $0.timezone.flatMap(TimeZone.init(identifier:)) }).first { cal.timeZone = tz }
        return cal
    }

    /// Facts sent to the assistant for "Write my story" (only what the user recorded).
    static func storyPrompt(_ trip: Trip) -> String {
        let cal = calendar(for: trip)
        var lines: [String] = []
        lines.append("Write a warm, vivid first-person travel story (about 350–500 words) of my trip “\(trip.title)”. Use only the facts below; don't invent places, people or events. Keep it in English, with short paragraphs and a title.")
        if let s = trip.startDate {
            lines.append("Dates: \(s.formatted(date: .long, time: .omitted))" + (trip.endDate.map { " – \($0.formatted(date: .long, time: .omitted))" } ?? ""))
        }
        let stops = trip.liveStops.map(\.name)
        if !stops.isEmpty { lines.append("Route: \(stops.joined(separator: " → "))") }
        let companions = trip.liveTravelers.filter { !$0.isMe }.map(\.name)
        if !companions.isEmpty { lines.append("Travelling with: \(companions.joined(separator: ", "))") }
        let byDay = Dictionary(grouping: trip.liveEvents.filter { $0.status != .cancelled && $0.startAt != nil }) { cal.startOfDay(for: $0.startAt!) }
        for (i, day) in byDay.keys.sorted().enumerated() {
            let items = byDay[day]!.map { e in e.title + (e.location?.name.isEmpty == false && e.location?.name != e.title ? " (\(e.location!.name))" : "") }
            lines.append("Day \(i + 1) (\(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))): \(items.joined(separator: "; "))")
        }
        let journal = trip.journal.filter { $0.kindRaw != "story" }.sorted { $0.date < $1.date }
        for j in journal.prefix(40) {
            var parts: [String] = [MemoryJournalKind(raw: j.kindRaw).englishName]
            if !j.title.isEmpty { parts.append(j.title) }
            if !j.text.isEmpty { parts.append(String(j.text.prefix(400))) }
            if let place = j.placeName, !place.isEmpty { parts.append("at \(place)") }
            if let r = j.rating { parts.append("rated \(r)/5") }
            if let m = j.mood { parts.append("mood \(m)") }
            lines.append("Journal (\(j.date.formatted(date: .abbreviated, time: .omitted))): " + parts.joined(separator: " — "))
        }
        let photos = trip.photos.filter { !$0.isHidden }
        let byPlace = Dictionary(grouping: photos.compactMap(\.placeName), by: { $0 }).mapValues(\.count).sorted { $0.value > $1.value }
        if !byPlace.isEmpty {
            lines.append("Photos taken: \(photos.count), most at " + byPlace.prefix(6).map { "\($0.key) (\($0.value))" }.joined(separator: ", "))
        }
        let captions = photos.compactMap(\.caption).filter { !$0.isEmpty }
        if !captions.isEmpty { lines.append("Photo captions: " + captions.prefix(15).joined(separator: "; ")) }
        let stats = stats(trip, includeOrigin: false)
        lines.append("Stats: \(stats.days) days, \(stats.cities) cities, \(Int(stats.kmBetweenStops.rounded())) km between stops, \(stats.flights) flights, \(stats.trains) trains.")
        return lines.joined(separator: "\n")
    }
}

/// Journal entry kinds stored in `JournalEntry.kindRaw`.
enum MemoryJournalKind: String, CaseIterable, Identifiable {
    case note, moment, restaurant, anecdote, return_to, voice, story
    var id: String { rawValue }

    init(raw: String) { self = MemoryJournalKind(rawValue: raw) ?? .note }

    static var editable: [MemoryJournalKind] { [.note, .moment, .restaurant, .anecdote, .return_to, .voice] }

    var label: LocalizedStringResource {
        switch self {
        case .note: "Note"; case .moment: "Favourite moment"; case .restaurant: "Restaurant tip"
        case .anecdote: "Anecdote"; case .return_to: "Place to return"; case .voice: "Voice note"; case .story: "Story"
        }
    }

    var englishName: String {
        switch self {
        case .note: "Note"; case .moment: "Favourite moment"; case .restaurant: "Restaurant recommendation"
        case .anecdote: "Anecdote"; case .return_to: "Place to return to"; case .voice: "Voice note"; case .story: "Story"
        }
    }

    var symbol: String {
        switch self {
        case .note: "note.text"; case .moment: "heart.fill"; case .restaurant: "fork.knife"
        case .anecdote: "quote.bubble.fill"; case .return_to: "arrow.uturn.backward.circle.fill"; case .voice: "waveform"
        case .story: "book.fill"
        }
    }
}
