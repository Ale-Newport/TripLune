import CoreLocation
import CoreTransferable
import EventKit
import SwiftUI
import UniformTypeIdentifiers

/// Export the itinerary to Apple Calendar (write-only access: TripLune never reads the user's calendars) or as a
/// standard .ics file for any calendar app.
enum TripCalendarExport {
    enum ExportError: LocalizedError {
        case denied, noCalendar
        var errorDescription: String? {
            switch self {
            case .denied: String(localized: "TripLune isn't allowed to add events. You can change this in Settings › Privacy & Security › Calendars.")
            case .noCalendar: String(localized: "There's no calendar to add events to.")
            }
        }
    }

    static func exportable(_ trip: Trip) -> [TripEvent] {
        trip.liveEvents.filter { $0.startAt != nil && $0.status != .cancelled }
    }

    static func exportableCount(_ trip: Trip) -> Int { exportable(trip).count }

    private static func key(_ trip: Trip) -> String { "calendarExport.\(trip.id.uuidString)" }

    static func lastExport(for trip: Trip) -> Date? { UserDefaults.standard.object(forKey: key(trip)) as? Date }

    static func addToCalendar(_ trip: Trip) async throws -> Int {
        let store = EKEventStore()
        let granted = try await requestAccess(store)
        guard granted else { throw ExportError.denied }
        guard let calendar = store.defaultCalendarForNewEvents else { throw ExportError.noCalendar }
        var count = 0
        for e in exportable(trip) {
            guard let start = e.startAt else { continue }
            let event = EKEvent(eventStore: store)
            event.title = e.title
            event.startDate = start
            event.endDate = max(e.effectiveEnd ?? start, start.addingTimeInterval(60))
            event.isAllDay = e.allDay
            if !e.allDay { event.timeZone = e.timeZone }
            if let place = e.location {
                event.location = [place.name, place.address].compactMap { $0 }.joined(separator: ", ")
                if let lat = place.lat, let lon = place.lon {
                    let structured = EKStructuredLocation(title: place.name)
                    structured.geoLocation = CLLocation(latitude: lat, longitude: lon)
                    event.structuredLocation = structured
                }
            }
            event.notes = notes(for: e, trip: trip)
            if let link = e.links.first.flatMap({ URL(string: $0.url) }) { event.url = link }
            event.calendar = calendar
            try store.save(event, span: .thisEvent, commit: false)
            count += 1
        }
        try store.commit()
        UserDefaults.standard.set(Date(), forKey: key(trip))
        return count
    }

    private static func requestAccess(_ store: EKEventStore) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            store.requestWriteOnlyAccessToEvents { @Sendable granted, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: granted) }
            }
        }
    }

    static func notes(for e: TripEvent, trip: Trip) -> String {
        var parts: [String] = []
        if !e.details.isEmpty { parts.append(e.details) }
        if !e.notes.isEmpty { parts.append(e.notes) }
        if let code = e.confirmationCode, !code.isEmpty { parts.append(String(localized: "Confirmation: \(code)")) }
        parts.append(String(localized: "From your TripLune trip “\(trip.title)”."))
        return parts.joined(separator: "\n\n")
    }

    static func icsFile(for trip: Trip) -> TripICSFile {
        let events = exportable(trip).compactMap { e -> ItineraryLogic.ICSEvent? in
            guard let start = e.startAt else { return nil }
            let place = e.location.map { [$0.name, $0.address].compactMap { $0 }.joined(separator: ", ") }
            return ItineraryLogic.ICSEvent(uid: "\(e.id.uuidString)@triplune", title: e.title, start: start,
                                           end: e.effectiveEnd ?? start.addingTimeInterval(3600), allDay: e.allDay,
                                           timeZone: e.timeZone, location: place, point: TripsUI.point(e.location),
                                           notes: notes(for: e, trip: trip), url: e.links.first?.url)
        }
        let safeName = trip.title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return TripICSFile(fileName: "\(safeName.isEmpty ? "Trip" : safeName).ics",
                           text: ItineraryLogic.ics(name: trip.title, events: events))
    }
}

nonisolated struct TripICSFile: Transferable, Sendable {
    let fileName: String
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .calendarEvent) { file in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(file.fileName)
            try Data(file.text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
