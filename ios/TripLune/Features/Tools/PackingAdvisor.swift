import Foundation

/// What the advisor knows about a trip. Built from local data; weather is only included when a real forecast or
/// climate summary covers the trip dates (never guessed).
nonisolated struct PackingContext: Sendable {
    struct WeatherFacts: Sendable {
        var minTemp: Double?
        var minPlace: String = ""
        var maxTemp: Double?
        var maxPlace: String = ""
        var wetDays: Int = 0
        var days: Int = 0
        var isClimate = false
    }

    struct Journey: Sendable {
        var title: String
        var start: Date
        var minutes: Int?
    }

    var nights: Int?
    var tripKind: String?
    var tripStart: Date?
    var eventKinds: Set<String> = []
    var keywords: [String] = []
    var activityCount = 0
    var hasEveningPlans = false
    var withChildren = false
    var homeCountry: String?
    var homeCurrency: String?
    var countries: [String] = []
    var countryNames: [String: String] = [:]
    var currencies: [String: String] = [:]
    var flights: [Journey] = []
    var hasCarRental = false
    var weather: WeatherFacts?
    var hasInsurance = false
    var bookingsWithoutDocuments = 0
    var foreignLanguage: String?
    var now: Date = .now

    var isInternational: Bool {
        guard let homeCountry else { return false }
        return countries.contains { $0 != homeCountry }
    }
    var firstForeignCountry: String? { countries.first { $0 != homeCountry } }
    var hasFlights: Bool { !flights.isEmpty || eventKinds.contains("flight") }

    func mentions(_ words: [String]) -> Bool {
        let kind = tripKind?.lowercased() ?? ""
        return words.contains { w in kind.contains(w) || keywords.contains { $0.contains(w) } }
    }
}

nonisolated struct ChecklistSuggestion: Identifiable, Hashable, Sendable {
    var title: String
    var category: String
    var quantity: Int = 1
    var reason: String
    var symbol: String
    var dueDate: Date? = nil
    /// Existing items containing any of these words count as "already on the list".
    var matches: [String] = []
    var id: String { title.lowercased() }
}

/// Rule-based packing and pre-trip suggestions, each with the reason it was suggested (pure logic, unit-tested).
nonisolated enum PackingAdvisor {
    static func suggestions(list: String, context: PackingContext, existing: [String], dismissed: Set<String> = []) -> [ChecklistSuggestion] {
        let have = existing.map(normalize)
        let base = list == "todo" ? tasks(context) : packing(context)
        var seen = Set<String>()
        return base.filter { s in
            guard !dismissed.contains(s.id), seen.insert(s.id).inserted else { return false }
            let keys = ([s.title] + s.matches).map(normalize)
            return !have.contains { h in keys.contains { k in h == k || h.contains(k) } }
        }
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func temperature(_ c: Double) -> String {
        Measurement(value: c.rounded() == 0 ? 0 : c, unit: UnitTemperature.celsius)  // avoid "-0°"
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    // MARK: Packing

    static func packing(_ c: PackingContext) -> [ChecklistSuggestion] {
        var out: [ChecklistSuggestion] = []
        func add(_ title: String, _ category: String, _ reason: String, _ symbol: String, qty: Int = 1, matches: [String] = []) {
            out.append(ChecklistSuggestion(title: title, category: category, quantity: qty, reason: reason, symbol: symbol, matches: matches))
        }
        let foreign = c.firstForeignCountry.map { c.countryNames[$0] ?? $0 }

        // Documents & essentials
        if c.isInternational {
            add(String(localized: "Passport"), String(localized: "Documents"), String(localized: "International trip"), "globe", matches: ["passport"])
            add(String(localized: "Travel adapter"), String(localized: "Essentials"),
                String(localized: "Plugs may differ in \(foreign ?? String(localized: "your destination"))"), "powerplug", matches: ["adapter"])
            add(String(localized: "Travel insurance details"), String(localized: "Documents"), String(localized: "International trip"), "cross.case",
                matches: ["insurance"])
        } else if c.hasFlights {
            add(String(localized: "Photo ID"), String(localized: "Documents"), String(localized: "Needed to fly"), "person.text.rectangle",
                matches: ["passport", "id card", "photo id"])
        }
        if let cc = c.firstForeignCountry, let currency = c.currencies[cc], currency != c.homeCurrency {
            add(String(localized: "Some \(currency) or a card without foreign fees"), String(localized: "Essentials"),
                String(localized: "\(c.countryNames[cc] ?? cc) uses \(currency)"), "banknote", matches: ["cash", currency.lowercased()])
        }
        add(String(localized: "Phone charger"), String(localized: "Essentials"), String(localized: "Tickets and maps live on your phone"),
            "bolt.fill", matches: ["charger"])
        if let n = c.nights, n > 0 {
            add(String(localized: "Medication & prescriptions"), String(localized: "Essentials"), String(localized: "Enough for \(n) nights, plus spare"),
                "pills", matches: ["medic", "prescription", "pills"])
        }
        if c.hasCarRental {
            add(String(localized: "Driving licence"), String(localized: "Documents"), String(localized: "Car rental in your bookings"), "car",
                matches: ["licence", "license"])
            if c.isInternational {
                add(String(localized: "International Driving Permit (check if required)"), String(localized: "Documents"),
                    String(localized: "Driving abroad"), "car.circle", matches: ["driving permit", "idp"])
            }
        }

        // Clothes by trip length
        if let n = c.nights, n > 0 {
            let reason = n == 1 ? String(localized: "1 night") : String(localized: "\(n) nights")
            add(String(localized: "Underwear"), String(localized: "Clothes"), reason, "tshirt", qty: min(n + 1, 8))
            add(String(localized: "Socks"), String(localized: "Clothes"), reason, "tshirt", qty: min(n + 1, 8))
            add(String(localized: "Tops"), String(localized: "Clothes"), reason, "tshirt", qty: min(n, 7), matches: ["t-shirt", "shirts"])
            add(String(localized: "Sleepwear"), String(localized: "Clothes"), reason, "moon.zzz", matches: ["pyjama", "pajama"])
            if n > 7 {
                add(String(localized: "Laundry bag"), String(localized: "Clothes"), String(localized: "Over a week away"), "basket")
                add(String(localized: "Travel detergent"), String(localized: "Toiletries"), String(localized: "Over a week away"), "drop")
            }
        }
        if c.activityCount >= 4 {
            add(String(localized: "Comfortable walking shoes"), String(localized: "Clothes"),
                String(localized: "\(c.activityCount) activities planned"), "shoeprints.fill", matches: ["walking shoes", "trainers", "sneakers"])
        }
        if c.hasEveningPlans {
            add(String(localized: "One smart outfit"), String(localized: "Clothes"), String(localized: "You have evening plans"), "sparkles")
        }

        // Weather (only from a real forecast or climate summary for the trip dates)
        if let w = c.weather {
            let source = w.isClimate ? String(localized: "typical") : String(localized: "forecast")
            if let lo = w.minTemp {
                let where_ = w.minPlace.isEmpty ? "" : String(localized: " in \(w.minPlace)")
                if lo < 10 {
                    add(String(localized: "Warm jacket"), String(localized: "Weather"),
                        String(localized: "Lows of \(temperature(lo))\(where_) (\(source))"), "thermometer.snowflake", matches: ["jacket", "coat"])
                }
                if lo < 3 {
                    add(String(localized: "Hat, scarf & gloves"), String(localized: "Weather"),
                        String(localized: "Lows of \(temperature(lo))\(where_) (\(source))"), "snowflake", matches: ["gloves", "scarf"])
                }
                if lo < -2 {
                    add(String(localized: "Thermal base layer"), String(localized: "Weather"),
                        String(localized: "Below freezing\(where_) (\(source))"), "snowflake", matches: ["thermal"])
                }
            }
            if w.wetDays > 0 {
                let reason = w.isClimate
                    ? String(localized: "Often wet this time of year (\(w.wetDays) of \(w.days) days)")
                    : (w.wetDays == 1 ? String(localized: "Rain forecast on 1 day") : String(localized: "Rain forecast on \(w.wetDays) days"))
                add(String(localized: "Umbrella or rain jacket"), String(localized: "Weather"), reason, "umbrella", matches: ["umbrella", "rain jacket", "raincoat"])
            }
            if let hi = w.maxTemp {
                let where_ = w.maxPlace.isEmpty ? "" : String(localized: " in \(w.maxPlace)")
                if hi >= 26 {
                    let reason = String(localized: "Highs of \(temperature(hi))\(where_) (\(source))")
                    add(String(localized: "Sunscreen"), String(localized: "Weather"), reason, "sun.max", matches: ["sunscreen", "sun cream", "spf"])
                    add(String(localized: "Sunglasses"), String(localized: "Weather"), reason, "sunglasses")
                    add(String(localized: "Sun hat"), String(localized: "Weather"), reason, "sun.max.fill", matches: ["cap", "hat"])
                }
                if hi >= 30 {
                    add(String(localized: "Reusable water bottle"), String(localized: "Essentials"),
                        String(localized: "Highs of \(temperature(hi)) — stay hydrated"), "waterbottle", matches: ["water bottle"])
                }
            }
        }

        // Trip kind & activities
        if c.mentions(["beach", "island", "coast"]) {
            let reason = String(localized: "Beach in your plans")
            add(String(localized: "Swimwear"), String(localized: "Beach"), reason, "figure.pool.swim", qty: 2, matches: ["swim", "bikini", "trunks"])
            add(String(localized: "Beach towel"), String(localized: "Beach"), reason, "beach.umbrella")
            add(String(localized: "Flip-flops"), String(localized: "Beach"), reason, "shoeprints.fill", matches: ["sandals"])
            add(String(localized: "After-sun"), String(localized: "Toiletries"), reason, "sun.haze")
        } else if c.mentions(["pool", "spa", "swim", "thermal", "onsen", "hot spring"]) {
            add(String(localized: "Swimwear"), String(localized: "Clothes"), String(localized: "Pool or spa in your plans"), "figure.pool.swim",
                matches: ["swim", "bikini", "trunks"])
        }
        if c.mentions(["ski", "snowboard"]) {
            let reason = String(localized: "Ski trip")
            add(String(localized: "Ski jacket & trousers"), String(localized: "Ski"), reason, "figure.skiing.downhill", matches: ["ski jacket"])
            add(String(localized: "Thermal base layers"), String(localized: "Ski"), reason, "snowflake", matches: ["thermal"])
            add(String(localized: "Ski goggles"), String(localized: "Ski"), reason, "eyeglasses", matches: ["goggles"])
            add(String(localized: "Ski gloves"), String(localized: "Ski"), reason, "hand.raised", matches: ["gloves"])
            add(String(localized: "Lip balm with SPF"), String(localized: "Toiletries"), reason, "mouth", matches: ["lip balm"])
        }
        if c.mentions(["hike", "hiking", "trek", "trail", "mountain"]) {
            let reason = String(localized: "Hiking in your plans")
            add(String(localized: "Hiking boots"), String(localized: "Outdoors"), reason, "figure.hiking", matches: ["boots"])
            add(String(localized: "Daypack"), String(localized: "Outdoors"), reason, "backpack", matches: ["backpack", "daypack"])
            add(String(localized: "Blister plasters"), String(localized: "Outdoors"), reason, "bandage", matches: ["blister", "plaster"])
            add(String(localized: "Refillable water bottle"), String(localized: "Outdoors"), reason, "waterbottle", matches: ["water bottle"])
        }

        // Children
        if c.withChildren {
            let reason = String(localized: "Travelling with children")
            add(String(localized: "Snacks for the journey"), String(localized: "Kids"), reason, "takeoutbag.and.cup.and.straw", matches: ["snack"])
            add(String(localized: "Books, games or tablet & headphones"), String(localized: "Kids"), reason, "gamecontroller", matches: ["tablet", "games"])
            add(String(localized: "Children's medicine & thermometer"), String(localized: "Kids"), reason, "cross.vial", matches: ["thermometer"])
            add(String(localized: "Wet wipes"), String(localized: "Kids"), reason, "hands.and.sparkles", matches: ["wipes"])
        }

        // Flights
        if c.hasFlights {
            add(String(localized: "Clear bag for liquids (100 ml containers)"), String(localized: "Flight"),
                String(localized: "Liquid limits apply in hand luggage at many airports"), "drop.triangle", matches: ["liquids"])
            if let longest = c.flights.compactMap(\.minutes).max(), longest >= 300 {
                add(String(localized: "Neck pillow & eye mask"), String(localized: "Flight"),
                    String(localized: "Long flight (\(longest / 60) h)"), "bed.double", matches: ["neck pillow", "eye mask"])
            }
        }
        return out
    }

    // MARK: Pre-trip tasks

    static func tasks(_ c: PackingContext) -> [ChecklistSuggestion] {
        var out: [ChecklistSuggestion] = []
        let cal = Calendar.current
        func due(_ daysBefore: Int) -> Date? {
            guard let start = c.tripStart, let d = cal.date(byAdding: .day, value: -daysBefore, to: start), d > c.now else { return nil }
            return cal.date(bySettingHour: 9, minute: 0, second: 0, of: d)
        }
        let beforeTrip = c.tripStart.map { c.now < $0 } ?? true

        for f in c.flights where f.start > c.now {
            let checkIn = f.start.addingTimeInterval(-24 * 3600)
            out.append(ChecklistSuggestion(title: String(localized: "Check in online: \(f.title)"), category: String(localized: "Flights"),
                                           reason: String(localized: "Many airlines open check-in 24–48 h before"), symbol: "airplane",
                                           dueDate: checkIn > c.now ? checkIn : nil, matches: ["check in online: \(f.title)"]))
        }
        guard beforeTrip else { return out }
        if c.isInternational {
            out.append(ChecklistSuggestion(title: String(localized: "Check passport validity"), category: String(localized: "Documents"),
                                           reason: String(localized: "Some countries require 3–6 months' validity"), symbol: "globe",
                                           dueDate: due(30), matches: ["passport"]))
            out.append(ChecklistSuggestion(title: String(localized: "Check entry requirements & visas"), category: String(localized: "Documents"),
                                           reason: String(localized: "International trip — see official advice in Tools"), symbol: "checkmark.shield",
                                           dueDate: due(30), matches: ["visa", "entry requirements"]))
            out.append(ChecklistSuggestion(title: String(localized: "Download offline maps"), category: String(localized: "Phone"),
                                           reason: String(localized: "Find your way without roaming data"), symbol: "map", dueDate: due(1),
                                           matches: ["offline map"]))
        }
        if !c.hasInsurance {
            out.append(ChecklistSuggestion(title: String(localized: "Arrange travel insurance"), category: String(localized: "Documents"),
                                           reason: String(localized: "No insurance saved for this trip"), symbol: "cross.case",
                                           dueDate: due(14), matches: ["insurance"]))
        }
        if c.bookingsWithoutDocuments > 0 {
            out.append(ChecklistSuggestion(title: String(localized: "Save tickets to Documents"), category: String(localized: "Documents"),
                                           reason: c.bookingsWithoutDocuments == 1
                                               ? String(localized: "1 confirmed booking has no saved ticket")
                                               : String(localized: "\(c.bookingsWithoutDocuments) confirmed bookings have no saved ticket"),
                                           symbol: "doc.on.doc", dueDate: due(2), matches: ["tickets to documents"]))
        }
        if let language = c.foreignLanguage {
            out.append(ChecklistSuggestion(title: String(localized: "Download \(language) for offline translation"), category: String(localized: "Phone"),
                                           reason: String(localized: "Translate without a connection"), symbol: "character.bubble", dueDate: due(1),
                                           matches: ["offline translation"]))
        }
        if let cc = c.firstForeignCountry, let currency = c.currencies[cc], currency != c.homeCurrency {
            out.append(ChecklistSuggestion(title: String(localized: "Check card fees abroad"), category: String(localized: "Money"),
                                           reason: String(localized: "\(c.countryNames[cc] ?? cc) uses \(currency)"), symbol: "creditcard",
                                           dueDate: due(7), matches: ["card fees"]))
        }
        return out
    }
}
