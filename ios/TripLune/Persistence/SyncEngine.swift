import Foundation
import Observation
import SwiftData

/// Offline-first sync with the TripLune backend.
///
/// Local edits mark fields dirty (`entity.touch("title")`). `sync()` sends only dirty fields with the version the
/// device last saw; the server merges per field and reports conflicts (someone else changed the same field), which
/// are shown to the user. Remote changes from collaborators are applied to fields that aren't dirty locally.
@Observable
final class SyncEngine {
    static let shared = SyncEngine()

    struct Conflict: Identifiable, Hashable {
        let id = UUID()
        let entityID: UUID
        let entityTitle: String
        let field: String
        let serverValue: String
        let yourValue: String
    }

    private(set) var isSyncing = false
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "lastSync") as? Date
    private(set) var lastError: String?
    var conflicts: [Conflict] = []
    private var cursor: String? {
        get { UserDefaults.standard.string(forKey: "syncCursor") }
        set { UserDefaults.standard.set(newValue, forKey: "syncCursor") }
    }
    private var pending: Task<Void, Never>?

    var isEnabled: Bool { APIClient.shared.baseURL != nil && APIClient.shared.isSignedIn }

    /// Debounced sync after local edits.
    func schedule(_ context: ModelContext, delay: Duration = .seconds(2)) {
        guard isEnabled else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await sync(context)
        }
    }

    func resetCursor() { cursor = nil }

    func sync(_ context: ModelContext) async {
        guard isEnabled, !isSyncing, Connectivity.shared.isOnline else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let changes = collectChanges(context)
            let body: JSON = .object(["since": cursor.map(JSON.string) ?? .null, "changes": .array(changes.map(\.json))])
            let response: JSON = try await APIClient.shared.perform("POST", "/v1/sync", body: body.data)
            applyResults(response["results"]?.array ?? [], sent: changes, context: context)
            applyRemote(response["changes"] ?? .null, context: context)
            cursor = response["cursor"]?.string
            context.saveQuietly()
            lastSync = .now
            UserDefaults.standard.set(lastSync, forKey: "lastSync")
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Outgoing

    struct Change {
        let entity: String
        let id: UUID
        let tripID: UUID
        let op: String
        let baseVersion: Int?
        let fields: [String: JSON]
        let object: any SyncableEntity

        var json: JSON {
            .object([
                "entity": .string(entity), "id": .string(id.uuidString), "trip_id": .string(tripID.uuidString),
                "op": .string(op), "base_version": baseVersion.map { .number(Double($0)) } ?? .null, "fields": .object(fields),
            ])
        }
    }

    private func collectChanges(_ context: ModelContext) -> [Change] {
        var out: [Change] = []
        let trips = (try? context.fetch(FetchDescriptor<Trip>())) ?? []
        for trip in trips {
            if let c = change(trip, entity: "trip", tripID: trip.id, all: Mapping.trip(trip)) { out.append(c) }
            // Children of a trip the server doesn't know yet go after the trip itself (same request).
            for s in trip.stops { if let c = change(s, entity: "stop", tripID: trip.id, all: Mapping.stop(s)) { out.append(c) } }
            for t in trip.travelers { if let c = change(t, entity: "traveler", tripID: trip.id, all: Mapping.traveler(t)) { out.append(c) } }
            // Bookings before events: events reference bookings (booking_id).
            for b in trip.bookings { if let c = change(b, entity: "booking", tripID: trip.id, all: Mapping.booking(b)) { out.append(c) } }
            for e in trip.events { if let c = change(e, entity: "event", tripID: trip.id, all: Mapping.event(e)) { out.append(c) } }
            for x in trip.expenses { if let c = change(x, entity: "expense", tripID: trip.id, all: Mapping.expense(x)) { out.append(c) } }
        }
        return Array(out.prefix(450))
    }

    private func change(_ obj: any SyncableEntity, entity: String, tripID: UUID, all: [String: JSON]) -> Change? {
        if obj.isRemoved {
            guard obj.remoteVersion > 0, !obj.dirtyFields.isEmpty else { return nil }
            return Change(entity: entity, id: obj.id, tripID: tripID, op: "delete", baseVersion: obj.remoteVersion, fields: [:], object: obj)
        }
        if obj.remoteVersion == 0 {
            return Change(entity: entity, id: obj.id, tripID: tripID, op: "upsert", baseVersion: nil,
                          fields: all.filter { !$0.value.isNull }, object: obj)
        }
        guard !obj.dirtyFields.isEmpty else { return nil }
        let keys = Set(obj.dirtyFields.flatMap { Mapping.serverKeys(for: $0) })
        let fields = all.filter { keys.contains($0.key) }
        guard !fields.isEmpty else { obj.dirtyFields = []; return nil }
        return Change(entity: entity, id: obj.id, tripID: tripID, op: "upsert", baseVersion: obj.remoteVersion, fields: fields, object: obj)
    }

    private func applyResults(_ results: [JSON], sent: [Change], context: ModelContext) {
        let byID = Dictionary(sent.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
        for r in results {
            guard let id = r["id"]?.string, let change = byID[id] else { continue }
            let status = r["status"]?.string ?? ""
            switch status {
            case "applied", "created", "deleted":
                change.object.dirtyFields = []
                if let v = r["version"]?.int { change.object.remoteVersion = v }
                else if status == "created" { change.object.remoteVersion = max(1, change.object.remoteVersion) }
            case "conflict":
                change.object.dirtyFields = []
                if let v = r["version"]?.int { change.object.remoteVersion = v }
                for c in r["conflicts"]?.array ?? [] {
                    conflicts.append(Conflict(entityID: change.id, entityTitle: Mapping.title(of: change.object),
                                              field: c["field"]?.string ?? "", serverValue: Mapping.display(c["server_value"]),
                                              yourValue: Mapping.display(c["your_value"])))
                }
            default:
                break  // error: keep dirty, retry later
            }
        }
    }

    // MARK: Incoming

    func applyRemote(_ changes: JSON, context: ModelContext) {
        let trips = (try? context.fetch(FetchDescriptor<Trip>())) ?? []
        var tripByID = Dictionary(trips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in changes["trip"]?.array ?? [] {
            guard let id = row["id"]?.string.flatMap(UUID.init(uuidString:)) else { continue }
            let trip = tripByID[id] ?? {
                let t = Trip(id: id, title: row["title"]?.string ?? "Trip")
                context.insert(t)
                tripByID[id] = t
                return t
            }()
            Mapping.apply(row, to: trip)
        }
        func parent(_ row: JSON) -> Trip? { row["trip_id"]?.string.flatMap(UUID.init(uuidString:)).flatMap { tripByID[$0] } }
        for row in changes["stop"]?.array ?? [] {
            guard let trip = parent(row), let id = row["id"]?.string.flatMap(UUID.init(uuidString:)) else { continue }
            let s = trip.stops.first { $0.id == id } ?? { let s = Stop(id: id, name: ""); s.trip = trip; context.insert(s); return s }()
            Mapping.apply(row, to: s)
        }
        for row in changes["traveler"]?.array ?? [] {
            guard let trip = parent(row), let id = row["id"]?.string.flatMap(UUID.init(uuidString:)) else { continue }
            let t = trip.travelers.first { $0.id == id } ?? { let t = Traveler(id: id, name: ""); t.trip = trip; context.insert(t); return t }()
            Mapping.apply(row, to: t)
            if let uid = row["user_id"]?.string, uid == APIClient.shared.userID { t.isMe = true }
        }
        for row in changes["event"]?.array ?? [] {
            guard let trip = parent(row), let id = row["id"]?.string.flatMap(UUID.init(uuidString:)) else { continue }
            let e = trip.events.first { $0.id == id } ?? { let e = TripEvent(id: id, title: ""); e.trip = trip; context.insert(e); return e }()
            Mapping.apply(row, to: e)
        }
        for row in changes["booking"]?.array ?? [] {
            guard let trip = parent(row), let id = row["id"]?.string.flatMap(UUID.init(uuidString:)) else { continue }
            let b = trip.bookings.first { $0.id == id } ?? { let b = Booking(id: id, category: .other, title: ""); b.trip = trip; context.insert(b); return b }()
            Mapping.apply(row, to: b)
        }
        for row in changes["expense"]?.array ?? [] {
            guard let trip = parent(row), let id = row["id"]?.string.flatMap(UUID.init(uuidString:)) else { continue }
            let x = trip.expenses.first { $0.id == id } ?? {
                let x = Expense(id: id, title: "", amount: 0, currency: trip.currency); x.trip = trip; context.insert(x); return x
            }()
            Mapping.apply(row, to: x)
        }
    }

    /// Import a full trip bundle returned by the API (e.g. after accepting an AI-researched plan or joining a trip).
    @discardableResult
    func importBundle(_ bundle: JSON, context: ModelContext) -> Trip? {
        var tripRow = bundle["trip"] ?? .null
        if case .object(var o) = tripRow, let role = bundle["trip"]?["role"] { o["role"] = role; tripRow = .object(o) }
        let tripID = tripRow["id"]?.string ?? ""
        func withTrip(_ rows: [JSON]) -> JSON {
            .array(rows.map { row in
                guard case .object(var o) = row else { return row }
                o["trip_id"] = .string(tripID)
                return .object(o)
            })
        }
        let changes: JSON = .object([
            "trip": .array([tripRow]),
            "stop": withTrip(bundle["stops"]?.array ?? []),
            "traveler": withTrip(bundle["travelers"]?.array ?? []),
            "event": withTrip(bundle["events"]?.array ?? []),
            "booking": withTrip(bundle["bookings"]?.array ?? []),
            "expense": withTrip(bundle["expenses"]?.array ?? []),
        ])
        applyRemote(changes, context: context)
        let trip = UUID(uuidString: tripID).flatMap { id in ((try? context.fetch(FetchDescriptor<Trip>())) ?? []).first { $0.id == id } }
        if let trip, let members = bundle["members"]?.array {
            trip.isShared = members.count > 1
            trip.myRole = tripRow["role"]?.string ?? trip.myRole
        }
        context.saveQuietly()
        return trip
    }
}

// MARK: - Field mapping (local ↔ server)

enum Mapping {
    static func serverKeys(for local: String) -> [String] {
        switch local {
        case "details": ["description"]
        case "startDate": ["start_date"]
        case "endDate": ["end_date"]
        case "budgetTotal": ["budget_total"]
        case "budgetByCategory": ["budget_by_category"]
        case "pace": ["pace"]
        case "origin": ["origin"]
        case "start", "startAt": ["start_at"]
        case "end", "endAt": ["end_at"]
        case "time": ["start_at", "end_at", "timezone"]
        case "price": ["price_amount", "price_currency"]
        case "location": ["location"]
        case "endLocation": ["end_location"]
        case "participants": ["participant_ids"]
        case "travelToNext": ["transport_to_next"]
        case "durationMinutes": ["duration_minutes"]
        case "allDay": ["all_day"]
        case "dates": ["arrive_date", "depart_date"]
        case "coordinate": ["lat", "lon"]
        case "countryCode": ["country_code"]
        case "confirmationCode": ["confirmation_code"]
        case "paidBy": ["paid_by"]
        case "split": ["split"]
        case "spentOn": ["spent_on"]
        case "fx": ["fx_rate_to_trip"]
        case "travelerNames": ["traveler_names"]
        case "manageURL": ["manage_url"]
        case "variant": ["variant_label", "variant_of"]
        case "returnTo", "return": ["return_to"]
        case "flexible", "flexibleDates": ["flexible_dates"]
        case "emoji": ["emoji"]
        case "stop": ["stop_id"]
        case "bookingID", "booking": ["booking_id"]
        case "offerID", "offer": ["offer_id"]
        case "isChild": ["is_child"]
        case "isSettlement": ["is_settlement"]
        default: [local]
        }
    }

    // Encoders
    static func d(_ v: Double?) -> JSON { v.map { .number($0) } ?? .null }
    static func s(_ v: String?) -> JSON { v.map { .string($0) } ?? .null }
    static func dt(_ v: Date?) -> JSON { v.map { .string(ISO8601.string($0)) } ?? .null }
    static func day(_ v: Date?) -> JSON { v.map { .string(ISO8601.day($0)) } ?? .null }
    static func enc<T: Encodable>(_ v: T?) -> JSON { v.map { JSON.from($0) } ?? .null }

    static func trip(_ t: Trip) -> [String: JSON] {
        [
            "title": .string(t.title), "status": .string(t.statusRaw), "kind": s(t.kindRaw), "start_date": day(t.startDate),
            "end_date": day(t.endDate), "currency": .string(t.currency), "budget_total": d(t.budgetTotal),
            "budget_by_category": .object(t.budgetByCategory.mapValues { .number($0) }), "pace": .string(t.paceRaw),
            "notes": .string(t.notes), "cover": enc(t.cover), "variant_label": s(t.variantLabel),
            "origin": t.originName.map { .object(["name": .string($0), "lat": d(t.originLat), "lon": d(t.originLon)]) } ?? .null,
            "return_to": t.returnName.map { .object(["name": .string($0), "lat": d(t.returnLat), "lon": d(t.returnLon)]) } ?? .null,
            "variant_of": t.variantOf.map { .string($0.uuidString) } ?? .null,
            "flexible_dates": t.flexibleMonth == nil && t.flexibleNights == nil ? .null : .object([
                "month": t.flexibleMonth.map { .number(Double($0)) } ?? .null,
                "nights": t.flexibleNights.map { .number(Double($0)) } ?? .null]),
        ]
    }

    static func stop(_ s: Stop) -> [String: JSON] {
        [
            "position": .number(Double(s.position)), "name": .string(s.name), "country_code": Self.s(s.countryCode),
            "lat": d(s.lat), "lon": d(s.lon), "timezone": Self.s(s.timezone), "arrive_date": day(s.arriveDate),
            "depart_date": day(s.departDate), "image": enc(s.image),
        ]
    }

    static func traveler(_ t: Traveler) -> [String: JSON] {
        ["name": .string(t.name), "emoji": .string(t.emoji), "is_child": .bool(t.isChild), "arrive_date": day(t.arriveDate),
         "depart_date": day(t.departDate)]
    }

    static func event(_ e: TripEvent) -> [String: JSON] {
        [
            "kind": .string(e.kindRaw), "title": .string(e.title), "description": .string(e.details), "start_at": dt(e.startAt),
            "end_at": dt(e.endAt), "timezone": s(e.timezone), "all_day": .bool(e.allDay),
            "duration_minutes": e.durationMinutes.map { .number(Double($0)) } ?? .null, "location": enc(e.location),
            "end_location": enc(e.endLocation), "price_amount": d(e.priceAmount), "price_currency": s(e.priceCurrency),
            "status": .string(e.statusRaw), "priority": .number(Double(e.priority)), "flexibility": .string(e.flexibilityRaw),
            "indoor": e.indoor.map { .bool($0) } ?? .null, "links": enc(e.links), "notes": .string(e.notes),
            "participant_ids": .array(e.participantIDs.map { .string($0.uuidString) }), "alternatives": enc(e.alternatives),
            "transport_to_next": enc(e.travelToNext), "images": enc(e.images),
            "stop_id": e.stopID.map { .string($0.uuidString) } ?? .null,
            "booking_id": e.bookingID.map { .string($0.uuidString) } ?? .null,
            "offer_id": s(e.offerID),
            "confirmation_code": s(e.confirmationCode),
        ]
    }

    static func booking(_ b: Booking) -> [String: JSON] {
        [
            "category": .string(b.categoryRaw), "provider": s(b.provider), "title": .string(b.title),
            "confirmation_code": s(b.confirmationCode), "status": .string(b.statusRaw), "start_at": dt(b.startAt),
            "end_at": dt(b.endAt), "price_amount": d(b.priceAmount), "price_currency": s(b.priceCurrency),
            "details": .object(b.details.mapValues { .string($0) }), "traveler_names": .array(b.travelerNames.map { .string($0) }),
            "manage_url": s(b.manageURL),
        ]
    }

    static func expense(_ x: Expense) -> [String: JSON] {
        [
            "title": .string(x.title), "category": .string(x.categoryRaw), "amount": .number(x.amount),
            "currency": .string(x.currency), "fx_rate_to_trip": d(x.fxRateToTrip),
            "paid_by": x.paidByID.map { .string($0.uuidString.lowercased()) } ?? .null,
            "split": .object(["mode": .string(x.splitMode),
                              "parts": .object(Dictionary(x.splitParts.map { ($0.key.lowercased(), JSON.number($0.value)) }, uniquingKeysWith: { a, _ in a })),
                              "participants": .array(x.participantIDs.map { .string($0.uuidString.lowercased()) })]),
            "spent_on": day(x.spentOn), "is_settlement": .bool(x.isSettlement),
        ]
    }

    // Decoders (skip fields the user is editing locally)
    private static func dirty(_ obj: any SyncableEntity, _ server: String) -> Bool {
        obj.dirtyFields.contains { serverKeys(for: $0).contains(server) }
    }

    static func apply(_ row: JSON, to t: Trip) {
        let skip = { (k: String) in dirty(t, k) }
        if !skip("title"), let v = row["title"]?.string { t.title = v }
        if !skip("status"), let v = row["status"]?.string { t.statusRaw = v }
        if !skip("kind") { t.kindRaw = row["kind"]?.string }
        if !skip("start_date") { t.startDate = row["start_date"]?.date }
        if !skip("end_date") { t.endDate = row["end_date"]?.date }
        if !skip("currency"), let v = row["currency"]?.string { t.currency = v }
        if !skip("budget_total") { t.budgetTotal = row["budget_total"]?.double }
        if !skip("budget_by_category") { t.budgetByCategory = row["budget_by_category"]?.object.compactMapValues(\.double) ?? [:] }
        if !skip("pace"), let v = row["pace"]?.string { t.paceRaw = v }
        if !skip("notes") { t.notes = row["notes"]?.string ?? "" }
        if !skip("cover") { t.cover = row["cover"]?.decode(ImageInfo.self) ?? t.cover }
        if !skip("origin"), let o = row["origin"], !o.isNull {
            t.originName = o["name"]?.string; t.originLat = o["lat"]?.double; t.originLon = o["lon"]?.double
        }
        if !skip("return_to") {
            let r = row["return_to"]
            t.returnName = r?["name"]?.string; t.returnLat = r?["lat"]?.double; t.returnLon = r?["lon"]?.double
        }
        if !skip("flexible_dates") {
            t.flexibleMonth = row["flexible_dates"]?["month"]?.int
            t.flexibleNights = row["flexible_dates"]?["nights"]?.int
        }
        t.variantLabel = row["variant_label"]?.string
        t.variantOf = row["variant_of"]?.string.flatMap(UUID.init(uuidString:))
        if let role = row["role"]?.string { t.myRole = role }
        t.isRemoved = row["deleted"]?.bool ?? false
        if let v = row["version"]?.int { t.remoteVersion = v }
    }

    static func apply(_ row: JSON, to s: Stop) {
        if !dirty(s, "name"), let v = row["name"]?.string { s.name = v }
        if !dirty(s, "position"), let v = row["position"]?.int { s.position = v }
        if !dirty(s, "country_code") { s.countryCode = row["country_code"]?.string }
        if !dirty(s, "lat") { s.lat = row["lat"]?.double; s.lon = row["lon"]?.double }
        if !dirty(s, "timezone") { s.timezone = row["timezone"]?.string }
        if !dirty(s, "arrive_date") { s.arriveDate = row["arrive_date"]?.date; s.departDate = row["depart_date"]?.date }
        if !dirty(s, "image") { s.image = row["image"]?.decode(ImageInfo.self) ?? s.image }
        s.isRemoved = row["deleted"]?.bool ?? false
        if let v = row["version"]?.int { s.remoteVersion = v }
    }

    static func apply(_ row: JSON, to t: Traveler) {
        if !dirty(t, "name"), let v = row["name"]?.string { t.name = v }
        if !dirty(t, "is_child") { t.isChild = row["is_child"]?.bool ?? false }
        if !dirty(t, "emoji"), let v = row["emoji"]?.string { t.emoji = v }
        t.userID = row["user_id"]?.string
        t.arriveDate = row["arrive_date"]?.date
        t.departDate = row["depart_date"]?.date
        t.isRemoved = row["deleted"]?.bool ?? false
        if let v = row["version"]?.int { t.remoteVersion = v }
    }

    static func apply(_ row: JSON, to e: TripEvent) {
        let skip = { (k: String) in dirty(e, k) }
        if !skip("kind"), let v = row["kind"]?.string { e.kindRaw = v }
        if !skip("title"), let v = row["title"]?.string { e.title = v }
        if !skip("description") { e.details = row["description"]?.string ?? "" }
        if !skip("start_at") { e.startAt = row["start_at"]?.date }
        if !skip("end_at") { e.endAt = row["end_at"]?.date }
        if !skip("timezone") { e.timezone = row["timezone"]?.string }
        if !skip("all_day") { e.allDay = row["all_day"]?.bool ?? false }
        if !skip("duration_minutes") { e.durationMinutes = row["duration_minutes"]?.int }
        if !skip("location") { e.location = row["location"]?.decode(PlaceRef.self) }
        if !skip("end_location") { e.endLocation = row["end_location"]?.decode(PlaceRef.self) }
        if !skip("price_amount") { e.priceAmount = row["price_amount"]?.double; e.priceCurrency = row["price_currency"]?.string }
        if !skip("status"), let v = row["status"]?.string { e.statusRaw = v }
        if !skip("priority"), let v = row["priority"]?.int { e.priority = v }
        if !skip("flexibility"), let v = row["flexibility"]?.string { e.flexibilityRaw = v }
        if !skip("indoor") { e.indoor = row["indoor"]?.bool }
        if !skip("links") { e.links = row["links"]?.decode([LinkRef].self) ?? [] }
        if !skip("notes") { e.notes = row["notes"]?.string ?? "" }
        if !skip("participant_ids") { e.participantIDs = row["participant_ids"]?.array.compactMap { $0.string.flatMap(UUID.init(uuidString:)) } ?? [] }
        if !skip("alternatives") { e.alternatives = row["alternatives"]?.decode([AlternativeRef].self) ?? [] }
        if !skip("transport_to_next") { e.travelToNext = row["transport_to_next"]?.decode(TravelLeg.self) }
        if !skip("images") { e.images = row["images"]?.decode([ImageInfo].self) ?? [] }
        if !skip("stop_id") { e.stopID = row["stop_id"]?.string.flatMap(UUID.init(uuidString:)) }
        if !skip("offer_id") { e.offerID = row["offer_id"]?.string ?? e.offerID }
        if !skip("confirmation_code") { e.confirmationCode = row["confirmation_code"]?.string ?? e.confirmationCode }
        if !skip("booking_id") { e.bookingID = row["booking_id"]?.string.flatMap(UUID.init(uuidString:)) ?? e.bookingID }
        e.isRemoved = row["deleted"]?.bool ?? false
        if let v = row["version"]?.int { e.remoteVersion = v }
        if let at = row["updated_at"]?.date { e.updatedAt = at }
    }

    static func apply(_ row: JSON, to b: Booking) {
        if let v = row["category"]?.string { b.categoryRaw = v }
        b.provider = row["provider"]?.string
        if let v = row["title"]?.string { b.title = v }
        b.confirmationCode = row["confirmation_code"]?.string
        if let v = row["status"]?.string { b.statusRaw = v }
        b.startAt = row["start_at"]?.date
        b.endAt = row["end_at"]?.date
        b.priceAmount = row["price_amount"]?.double
        b.priceCurrency = row["price_currency"]?.string
        b.details = row["details"]?.object.compactMapValues { $0.string ?? $0.double.map { String($0) } } ?? [:]
        b.travelerNames = row["traveler_names"]?.array.compactMap(\.string) ?? []
        b.manageURL = row["manage_url"]?.string
        if let v = row["source"]?.string { b.sourceRaw = v }
        b.isRemoved = row["deleted"]?.bool ?? false
        if let v = row["version"]?.int { b.remoteVersion = v }
    }

    static func apply(_ row: JSON, to x: Expense) {
        if !dirty(x, "title"), let v = row["title"]?.string { x.title = v }
        if !dirty(x, "category"), let v = row["category"]?.string { x.categoryRaw = v }
        if !dirty(x, "amount"), let v = row["amount"]?.double { x.amount = v }
        if !dirty(x, "currency"), let v = row["currency"]?.string { x.currency = v }
        x.fxRateToTrip = row["fx_rate_to_trip"]?.double
        if !dirty(x, "paid_by") { x.paidByID = row["paid_by"]?.string.flatMap(UUID.init(uuidString:)) }
        if !dirty(x, "split"), let split = row["split"] {
            x.splitMode = split["mode"]?.string ?? "equal"
            x.splitParts = split["parts"]?.object.compactMapValues(\.double) ?? [:]
            x.participantIDs = split["participants"]?.array.compactMap { $0.string.flatMap(UUID.init(uuidString:)) } ?? []
        }
        if !dirty(x, "spent_on"), let v = row["spent_on"]?.date { x.spentOn = v }
        x.isSettlement = row["is_settlement"]?.bool ?? false
        x.isRemoved = row["deleted"]?.bool ?? false
        if let v = row["version"]?.int { x.remoteVersion = v }
    }

    static func title(of obj: any SyncableEntity) -> String {
        switch obj {
        case let t as Trip: t.title
        case let e as TripEvent: e.title
        case let s as Stop: s.name
        case let b as Booking: b.title
        case let x as Expense: x.title
        case let t as Traveler: t.name
        default: ""
        }
    }

    static func display(_ value: JSON?) -> String {
        switch value {
        case .string(let s)?: s
        case .number(let n)?: n.formatted()
        case .bool(let b)?: b ? "Yes" : "No"
        case .null?, nil: "—"
        default: "…"
        }
    }
}
