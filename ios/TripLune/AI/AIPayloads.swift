import Foundation

// Typed, read-only views over the assistant's JSON payloads (backend app/agents/components.py + tools.py artifacts).
//
// Everything here is decoded defensively from `JSON`: a missing or malformed field becomes `nil`/empty and the UI hides
// it. Nothing is ever defaulted to a made-up value (no "0 €" for an unknown price, no "0 stops" for unknown stops).

// MARK: - Components & results

/// Component types the backend may return (`COMPONENT_TYPES`). Unknown types are ignored by the renderer.
nonisolated enum AIComponentKind: String, CaseIterable, Sendable {
    case destinationCards = "destination_cards"
    case tripPlan = "trip_plan"
    case flightComparison = "flight_comparison"
    case stayComparison = "stay_comparison"
    case experienceCarousel = "experience_carousel"
    case placeList = "place_list"
    case tripMap = "trip_map"
    case transportOptions = "transport_options"
    case weather
    case travelAdvice = "travel_advice"
    case changeProposal = "change_proposal"
    case conflicts
    case budgetChart = "budget_chart"
    case dayTimeline = "day_timeline"
    case priceCalendar = "price_calendar"
    case airportComparison = "airport_comparison"
}

/// One hydrated component: `{type, title, date, items: [{ref, kind, …artifact}], trip_id}`. Partial components streamed
/// while a job runs may only carry `refs` (no items yet).
nonisolated struct AIComponent: Identifiable, Hashable, Sendable {
    let id: String
    let type: String
    let title: String?
    let date: String?
    let items: [JSON]
    let refs: [String]
    let tripID: UUID?
    let isPartial: Bool

    var kind: AIComponentKind? { AIComponentKind(rawValue: type) }

    init?(json: JSON, index: Int, partial: Bool = false) {
        guard let type = json["type"]?.string, !type.isEmpty else { return nil }
        self.type = type
        title = json["title"]?.string.nonEmpty
        date = json["date"]?.string.nonEmpty
        items = json["items"]?.array.filter { !$0.object.isEmpty } ?? []
        let explicitRefs = json["refs"]?.array.compactMap(\.string) ?? []
        refs = explicitRefs.isEmpty ? items.compactMap { $0["ref"]?.string } : explicitRefs
        tripID = json["trip_id"]?.string.flatMap(UUID.init(uuidString:))
        isPartial = partial
        id = "\(partial ? "partial" : "c")-\(index)-\(type)-\(refs.prefix(3).joined(separator: ","))"
    }

    /// Items whose artifact kind matches.
    func items(kind: String) -> [JSON] { items.filter { $0["kind"]?.string == kind } }

    static func list(from json: JSON?, partial: Bool = false) -> [AIComponent] {
        (json?.array ?? []).enumerated().compactMap { AIComponent(json: $0.element, index: $0.offset, partial: partial) }
    }
}

/// Final assistant answer: `{message, components, suggestions, mode, flagged_amounts, dropped_refs}`.
nonisolated struct AIResult: Hashable, Sendable {
    var message: String
    var components: [AIComponent]
    var rawComponents: JSON
    var suggestions: [String]
    var mode: String?
    var flaggedAmounts: [String]
    /// Artifacts behind the refs, when available (on-device mode keeps them; the server currently doesn't send them).
    var artifacts: [String: JSON]

    init(json: JSON, artifacts: [String: JSON] = [:]) {
        message = json["message"]?.string ?? ""
        rawComponents = json["components"] ?? .array([])
        components = AIComponent.list(from: rawComponents)
        suggestions = Array((json["suggestions"]?.array.compactMap(\.string) ?? []).filter { !$0.isEmpty }.prefix(4))
        mode = json["mode"]?.string
        flaggedAmounts = json["flagged_amounts"]?.array.compactMap(\.string) ?? []
        var arts = artifacts
        for (k, v) in json["artifacts"]?.object ?? [:] where arts[k] == nil { arts[k] = v }
        self.artifacts = arts
    }
}

// MARK: - Small helpers

extension Optional where Wrapped == String {
    nonisolated var nonEmpty: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

extension JSON {
    nonisolated var strings: [String] { array.compactMap(\.string).filter { !$0.isEmpty } }
    nonisolated var url: URL? {
        guard let s = string, let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return u
    }
    /// A number that is really present (`nil` for JSON null, missing or non-numeric strings).
    nonisolated var number: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }
}

nonisolated enum AIImage {
    static func from(_ json: JSON?) -> ImageInfo? {
        guard let json, let url = json["url"]?.string.nonEmpty else { return nil }
        return ImageInfo(url: url, thumbURL: json["thumb_url"]?.string, kind: json["kind"]?.string ?? "photo",
                         subject: json["subject"]?.string, attribution: json["attribution"]?.string,
                         license: json["license"]?.string, sourceURL: json["source_url"]?.string)
    }
}

// MARK: - Offers (flights, stays, experiences)

nonisolated struct AITotalCost: Hashable, Sendable {
    let ticket: Double?
    let transfersEstimate: Double?
    let totalEstimate: Double
    let transferMinutes: Int?
    let currencyNote: String?

    init?(_ json: JSON?) {
        guard let json, let total = json["total_estimate"]?.number else { return nil }
        ticket = json["ticket"]?.number
        transfersEstimate = json["transfers_estimate"]?.number
        totalEstimate = total
        transferMinutes = json["transfer_minutes"]?.int
        currencyNote = json["currency_note"]?.string
    }
}

nonisolated struct AISegment: Hashable, Sendable {
    let carrier: String?
    let carrierName: String?
    let operatingCarrier: String?
    let flightNumber: String?
    let origin: String?
    let destination: String?
    let departingAt: String?
    let arrivingAt: String?
    let durationMinutes: Int?
    let aircraft: String?
    let cabin: String?

    init(_ j: JSON) {
        carrier = j["carrier"]?.string
        carrierName = j["carrier_name"]?.string
        operatingCarrier = j["operating_carrier"]?.string
        flightNumber = j["flight_number"]?.string
        origin = j["origin"]?.string
        destination = j["destination"]?.string
        departingAt = j["departing_at"]?.string
        arrivingAt = j["arriving_at"]?.string
        durationMinutes = j["duration_minutes"]?.int
        aircraft = j["aircraft"]?.string
        cabin = j["cabin"]?.string
    }

    var flightCode: String? {
        guard let carrier, let flightNumber else { return nil }
        return carrier + flightNumber
    }
}

nonisolated struct AIFlightSlice: Hashable, Sendable {
    let origin: String?
    let originName: String?
    let destination: String?
    let destinationName: String?
    /// Local wall-clock times at origin/destination (no offset), as returned by the airline.
    let departingAt: String?
    let arrivingAt: String?
    /// The same instants with UTC offsets (used when adding to the itinerary).
    let departingAtOffset: String?
    let arrivingAtOffset: String?
    let durationMinutes: Int?
    let stops: Int?
    let fareBrand: String?
    let segments: [AISegment]

    init(_ j: JSON) {
        origin = j["origin"]?.string
        originName = j["origin_name"]?.string
        destination = j["destination"]?.string
        destinationName = j["destination_name"]?.string
        departingAt = j["departing_at"]?.string ?? j["dep"]?.string
        arrivingAt = j["arriving_at"]?.string ?? j["arr"]?.string
        departingAtOffset = j["departing_at_offset"]?.string
        arrivingAtOffset = j["arriving_at_offset"]?.string
        durationMinutes = j["duration_minutes"]?.int ?? j["minutes"]?.int
        segments = j["segments"]?.array.map(AISegment.init) ?? []
        stops = j["stops"]?.int ?? (segments.isEmpty ? nil : max(0, segments.count - 1))
        fareBrand = j["fare_brand"]?.string
    }

    var departure: Date? { departingAt.flatMap(ISO8601.parse) }
    var arrival: Date? { arrivingAt.flatMap(ISO8601.parse) }
    /// Calendar days between local departure and arrival dates (+1 for overnight flights).
    var dayShift: Int? {
        guard let d = departingAt?.prefix(10), let a = arrivingAt?.prefix(10),
              let dd = ISO8601.parse(String(d)), let ad = ISO8601.parse(String(a)) else { return nil }
        return Calendar.current.dateComponents([.day], from: dd, to: ad).day
    }
}

nonisolated struct AIOffer: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }

    var id: String { ref ?? offerID ?? "\(provider ?? "")-\(title)" }
    var ref: String? { json["ref"]?.string }
    var offerID: String? { json["offer_id"]?.string }
    var category: String? { json["category"]?.string }
    var provider: String? { json["provider"]?.string }
    var data: JSON { json["data"] ?? .null }
    /// Human provider name ("Google Flights", "Booking.com"), falling back to the provider id.
    var providerName: String? {
        json["provider_label"]?.string.nonEmpty ?? data["label"]?.string.nonEmpty ?? provider.map(Self.prettyProvider)
    }
    var title: String { json["title"]?.string.nonEmpty ?? String(localized: "Offer") }
    var url: URL? { json["url"]?.url }
    var priceTotal: Double? { json["price_total"]?.number ?? json["price"]?.number }
    var currency: String? { json["currency"]?.string.nonEmpty }
    var verification: Verification? { json["verification"]?.string.flatMap(Verification.init(rawValue:)) }
    /// Server-built evidence (never produced by the model): level, unit, completeness and availability of the price.
    var evidence: JSON { json["evidence"] ?? .null }
    var evidenceLevel: EvidenceLevel? { evidence["verification_level"]?.string.flatMap(EvidenceLevel.init(rawValue:)) }
    var pricingUnit: String? { evidence["pricing_unit"]?.string }
    var taxesMayBeExtra: Bool { (evidence["price_completeness"]?.string).map { $0 != "complete" } ?? (json["taxes_included"]?.bool != true) }
    var availabilityStatus: String? { evidence["availability_status"]?.string }
    var freshness: String? { json["freshness"]?.string }
    var checkedAt: Date? { json["checked_at"]?.date }
    var validUntil: Date? { json["valid_until"]?.date }
    var badges: [String] { json["badges"]?.strings ?? [] }
    var pros: [String] { json["pros"]?.strings ?? [] }
    var cons: [String] { json["cons"]?.strings ?? [] }
    var score: Double? { json["score"]?.number }
    var images: [ImageInfo] { json["images"]?.array.compactMap(AIImage.from) ?? [] }
    var photos: [ImageInfo] { images.filter { $0.kind == "photo" } }
    /// Search links (Google Flights, Booking.com…) carry no price or availability.
    var isLinkOnly: Bool { data["link_only"]?.bool == true || (verification == .unverified && priceTotal == nil) }
    var isBookableInApp: Bool { provider == "duffel" && offerID != nil && priceTotal != nil }

    // Conditions
    var refundable: Bool? { json["cancellation"]?["refundable"]?.bool }
    var refundPenalty: Double? { json["cancellation"]?["refund_penalty"]?.number }
    var changeable: Bool? { json["cancellation"]?["changeable"]?.bool }
    var changePenalty: Double? { json["cancellation"]?["change_penalty"]?.number }
    var penaltyCurrency: String? { json["cancellation"]?["penalty_currency"]?.string ?? currency }
    var freeCancellation: Bool? { json["cancellation"]?["free_cancellation"]?.bool ?? refundable }
    var checkedBags: Int? { json["inclusions"]?["baggage"]?["checked"]?.int }
    var carryOnBags: Int? { json["inclusions"]?["baggage"]?["carry_on"]?.int }
    var board: String? { json["inclusions"]?["board"]?.string.nonEmpty }

    // Price breakdown
    var perNight: Double? { json["price_breakdown"]?["per_night"]?.number }
    var nights: Int? { json["price_breakdown"]?["nights"]?.int }
    var perPerson: Double? { json["price_breakdown"]?["per_person"]?.number }
    var priceBasis: String? { json["price_breakdown"]?["basis"]?.string ?? data["price_basis"]?.string }
    var isFromPrice: Bool { (priceBasis ?? "").contains("from") }
    var taxesIncluded: Bool? { json["taxes_included"]?.bool }
    /// Price exactly as the site showed it ("€ 540"), for prices read in the in-app browser.
    var priceAsShown: String? { data["price_as_shown"]?.string.nonEmpty }
    /// Each booking site's price for the same hotel and dates (hotel meta-search), cheapest first.
    var siteRates: [AISiteRate] { (json["price_breakdown"]?["sites"]?.array ?? []).compactMap(AISiteRate.init) }
    /// Sellers for a flight (airline / agencies), filled in when the price is re-checked.
    var cheapestSite: String? { data["cheapest_site"]?.string.nonEmpty }
    /// Search context of a link-out search (origin/destination/dates/party), used by "Check live prices".
    var searchQuery: [String: JSON] { data["query"]?.object ?? [:] }
    var totalCost: AITotalCost? { AITotalCost(json["total_cost"]) }

    // Flights
    var slices: [AIFlightSlice] { (data["slices"]?.array ?? json["slices"]?.array ?? []).map(AIFlightSlice.init) }
    var airline: String? { data["airline"]?.string.nonEmpty ?? slices.first?.segments.first?.carrierName }
    var emissionsKg: Double? { data["emissions_kg"]?.number }
    var isTestMode: Bool { data["test_mode"]?.bool == true }
    var maxStops: Int? { slices.compactMap(\.stops).max() }
    var totalMinutes: Int? {
        let values = slices.compactMap(\.durationMinutes)
        return values.isEmpty || values.count != slices.count ? nil : values.reduce(0, +)
    }
    var firstDeparture: String? { slices.first?.departingAt }

    // Stays & experiences
    var rating: Double? { data["rating"]?.number ?? json["rating"]?.number }
    var reviewCount: Int? { data["review_count"]?.int ?? json["review_count"]?.int }
    var stars: Double? { data["stars"]?.number ?? json["stars"]?.number }
    var distanceToCenterKm: Double? { data["distance_to_center_km"]?.number ?? json["distance_to_center_km"]?.number }
    var lat: Double? { data["lat"]?.number }
    var lon: Double? { data["lon"]?.number }
    var address: String? { data["address"]?.string.nonEmpty }
    var room: String? { data["room"]?.string.nonEmpty }
    var durationMinutes: Int? { data["duration_minutes"]?.int ?? json["duration_minutes"]?.int }
    var summary: String? { data["description"]?.string.nonEmpty }
    var checkIn: String? { data["check_in"]?.string }
    var checkOut: String? { data["check_out"]?.string }
    var travelDate: String? { data["travel_date"]?.string }

    static func prettyProvider(_ id: String) -> String {
        switch id {
        case "duffel": "Duffel"
        case "ignav": "Ignav"
        case "xotelo": "Tripadvisor (Xotelo)"
        case "google_hotels": "Google Hotels"
        case "kayak": "KAYAK"
        case "agoda": "Agoda"
        case "expedia": "Expedia"
        case "trip_com": "Trip.com"
        case "trainline": "Trainline"
        case "omio": "Omio"
        case "google_flights": "Google Flights"
        case "skyscanner": "Skyscanner"
        case "booking_com", "booking_demand": "Booking.com"
        case "airbnb": "Airbnb"
        case "liteapi": "LiteAPI"
        case "viator", "viator_web": "Viator"
        case "getyourguide": "GetYourGuide"
        case "transitous": "Transitous"
        case "triplune_estimate": "TripLune estimate"
        case "openstreetmap", "osm", "overpass": "OpenStreetMap"
        case "wikipedia": "Wikipedia"
        case "open_meteo": "Open-Meteo"
        case "govuk_fcdo": "GOV.UK"
        default: id.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

nonisolated struct AISiteRate: Identifiable, Hashable, Sendable {
    let provider: String
    let perNight: Double?
    let total: Double?
    let url: URL?
    var id: String { provider }

    init?(_ json: JSON) {
        guard let name = json["provider"]?.string.nonEmpty else { return nil }
        provider = name
        perNight = json["per_night"]?.number
        total = json["total"]?.number ?? json["amount"]?.number
        url = json["url"]?.url
    }
}

// MARK: - Places, destinations

nonisolated struct AIPlace: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }

    var id: String { ref ?? sourceID ?? name }
    var ref: String? { json["ref"]?.string }
    var name: String { json["name"]?.string.nonEmpty ?? String(localized: "Place") }
    var lat: Double? { json["lat"]?.number }
    var lon: Double? { json["lon"]?.number }
    var category: String? { json["category"]?.string }
    var subcategory: String? { json["subcategory"]?.string.nonEmpty }
    var address: String? { json["address"]?.string.nonEmpty }
    var openingHours: String? { json["opening_hours"]?.string.nonEmpty }
    var website: URL? { json["website"]?.url }
    var indoor: Bool? { json["indoor"]?.bool }
    var cuisine: String? { json["cuisine"]?.string.nonEmpty }
    var stars: Double? { json["stars"]?.number }
    var source: String? { json["source"]?.string }
    var sourceID: String? { json["source_id"]?.string }
    var sourceURL: URL? { json["source_url"]?.url }
    var distanceM: Double? { json["distance_m"]?.number }
    var details: String? { json["description"]?.string.nonEmpty }
    var image: ImageInfo? { AIImage.from(json["image"]) }

    var typeLabel: String? { (subcategory ?? category)?.replacingOccurrences(of: "_", with: " ").capitalized }
    var isFood: Bool { ["restaurant", "cafe", "bar", "pub", "fast_food", "food_court"].contains(subcategory ?? "") || category == "food" }
    var placeRef: PlaceRef {
        PlaceRef(name: name, address: address, lat: lat, lon: lon, source: source, sourceID: sourceID,
                 openingHours: openingHours, website: json["website"]?.string)
    }
}

/// `destination` (suggestions), `guide` (destination_guide) and `city` (find_destinations) artifacts.
nonisolated struct AIDestination: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }

    var id: String { ref ?? name }
    var ref: String? { json["ref"]?.string }
    var kind: String? { json["kind"]?.string }
    var name: String { json["name"]?.string.nonEmpty ?? String(localized: "Destination") }
    var countryCode: String? { json["country_code"]?.string.nonEmpty }
    var country: String? {
        json["country"]?.string.nonEmpty ?? countryCode.flatMap { Locale.current.localizedString(forRegionCode: $0) }
    }
    var region: String? { json["admin1"]?.string.nonEmpty }
    var lat: Double? { json["lat"]?.number }
    var lon: Double? { json["lon"]?.number }
    var distanceKm: Double? { json["distance_km"]?.number }
    var seasonFit: Bool? { json["season_fit"]?.bool }
    var tags: [String] { json["tags"]?.strings ?? [] }
    var matchedTags: [String] { json["matched_tags"]?.strings ?? [] }
    var bestMonths: [Int] { json["best_months"]?.array.compactMap(\.int) ?? [] }
    var summary: String? { json["summary"]?.string.nonEmpty ?? json["summary"]?["extract"]?.string.nonEmpty }
    var articleURL: URL? { json["url"]?.url ?? json["summary"]?["url"]?.url }
    var image: ImageInfo? { AIImage.from(json["image"]) ?? AIImage.from(json["summary"]?["image"]) }
    var airports: [String] { json["airports"]?.array.compactMap { $0["iata"]?.string ?? $0.string } ?? [] }
    var population: Int? { json["population"]?.int }
}

// MARK: - Ground transport

nonisolated struct AITransitLeg: Hashable, Sendable {
    let mode: String
    let fromName: String?
    let toName: String?
    let departure: Date?
    let arrival: Date?
    let durationMinutes: Int?
    let distanceM: Double?
    let operatorName: String?
    let line: String?
    let headsign: String?

    init(_ j: JSON) {
        mode = j["mode"]?.string ?? "OTHER"
        fromName = j["from_name"]?.string
        toName = j["to_name"]?.string
        departure = j["departure"]?.date
        arrival = j["arrival"]?.date
        durationMinutes = j["duration_minutes"]?.int
        distanceM = j["distance_m"]?.number
        operatorName = j["operator"]?.string.nonEmpty
        line = j["line"]?.string.nonEmpty
        headsign = j["headsign"]?.string.nonEmpty
    }

    var isWalk: Bool { mode.uppercased() == "WALK" }
    var symbol: String {
        let m = mode.uppercased()
        if m.contains("RAIL") || m.contains("TRAIN") || m == "SUBWAY" || m == "METRO" || m == "TRAM" { return m == "TRAM" ? "tram.fill" : "train.side.front.car" }
        if m.contains("BUS") || m == "COACH" { return "bus.fill" }
        if m.contains("FERRY") || m.contains("BOAT") { return "ferry.fill" }
        if m == "WALK" { return "figure.walk" }
        if m.contains("FLIGHT") || m == "AIRPLANE" { return "airplane" }
        if m.contains("CAR") || m.contains("DRIVE") || m.contains("TAXI") { return "car.fill" }
        return "arrow.triangle.swap"
    }
    var modeLabel: String {
        let m = mode.uppercased()
        if m == "HIGHSPEED_RAIL" { return String(localized: "High-speed train") }
        if m.contains("RAIL") || m == "TRAIN" { return String(localized: "Train") }
        if m.contains("BUS") || m == "COACH" { return String(localized: "Bus") }
        if m.contains("FERRY") { return String(localized: "Ferry") }
        if m == "WALK" { return String(localized: "Walk") }
        if m == "SUBWAY" || m == "METRO" { return String(localized: "Metro") }
        if m == "TRAM" { return String(localized: "Tram") }
        if m.contains("CAR") || m.contains("DRIVE") { return String(localized: "Drive") }
        return mode.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

nonisolated struct AITransport: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }

    var id: String { ref ?? "\(source ?? "")-\(json["departure"]?.string ?? "")-\(durationMinutes ?? 0)" }
    var ref: String? { json["ref"]?.string }
    var source: String? { json["source"]?.string }
    var from: String? { json["from"]?.string }
    var to: String? { json["to"]?.string }
    var departure: Date? { json["departure"]?.date }
    var arrival: Date? { json["arrival"]?.date }
    var durationMinutes: Int? { json["duration_minutes"]?.int ?? json["minutes"]?.int }
    var transfers: Int? { json["transfers"]?.int }
    var legs: [AITransitLeg] { json["legs"]?.array.map(AITransitLeg.init) ?? [] }
    var rideLegs: [AITransitLeg] { legs.filter { !$0.isWalk } }
    var verification: Verification? { json["verification"]?.string.flatMap(Verification.init(rawValue:)) }
    var bookingURL: URL? { json["booking_url"]?.url }
    var note: String? { json["note"]?.string.nonEmpty }
    var isEstimate: Bool { source == "triplune_estimate" || verification == .estimate }
    var isRail: Bool { legs.contains { $0.mode.uppercased().contains("RAIL") } }
    var operators: [String] {
        var seen: [String] = []
        for l in rideLegs { if let o = l.operatorName, !seen.contains(o) { seen.append(o) } }
        return seen
    }
}

// MARK: - Weather

nonisolated struct AIWeatherDay: Identifiable, Hashable, Sendable {
    let date: String
    let tempMax: Double?
    let tempMin: Double?
    let precipitationProbability: Int?
    let precipitationMM: Double?
    let weatherCode: Int?
    let summary: String?
    var id: String { date }

    init?(_ j: JSON) {
        guard let date = j["date"]?.string else { return nil }
        self.date = date
        tempMax = j["temp_max_c"]?.number ?? j["max"]?.number
        tempMin = j["temp_min_c"]?.number ?? j["min"]?.number
        precipitationProbability = j["precipitation_probability"]?.int ?? j["rain_prob"]?.int
        precipitationMM = j["precipitation_mm"]?.number ?? j["rain_mm"]?.number
        weatherCode = j["weather_code"]?.int
        summary = j["summary"]?.string.nonEmpty
    }

    var day: Date? { ISO8601.parse(date) }
    var isWet: Bool { (precipitationProbability ?? 0) >= 60 && (precipitationMM ?? 0) >= 2 || (precipitationMM ?? 0) >= 8 }
    /// Climate outlooks have no weather code; infer a neutral symbol from rain only.
    @MainActor var symbol: String {
        if weatherCode != nil { return WeatherSymbol.name(for: weatherCode) }
        if let mm = precipitationMM { return mm >= 2 ? "cloud.rain.fill" : (mm >= 0.5 ? "cloud.sun.fill" : "sun.max.fill") }
        return "thermometer.medium"
    }
}

nonisolated struct AIWeather: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }
    var id: String { json["ref"]?.string ?? place ?? "weather" }
    var place: String? { json["place"]?.string.nonEmpty }
    var isClimate: Bool { json["forecast_kind"]?.string == "climate" }
    var days: [AIWeatherDay] { json["days"]?.array.compactMap(AIWeatherDay.init) ?? [] }
    var attribution: String? { json["attribution"]?.string.nonEmpty }
}

// MARK: - Travel advice

nonisolated struct AIAdvicePart: Identifiable, Hashable, Sendable {
    let slug: String
    let title: String
    let text: String
    let url: URL?
    var id: String { slug }
}

nonisolated struct AIAdvice: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }
    var id: String { json["ref"]?.string ?? country }
    var country: String { json["country"]?.string.nonEmpty ?? String(localized: "Country") }
    var source: String? { json["source"]?.string.nonEmpty }
    var audience: String? { json["audience"]?.string.nonEmpty }
    var url: URL? { json["url"]?.url }
    var updatedAt: Date? { json["updated_at"]?.date }
    var changeDescription: String? { json["change_description"]?.string.nonEmpty }
    var alerts: [String] { json["alert_status"]?.strings ?? [] }
    var licence: String? { json["licence"]?.string.nonEmpty }
    var parts: [AIAdvicePart] {
        json["parts"]?.array.compactMap { p in
            guard let slug = p["slug"]?.string, let title = p["title"]?.string.nonEmpty, let text = p["text"]?.string.nonEmpty
            else { return nil }
            return AIAdvicePart(slug: slug, title: title, text: text, url: p["url"]?.url)
        } ?? []
    }
}

// MARK: - Itinerary changes & conflicts

nonisolated struct AIChangeOperation: Identifiable, Hashable, Sendable {
    let index: Int
    let op: String
    let eventID: String?
    let fields: JSON
    var id: Int { index }

    var title: String? { fields["title"]?.string.nonEmpty }
    var startAt: Date? { fields["start_at"]?.date }
    var endAt: Date? { fields["end_at"]?.date }
    var locationName: String? { fields["location"]?["name"]?.string.nonEmpty }
    var notes: String? { fields["notes"]?.string.nonEmpty }
    var indoor: Bool? { fields["indoor"]?.bool }
    var priceAmount: Double? { fields["price_amount"]?.number }
    var priceCurrency: String? { fields["price_currency"]?.string }
}

nonisolated struct AIWeatherSwap: Hashable, Sendable {
    let eventID: String?
    let insteadOf: String?
    let alternative: String?
    let distanceM: Double?
}

nonisolated struct AIChange: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }
    var id: String { changeID ?? json["ref"]?.string ?? summary }
    var changeID: String? { json["change_id"]?.string }
    var summary: String { json["summary"]?.string.nonEmpty ?? String(localized: "Proposed changes") }
    var affectsBookings: Bool { json["affects_bookings"]?.bool == true }
    var operations: [AIChangeOperation] {
        (json["operations"]?.array ?? []).enumerated().compactMap { i, o in
            guard let op = o["op"]?.string else { return nil }
            return AIChangeOperation(index: i, op: op, eventID: o["event_id"]?.string, fields: o["fields"] ?? .null)
        }
    }
    var swaps: [AIWeatherSwap] {
        json["suggestions"]?.array.map {
            AIWeatherSwap(eventID: $0["event_id"]?.string, insteadOf: $0["instead_of"]?.string,
                          alternative: $0["alternative"]?.string, distanceM: $0["distance_m"]?.number)
        } ?? []
    }
    var risks: [AIWeatherRisk] { json["risks"]?.array.map(AIWeatherRisk.init) ?? [] }
}

nonisolated struct AIWeatherRisk: Identifiable, Hashable, Sendable {
    let eventID: String?
    let title: String?
    let date: String?
    let summary: String?
    let rainProbability: Int?
    let rainMM: Double?
    var id: String { "\(eventID ?? "")-\(date ?? "")" }

    init(_ j: JSON) {
        eventID = j["event_id"]?.string
        title = j["title"]?.string
        date = j["date"]?.string
        summary = j["summary"]?.string.nonEmpty
        rainProbability = j["rain_prob"]?.int
        rainMM = j["rain_mm"]?.number
    }
}

nonisolated struct AIConflict: Identifiable, Hashable, Sendable {
    let type: String
    let severity: String
    let message: String
    let suggestion: String?
    let eventIDs: [String]
    let index: Int
    var id: String { "\(index)-\(type)" }

    init?(_ j: JSON, index: Int) {
        guard let message = j["message"]?.string.nonEmpty else { return nil }
        type = j["type"]?.string ?? "issue"
        severity = j["severity"]?.string ?? "warning"
        self.message = message
        suggestion = j["suggestion"]?.string.nonEmpty
        eventIDs = j["event_ids"]?.array.compactMap(\.string) ?? []
        self.index = index
    }

    static func list(_ json: JSON?) -> [AIConflict] {
        (json?.array ?? []).enumerated().compactMap { AIConflict($0.element, index: $0.offset) }
    }
}

// MARK: - Researched trip plan

nonisolated struct AIPlanStop: Identifiable, Hashable, Sendable {
    let index: Int
    let json: JSON
    var id: Int { index }
    var name: String { json["name"]?.string.nonEmpty ?? String(localized: "Destination") }
    var countryCode: String? { json["country_code"]?.string }
    var lat: Double? { json["lat"]?.number }
    var lon: Double? { json["lon"]?.number }
    var timezone: String? { json["timezone"]?.string }
    var arrive: Date? { json["arrive"]?.date }
    var depart: Date? { json["depart"]?.date }
    var nights: Int? { json["nights"]?.int }
    var summary: String? { json["summary"]?.string.nonEmpty }
    var summaryURL: URL? { json["summary_url"]?.url }
    var image: ImageInfo? { AIImage.from(json["image"]) }
    var weather: [AIWeatherDay] { json["weather"]?.array.compactMap(AIWeatherDay.init) ?? [] }
    var weatherIsClimate: Bool { json["weather_kind"]?.string == "climate" }
    var stayRefs: [String] { json["stay_refs"]?.strings ?? [] }
    var stayChoice: String? { json["stay_choice"]?.string.nonEmpty }
    var placeRefs: [String] { json["place_refs"]?.strings ?? [] }
    var experienceRefs: [String] { json["experience_refs"]?.strings ?? [] }
    var airports: [String] { json["airports"]?.strings ?? [] }
}

nonisolated struct AIPlanLeg: Identifiable, Hashable, Sendable {
    let index: Int
    let json: JSON
    var id: Int { index }
    var from: String { json["from"]?.string ?? "" }
    var to: String { json["to"]?.string ?? "" }
    var date: Date? { json["date"]?.date }
    var km: Double? { json["km"]?.number }
    var flightRefs: [String] { json["flight_refs"]?.strings ?? [] }
    var groundRefs: [String] { json["ground_refs"]?.strings ?? [] }
    var choice: String? { json["choice"]?.string.nonEmpty }
    var airports: [String] { json["airports"]?.strings ?? [] }
    var notes: [String] { json["notes"]?.strings ?? [] }
    var alternativeRefs: [String] { (flightRefs + groundRefs).filter { $0 != choice } }
    /// Real public-transport journey from the arrival airport (timetable only; fare unknown).
    var transferRef: String? { json["transfer_ref"]?.string.nonEmpty }
    var airportMatrix: [AIAirportOption] {
        json["airport_matrix"]?.array.compactMap { j in
            guard let route = j["route"]?.string, let cheapest = j["cheapest"]?.number else { return nil }
            return AIAirportOption(route: route, from: j["from"]?.string ?? "", to: j["to"]?.string ?? "", cheapest: cheapest,
                                   currency: j["currency"]?.string, accessMinutes: j["access_minutes"]?.int,
                                   level: j["verification_level"]?.string.flatMap(EvidenceLevel.init(rawValue:)))
        } ?? []
    }
}

nonisolated struct AIAirportOption: Identifiable, Hashable, Sendable {
    let route: String
    let from: String
    let to: String
    let cheapest: Double
    let currency: String?
    /// Time estimate from the airport to the destination centre (never a fare).
    let accessMinutes: Int?
    let level: EvidenceLevel?
    var id: String { route }
}

/// Flexible-dates result for one destination: whole-trip fare for the party per departure day.
nonisolated struct AIPriceCalendar: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }
    var id: String { json["ref"]?.string ?? destination }
    var origin: String { json["origin"]?.string ?? "" }
    var destination: String { json["destination"]?.string ?? "" }
    var destinationName: String { json["destination_name"]?.string.nonEmpty ?? destination }
    var nights: Int { json["nights"]?.int ?? 2 }
    var adults: Int { json["adults"]?.int ?? 1 }
    var currency: String? { json["currency"]?.string.nonEmpty }
    var maxPrice: Double? { json["max_price"]?.number }
    var basis: String? { json["price_basis"]?.string }
    var note: String? { json["note"]?.string }
    var days: [Day] {
        json["days"]?.array.compactMap { j in
            guard let dep = j["departure_date"]?.string, let amount = j["amount"]?.number else { return nil }
            return Day(departure: dep, date: j["departure_date"]?.date, returnDate: j["return_date"]?.string, amount: amount,
                       currency: j["currency"]?.string, withinCap: j["within_cap"]?.bool ?? true,
                       level: j["verification_level"]?.string.flatMap(EvidenceLevel.init(rawValue:)))
        } ?? []
    }
    var cheapest: Day? { days.min { $0.amount < $1.amount } }

    nonisolated struct Day: Identifiable, Hashable, Sendable {
        let departure: String
        let date: Date?
        let returnDate: String?
        let amount: Double
        let currency: String?
        let withinCap: Bool
        let level: EvidenceLevel?
        var id: String { departure }
    }
}

nonisolated struct AIBudgetItem: Identifiable, Hashable, Sendable {
    let slot: String
    let ref: String?
    let title: String
    let amount: Double
    let currency: String?
    let verification: Verification?
    let level: EvidenceLevel?
    /// "complete" when the provider states taxes and fees are included; otherwise they may be extra.
    let priceCompleteness: String?
    var taxesMayBeExtra: Bool { priceCompleteness != nil && priceCompleteness != "complete" }
    var id: String { slot }
    var isTransport: Bool { slot.hasPrefix("leg:") }
    var slotIndex: Int? { slot.split(separator: ":").last.flatMap { Int($0) } }
}

nonisolated struct AIPlanBudget: Hashable, Sendable {
    let json: JSON
    var items: [AIBudgetItem] {
        json["items"]?.array.compactMap { j in
            guard let slot = j["slot"]?.string, let amount = j["amount"]?.number else { return nil }
            return AIBudgetItem(slot: slot, ref: j["ref"]?.string, title: j["title"]?.string ?? slot, amount: amount,
                                currency: j["currency"]?.string, verification: j["verification"]?.string.flatMap(Verification.init(rawValue:)),
                                level: j["verification_level"]?.string.flatMap(EvidenceLevel.init(rawValue:)),
                                priceCompleteness: j["price_completeness"]?.string)
        } ?? []
    }
    /// Sum of every priced item (checked, reported or seen on a site). Never includes estimates.
    var totalKnown: Double? { json["subtotal"]?.number ?? json["total_known"]?.number }
    var verifiedSubtotal: Double? { json["verified_subtotal"]?.number }
    var reportedSubtotal: Double? { json["reported_subtotal"]?.number }
    var taxesPending: [String] { json["taxes_pending"]?.strings ?? [] }
    var status: Status { json["status"]?.string.flatMap(Status.init(rawValue:)) ?? .undetermined }
    var planningEstimates: [PlanningEstimate] {
        json["planning_estimates"]?.array.compactMap { j in
            guard let label = j["label"]?.string, let amount = j["amount"]?.number else { return nil }
            return PlanningEstimate(label: label, amount: amount, currency: j["currency"]?.string, basis: j["basis"]?.string)
        } ?? []
    }

    nonisolated enum Status: String, Sendable {
        case within, withinSoFar = "within_so_far", over, likelyOver = "likely_over", undetermined, noBudget = "no_budget"
    }

    nonisolated struct PlanningEstimate: Hashable, Sendable {
        let label: String
        let amount: Double
        let currency: String?
        let basis: String?
    }
    var currency: String? { json["currency"]?.string.nonEmpty }
    var isMixedCurrency: Bool { currency == "mixed" }
    var unknown: [String] { json["unknown"]?.strings ?? [] }
    var budget: Double? { json["budget"]?.number }
    var withinBudget: Bool? { json["within_budget"]?.bool }
    var gap: Double? { json["gap"]?.number }
    var note: String? { json["note"]?.string.nonEmpty }
    var isEmpty: Bool { json.object.isEmpty }

    func item(slot: String) -> AIBudgetItem? { items.first { $0.slot == slot } }
}

nonisolated struct AIPlanDayEvent: Identifiable, Hashable, Sendable {
    let index: Int
    let json: JSON
    var id: Int { index }
    var kind: EventKind { json["kind"]?.string.flatMap(EventKind.init(rawValue:)) ?? .activity }
    var title: String { json["title"]?.string.nonEmpty ?? String(localized: "Activity") }
    var startAt: Date? { json["start_at"]?.date }
    var endAt: Date? { json["end_at"]?.date }
    var startText: String? { json["start_at"]?.string }
    var locationName: String? { json["location"]?["name"]?.string.nonEmpty }
    var lat: Double? { json["location"]?["lat"]?.number }
    var lon: Double? { json["location"]?["lon"]?.number }
    var indoor: Bool? { json["indoor"]?.bool }
    var notes: String? { json["notes"]?.string.nonEmpty }
    var stop: String? { json["stop"]?.string }
    var travelMode: String? { json["travel_from_previous"]?["mode"]?.string }
    var travelMinutes: Int? { json["travel_from_previous"]?["minutes"]?.int }
    /// "HH:mm" in the stop's local time, read from the ISO string itself (no device time-zone shift).
    var localTime: String? {
        guard let s = startText, s.count >= 16 else { return nil }
        let i = s.index(s.startIndex, offsetBy: 11)
        return String(s[i..<s.index(i, offsetBy: 5)])
    }
}

nonisolated struct AIPlanDay: Identifiable, Hashable, Sendable {
    let date: String
    let events: [AIPlanDayEvent]
    var id: String { date }
}

nonisolated struct AIProviderIssue: Identifiable, Hashable, Sendable {
    let index: Int
    let provider: String?
    let kind: String?
    let message: String
    let step: String?
    var id: Int { index }
}

nonisolated struct AIPlan: Identifiable, Hashable, Sendable {
    let json: JSON
    init(_ json: JSON) { self.json = json }

    var id: String { ref ?? title }
    var ref: String? { json["ref"]?.string }
    var title: String { json["title"]?.string.nonEmpty ?? String(localized: "Trip plan") }
    var stops: [AIPlanStop] { (json["stops"]?.array ?? []).enumerated().map { AIPlanStop(index: $0.offset, json: $0.element) } }
    var legs: [AIPlanLeg] { (json["legs"]?.array ?? []).enumerated().map { AIPlanLeg(index: $0.offset, json: $0.element) } }
    var budget: AIPlanBudget { AIPlanBudget(json: json["budget"] ?? .null) }
    /// Other priced combinations (cheapest, most comfortable, least travel time…), each with its own subtotal.
    var alternatives: [AIPlanAlternative] { json["alternatives"]?.array.compactMap(AIPlanAlternative.init) ?? [] }
    var conflicts: [AIConflict] { AIConflict.list(json["conflicts"]) }
    var notes: [String] { json["notes"]?.strings ?? [] }
    var sources: [String] { json["sources"]?.strings ?? [] }
    var errors: [AIProviderIssue] {
        (json["errors"]?.array ?? []).enumerated().compactMap { i, e in
            guard let message = e["message"]?.string.nonEmpty else { return nil }
            return AIProviderIssue(index: i, provider: e["provider"]?.string, kind: e["kind"]?.string, message: message,
                                   step: e["step"]?.string)
        }
    }
    var originName: String? { json["origin"]?["name"]?.string.nonEmpty }
    var originLat: Double? { json["origin"]?["lat"]?.number }
    var originLon: Double? { json["origin"]?["lon"]?.number }
    var adults: Int? { json["request"]?["adults"]?.int }
    var requestCurrency: String? { json["request"]?["currency"]?.string }
    var requestBudget: Double? { json["request"]?["budget_total"]?.number }
    var generatedAt: Date? { json["generated_at"]?.date }

    /// Day-by-day draft sorted by date.
    var days: [AIPlanDay] {
        (json["days"]?.object ?? [:]).keys.sorted().map { key in
            let events = (json["days"]?[key]?.array ?? []).enumerated().map { AIPlanDayEvent(index: $0.offset, json: $0.element) }
            return AIPlanDay(date: key, events: events.sorted { ($0.startText ?? "") < ($1.startText ?? "") })
        }
    }
    var startDate: Date? { stops.compactMap(\.arrive).min() }
    var endDate: Date? { stops.compactMap(\.depart).max() }
    var totalNights: Int? {
        let n = stops.compactMap(\.nights)
        return n.count == stops.count && !n.isEmpty ? n.reduce(0, +) : nil
    }
}


nonisolated struct AIPlanAlternative: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let profiles: [String]
    let subtotal: Double
    let verifiedSubtotal: Double
    let currency: String?
    let fitsBudget: Bool?
    let overBudget: Bool
    let taxesPending: [String]
    let titles: [String]
    let travelMinutes: Int?

    init?(_ j: JSON) {
        guard let id = j["id"]?.string, let subtotal = j["subtotal"]?.number else { return nil }
        self.id = id
        label = j["label"]?.string ?? id
        profiles = j["profiles"]?.strings ?? [id]
        self.subtotal = subtotal
        verifiedSubtotal = j["verified_subtotal"]?.number ?? 0
        currency = j["currency"]?.string
        fitsBudget = j["fits_budget"]?.bool
        overBudget = j["over_budget"]?.bool == true
        taxesPending = j["taxes_pending"]?.strings ?? []
        titles = (j["titles"]?.object ?? [:]).sorted { $0.key < $1.key }.compactMap { $0.value.string }
        travelMinutes = j["travel_minutes"]?.int
    }
    var isBestValue: Bool { profiles.contains("best_value") }
}
