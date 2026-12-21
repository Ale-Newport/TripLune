import SwiftData
import SwiftUI
import UserNotifications

/// Notification permission + preferences. Changes re-schedule reminders for every current trip (all local; no server).
struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Query private var trips: [Trip]

    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var prefs = NotificationService.Preferences.current
    @State private var rescheduling = false
    @State private var lastRescheduled: Date?

    private let minuteChoices = [15, 30, 45, 60, 90, 120]

    var body: some View {
        Form {
            Section {
                HStack(spacing: Lune.Space.m) {
                    Image(systemName: statusSymbol)
                        .font(.title2)
                        .foregroundStyle(statusColor)
                        .frame(width: 36)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle).font(.headline)
                        Text(statusDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                switch status {
                case .notDetermined:
                    Button("Allow notifications") {
                        Task {
                            _ = await NotificationService.requestPermission()
                            await refreshStatus()
                            await rescheduleAll()
                        }
                    }
                case .denied:
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                default:
                    EmptyView()
                }
            }

            Section {
                Toggle(isOn: $prefs.departures) {
                    Label("Departures", systemImage: "airplane.departure")
                }
                Toggle(isOn: $prefs.checkIn) {
                    Label("Check-in reminders", systemImage: "person.badge.clock")
                }
                Toggle(isOn: $prefs.upcoming) {
                    Label("Upcoming plans", systemImage: "calendar.badge.clock")
                }
                Picker(selection: $prefs.minutesBefore) {
                    ForEach(minuteChoices, id: \.self) { m in Text(TripClock.duration(TimeInterval(m * 60))).tag(m) }
                } label: {
                    Label("Remind me before", systemImage: "timer")
                }
                .disabled(!prefs.upcoming && !prefs.departures)
            } header: {
                Text("Itinerary")
            } footer: {
                Text("Flights: 3 h before departure and when online check-in usually opens (24 h before). Trains, buses and ferries: your reminder time plus 30 min. Stays: 2 h before check-in.")
            }

            Section {
                Toggle(isOn: $prefs.weather) {
                    Label("Rain alerts", systemImage: "cloud.rain")
                }
                Toggle(isOn: $prefs.documents) {
                    Label("Tickets & documents", systemImage: "doc.on.doc")
                }
            } header: {
                Text("Helpful extras")
            } footer: {
                Text("Rain alerts arrive at 7:30 local time on wet days, based on the latest forecast TripLune downloaded. Ticket reminders arrive the day before a journey and say whether its ticket is saved offline.")
            }

            Section {
                Button {
                    Task { await rescheduleAll() }
                } label: {
                    HStack {
                        Label("Update reminders now", systemImage: "arrow.clockwise")
                        Spacer()
                        if rescheduling { ProgressView() }
                    }
                }
                .disabled(rescheduling || status == .denied)
            } footer: {
                if let lastRescheduled {
                    Text("Updated \(lastRescheduled.formatted(.relative(presentation: .named))). Reminders are scheduled on this iPhone and work offline.")
                } else {
                    Text("Reminders are scheduled on this iPhone and work offline.")
                }
            }
        }
        .navigationTitle("Notifications")
        .task { await refreshStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshStatus() } }
        }
        .onChange(of: signature) {
            NotificationService.Preferences.current = prefs
            Task { await rescheduleAll() }
        }
    }

    /// Changes whenever any preference changes (Preferences itself isn't Equatable).
    private var signature: [Int] {
        [prefs.departures, prefs.checkIn, prefs.upcoming, prefs.weather, prefs.documents].map { $0 ? 1 : 0 } + [prefs.minutesBefore]
    }

    private var statusTitle: LocalizedStringKey {
        switch status {
        case .authorized: "Notifications are on"
        case .provisional, .ephemeral: "Delivered quietly"
        case .denied: "Notifications are off"
        default: "Not set up yet"
        }
    }

    private var statusDetail: LocalizedStringKey {
        switch status {
        case .authorized: "TripLune can remind you about departures, check-ins and plans."
        case .provisional, .ephemeral: "Reminders appear in Notification Centre without sound."
        case .denied: "Turn them on in Settings to get departure and check-in reminders."
        default: "Allow notifications to get reminders before departures and plans."
        }
    }

    private var statusSymbol: String {
        switch status {
        case .authorized, .provisional, .ephemeral: "bell.badge.fill"
        case .denied: "bell.slash.fill"
        default: "bell"
        }
    }

    private var statusColor: Color {
        switch status {
        case .authorized, .provisional, .ephemeral: Lune.lagoon
        case .denied: Lune.danger
        default: .secondary
        }
    }

    private func refreshStatus() async {
        status = await NotificationService.authorizationStatus()
    }

    private func rescheduleAll() async {
        rescheduling = true
        defer { rescheduling = false }
        for trip in trips where !trip.isRemoved && trip.phase() != .past {
            await NotificationService.reschedule(for: trip)
            await TripExtraReminders.reschedule(for: trip)
        }
        lastRescheduled = .now
    }
}

/// Reminders the itinerary scheduler doesn't cover: rain on trip days (from the cached forecast) and "tickets ready?"
/// the day before journeys. Identifiers are prefixed per trip so re-scheduling is idempotent.
enum TripExtraReminders {
    static func reschedule(for trip: Trip) async {
        let center = UNUserNotificationCenter.current()
        let prefix = "tlx-\(trip.id.uuidString)"
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard !trip.isRemoved, await NotificationService.authorizationStatus() == .authorized else { return }
        let prefs = NotificationService.Preferences.current
        let now = Date()

        if prefs.documents {
            let journeys: Set<EventKind> = [.flight, .train, .bus, .ferry, .cruise]
            for event in trip.liveEvents where journeys.contains(event.kind) && event.status != .cancelled {
                guard let start = event.startAt, start > now else { continue }
                let booking = BookingLinker.linkedBooking(for: event, in: trip)
                let docs = BookingLinker.documents(for: BookableEntry(booking: booking, event: event), in: trip).filter { $0.data != nil }
                let body = docs.isEmpty
                    ? String(localized: "No ticket saved for \(event.title) yet. Add it to Documents so it opens without a connection.")
                    : String(localized: "Your ticket for \(event.title) is saved offline in TripLune › Documents.")
                schedule(center, id: "\(prefix)-doc-\(event.id.uuidString)", at: start.addingTimeInterval(-24 * 3600), zone: .current,
                         title: String(localized: "Tickets ready for tomorrow?"), body: body, tripID: trip.id)
            }
        }

        if prefs.weather {
            var scheduledDays = Set<String>()
            for stop in trip.liveStops {
                guard let lat = stop.lat, let lon = stop.lon, let report = WeatherService.shared.cached(lat: lat, lon: lon),
                      report.kind == "forecast" else { continue }
                let tz = stop.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
                for day in report.daily where day.isWet {
                    guard let date = day.day, inStay(date, stop: stop, trip: trip), !scheduledDays.contains(day.date) else { continue }
                    var cal = Calendar(identifier: .gregorian)
                    cal.timeZone = tz
                    var comps = DateComponents()
                    let parts = day.date.split(separator: "-").compactMap { Int($0) }
                    guard parts.count == 3 else { continue }
                    comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]; comps.hour = 7; comps.minute = 30
                    guard let fire = cal.date(from: comps), fire > now else { continue }
                    scheduledDays.insert(day.date)
                    var detail = ""
                    if let p = day.precipitationProbability { detail += String(localized: "\(p)% chance") }
                    if let mm = day.precipitationMM, mm > 0 {
                        detail += (detail.isEmpty ? "" : ", ") + String(localized: "about \(mm.formatted(.number.precision(.fractionLength(0...1)))) mm")
                    }
                    schedule(center, id: "\(prefix)-rain-\(day.date)", at: fire, zone: tz,
                             title: String(localized: "Rain expected in \(stop.name) today"),
                             body: (detail.isEmpty ? "" : detail + ". ") + String(localized: "Open Today in TripLune for indoor ideas."),
                             tripID: trip.id)
                }
            }
        }
    }

    private static func inStay(_ dayNoonLocal: Date, stop: Stop, trip: Trip) -> Bool {
        let cal = Calendar.current
        let day = cal.startOfDay(for: dayNoonLocal)
        let start = stop.arriveDate ?? trip.startDate
        let end = stop.departDate ?? trip.endDate
        guard let start, let end else { return false }
        return cal.startOfDay(for: start) <= day && day <= cal.startOfDay(for: end)
    }

    /// Calendar trigger pinned to `zone`, so a 7:30 local alert fires at 7:30 in that place wherever the phone is.
    private static func schedule(_ center: UNUserNotificationCenter, id: String, at date: Date, zone: TimeZone, title: String,
                                 body: String, tripID: UUID) {
        guard date > .now else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = tripID.uuidString
        content.userInfo = ["trip_id": tripID.uuidString]
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        comps.timeZone = zone
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
