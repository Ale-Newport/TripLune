import Foundation
import Testing
@testable import TripLune

@MainActor
struct TodayToolsTests {
    private let base = ISO8601.parse("2027-03-12T00:00:00Z")!
    private func at(_ hours: Double) -> Date { base.addingTimeInterval(hours * 3600) }
    private func span(_ a: Double, _ b: Double) -> DateInterval { DateInterval(start: at(a), end: at(b)) }

    // MARK: Free time

    @Test func freeTimeFindsGapsOfAtLeastNinetyMinutes() {
        let busy = [span(10, 12), span(13, 14), span(17, 19)]
        let gaps = FreeTimeFinder.gaps(busy: busy, window: span(9, 22), now: at(8))
        #expect(gaps == [span(14, 17), span(19, 22)])  // 9–10 and 12–13 are too short
    }

    @Test func freeTimeStartsFromNowAndHandlesOverlaps() {
        let busy = [span(10, 12), span(11, 15), span(12.5, 13)]
        #expect(FreeTimeFinder.gaps(busy: busy, window: span(9, 22), now: at(9.5)) == [span(15, 22)])
        #expect(FreeTimeFinder.gaps(busy: busy, window: span(9, 22), now: at(21)).isEmpty)
        #expect(FreeTimeFinder.gaps(busy: busy, window: span(9, 22), now: at(23)).isEmpty)
    }

    @Test func freeTimeClipsEventsToTheWindowAndUsesTheMinimum() {
        let busy = [span(6, 10), span(21, 26)]
        #expect(FreeTimeFinder.gaps(busy: busy, window: span(9, 22), now: at(0)) == [span(10, 21)])
        #expect(FreeTimeFinder.gaps(busy: [], window: span(9, 10), now: at(0), minimum: 3600) == [span(9, 10)])
        #expect(FreeTimeFinder.gaps(busy: [], window: span(9, 10), now: at(0), minimum: 3601).isEmpty)
    }

    // MARK: Leave by

    @Test func leaveByAddsTravelTimeAndBuffer() {
        let start = at(15)
        #expect(LeaveByCalculator.leaveBy(start: start, travelMinutes: 20, kind: .activity) == at(15).addingTimeInterval(-25 * 60))
        #expect(LeaveByCalculator.leaveBy(start: start, travelMinutes: 30, kind: .flight) == at(15).addingTimeInterval(-150 * 60))
        #expect(LeaveByCalculator.leaveBy(start: start, travelMinutes: 10, kind: .train) == at(15).addingTimeInterval(-25 * 60))
        #expect(LeaveByCalculator.leaveBy(start: start, travelMinutes: -5, kind: .restaurant) == at(15).addingTimeInterval(-5 * 60))
    }

    @Test func leaveByUrgency() {
        let leave = at(14.5)
        #expect(LeaveByCalculator.urgency(leaveBy: leave, now: at(13)) == .relaxed)
        #expect(LeaveByCalculator.urgency(leaveBy: leave, now: at(14.1)) == .soon)
        #expect(LeaveByCalculator.urgency(leaveBy: leave, now: leave.addingTimeInterval(-3 * 60)) == .now)
        #expect(LeaveByCalculator.urgency(leaveBy: leave, now: at(15)) == .late)
    }

    @Test func budgetMath() {
        #expect(BudgetMath.remaining(budget: 900, spent: 300, booked: 180) == 420)
        #expect(BudgetMath.remaining(budget: nil, spent: 300, booked: 0) == nil)
        #expect(BudgetMath.usedFraction(budget: 100, spent: 80, booked: 40) == 1)
    }

    // MARK: Emergency numbers

    @Test func emergencyLookupUsesBundledTable() {
        #expect(EmergencyDirectory.table.count >= 60)
        #expect(EmergencyDirectory.numbers(for: "PT")?.general == "112")
        #expect(EmergencyDirectory.numbers(for: "us")?.general == "911")
        #expect(EmergencyDirectory.numbers(for: "FR")?.police == "17")
        #expect(EmergencyDirectory.numbers(for: "JP")?.general == nil)
        #expect(EmergencyDirectory.numbers(for: "JP")?.ambulance == "119")
        #expect(EmergencyDirectory.numbers(for: "GB")?.general == "999")
        #expect(EmergencyDirectory.numbers(for: "AU")?.general == "000")
        #expect(EmergencyDirectory.numbers(for: "XX") == nil)
        #expect(EmergencyDirectory.numbers(for: nil) == nil)
    }

    @Test func emergencyFallsBackTo112InTheEU() {
        let numbers = EmergencyDirectory.numbers(for: "LT", in: [:])
        #expect(numbers?.general == "112")
        #expect(numbers?.isSingleNumber == true)
        #expect(EmergencyDirectory.numbers(for: "JP", in: [:]) == nil)
    }

    @Test func emergencyTableIsWellFormed() {
        for (code, n) in EmergencyDirectory.table {
            #expect(code.count == 2)
            let all = [n.general, n.police, n.ambulance, n.fire, n.touristPolice].compactMap { $0 }
            #expect(!all.isEmpty, "\(code) has no numbers")
            #expect(all.allSatisfy { $0.allSatisfy(\.isNumber) }, "\(code) has a malformed number")
            if EmergencyDirectory.isEU(code) { #expect(n.general == "112", "\(code) is in the EU") }
        }
    }

    // MARK: Packing suggestions

    private func beachTrip() -> PackingContext {
        var c = PackingContext()
        c.nights = 5
        c.tripKind = "beach"
        c.homeCountry = "GB"
        c.homeCurrency = "GBP"
        c.countries = ["PT"]
        c.countryNames = ["PT": "Portugal"]
        c.currencies = ["PT": "EUR"]
        c.now = at(0)
        c.tripStart = at(24 * 40)
        c.flights = [.init(title: "Flight LGW → FAO", start: at(24 * 40 + 8), minutes: 165)]
        c.withChildren = true
        c.weather = .init(minTemp: 2, minPlace: "Lisbon", maxTemp: 31, maxPlace: "Faro", wetDays: 2, days: 5)
        return c
    }

    @Test func packingSuggestionsFollowTheRules() {
        let s = PackingAdvisor.packing(beachTrip())
        let titles = Set(s.map(\.title))
        for expected in ["Passport", "Travel adapter", "Clear bag for liquids (100 ml containers)", "Swimwear", "Umbrella or rain jacket",
                         "Warm jacket", "Hat, scarf & gloves", "Sunscreen", "Reusable water bottle", "Snacks for the journey"] {
            #expect(titles.contains(expected), "missing \(expected)")
        }
        #expect(s.first { $0.title == "Underwear" }?.quantity == 6)
        #expect(!titles.contains("Neck pillow & eye mask"))  // 2 h 45 flight isn't long-haul
        #expect(s.allSatisfy { !$0.reason.isEmpty })
        #expect(s.first { $0.title == "Travel adapter" }?.reason.contains("Portugal") == true)
    }

    @Test func packingSkipsItemsAlreadyOnTheListAndDismissed() {
        let s = PackingAdvisor.suggestions(list: "packing", context: beachTrip(), existing: ["Travel adapter (type F)", "PASSPORT", "Sun cream"],
                                           dismissed: ["swimwear"])
        let titles = Set(s.map(\.title))
        #expect(!titles.contains("Travel adapter"))
        #expect(!titles.contains("Passport"))
        #expect(!titles.contains("Sunscreen"))
        #expect(!titles.contains("Swimwear"))
        #expect(titles.contains("Beach towel"))
    }

    @Test func domesticTripWithoutForecastGetsNoInventedSuggestions() {
        var c = PackingContext()
        c.nights = 2
        c.homeCountry = "PT"
        c.homeCurrency = "EUR"
        c.countries = ["PT"]
        let titles = Set(PackingAdvisor.packing(c).map(\.title))
        #expect(!titles.contains("Passport"))
        #expect(!titles.contains("Travel adapter"))
        #expect(!titles.contains("Umbrella or rain jacket"))
        #expect(!titles.contains("Sunscreen"))
        #expect(titles.contains("Phone charger"))
    }

    @Test func preTripTasksHaveDueDates() {
        let c = beachTrip()
        let tasks = PackingAdvisor.tasks(c)
        let checkIn = tasks.first { $0.title.hasPrefix("Check in online") }
        #expect(checkIn?.dueDate == c.flights[0].start.addingTimeInterval(-24 * 3600))
        #expect(tasks.contains { $0.title == "Check passport validity" && $0.dueDate != nil })
        #expect(tasks.contains { $0.title == "Arrange travel insurance" })
        var insured = c
        insured.hasInsurance = true
        #expect(!PackingAdvisor.tasks(insured).contains { $0.title == "Arrange travel insurance" })
        var started = c
        started.now = at(24 * 41)
        #expect(PackingAdvisor.tasks(started).isEmpty)
    }

    // MARK: Import review

    @Test func importParsingFlagsUncertainFieldsAndUsesTheAssumedZone() throws {
        let raw = #"""
        {"items": [
          {"category": "flight", "dedupe_key": "k1", "duplicate_of": null, "needs_review": ["start_at"],
           "fields": {"flight_number": {"value": "BA2490", "confidence": 0.7, "source": "text"},
                      "origin": {"value": "LGW", "confidence": 0.85, "source": "text"},
                      "destination": {"value": "FCO", "confidence": 0.85, "source": "text"},
                      "start_at": {"value": "2027-03-12T06:45:00", "confidence": 0.6, "source": "text"},
                      "price_amount": {"value": 120.5, "confidence": 0.6, "source": "text"},
                      "traveler_names": {"value": ["Alex Doe", "Sam Roe"], "confidence": 0.95, "source": "schema.org"}}},
          {"category": "stay", "dedupe_key": "k2", "duplicate_of": "6a1e0f1c-0000-0000-0000-000000000000", "needs_review": [],
           "fields": {"title": {"value": "Hotel Sol", "confidence": 0.97, "source": "schema.org"},
                      "start_at": {"value": "2027-03-12", "confidence": 0.95, "source": "schema.org"}}}
        ]}
        """#
        let json = try JSONDecoder().decode(JSON.self, from: Data(raw.utf8))
        var hints = ImportZoneHints()
        hints.zoneByCountry = ["IT": "Europe/Rome"]
        hints.homeCountry = "GB"
        hints.deviceZone = "Europe/London"
        hints.tripZone = "Europe/Rome"
        let drafts = ImportParsing.drafts(from: json, hints: hints)
        #expect(drafts.count == 2)
        let flight = drafts[0]
        #expect(flight.include)
        #expect(flight["start_at"]?.needsReview == true)
        #expect(flight["price_amount"]?.needsReview == true)
        #expect(flight["origin"]?.needsReview == false)
        #expect(flight["start_at"]?.zoneID == "Europe/London")  // departure airport is in the home country
        #expect(flight["start_at"]?.zoneAssumed == true)
        #expect(flight["end_at"] != nil)  // expected-but-missing fields are shown for the user to fill in
        let payload = ImportParsing.payload(for: flight)
        #expect(payload["fields"]?["start_at"]?.string == "2027-03-12T06:45:00Z")
        #expect(payload["fields"]?["price_amount"]?.double == 120.5)
        #expect(payload["fields"]?["traveler_names"]?.array.count == 2)
        #expect(payload["dedupe_key"]?.string == "k1")

        let stay = drafts[1]
        #expect(stay.include == false)  // already in the trip
        #expect(stay["start_at"]?.kind == .date)
        #expect(ImportParsing.payload(for: stay)["fields"]?["start_at"]?.string == "2027-03-12")
    }

    @Test func importPayloadKeepsTheChosenZoneOffset() {
        let field = ImportParsing.field(key: "start_at", value: .string("2027-07-01T20:15"), confidence: 0.9, source: "text", needsReview: false,
                                        zone: TimeZone(identifier: "Europe/Madrid")!)
        var draft = ImportDraft(category: "activity", fields: [field], dedupeKey: "k", duplicateOf: nil, include: true)
        #expect(ImportParsing.payload(for: draft)["fields"]?["start_at"]?.string == "2027-07-01T20:15:00+02:00")
        draft.edited = true
        #expect(ImportParsing.payload(for: draft)["dedupe_key"] == nil)
    }

    // MARK: Phrasebook

    @Test func dietaryPhrasesComeFromTheProfile() {
        let phrases = PhrasebookView.dietaryPhrases(["vegan", "nut_allergy", "gluten-free", "Low FODMAP", "none"])
        #expect(phrases.count == 4)
        #expect(phrases[0].contains("vegan"))
        #expect(phrases[1].contains("nuts"))
        #expect(phrases[2].contains("gluten"))
        #expect(phrases[3].contains("Low FODMAP"))
    }

    @Test func phraseLanguageComesFromTheCountry() {
        #expect(PhraseLanguage.language(forCountry: "PT")?.languageCode?.identifier == "pt")
        #expect(PhraseLanguage.language(forCountry: "jp")?.languageCode?.identifier == "ja")
        #expect(PhraseLanguage.language(forCountry: "DE")?.languageCode?.identifier == "de")
    }
}
