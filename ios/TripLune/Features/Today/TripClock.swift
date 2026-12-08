import Foundation
import MapKit
import Observation
import SwiftData

/// Time-zone aware "where and when" helpers for a trip: the stop you're at, its time zone, today's window and
/// formatting in local time. Event times are absolute instants; they're always *displayed* in the place's time zone.
enum TripClock {
    /// The stop the traveller is at on `date` (by arrive/depart days). On a transfer day the arriving stop wins.
    /// Falls back to the first stop before the trip, the last one after it, or the first stop for undated stops.
    static func stop(at date: Date = .now, in trip: Trip) -> Stop? {
        let stops = trip.liveStops
        guard !stops.isEmpty else { return nil }
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        let containing = stops.filter { stop in
            guard let a = stop.arriveDate else { return false }
            let d = stop.departDate ?? a
            return cal.startOfDay(for: a) <= day && day <= cal.startOfDay(for: d)
        }
        if let last = containing.last { return last }
        let dated = stops.filter { $0.arriveDate != nil }
        if let first = dated.first, let a = first.arriveDate, day < cal.startOfDay(for: a) { return first }
        if let last = dated.last, let d = last.departDate ?? last.arriveDate, day > cal.startOfDay(for: d) { return last }
        return stops.first
    }

    /// Time zone for an instant in the trip: the event's own zone, then the stop's, then any stop's, then the device's.
    static func zone(for date: Date?, event: TripEvent? = nil, in trip: Trip) -> TimeZone {
        if let tz = event?.timezone.flatMap(TimeZone.init(identifier:)) { return tz }
        if let tz = stop(at: date ?? .now, in: trip)?.timezone.flatMap(TimeZone.init(identifier:)) { return tz }
        if let tz = trip.liveStops.lazy.compactMap({ $0.timezone.flatMap(TimeZone.init(identifier:)) }).first { return tz }
        return .current
    }

    /// The calendar day containing `date` in `tz`.
    nonisolated static func dayBounds(of date: Date, in tz: TimeZone) -> DateInterval {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let start = cal.startOfDay(for: date)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return DateInterval(start: start, end: end)
    }

    /// An instant at `hour:minute` on the day of `date` in `tz`.
    nonisolated static func at(hour: Int, minute: Int = 0, on date: Date, in tz: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    /// "yyyy-MM-dd" of `date` in `tz` (matches weather day keys).
    nonisolated static func dayKey(_ date: Date, in tz: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    nonisolated static func time(_ date: Date, in tz: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = tz
        return date.formatted(style)
    }

    nonisolated static func dayTime(_ date: Date, in tz: TimeZone) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated).hour().minute()
        style.timeZone = tz
        return date.formatted(style)
    }

    nonisolated static func day(_ date: Date, in tz: TimeZone) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        style.timeZone = tz
        return date.formatted(style)
    }

    /// Short zone label ("GMT+1", "WET") shown when a place's time differs from the device.
    nonisolated static func zoneLabel(_ tz: TimeZone, at date: Date = .now) -> String {
        tz.abbreviation(for: date) ?? tz.identifier
    }

    nonisolated static func differsFromDevice(_ tz: TimeZone, at date: Date = .now) -> Bool {
        tz.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date)
    }

    /// "2 h ahead", "1 h 30 min behind", "same time" — `tz` relative to `reference`.
    nonisolated static func offsetDescription(_ tz: TimeZone, relativeTo reference: TimeZone, at date: Date = .now) -> String {
        let diff = tz.secondsFromGMT(for: date) - reference.secondsFromGMT(for: date)
        if diff == 0 { return String(localized: "Same time") }
        let minutes = abs(diff) / 60
        let text = minutes % 60 == 0
            ? String(localized: "\(minutes / 60) h")
            : String(localized: "\(minutes / 60) h \(minutes % 60) min")
        return diff > 0 ? String(localized: "\(text) ahead") : String(localized: "\(text) behind")
    }

    /// Duration like "2 h 30 min".
    nonisolated static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return minutes % 60 == 0 ? String(localized: "\(minutes / 60) h") : String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }
}

/// Resolves the traveller's home time zone from their profile's home coordinates (MapKit reverse geocoding),
/// cached so it works offline afterwards. `nil` when the profile has no home location.
@Observable
final class HomeZoneResolver {
    static let shared = HomeZoneResolver()
    private(set) var zone: TimeZone?
    private var resolvedKey: String?

    init() {
        if let id = UserDefaults.standard.string(forKey: "homeTimeZoneID") { zone = TimeZone(identifier: id) }
        resolvedKey = UserDefaults.standard.string(forKey: "homeTimeZoneKey")
    }

    func resolve(lat: Double?, lon: Double?) async {
        guard let lat, let lon else { return }
        let key = String(format: "%.2f,%.2f", lat, lon)
        if key == resolvedKey, zone != nil { return }
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: lat, longitude: lon)),
              let items = try? await request.mapItems, let tz = items.first?.timeZone else { return }
        zone = tz
        resolvedKey = key
        UserDefaults.standard.set(tz.identifier, forKey: "homeTimeZoneID")
        UserDefaults.standard.set(key, forKey: "homeTimeZoneKey")
    }
}
