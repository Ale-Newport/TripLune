import Foundation

/// One extracted field from the server's importer: `{value, confidence, source}`, edited as text in the review screen.
nonisolated struct ImportField: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case text, number, list, dateTime, date }

    var key: String
    var kind: Kind
    var text: String
    /// For date fields: the instant (dateTime) or day at noon UTC (date). nil when empty/unparseable.
    var date: Date?
    /// Time zone the wall-clock time is interpreted in (dateTime fields without an offset in the source).
    var zoneID: String?
    /// True when the source had no UTC offset, so the zone is TripLune's assumption.
    var zoneAssumed: Bool
    var confidence: Double
    var source: String?
    var needsReview: Bool
    var id: String { key }
}

nonisolated struct ImportDraft: Identifiable, Sendable {
    var id = UUID()
    var category: String
    var fields: [ImportField]
    var dedupeKey: String?
    var duplicateOf: String?
    var include: Bool
    var edited = false

    var title: String { self["title"]?.text.nonBlankOrNil ?? self["flight_number"]?.text.nonBlankOrNil ?? category.capitalized }
    var uncertainCount: Int { fields.filter(\.needsReview).count }

    subscript(key: String) -> ImportField? { fields.first { $0.key == key } }
}

/// Where naive times ("2027-03-05T20:15", no offset) probably are: flights use the airport's country, matched
/// to the trip's stops (or this iPhone's zone for the home country); everything else uses the trip's first stop.
struct ImportZoneHints {
    var zoneByCountry: [String: String] = [:]
    var tripZone: String?
    var homeCountry: String? = Locale.current.region?.identifier
    var deviceZone: String = TimeZone.current.identifier

    func zone(key: String, category: String, fields: [String: JSON]) -> TimeZone {
        let device = TimeZone(identifier: deviceZone) ?? .current
        if category == "flight" {
            let airport = key == "end_at" ? fields["destination"]?.string : fields["origin"]?.string
            if let airport, airport.count == 3, let country = AirportsDB.get(airport)?.country {
                if let id = zoneByCountry[country], let tz = TimeZone(identifier: id) { return tz }
                if country == homeCountry { return device }
            }
        }
        return tripZone.flatMap(TimeZone.init(identifier:)) ?? device
    }
}

enum ImportParsing {
    /// Display order; unknown keys come after these.
    static let order = ["title", "provider", "confirmation_code", "flight_number", "origin", "destination", "start_at", "end_at",
                        "address", "price_amount", "price_currency", "traveler_names", "manage_url"]
    static let hidden: Set<String> = ["status"]
    static let categories = ["flight", "stay", "train", "bus", "ferry", "car_rental", "transfer", "activity", "tour", "restaurant", "other"]

    /// Fields worth showing (empty) even when the importer didn't return them, per category.
    static func expected(for category: String) -> [String] {
        switch category {
        case "flight": ["title", "confirmation_code", "flight_number", "origin", "destination", "start_at", "end_at", "price_amount", "price_currency"]
        case "stay": ["title", "confirmation_code", "address", "start_at", "end_at", "price_amount", "price_currency"]
        default: ["title", "confirmation_code", "start_at", "price_amount", "price_currency"]
        }
    }

    /// Parses `{"items": [...]}` from /v1/imports/*. `hints` picks the time zone for times written without an offset.
    static func drafts(from response: JSON, hints: ImportZoneHints) -> [ImportDraft] {
        response["items"]?.array.map { item in
            let category = item["category"]?.string ?? "other"
            let review = Set(item["needs_review"]?.array.compactMap(\.string) ?? [])
            let raw = item["fields"]?.object ?? [:]
            var keys = order.filter { raw[$0] != nil }
            keys += raw.keys.filter { !order.contains($0) && !hidden.contains($0) }.sorted()
            for key in expected(for: category) where !keys.contains(key) { keys.append(key) }
            keys.sort { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
            let values = raw.mapValues { $0["value"] ?? .null }
            let fields = keys.map { key -> ImportField in
                let f = raw[key]
                let value = f?["value"] ?? .null
                let confidence = f?["confidence"]?.double ?? 0
                let uncertain = review.contains(key) || (!value.isNull && confidence < 0.7)
                return field(key: key, value: value, confidence: confidence, source: f?["source"]?.string, needsReview: uncertain,
                             zone: hints.zone(key: key, category: category, fields: values))
            }
            let duplicate = item["duplicate_of"]?.string
            return ImportDraft(category: category, fields: fields, dedupeKey: item["dedupe_key"]?.string, duplicateOf: duplicate,
                               include: duplicate == nil)
        } ?? []
    }

    static func field(key: String, value: JSON, confidence: Double, source: String?, needsReview: Bool, zone: TimeZone) -> ImportField {
        switch key {
        case "start_at", "end_at":
            let text = value.string ?? ""
            if isDateOnly(text) {
                return ImportField(key: key, kind: .date, text: text, date: dayFormatter.date(from: text), zoneID: nil, zoneAssumed: false,
                                   confidence: confidence, source: source, needsReview: needsReview)
            }
            let hasOffset = hasZone(text)
            let date = hasOffset ? ISO8601.parse(text) : parseNaive(text, in: zone)
            return ImportField(key: key, kind: .dateTime, text: text, date: date, zoneID: zone.identifier, zoneAssumed: !hasOffset,
                               confidence: confidence, source: source, needsReview: needsReview)
        case "price_amount":
            let text = value.double.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX"))) } ?? ""
            return ImportField(key: key, kind: .number, text: text, date: nil, zoneID: nil, zoneAssumed: false, confidence: confidence,
                               source: source, needsReview: needsReview)
        case "traveler_names":
            let names = value.array.compactMap(\.string)
            return ImportField(key: key, kind: .list, text: names.joined(separator: ", "), date: nil, zoneID: nil, zoneAssumed: false,
                               confidence: confidence, source: source, needsReview: needsReview)
        default:
            let text: String = value.string ?? value.double.map { String($0) } ?? ""
            return ImportField(key: key, kind: .text, text: text, date: nil, zoneID: nil, zoneAssumed: false, confidence: confidence,
                               source: source, needsReview: needsReview)
        }
    }

    /// Payload for POST /v1/imports/confirm (values only; the server accepts plain values).
    static func payload(for draft: ImportDraft) -> JSON {
        var fields: [String: JSON] = [:]
        for f in draft.fields {
            switch f.kind {
            case .text:
                fields[f.key] = f.text.nonBlankOrNil.map(JSON.string) ?? .null
            case .number:
                fields[f.key] = Double(f.text.replacingOccurrences(of: ",", with: ".")).map(JSON.number) ?? .null
            case .list:
                let names = f.text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                fields[f.key] = .array(names.map(JSON.string))
            case .date:
                fields[f.key] = f.date.map { .string(dayFormatter.string(from: $0)) } ?? .null
            case .dateTime:
                if let date = f.date {
                    fields[f.key] = .string(isoString(date, zone: f.zoneID.flatMap(TimeZone.init(identifier:)) ?? .current))
                } else {
                    fields[f.key] = .null
                }
            }
        }
        if let code = fields["price_currency"]?.string { fields["price_currency"] = .string(code.uppercased()) }
        var out: [String: JSON] = ["category": .string(draft.category), "fields": .object(fields)]
        // Edited values may change identity; let the server recompute the duplicate key then.
        if !draft.edited, let key = draft.dedupeKey { out["dedupe_key"] = .string(key) }
        return .object(out)
    }

    // MARK: Dates

    static func isDateOnly(_ s: String) -> Bool { s.count == 10 && s.dropFirst(4).first == "-" }

    static func hasZone(_ s: String) -> Bool {
        guard s.count > 10 else { return false }
        let time = s.dropFirst(10)
        return time.hasSuffix("Z") || time.contains("+") || time.dropFirst(1).contains("-")
    }

    static func parseNaive(_ s: String, in zone: TimeZone) -> Date? {
        let trimmed = String(s.prefix(19))
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = zone
            f.dateFormat = format
            if let d = f.date(from: trimmed) { return d }
        }
        return nil
    }

    static func isoString(_ date: Date, zone: TimeZone) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = zone
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    static func label(for key: String) -> String {
        switch key {
        case "title": String(localized: "Name")
        case "provider": String(localized: "Provider")
        case "confirmation_code": String(localized: "Confirmation code")
        case "flight_number": String(localized: "Flight number")
        case "origin": String(localized: "From")
        case "destination": String(localized: "To")
        case "start_at": String(localized: "Starts")
        case "end_at": String(localized: "Ends")
        case "address": String(localized: "Address")
        case "price_amount": String(localized: "Price")
        case "price_currency": String(localized: "Currency")
        case "traveler_names": String(localized: "Travellers")
        case "manage_url": String(localized: "Manage link")
        default: key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
