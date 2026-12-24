import Foundation
import SwiftUI

nonisolated enum EventKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case flight, stay, train, bus, ferry, cruise, car_rental, transfer, drive, activity, tour, restaurant, nightlife,
         shopping, rest, insurance, note, other
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .flight: "Flight"; case .stay: "Stay"; case .train: "Train"; case .bus: "Bus"; case .ferry: "Ferry"
        case .cruise: "Cruise"; case .car_rental: "Car rental"; case .transfer: "Transfer"; case .drive: "Drive"
        case .activity: "Activity"; case .tour: "Tour"; case .restaurant: "Food & drink"; case .nightlife: "Nightlife"
        case .shopping: "Shopping"; case .rest: "Free time"; case .insurance: "Insurance"; case .note: "Note"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .flight: "airplane"; case .stay: "bed.double.fill"; case .train: "tram.fill"; case .bus: "bus.fill"
        case .ferry, .cruise: "ferry.fill"; case .car_rental, .drive: "car.fill"; case .transfer: "car.side.fill"
        case .activity: "star.fill"; case .tour: "figure.walk"; case .restaurant: "fork.knife"
        case .nightlife: "music.note"; case .shopping: "bag.fill"; case .rest: "cup.and.saucer.fill"
        case .insurance: "cross.case.fill"; case .note: "note.text"; case .other: "mappin"
        }
    }

    var color: Color {
        switch self {
        // Category tiles: white symbol on a deep fill (≥ 6:1 in light mode); always paired with the symbol.
        case .flight: Color("LuneInfo")
        case .stay: Color("LuneSage")
        case .train, .bus, .ferry, .cruise, .transfer, .car_rental, .drive: Color("LuneLagoon")
        case .activity, .tour: Color("LuneCoral")
        case .restaurant: Color(red: 0.48, green: 0.23, blue: 0.36)
        case .nightlife: Color("LuneAtlas")
        case .shopping: Color("LuneGold")
        case .rest: Color("LuneSecondaryText")
        case .insurance, .note, .other: Color("LuneSecondaryText")
        }
    }

    var isTransport: Bool { [.flight, .train, .bus, .ferry, .cruise, .transfer, .drive, .car_rental].contains(self) }
    var budgetCategory: BudgetCategory {
        switch self {
        case .flight, .train, .bus, .ferry, .cruise, .car_rental, .transfer, .drive: .transport
        case .stay: .accommodation
        case .restaurant: .food
        case .activity, .tour, .nightlife: .activities
        case .shopping: .shopping
        default: .other
        }
    }
}

nonisolated enum BookingStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case proposal, selected, pending, in_progress, confirmed, cancelled
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .proposal: "Idea"; case .selected: "Selected"; case .pending: "To book"; case .in_progress: "Booking…"
        case .confirmed: "Confirmed"; case .cancelled: "Cancelled"
        }
    }
    var symbol: String {
        switch self {
        case .proposal: "lightbulb"; case .selected: "hand.thumbsup"; case .pending: "clock"
        case .in_progress: "arrow.triangle.2.circlepath"; case .confirmed: "checkmark.seal.fill"; case .cancelled: "xmark.circle"
        }
    }
    var color: Color {
        switch self {
        case .proposal: .secondary; case .selected: Lune.accent; case .pending: Lune.warning; case .in_progress: Lune.info
        case .confirmed: Lune.success; case .cancelled: Lune.danger
        }
    }
}

nonisolated enum Verification: String, Codable, Sendable {
    /// `observed`: read from the provider's page the user opened in the app ("Check live prices"), at the time shown.
    case live, cached, observed, estimate, unverified
    var label: LocalizedStringKey {
        switch self {
        case .live: "Live price"; case .cached: "Recent price"; case .observed: "Seen on site"; case .estimate: "Estimate"
        case .unverified: "Check on site"
        }
    }
    var symbol: String {
        switch self {
        case .live: "bolt.fill"; case .cached: "clock.arrow.circlepath"; case .observed: "eye.fill"; case .estimate: "function"
        case .unverified: "arrow.up.right.square"
        }
    }
    var color: Color {
        switch self {
        case .live: Lune.success; case .cached: Lune.info; case .observed: Lune.info; case .estimate: Lune.warning; case .unverified: .secondary
        }
    }
}

/// Travel Evidence Protocol level for a price (backend `app/services/evidence.py`), evaluated by the server when sent.
nonisolated enum EvidenceLevel: String, Codable, Sendable {
    case booked, quoteConfirmed = "quote_confirmed", availabilityVerified = "availability_verified"
    case priceChecked = "price_checked", priceReported = "price_reported", observed, noPrice = "no_price"
    case planningEstimate = "planning_estimate", expired, unavailable
    /// From a provider's test environment (Duffel test mode, LiteAPI sandbox): not a real price, never in budgets.
    case sandbox

    /// Checked with a provider for these exact dates and travellers (counts as verified in budgets).
    var isVerified: Bool { [.booked, .quoteConfirmed, .availabilityVerified, .priceChecked].contains(self) }
    var label: LocalizedStringKey {
        switch self {
        case .booked: "Booked"; case .quoteConfirmed: "Price confirmed"; case .availabilityVerified: "Available"
        case .priceChecked: "Price checked"; case .priceReported: "Reported price"; case .observed: "Seen on site"
        case .noPrice: "No price"; case .planningEstimate: "Estimate"; case .expired: "Expired"; case .unavailable: "Unavailable"
        case .sandbox: "Test price"
        }
    }
    var symbol: String {
        switch self {
        case .booked: "checkmark.seal.fill"; case .quoteConfirmed, .availabilityVerified: "checkmark.shield.fill"
        case .priceChecked: "bolt.fill"; case .priceReported: "clock.arrow.circlepath"; case .observed: "eye.fill"
        case .noPrice: "questionmark.circle"; case .planningEstimate: "function"; case .expired: "hourglass.bottomhalf.filled"
        case .unavailable: "xmark.circle"; case .sandbox: "testtube.2"
        }
    }
    var color: Color {
        switch self {
        case .booked, .quoteConfirmed, .availabilityVerified, .priceChecked: Lune.success
        case .priceReported, .observed: Lune.info; case .planningEstimate: Lune.warning
        case .expired, .unavailable: Lune.danger; case .noPrice: .secondary; case .sandbox: Lune.warning
        }
    }
}

nonisolated enum Flexibility: String, Codable, CaseIterable, Sendable {
    case fixed, flexible, optional
    var label: LocalizedStringKey {
        switch self { case .fixed: "Fixed time"; case .flexible: "Flexible"; case .optional: "Optional" }
    }
}

nonisolated enum TripStatus: String, Codable, CaseIterable, Sendable {
    case idea, planning, booked, active, completed, archived
}

nonisolated enum BudgetCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case transport, accommodation, food, activities, shopping, other
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .transport: "Transport"; case .accommodation: "Accommodation"; case .food: "Food & drink"
        case .activities: "Activities"; case .shopping: "Shopping"; case .other: "Other"
        }
    }
    var symbol: String {
        switch self {
        case .transport: "airplane"; case .accommodation: "bed.double.fill"; case .food: "fork.knife"
        case .activities: "ticket.fill"; case .shopping: "bag.fill"; case .other: "ellipsis.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .transport: EventKind.flight.color; case .accommodation: EventKind.stay.color; case .food: EventKind.restaurant.color
        case .activities: EventKind.activity.color; case .shopping: EventKind.shopping.color; case .other: .gray
        }
    }
}

nonisolated enum Pace: String, Codable, CaseIterable, Identifiable, Sendable {
    case relaxed, balanced, intense
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self { case .relaxed: "Relaxed"; case .balanced: "Balanced"; case .intense: "Packed" }
    }
    var symbol: String {
        switch self { case .relaxed: "tortoise.fill"; case .balanced: "figure.walk"; case .intense: "hare.fill" }
    }
}

/// A photo or illustration with provenance. `kind == "illustration"` is always labelled in the UI.
nonisolated struct ImageInfo: Codable, Hashable, Sendable {
    var url: String?
    var thumbURL: String?
    var kind: String = "photo"
    var subject: String?
    var attribution: String?
    var license: String?
    var sourceURL: String?

    enum CodingKeys: String, CodingKey {
        case url, kind, subject, attribution, license
        case thumbURL = "thumb_url"
        case sourceURL = "source_url"
    }

    var creditLine: String? {
        if kind == "illustration" { return String(localized: "Illustration") }
        let parts = [attribution, license].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

nonisolated struct PlaceRef: Codable, Hashable, Sendable {
    var name: String
    var address: String?
    var lat: Double?
    var lon: Double?
    var source: String?
    var sourceID: String?
    var openingHours: String?
    var website: String?
    var iata: String?

    enum CodingKeys: String, CodingKey {
        case name, address, lat, lon, source, website, iata
        case sourceID = "source_id"
        case openingHours = "opening_hours"
    }

    var hasCoordinate: Bool { lat != nil && lon != nil }
}

nonisolated struct LinkRef: Codable, Hashable, Sendable, Identifiable {
    var title: String
    var url: String
    var id: String { url }
}

nonisolated struct TravelLeg: Codable, Hashable, Sendable {
    var mode: String  // walk | transit | drive | ...
    var minutes: Int
    var meters: Double?
    var source: String?  // mapkit | triplune_estimate
}

nonisolated struct AlternativeRef: Codable, Hashable, Sendable {
    var title: String
    var location: PlaceRef?
    var kind: String?
}

nonisolated struct CompanionRef: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var name: String
    var emoji: String = "🙂"
    var isChild = false
}
