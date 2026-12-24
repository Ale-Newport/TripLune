import Foundation
import SwiftData
import Testing
@testable import TripLune

@MainActor
struct CoreTests {
    private func context() throws -> ModelContext {
        ModelContext(Store.makeContainer(inMemory: true))
    }

    @Test func isoDatesParseWithAndWithoutOffsets() {
        #expect(ISO8601.parse("2027-03-12T10:30:00+01:00") != nil)
        #expect(ISO8601.parse("2027-03-12T10:30:00.123Z") != nil)
        #expect(ISO8601.parse("2027-03-12") != nil)
        #expect(ISO8601.day(ISO8601.parse("2027-03-12")!) == "2027-03-12")
    }

    @Test func jsonRoundTripAndAccessors() throws {
        let raw = #"{"a":1,"b":[true,"x",null],"c":{"d":2.5}}"#
        let json = try JSONDecoder().decode(JSON.self, from: Data(raw.utf8))
        #expect(json["a"]?.int == 1)
        #expect(json["b"]?[0]?.bool == true)
        #expect(json["b"]?[2]?.isNull == true)
        #expect(json["c"]?["d"]?.double == 2.5)
        let again = try JSONDecoder().decode(JSON.self, from: json.data)
        #expect(again == json)
    }

    @Test func syncMappingRoundTripsAnEvent() throws {
        let ctx = try context()
        let trip = Trip(title: "Rome")
        ctx.insert(trip)
        let event = TripEvent(kind: .activity, title: "Colosseum", startAt: ISO8601.parse("2027-03-13T10:00:00+01:00"),
                              location: PlaceRef(name: "Colosseum", lat: 41.89, lon: 12.49))
        event.priceAmount = 18
        event.priceCurrency = "EUR"
        event.indoor = false
        event.trip = trip
        ctx.insert(event)
        var row = Mapping.event(event)
        row["id"] = .string(event.id.uuidString)
        row["version"] = .number(3)

        let copy = TripEvent(title: "")
        Mapping.apply(.object(row), to: copy)
        #expect(copy.title == "Colosseum")
        #expect(copy.location?.lat == 41.89)
        #expect(copy.priceAmount == 18)
        #expect(copy.indoor == false)
        #expect(copy.remoteVersion == 3)
        #expect(copy.startAt == event.startAt)
    }

    @Test func remoteChangesDoNotOverwriteLocalEdits() throws {
        let event = TripEvent(title: "Local title")
        event.touch("title")
        Mapping.apply(.object(["title": .string("Server title"), "notes": .string("From Ana")]), to: event)
        #expect(event.title == "Local title")
        #expect(event.notes == "From Ana")
    }

    @Test func serverKeysCoverCompositeFields() {
        #expect(Mapping.serverKeys(for: "price") == ["price_amount", "price_currency"])
        #expect(Mapping.serverKeys(for: "details") == ["description"])
        #expect(Mapping.serverKeys(for: "title") == ["title"])
    }

    @Test func importBundleCreatesTripWithChildren() throws {
        let ctx = try context()
        let tripID = UUID().uuidString
        let bundle: JSON = .object([
            "trip": .object(["id": .string(tripID), "title": .string("Lisbon"), "currency": .string("EUR"),
                             "start_date": .string("2027-04-01"), "end_date": .string("2027-04-04"), "role": .string("owner"),
                             "version": .number(1)]),
            "stops": .array([.object(["id": .string(UUID().uuidString), "name": .string("Lisbon"), "position": .number(0),
                                      "lat": .number(38.72), "lon": .number(-9.14)])]),
            "events": .array([.object(["id": .string(UUID().uuidString), "title": .string("Belém Tower"), "kind": .string("activity"),
                                       "status": .string("proposal"), "start_at": .string("2027-04-02T10:00:00+01:00")])]),
            "travelers": .array([]), "bookings": .array([]), "expenses": .array([]),
            "members": .array([.object(["user_id": .string("u1"), "role": .string("owner")])]),
        ])
        let trip = try #require(SyncEngine.shared.importBundle(bundle, context: ctx))
        #expect(trip.title == "Lisbon")
        #expect(trip.liveStops.first?.name == "Lisbon")
        #expect(trip.liveEvents.first?.title == "Belém Tower")
        #expect(trip.remoteVersion == 1)
        #expect(trip.days.count == 4)
    }

    @Test func softDeleteKeepsServerKnownEntities() throws {
        let ctx = try context()
        let fresh = TripEvent(title: "Never synced")
        let synced = TripEvent(title: "On server")
        synced.remoteVersion = 2
        ctx.insert(fresh)
        ctx.insert(synced)
        fresh.remove(from: ctx)
        synced.remove(from: ctx)
        try ctx.save()
        let left = try ctx.fetch(FetchDescriptor<TripEvent>())
        #expect(left.map(\.title) == ["On server"])
        #expect(synced.isRemoved && synced.dirtyFields.contains("deleted"))
    }

    @Test func demoTripIsLabelledAndComplete() throws {
        let ctx = try context()
        let trip = DemoData.seed(into: ctx)
        #expect(trip.title.hasPrefix("Demo"))
        #expect(trip.notes == DemoData.marker)
        #expect(trip.liveEvents.count >= 10)
        #expect(trip.liveEvents.allSatisfy { $0.priceAmount == nil })  // no invented prices
    }

    @Test func catalogsLoadBundledData() {
        #expect(AirportsDB.all.count > 3000)
        #expect(AirportsDB.get("LHR")?.city == "London")
        let near = AirportsDB.nearest(lat: 51.5072, lon: -0.1276, limit: 3, maxKm: 80)
        #expect(near.contains { $0.0.iata == "LHR" || $0.0.iata == "LCY" })
        #expect(DestinationCatalog.all.count >= 60)
        #expect(DestinationCatalog.flag("PT") == "🇵🇹")
        #expect(!DestinationCatalog.picks(month: 4, tags: ["romantic"]).isEmpty)
    }

    @Test func tripPhases() {
        let cal = Calendar.current
        let trip = Trip(title: "Now", startDate: cal.date(byAdding: .day, value: -1, to: .now), endDate: cal.date(byAdding: .day, value: 1, to: .now))
        #expect(trip.phase() == .active)
        let later = Trip(title: "Later", startDate: cal.date(byAdding: .day, value: 5, to: .now))
        #expect(later.phase() == .upcoming)
        #expect(Trip(title: "Idea").phase() == .undated)
    }
}
