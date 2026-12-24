import Foundation
import SwiftData

/// Demo content for previews, UI tests and the explicit "Try a demo trip" action. Every demo trip is titled
/// "Demo · …" and carries a note saying so; it contains real places but no prices or bookings.
enum DemoData {
    static let marker = "This is a demo trip created by TripLune so you can explore the app. Delete it any time."

    @discardableResult
    static func seed(into context: ModelContext, markOnboarded: Bool = false, startingIn days: Int = 12) -> Trip {
        if markOnboarded {
            let p = Store.profile(in: context)
            p.onboardingCompleted = true
            if p.displayName.isEmpty { p.displayName = "Alex" }
            p.homeCity = p.homeCity ?? "London"
        }
        let cal = Calendar.current
        let start = cal.startOfDay(for: cal.date(byAdding: .day, value: days, to: .now)!)
        let end = cal.date(byAdding: .day, value: 3, to: start)!
        let trip = Trip(title: String(localized: "Demo · Lisbon long weekend"), startDate: start, endDate: end, currency: "EUR")
        trip.notes = marker
        trip.kindRaw = "city_break"
        trip.originName = "London"
        trip.originLat = 51.5072
        trip.originLon = -0.1276
        trip.budgetTotal = 900
        trip.themeHue = 0.04
        context.insert(trip)
        let lisbon = Stop(name: "Lisbon", position: 0, lat: 38.7223, lon: -9.1393, countryCode: "PT", timezone: "Europe/Lisbon")
        lisbon.arriveDate = start
        lisbon.departDate = end
        lisbon.trip = trip
        context.insert(lisbon)
        let me = Traveler(name: Store.profile(in: context).displayName.isEmpty ? "Me" : Store.profile(in: context).displayName,
                          emoji: "🧳", isMe: true)
        let friend = Traveler(name: "Sam", emoji: "🌞")
        for t in [me, friend] { t.trip = trip; context.insert(t) }

        let tz = TimeZone(identifier: "Europe/Lisbon")!
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            var c = cal.dateComponents(in: tz, from: cal.date(byAdding: .day, value: day, to: start)!)
            c.hour = hour; c.minute = minute; c.second = 0
            return cal.date(from: c)!
        }
        let items: [(EventKind, String, Int, Int, Int, Int, Double, Double, Bool?)] = [
            (.flight, "Flight London → Lisbon", 0, 8, 0, 165, 51.4700, -0.4543, nil),
            (.stay, "Stay in Alfama (to choose)", 0, 15, 0, 3 * 24 * 60 - 240, 38.7114, -9.1300, true),
            (.activity, "Miradouro de Santa Luzia", 0, 17, 30, 45, 38.7117, -9.1303, false),
            (.restaurant, "Dinner in Alfama", 0, 20, 0, 90, 38.7110, -9.1320, true),
            (.activity, "Jerónimos Monastery", 1, 10, 0, 120, 38.6979, -9.2068, true),
            (.activity, "Belém Tower", 1, 12, 30, 60, 38.6916, -9.2160, false),
            (.restaurant, "Pastéis de Belém", 1, 13, 45, 45, 38.6975, -9.2032, true),
            (.activity, "LX Factory", 1, 16, 0, 90, 38.7036, -9.1786, false),
            (.tour, "Tram 28 ride", 2, 10, 0, 60, 38.7139, -9.1334, true),
            (.activity, "Castelo de São Jorge", 2, 11, 30, 120, 38.7139, -9.1335, false),
            (.restaurant, "Time Out Market", 2, 14, 0, 75, 38.7068, -9.1458, true),
            (.flight, "Flight Lisbon → London", 3, 18, 30, 160, 38.7742, -9.1342, nil),
        ]
        for (kind, title, day, h, m, minutes, lat, lon, indoor) in items {
            let start = at(day, h, m)
            let e = TripEvent(kind: kind, title: title, startAt: start, endAt: start.addingTimeInterval(TimeInterval(minutes * 60)),
                              location: PlaceRef(name: title.replacingOccurrences(of: "Flight ", with: ""), lat: lat, lon: lon),
                              status: kind == .flight ? .pending : .proposal)
            e.timezone = "Europe/Lisbon"
            e.indoor = indoor
            e.stopID = lisbon.id
            e.flexibility = kind == .flight ? .fixed : .flexible
            e.trip = trip
            context.insert(e)
        }
        let packing = ["Passport", "Phone charger", "Comfortable walking shoes", "Light jacket", "Sunglasses", "Travel adapter (type F)"]
        for (i, title) in packing.enumerated() {
            let item = ChecklistItem(list: "packing", title: title, category: i < 2 ? "Essentials" : "Clothes", position: i)
            item.trip = trip
            context.insert(item)
        }
        context.saveQuietly()
        return trip
    }
}
