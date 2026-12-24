import Foundation
import Testing
@testable import TripLune

struct TripsLogicTests {
    typealias Item = ItineraryLogic.Item
    typealias Point = ItineraryLogic.Point

    let lisbon = TimeZone(identifier: "Europe/Lisbon")!

    func at(_ hour: Int, _ minute: Int = 0, day: Int = 12, tz: TimeZone? = nil) -> Date {
        DayKey.calendar(tz ?? lisbon).date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute))!
    }

    func item(_ title: String, kind: EventKind = .activity, start: Date?, minutes: Int = 60, flexibility: Flexibility = .flexible,
              at point: Point? = nil, status: BookingStatus = .proposal) -> Item {
        Item(id: UUID(), kind: kind, title: title, start: start, end: start?.addingTimeInterval(Double(minutes * 60)),
             durationMinutes: minutes, status: status, flexibility: flexibility, location: point, timeZone: lisbon)
    }

    // MARK: DayKey

    @Test func dayKeyArithmetic() {
        let k = DayKey(year: 2027, month: 2, day: 27)
        #expect(k.adding(days: 2) == DayKey(year: 2027, month: 3, day: 1))
        #expect(k.days(to: DayKey(year: 2027, month: 3, day: 3)) == 4)
        #expect(DayKey(string: "2027-03-12") == DayKey(year: 2027, month: 3, day: 12))
        #expect(DayKey(year: 2027, month: 3, day: 12).description == "2027-03-12")
        #expect(DayKey(year: 2026, month: 12, day: 31) < DayKey(year: 2027, month: 1, day: 1))
    }

    @Test func dayKeyUsesTheEventsTimeZone() {
        // 23:30 in Lisbon on the 12th is already the 13th in Tokyo.
        let d = at(23, 30)
        #expect(DayKey(d, timeZone: lisbon) == DayKey(year: 2027, month: 3, day: 12))
        #expect(DayKey(d, timeZone: TimeZone(identifier: "Asia/Tokyo")!) == DayKey(year: 2027, month: 3, day: 13))
    }

    // MARK: Nights

    @Test func splitNightsEvenlyWithRemainderFirst() {
        #expect(ItineraryLogic.splitNights(7, across: 3) == [3, 2, 2])
        #expect(ItineraryLogic.splitNights(2, across: 3) == [1, 1, 0])
        #expect(ItineraryLogic.splitNights(5, across: 1) == [5])
        #expect(ItineraryLogic.splitNights(4, across: 0) == [])
        #expect(ItineraryLogic.splitNights(-3, across: 2) == [0, 0])
    }

    // MARK: Travel estimates

    @Test func shortHopsAreWalked() {
        let a = Point(lat: 38.7117, lon: -9.1303), b = Point(lat: 38.7110, lon: -9.1320)
        let leg = ItineraryLogic.bestCityLeg(a, b)
        #expect(leg.mode == .walk)
        #expect(leg.minutes >= 1 && leg.minutes <= 5)
    }

    @Test func longerHopsUseTransport() {
        let alfama = Point(lat: 38.7114, lon: -9.1300), belem = Point(lat: 38.6979, lon: -9.2068)
        let leg = ItineraryLogic.bestCityLeg(alfama, belem)
        #expect(leg.mode != .walk)
        #expect(ItineraryLogic.meters(alfama, belem) > 6000)
    }

    // MARK: Conflicts

    @Test func detectsOverlaps() {
        let a = item("Museum", start: at(10), minutes: 120)
        let b = item("Lunch", kind: .restaurant, start: at(11))
        let conflicts = ItineraryLogic.detectConflicts([a, b], pace: .balanced)
        #expect(conflicts.contains { $0.kind == .overlap && $0.eventIDs == [a.id, b.id] && $0.severity == .error })
    }

    @Test func staysAndAllDayItemsDontOverlap() {
        let stay = item("Hotel", kind: .stay, start: at(15), minutes: 3 * 24 * 60)
        let dinner = item("Dinner", kind: .restaurant, start: at(20))
        #expect(ItineraryLogic.detectConflicts([stay, dinner], pace: .balanced).isEmpty)
    }

    @Test func cancelledItemsAreIgnored() {
        let a = item("Museum", start: at(10), minutes: 120)
        let b = item("Tour", start: at(11), status: .cancelled)
        #expect(ItineraryLogic.detectConflicts([a, b], pace: .balanced).isEmpty)
    }

    @Test func flagsInsufficientTravelTime() {
        let alfama = Point(lat: 38.7114, lon: -9.1300), belem = Point(lat: 38.6979, lon: -9.2068)
        let a = item("Castle", start: at(10), at: alfama)
        let b = item("Monastery", start: at(11, 5), at: belem)
        let conflicts = ItineraryLogic.detectConflicts([a, b], pace: .balanced)
        let travel = conflicts.first { $0.kind == .travelTime }
        #expect(travel != nil)
        #expect(travel?.eventIDs == [a.id, b.id])
    }

    @Test func knownTravelTimeOverridesEstimate() {
        let alfama = Point(lat: 38.7114, lon: -9.1300), belem = Point(lat: 38.6979, lon: -9.2068)
        var a = item("Castle", start: at(10), at: alfama)
        a.legToNextMinutes = 4  // e.g. MapKit found a fast tram
        let b = item("Monastery", start: at(11, 5), at: belem)
        #expect(ItineraryLogic.detectConflicts([a, b], pace: .balanced).isEmpty)
    }

    @Test func flightsNeedTheAirportBuffer() {
        let hotel = Point(lat: 38.7114, lon: -9.1300), airport = Point(lat: 38.7742, lon: -9.1342)
        let a = item("Lunch", kind: .restaurant, start: at(13), at: hotel)
        let flight = item("Flight to London", kind: .flight, start: at(15, 30), flexibility: .fixed, at: airport)
        let conflicts = ItineraryLogic.detectConflicts([a, flight], pace: .balanced)
        #expect(conflicts.contains { $0.kind == .travelTime && $0.message.contains("airport") })
        let early = item("Lunch", kind: .restaurant, start: at(11), at: hotel)
        #expect(ItineraryLogic.detectConflicts([early, flight], pace: .balanced).isEmpty)
    }

    @Test func transportWithoutArrivalPlaceSkipsTravelCheck() {
        let heathrow = Point(lat: 51.47, lon: -0.4543), alfama = Point(lat: 38.7114, lon: -9.1300)
        let flight = item("Flight", kind: .flight, start: at(8), minutes: 165, flexibility: .fixed, at: heathrow)
        let walk = item("Viewpoint", start: at(11), at: alfama)
        #expect(ItineraryLogic.detectConflicts([flight, walk], pace: .balanced).isEmpty)
    }

    @Test func overloadedDayDependsOnPace() {
        let items = (0..<7).map { i in item("Stop \(i)", start: at(8 + i * 2), minutes: 60) }
        #expect(ItineraryLogic.detectConflicts(items, pace: .balanced).contains { $0.kind == .overloadedDay })
        #expect(!ItineraryLogic.detectConflicts(items, pace: .intense).contains { $0.kind == .overloadedDay })
        var relaxedOptional = items
        for i in 0..<3 { relaxedOptional[i].flexibility = .optional }
        #expect(!ItineraryLogic.detectConflicts(relaxedOptional, pace: .balanced).contains { $0.kind == .overloadedDay })
    }

    // MARK: Optimise

    @Test func optimiseReordersByNearestNeighbourAndKeepsFixedItems() throws {
        let hotel = Point(lat: 38.7110, lon: -9.1300)
        let near = Point(lat: 38.7120, lon: -9.1310)
        let mid = Point(lat: 38.7050, lon: -9.1500)
        let far = Point(lat: 38.6979, lon: -9.2068)
        let farFirst = item("Far", start: at(10), minutes: 60, at: far)
        let nearLater = item("Near", start: at(12), minutes: 60, at: near)
        let midLast = item("Mid", start: at(15), minutes: 60, at: mid)
        let fixedLunch = item("Booked lunch", kind: .restaurant, start: at(13), minutes: 60, flexibility: .fixed, at: mid)
        let plan = try #require(ItineraryLogic.optimiseDay([farFirst, nearLater, midLast, fixedLunch], from: hotel))
        #expect(plan.orderChanged)
        #expect(plan.slots.map(\.id) == [nearLater.id, midLast.id, farFirst.id])
        #expect(plan.metersAfter < plan.metersBefore)
        #expect(!plan.slots.contains { $0.id == fixedLunch.id })
        for slot in plan.slots {
            #expect(!(slot.newStart < at(14) && slot.newEnd > at(13)), "Must not overlap the fixed lunch")
            #expect(slot.newEnd.timeIntervalSince(slot.newStart) == 3600, "Keeps duration")
        }
    }

    @Test func optimiseNeedsTwoFlexibleLocatedItems() {
        let p = Point(lat: 38.71, lon: -9.13)
        #expect(ItineraryLogic.optimiseDay([item("Only", start: at(10), at: p)], from: nil) == nil)
        #expect(ItineraryLogic.optimiseDay([item("A", start: at(10), at: p), item("B", start: at(12))], from: nil) == nil)
    }

    // MARK: Drag & drop re-timing

    @Test func retimeKeepsSlotsAndDurations() {
        let a = item("A", start: at(10), minutes: 60)
        let b = item("B", start: at(12), minutes: 90)
        let c = item("C", start: at(15), minutes: 30)
        // Drag C to the front.
        let times = ItineraryLogic.retime([c, a, b])
        #expect(times[c.id]?.start == at(10))
        #expect(times[c.id]?.duration == 1800)
        #expect(times[a.id]?.start == at(12))
        #expect(times[b.id]?.start == at(15))
        #expect(times[b.id]?.duration == 5400)
    }

    @Test func retimePushesPastOverlapsAndFixedItems() {
        let long = item("Long", start: at(10), minutes: 240)
        let short = item("Short", start: at(11), minutes: 60)
        let fixed = item("Train", kind: .train, start: at(14), minutes: 60, flexibility: .fixed)
        // Long now goes second: it can't start before Short ends, nor overlap the fixed train.
        let times = ItineraryLogic.retime([short, long, fixed])
        #expect(times[short.id]?.start == at(10))
        #expect(times[long.id]?.start == at(15))
        #expect(times[fixed.id] == nil)
    }

    @Test func shiftKeepsLocalTimeOfDay() {
        let d = at(9, 45)
        let moved = ItineraryLogic.shift(d, to: DayKey(year: 2027, month: 3, day: 14), timeZone: lisbon)
        #expect(moved == at(9, 45, day: 14))
    }

    @Test func firstFreeStartSkipsBusyBlocks() {
        let busy = [DateInterval(start: at(10), end: at(11)), DateInterval(start: at(11), end: at(12, 30))]
        let start = ItineraryLogic.firstFreeStart(desired: at(10, 15), duration: 3600, busy: busy, latestEnd: at(23))
        #expect(start == at(12, 30))
        let fallback = ItineraryLogic.firstFreeStart(desired: at(10, 15), duration: 3600, busy: busy, latestEnd: at(12))
        #expect(fallback == at(10, 15))
    }

    @Test func roundingToFiveMinutes() {
        #expect(ItineraryLogic.roundUp(at(10, 1), minutes: 5) == at(10, 5))
        #expect(ItineraryLogic.roundUp(at(10, 5), minutes: 5) == at(10, 5))
    }

    // MARK: ICS

    @Test func icsEscapesAndFolds() {
        let e = ItineraryLogic.ICSEvent(uid: "1@triplune", title: "Dinner; with friends, finally", start: at(20), end: at(22),
                                        timeZone: lisbon, location: "Rua X, Lisbon",
                                        point: Point(lat: 38.7, lon: -9.1),
                                        notes: String(repeating: "Long note ", count: 20))
        let text = ItineraryLogic.ics(name: "Lisbon", events: [e], now: at(9))
        #expect(text.hasPrefix("BEGIN:VCALENDAR\r\n"))
        #expect(text.contains("SUMMARY:Dinner\\; with friends\\, finally"))
        #expect(text.contains("DTSTART:20270312T200000Z"))  // Lisbon is UTC in March before DST
        #expect(text.contains("GEO:38.700000;-9.100000"))
        for line in text.components(separatedBy: "\r\n") { #expect(line.utf8.count <= 75) }
        #expect(text.contains("\r\n "))
    }

    @Test func icsAllDayUsesDates() {
        let e = ItineraryLogic.ICSEvent(uid: "2@triplune", title: "Museum day", start: at(0), end: at(0, day: 13).addingTimeInterval(-1),
                                        allDay: true, timeZone: lisbon)
        let text = ItineraryLogic.ics(name: "Trip", events: [e])
        #expect(text.contains("DTSTART;VALUE=DATE:20270312"))
        #expect(text.contains("DTEND;VALUE=DATE:20270313"))
    }
}
