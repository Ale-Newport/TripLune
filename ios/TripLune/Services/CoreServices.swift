import CoreLocation
import Foundation
import MapKit
import Observation
import UserNotifications

// MARK: - Location

/// When-in-use location only, requested in context (map, Today panel). Never tracked in the background.
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    static let shared = LocationService()
    private let manager = CLLocationManager()
    private(set) var location: CLLocation?
    private(set) var authorization: CLAuthorizationStatus

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    func requestIfNeeded() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        else if isAuthorized { manager.requestLocation() }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if self.isAuthorized { self.manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.location = last }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

// MARK: - Weather

nonisolated struct DayWeather: Codable, Hashable, Identifiable, Sendable {
    var date: String
    var tempMax: Double?
    var tempMin: Double?
    var precipitationProbability: Int?
    var precipitationMM: Double?
    var weatherCode: Int?
    var summary: String?
    var id: String { date }

    enum CodingKeys: String, CodingKey {
        case date, summary
        case tempMax = "temp_max_c", tempMin = "temp_min_c", precipitationProbability = "precipitation_probability"
        case precipitationMM = "precipitation_mm", weatherCode = "weather_code"
    }

    var isWet: Bool { (precipitationProbability ?? 0) >= 60 && (precipitationMM ?? 0) >= 2 || (precipitationMM ?? 0) >= 8 }
    var day: Date? { ISO8601.parse(date) }
}

nonisolated struct WeatherReport: Codable, Sendable {
    var kind: String  // forecast | climate
    var daily: [DayWeather]
    var current: CurrentWeather?
    var timezone: String?
    var attribution: String?
    var fetchedAt: Date = .now

    struct CurrentWeather: Codable, Sendable {
        var temperature: Double?
        var apparent: Double?
        var weatherCode: Int?
        var summary: String?
        var isDay: Int?
        enum CodingKeys: String, CodingKey {
            case temperature = "temperature_2m", apparent = "apparent_temperature", weatherCode = "weather_code", summary
            case isDay = "is_day"
        }
    }

    enum CodingKeys: String, CodingKey { case kind, daily, current, timezone, attribution, fetchedAt }
}

/// Weather comes from the TripLune backend (Open-Meteo); without a server it calls Open-Meteo directly (development use).
/// The last result per place is cached on disk so the Today panel still shows the forecast offline (marked as cached).
@Observable
final class WeatherService {
    static let shared = WeatherService()
    private var memory: [String: WeatherReport] = [:]

    private func key(_ lat: Double, _ lon: Double) -> String { String(format: "%.2f,%.2f", lat, lon) }
    private var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("weather")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func cached(lat: Double, lon: Double) -> WeatherReport? {
        let k = key(lat, lon)
        if let m = memory[k] { return m }
        guard let data = try? Data(contentsOf: cacheDir.appendingPathComponent(k)) else { return nil }
        return try? JSONDecoder.api.decode(WeatherReport.self, from: data)
    }

    func report(lat: Double, lon: Double, start: Date? = nil, end: Date? = nil) async throws -> WeatherReport {
        let k = key(lat, lon)
        if let m = memory[k], Date().timeIntervalSince(m.fetchedAt) < 1800, start == nil { return m }
        var report: WeatherReport
        if APIClient.shared.baseURL != nil, APIClient.shared.isSignedIn {
            var q = ["lat": String(lat), "lon": String(lon)]
            if let start { q["start"] = ISO8601.day(start) }
            if let end { q["end"] = ISO8601.day(end) }
            let json: JSON = try await APIClient.shared.send("GET", "/v1/weather", query: q)
            report = WeatherReport(kind: json["kind"]?.string ?? "forecast",
                                   daily: json["daily"]?.decode([DayWeather].self) ?? [],
                                   current: json["current"]?.decode(WeatherReport.CurrentWeather.self),
                                   timezone: json["timezone"]?.string, attribution: json["attribution"]?.string)
        } else {
            report = try await openMeteoDirect(lat: lat, lon: lon)
        }
        report.fetchedAt = .now
        if start == nil {
            memory[k] = report
            if let data = try? JSONEncoder.api.encode(report) { try? data.write(to: cacheDir.appendingPathComponent(k)) }
        }
        return report
    }

    private func openMeteoDirect(lat: Double, lon: Double) async throws -> WeatherReport {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(lat)), .init(name: "longitude", value: String(lon)),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "16"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum"),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
        ]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        let json = try JSONDecoder().decode(JSON.self, from: data)
        let d = json["daily"] ?? .null
        let times = d["time"]?.array.compactMap(\.string) ?? []
        let days = times.enumerated().map { i, t in
            DayWeather(date: t, tempMax: d["temperature_2m_max"]?[i]?.double, tempMin: d["temperature_2m_min"]?[i]?.double,
                       precipitationProbability: d["precipitation_probability_max"]?[i]?.int,
                       precipitationMM: d["precipitation_sum"]?[i]?.double, weatherCode: d["weather_code"]?[i]?.int)
        }
        return WeatherReport(kind: "forecast", daily: days, current: json["current"]?.decode(WeatherReport.CurrentWeather.self),
                             timezone: json["timezone"]?.string, attribution: "Weather data by Open-Meteo.com (CC BY 4.0)")
    }
}

// MARK: - Routing

/// Travel times from MapKit (walking, driving, transit ETA). Falls back to a labelled distance estimate.
enum RoutingService {
    enum Mode: String, CaseIterable, Sendable { case walk, transit, drive }

    static func eta(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, mode: Mode, departure: Date = .now) async -> TravelLeg {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: a.latitude, longitude: a.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: b.latitude, longitude: b.longitude), address: nil)
        request.transportType = switch mode { case .walk: .walking; case .transit: .transit; case .drive: .automobile }
        request.departureDate = departure
        if let eta = try? await MKDirections(request: request).calculateETA() {
            return TravelLeg(mode: mode.rawValue, minutes: max(1, Int((eta.expectedTravelTime / 60).rounded())),
                             meters: eta.distance, source: "mapkit")
        }
        return estimate(from: a, to: b, mode: mode)
    }

    static func route(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, mode: Mode) async -> MKRoute? {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: a.latitude, longitude: a.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: b.latitude, longitude: b.longitude), address: nil)
        request.transportType = mode == .walk ? .walking : .automobile
        return try? await MKDirections(request: request).calculate().routes.first
    }

    static func estimate(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, mode: Mode) -> TravelLeg {
        let meters = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) * 1.3
        let kmh: Double = switch mode { case .walk: 4.5; case .transit: 18; case .drive: 25 }
        let minutes = Int((meters / 1000 / kmh * 60).rounded()) + (mode == .transit ? 6 : 0)
        return TravelLeg(mode: mode.rawValue, minutes: max(1, minutes), meters: meters, source: "triplune_estimate")
    }

    static func preferredMode(meters: Double, avoidWalking: Bool = false) -> Mode {
        meters < (avoidWalking ? 600 : 1600) ? .walk : .transit
    }
}

// MARK: - Notifications

/// Local reminders derived from the itinerary (work offline, no server needed).
enum NotificationService {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    struct Preferences: Codable {
        var departures = true
        var checkIn = true
        var upcoming = true
        var weather = true
        var documents = true
        var minutesBefore = 45
        static var current: Preferences {
            get { UserDefaults.standard.data(forKey: "notificationPrefs").flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences() }
            set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "notificationPrefs") }
        }
    }

    /// Re-schedules all reminders for a trip (idempotent: identifiers are derived from event ids).
    static func reschedule(for trip: Trip) async {
        defer { Task { await TripExtraReminders.reschedule(for: trip) } }
        let center = UNUserNotificationCenter.current()
        let prefix = "trip-\(trip.id.uuidString)"
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard await authorizationStatus() == .authorized else { return }
        let prefs = Preferences.current
        let now = Date()
        for event in trip.liveEvents where event.status != .cancelled {
            guard let start = event.startAt, start > now else { continue }
            var fire: Date?
            var title = event.title
            var body = ""
            switch event.kind {
            case .flight where prefs.departures:
                fire = start.addingTimeInterval(-3 * 3600)
                title = String(localized: "Time to head to the airport")
                body = String(localized: "\(event.title) departs at \(start.formatted(date: .omitted, time: .shortened)). Allow time for security.")
                if prefs.checkIn {
                    schedule(center, id: "\(prefix)-\(event.id)-checkin", at: start.addingTimeInterval(-24 * 3600),
                             title: String(localized: "Online check-in"), body: String(localized: "Check-in usually opens 24h before \(event.title)."))
                }
            case .train where prefs.departures, .bus where prefs.departures, .ferry where prefs.departures:
                fire = start.addingTimeInterval(-TimeInterval(prefs.minutesBefore + 30) * 60)
                body = String(localized: "Departs at \(start.formatted(date: .omitted, time: .shortened))")
            case .stay where prefs.checkIn:
                fire = start.addingTimeInterval(-2 * 3600)
                body = String(localized: "Check-in from \(start.formatted(date: .omitted, time: .shortened))")
            default:
                guard prefs.upcoming, event.kind != .note else { continue }
                fire = start.addingTimeInterval(-TimeInterval(prefs.minutesBefore) * 60)
                body = String(localized: "Starts at \(start.formatted(date: .omitted, time: .shortened))")
                    + (event.location.map { " · \($0.name)" } ?? "")
            }
            if let fire, fire > now {
                schedule(center, id: "\(prefix)-\(event.id)", at: fire, title: title, body: body,
                         userInfo: ["trip_id": trip.id.uuidString, "event_id": event.id.uuidString])
            }
        }
    }

    static func schedule(_ center: UNUserNotificationCenter, id: String, at date: Date, title: String, body: String,
                         userInfo: [String: String] = [:]) {
        guard date > .now else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        content.threadIdentifier = userInfo["trip_id"] ?? "triplune"
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let request = UNNotificationRequest(identifier: id, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        center.add(request)
    }
}

// MARK: - Currency

/// ECB reference rates (via backend or Frankfurter directly), cached for offline conversion with their date.
@Observable
final class CurrencyService {
    static let shared = CurrencyService()
    private(set) var tables: [String: (date: String, rates: [String: Double])] = [:]

    private var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("fx.json")
    }

    init() {
        if let data = try? Data(contentsOf: cacheURL), let json = try? JSONDecoder().decode([String: JSON].self, from: data) {
            for (base, t) in json {
                let rates = t["rates"]?.object.compactMapValues(\.double) ?? [:]
                tables[base] = (t["date"]?.string ?? "", rates)
            }
        }
    }

    func rates(base: String) async throws -> (date: String, rates: [String: Double]) {
        if let t = tables[base], t.date == ISO8601.day(.now) || !Connectivity.shared.isOnline { return t }
        let json: JSON
        if APIClient.shared.baseURL != nil, APIClient.shared.isSignedIn {
            json = try await APIClient.shared.send("GET", "/v1/fx/rates", query: ["base": base])
        } else {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "https://api.frankfurter.dev/v1/latest?base=\(base)")!)
            json = try JSONDecoder().decode(JSON.self, from: data)
        }
        var rates = json["rates"]?.object.compactMapValues(\.double) ?? [:]
        rates[base] = 1
        let table = (json["date"]?.string ?? "", rates)
        tables[base] = table
        persist()
        return table
    }

    func convert(_ amount: Double, from: String, to: String) async -> (value: Double, rateDate: String)? {
        if from == to { return (amount, "") }
        if let t = try? await rates(base: from), let r = t.rates[to] { return (amount * r, t.date) }
        if let t = tables[from], let r = t.rates[to] { return (amount * r, t.date) }
        return nil
    }

    /// Synchronous conversion from cached tables only (for list rendering).
    func convertCached(_ amount: Double, from: String, to: String) -> Double? {
        if from == to { return amount }
        if let r = tables[from]?.rates[to] { return amount * r }
        if let r = tables[to]?.rates[from], r > 0 { return amount / r }
        return nil
    }

    private func persist() {
        let json = tables.mapValues { JSON.object(["date": .string($0.date), "rates": .object($0.rates.mapValues { .number($0) })]) }
        try? JSONEncoder().encode(json).write(to: cacheURL)
    }
}
