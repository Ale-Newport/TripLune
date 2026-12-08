import CoreLocation
import Foundation

/// Bundled airport list (OurAirports, public domain): offline nearest-airport and code lookups.
enum AirportsDB {
    nonisolated struct Airport: Hashable, Sendable, Identifiable {
        let iata: String
        let name: String
        let city: String
        let country: String
        let lat: Double
        let lon: Double
        let large: Bool
        var id: String { iata }
    }

    static let all: [Airport] = {
        guard let url = Bundle.main.url(forResource: "airports", withExtension: "csv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [Airport] = []
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {  // CRLF is one Character in Swift
            let cols = parseCSVLine(String(line))
            guard cols.count >= 7, let lat = Double(cols[4]), let lon = Double(cols[5]) else { continue }
            out.append(Airport(iata: cols[0], name: cols[1], city: cols[2], country: cols[3], lat: lat, lon: lon, large: cols[6].trimmingCharacters(in: .whitespaces) == "L"))
        }
        return out
    }()

    static func nearest(lat: Double, lon: Double, limit: Int = 3, maxKm: Double = 150) -> [(Airport, Double)] {
        let here = CLLocation(latitude: lat, longitude: lon)
        return all.compactMap { a -> (Airport, Double)? in
            let km = here.distance(from: CLLocation(latitude: a.lat, longitude: a.lon)) / 1000
            return km <= maxKm ? (a, km) : nil
        }
        .sorted { ($0.1 - ($0.0.large ? 25 : 0)) < ($1.1 - ($1.0.large ? 25 : 0)) }
        .prefix(limit).map { $0 }
    }

    static func get(_ code: String) -> Airport? { all.first { $0.iata == code.uppercased() } }

    private static func parseCSVLine(_ line: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        for ch in line {
            if ch == "\"" { quoted.toggle() }
            else if ch == ",", !quoted { out.append(current); current = "" }
            else { current.append(ch) }
        }
        out.append(current)
        return out
    }
}

/// Editorial destination picks (tags + good months). Used for inspiration when no AI is connected; photos, weather
/// and facts are always fetched live, and the UI labels these as editorial picks.
enum DestinationCatalog {
    nonisolated struct Entry: Codable, Hashable, Identifiable, Sendable {
        let name: String
        let countryCode: String
        let tags: [String]
        let bestMonths: [Int]
        var id: String { name }

        enum CodingKeys: String, CodingKey {
            case name, tags
            case countryCode = "country_code"
            case bestMonths = "best_months"
        }

        var flag: String { DestinationCatalog.flag(countryCode) }
    }

    static let all: [Entry] = {
        guard let url = Bundle.main.url(forResource: "destinations", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONDecoder().decode(JSON.self, from: data) else { return [] }
        return json["destinations"]?.decode([Entry].self) ?? []
    }()

    static func picks(month: Int, tags: Set<String> = [], excluding countries: Set<String> = [], limit: Int = 12) -> [Entry] {
        all.filter { $0.bestMonths.contains(month) && !countries.contains($0.countryCode) }
            .filter { tags.isEmpty || !Set($0.tags).isDisjoint(with: tags) }
            .sorted { a, b in
                let sa = Set(a.tags).intersection(tags).count, sb = Set(b.tags).intersection(tags).count
                return sa == sb ? a.name < b.name : sa > sb
            }
            .prefix(limit).map { $0 }
    }

    static func entry(named name: String) -> Entry? { all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }

    nonisolated static func flag(_ code: String) -> String {
        code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }.map(String.init).joined()
    }

    static let themes: [(tag: String, title: String, symbol: String)] = [
        ("romantic", String(localized: "Romantic"), "heart.fill"), ("beach", String(localized: "Beach"), "beach.umbrella.fill"),
        ("culture", String(localized: "Culture"), "building.columns.fill"), ("food", String(localized: "Food"), "fork.knife"),
        ("nature", String(localized: "Nature"), "leaf.fill"), ("ski", String(localized: "Ski"), "snowflake"),
        ("family", String(localized: "Family"), "figure.2.and.child.holdinghands"), ("nightlife", String(localized: "Nightlife"), "music.note"),
        ("adventure", String(localized: "Adventure"), "mountain.2.fill"), ("city", String(localized: "City break"), "building.2.fill"),
    ]
}
