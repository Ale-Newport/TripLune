import Foundation
import Testing
@testable import TripLune

/// Mirrors backend/tests/test_logic.py (money) plus photo organisation and trip statistics.
struct MoneyMathTests {
    private func d(_ s: String) -> Decimal { Decimal(string: s)! }

    @Test func balancesAndSettleUp() {
        let travelers = ["ana", "ben", "cai"]
        let expenses = [
            MoneyMath.Entry(amountTrip: 90, paidBy: "ana", split: .init(mode: "equal")),
            MoneyMath.Entry(amountTrip: 60, paidBy: "ben", split: .init(mode: "exact", parts: [.init("ben", 20), .init("cai", 40)])),
            MoneyMath.Entry(amountTrip: 30, paidBy: "cai", split: .init(mode: "shares", parts: [.init("ana", 1), .init("ben", 2)])),
        ]
        let bal = MoneyMath.balances(expenses, travelers: travelers)
        #expect(bal.values.reduce(0, +) == 0)
        #expect(bal == ["ana": d("50.00"), "ben": d("-10.00"), "cai": d("-40.00")])
        let transfers = MoneyMath.settle(bal)
        let set = Set(transfers.map { "\($0.from)>\($0.to)>\(MoneyMath.double($0.amount))" })
        #expect(set == ["cai>ana>40.0", "ben>ana>10.0"])
    }

    @Test func equalSplitRoundingNeverLosesCents() {
        let shares = MoneyMath.shares(MoneyMath.Entry(amountTrip: 100, paidBy: nil, split: .init(mode: "equal")), travelers: ["a", "b", "c"])
        #expect(shares.values.reduce(0, +) == 100)
        // The first member absorbs the rounding difference, like the server.
        #expect(shares["a"] == d("33.34"))
        #expect(shares["b"] == d("33.33"))
    }

    @Test func equalSplitUsesParticipantsInTripOnly() {
        let e = MoneyMath.Entry(amountTrip: 10, paidBy: "a", split: .init(mode: "equal", participants: ["b", "zz"]))
        let shares = MoneyMath.shares(e, travelers: ["a", "b"])
        #expect(shares == ["b": 10])
        // No valid participants → everyone.
        let all = MoneyMath.shares(MoneyMath.Entry(amountTrip: 10, paidBy: "a", split: .init(mode: "equal", participants: ["zz"])),
                                   travelers: ["a", "b"])
        #expect(all == ["a": 5, "b": 5])
    }

    @Test func sharesModeLastTakesRemainder() {
        let e = MoneyMath.Entry(amountTrip: 100, paidBy: "a", split: .init(mode: "shares", parts: [.init("a", 1), .init("b", 1), .init("c", 1)]))
        let s = MoneyMath.shares(e, travelers: ["a", "b", "c"])
        #expect(s["a"] == d("33.33") && s["b"] == d("33.33") && s["c"] == d("33.34"))
        #expect(s.values.reduce(0, +) == 100)
    }

    @Test func roundHalfUp() {
        #expect(MoneyMath.q(d("2.345")) == d("2.35"))
        #expect(MoneyMath.q(d("-2.345")) == d("-2.35"))
        #expect(MoneyMath.q(d("2.344")) == d("2.34"))
    }

    @Test func settlementExpenseClearsBalances() {
        var expenses = [MoneyMath.Entry(amountTrip: 80, paidBy: "a", split: .init(mode: "equal"))]
        let bal = MoneyMath.balances(expenses, travelers: ["a", "b"])
        let t = MoneyMath.settle(bal)
        #expect(t.count == 1 && t[0].from == "b" && t[0].to == "a" && t[0].amount == 40)
        // "Mark as paid" records the debtor paying the creditor an exact share.
        expenses.append(MoneyMath.Entry(amountTrip: 40, paidBy: "b", split: .init(mode: "exact", parts: [.init("a", 40)]), isSettlement: true))
        let after = MoneyMath.balances(expenses, travelers: ["a", "b"])
        #expect(after == ["a": 0, "b": 0])
        #expect(MoneyMath.settle(after).isEmpty)
    }

    @Test func settleOrdersLargestFirst() {
        let t = MoneyMath.settle(["a": 70, "b": -50, "c": -20, "d": 0])
        #expect(t.map(\.from) == ["b", "c"])
        #expect(t.map(\.amount) == [50, 20])
    }

    @Test func budgetSummary() {
        let events = [
            MoneyMath.PricedEvent(kind: "flight", priceAmount: 200, priceCurrency: "EUR", priceTrip: 200, status: "confirmed"),
            MoneyMath.PricedEvent(kind: "stay", priceAmount: 300, priceCurrency: "EUR", priceTrip: 300, status: "selected"),
            MoneyMath.PricedEvent(kind: "activity", priceAmount: 50, priceCurrency: "USD", priceTrip: nil, status: "proposal"),
        ]
        let expenses = [MoneyMath.Entry(amountTrip: 40, paidBy: nil, category: "food", spentOn: "2027-03-10")]
        let s = MoneyMath.budgetSummary(budgetTotal: 600, budgetByCategory: ["food": 30], events: events, expenses: expenses, currency: "EUR")
        #expect(s.booked == 200 && s.planned == 300 && s.spent == 40 && s.remaining == 60)
        #expect(s.unconvertedItems == 1)
        #expect(s.categories.first { $0.category == "food" }?.overBudget == true)
        #expect(s.spentByDay.first?.day == "2027-03-10")
        #expect(!s.overBudget)
    }

    @Test func budgetSummarySkipsSettlementsAndCancelled() {
        let events = [MoneyMath.PricedEvent(kind: "tour", priceAmount: 80, priceCurrency: "EUR", priceTrip: 80, status: "cancelled")]
        let expenses = [
            MoneyMath.Entry(amountTrip: 25, paidBy: "a", category: "shopping"),
            MoneyMath.Entry(amountTrip: 99, paidBy: "b", category: "other", isSettlement: true),
        ]
        let s = MoneyMath.budgetSummary(budgetTotal: 20, budgetByCategory: [:], events: events, expenses: expenses, currency: "EUR")
        #expect(s.spent == 25 && s.planned == 0 && s.booked == 0)
        #expect(s.remaining == -5 && s.overBudget)
    }

    @Test func travelerTotalsExcludeSettlements() {
        let expenses = [
            MoneyMath.Entry(amountTrip: 60, paidBy: "a", split: .init(mode: "equal")),
            MoneyMath.Entry(amountTrip: 30, paidBy: "b", split: .init(mode: "exact", parts: [.init("a", 30)]), isSettlement: true),
        ]
        let totals = MoneyMath.travelerTotals(expenses, travelers: ["a", "b"])
        #expect(totals["a"]?.paid == 60 && totals["a"]?.share == 30)
        #expect(totals["b"]?.paid == 0 && totals["b"]?.share == 30)
    }

    @Test func csvEscaping() {
        let csv = MoneyMath.csv(rows: [["a", "b,c"], ["say \"hi\"", "x"]])
        #expect(csv == "a,\"b,c\"\r\n\"say \"\"hi\"\"\",x\r\n")
    }

    @Test func decimalFromDoubleUsesShortestRepresentation() {
        #expect(MoneyMath.dec(0.1) == d("0.1"))
        #expect(MoneyMath.dec(19.99) == d("19.99"))
    }
}

struct MemoryOrganizerTests {
    let lisbon = MemoryStopInfo(id: UUID(), name: "Lisbon", lat: 38.7223, lon: -9.1393, countryCode: "PT", position: 0)
    let porto = MemoryStopInfo(id: UUID(), name: "Porto", lat: 41.1579, lon: -8.6291, countryCode: "PT", position: 1)

    @Test func haversine() {
        let km = MemoryGeo.distance(38.7223, -9.1393, 41.1579, -8.6291) / 1000
        #expect(km > 270 && km < 280)
        #expect(MemoryGeo.distance(10, 10, 10, 10) == 0)
    }

    @Test func photosWithoutGPSStayUnplaced() {
        let p = MemoryPhotoInfo(id: UUID(), takenAt: .now, lat: nil, lon: nil)
        let placement = MemoryOrganizer.place(p, stops: [lisbon, porto], events: [])
        #expect(placement.stopID == nil && placement.eventID == nil && placement.placeName == nil)
    }

    @Test func nearestStopWithinRadius() {
        let near = MemoryPhotoInfo(id: UUID(), takenAt: nil, lat: 41.14, lon: -8.61)
        #expect(MemoryOrganizer.place(near, stops: [lisbon, porto], events: []).stopID == porto.id)
        let far = MemoryPhotoInfo(id: UUID(), takenAt: nil, lat: 51.5, lon: -0.12)  // London
        #expect(MemoryOrganizer.place(far, stops: [lisbon, porto], events: []).stopID == nil)
    }

    @Test func eventMatchNeedsTimeOverlapAndDistance() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = MemoryEventInfo(id: UUID(), title: "Belém Tower", kind: "activity", start: start, end: start.addingTimeInterval(3600),
                                    lat: 38.6916, lon: -9.2160)
        let during = MemoryPhotoInfo(id: UUID(), takenAt: start.addingTimeInterval(1200), lat: 38.6920, lon: -9.2150)
        let placed = MemoryOrganizer.place(during, stops: [lisbon], events: [event])
        #expect(placed.eventID == event.id && placed.stopID == lisbon.id && placed.placeName == "Belém Tower")
        let later = MemoryPhotoInfo(id: UUID(), takenAt: start.addingTimeInterval(4 * 3600), lat: 38.6920, lon: -9.2150)
        #expect(MemoryOrganizer.place(later, stops: [lisbon], events: [event]).eventID == nil)
        let farAway = MemoryPhotoInfo(id: UUID(), takenAt: start.addingTimeInterval(1200), lat: 38.7139, lon: -9.1335)  // ~7 km
        #expect(MemoryOrganizer.place(farAway, stops: [lisbon], events: [event]).eventID == nil)
        var cancelled = event
        cancelled.cancelled = true
        #expect(MemoryOrganizer.place(during, stops: [lisbon], events: [cancelled]).eventID == nil)
    }

    @Test func groupByDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        let d1 = cal.date(from: DateComponents(year: 2027, month: 3, day: 12, hour: 23, minute: 30))!
        let d2 = cal.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 0, minute: 15))!
        let photos = [
            MemoryPhotoInfo(id: UUID(), takenAt: d2, lat: nil, lon: nil),
            MemoryPhotoInfo(id: UUID(), takenAt: d1, lat: nil, lon: nil),
            MemoryPhotoInfo(id: UUID(), takenAt: nil, lat: nil, lon: nil),
        ]
        let grouped = MemoryOrganizer.groupByDay(photos, calendar: cal)
        #expect(grouped.days.count == 2)
        #expect(grouped.days[0].photos.first?.takenAt == d1)
        #expect(grouped.undated.count == 1)
    }

    @Test func pickPrefersFavouritesAndSpreads() {
        let items = Array(0..<20)
        let picked = MemoryOrganizer.pick(items, limit: 5) { $0 == 17 }
        #expect(picked.count == 5)
        #expect(picked.contains(17))
        #expect(picked == picked.sorted())
        #expect(MemoryOrganizer.pick([1, 2], limit: 5) { _ in false } == [1, 2])
    }

    @Test func tripStats() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let events = [
            MemoryEventInfo(id: UUID(), title: "Flight", kind: "flight", start: start, lat: 51.47, lon: -0.4543, endLat: 38.7742, endLon: -9.1342),
            MemoryEventInfo(id: UUID(), title: "Train", kind: "train", start: start.addingTimeInterval(86_400), lat: 38.7139, lon: -9.1224,
                            endLat: 41.1489, endLon: -8.5853),
            MemoryEventInfo(id: UUID(), title: "Cancelled", kind: "flight", start: start.addingTimeInterval(2 * 86_400), lat: 0, lon: 0,
                            cancelled: true),
        ]
        let s = MemoryStats.compute(days: 4, origin: (51.5072, -0.1276), stops: [porto, lisbon], events: events, photos: 12, journalEntries: 3)
        #expect(s.days == 4 && s.cities == 2 && s.countries == 1 && s.photos == 12)
        #expect(s.flights == 1 && s.trains == 1)
        // London → Lisbon → Porto (stops sorted by position, starting from home).
        #expect(s.kmBetweenStops > 1_800 && s.kmBetweenStops < 1_900)
        #expect(s.kmBetweenEvents > 1_800)
    }
}
