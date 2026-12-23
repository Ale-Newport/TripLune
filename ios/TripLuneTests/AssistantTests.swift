import Foundation
import Security
import Testing
@testable import TripLune

/// Decoding and streaming logic of the assistant, using payload shapes from backend tests (tests/fakes.py,
/// tests/test_api.py) and the documented OpenAI shapes (docs/OPENAI_INTEGRATION_RESEARCH.md).
@MainActor
struct AssistantTests {
    // MARK: Sandbox bookings

    /// A hotel lead guest sends no passport fields (none are asked); a flight passenger sends them all.
    @Test func guestFormSendsOnlyNameAndContact() {
        var guest = PassengerForm(passengerID: nil)
        guest.isGuest = true
        guest.givenName = "Ana"; guest.familyName = "Prueba"; guest.email = "ana@example.com"; guest.phone = "+44 20 8016 0509"
        guest.bornOn = .now.addingTimeInterval(86_400)  // would be invalid for a flight
        #expect(guest.isValid)
        #expect(guest.json["born_on"] == nil && guest.json["gender"] == nil && guest.json["title"] == nil)
        #expect(guest.json["phone_number"]?.string == "+442080160509" && guest.json["id"] == nil)

        var passenger = guest
        passenger.isGuest = false
        passenger.passengerID = "pas_0001"
        #expect(!passenger.isValid)  // a flight needs a real date of birth
        passenger.bornOn = Calendar.current.date(byAdding: .year, value: -30, to: .now)!
        #expect(passenger.isValid && passenger.json["born_on"] != nil && passenger.json["id"]?.string == "pas_0001")
    }

    /// The backend's level for provider test environments decodes and is never counted as verified.
    @Test func sandboxEvidenceIsNeverVerified() {
        let level = EvidenceLevel(rawValue: "sandbox")
        #expect(level == .sandbox && level?.isVerified == false)
    }

    // MARK: Fixtures

    static func json(_ s: String) -> JSON {
        try! JSONDecoder().decode(JSON.self, from: Data(s.utf8))
    }

    /// A Duffel offer as normalised by app/providers/duffel.py and saved by research._save_offers
    /// (pydantic JSON mode: Decimals are strings).
    static let duffelOffer = """
    {"ref":"offer:1","kind":"offer","category":"flight","provider":"duffel","external_id":"off_0001",
     "title":"Duffel Airways · LHR → FCO","url":null,"price_total":"180.00","currency":"EUR",
     "price_breakdown":{"base":"144.0","tax":"36.0","currency":"EUR","per_person":"90.00"},"taxes_included":true,
     "party_size":2,"checked_at":"2026-11-29T10:00:00Z","valid_until":"2027-01-08T00:00:00Z","availability":"available",
     "verification":"live","cancellation":{"refundable":false,"refund_penalty":"50.00","changeable":true,"change_penalty":"30.00","penalty_currency":"EUR"},
     "inclusions":{"baggage":{"checked":0,"carry_on":1}},
     "data":{"slices":[{"origin":"LHR","origin_name":"Heathrow","destination":"FCO","destination_name":"Fiumicino",
        "departing_at":"2027-01-08T09:00:00","arriving_at":"2027-01-08T11:35:00",
        "departing_at_offset":"2027-01-08T09:00:00+00:00","arriving_at_offset":"2027-01-08T11:35:00+01:00",
        "duration_minutes":155,"stops":0,"fare_brand":"Basic",
        "segments":[{"carrier":"ZZ","carrier_name":"Duffel Airways","flight_number":"101","origin":"LHR","destination":"FCO",
           "departing_at":"2027-01-08T09:00:00","arriving_at":"2027-01-08T11:35:00","duration_minutes":155,"aircraft":"Airbus A320",
           "cabin":"Economy","baggage":{"checked":0,"carry_on":1}}]}],
        "airline":"Duffel Airways","airline_iata":"ZZ","emissions_kg":"120","test_mode":true},
     "images":[{"url":"https://assets.duffel.com/zz.svg","kind":"illustration","subject":"Duffel Airways logo"}],
     "offer_id":"8b2d1f0e-1111-4c1b-9d55-2f5c4d1e0a01","score":0.82,"badges":["Best value","Fastest"],
     "pros":["Direct flight"],"cons":["No checked bag"],"freshness":"fresh","provider_label":null,
     "total_cost":{"ticket":180.0,"transfers_estimate":13.2,"total_estimate":193.2,"transfer_minutes":48,"transfers":[],"currency_note":null}}
    """

    static let linkOffer = """
    {"ref":"offer:4","kind":"offer","category":"flight","provider":"google_flights","title":"LON → ROM on Google Flights",
     "url":"https://www.google.com/travel/flights?q=Flights","price_total":null,"currency":null,"verification":"unverified",
     "data":{"link_only":true,"label":"Google Flights"},"offer_id":"9c3e2a10-2222-4c1b-9d55-2f5c4d1e0a02","freshness":"n/a",
     "badges":[],"pros":[],"cons":[]}
    """

    static var completedResult: JSON {
        json("""
        {"message":"Best value: Duffel Airways at 180 EUR. A hotel would be about 99 EUR (unverified).",
         "components":[{"type":"flight_comparison","title":"Flights","date":null,"items":[\(duffelOffer),\(linkOffer)],"trip_id":null},
                       {"type":"evil_widget","title":"x","items":[{"ref":"x:1","kind":"x"}]}],
         "suggestions":["Find hotels near Trastevere"],"mode":"byok","usage":null,"dropped_refs":["offer:404"],
         "flagged_amounts":["99 EUR"]}
        """)
    }

    // MARK: Components

    @Test func decodesCompletedResultAndOffers() throws {
        let result = AIResult(json: Self.completedResult)
        #expect(result.mode == "byok")
        #expect(result.suggestions == ["Find hotels near Trastevere"])
        #expect(result.flaggedAmounts == ["99 EUR"])
        #expect(result.components.count == 2)
        let flights = try #require(result.components.first)
        #expect(flights.kind == .flightComparison)
        #expect(flights.refs == ["offer:1", "offer:4"])
        #expect(result.components[1].kind == nil)  // unknown types are never rendered

        let offers = flights.items(kind: "offer").map(AIOffer.init)
        let live = offers[0]
        #expect(live.priceTotal == 180)  // "180.00" string from pydantic JSON mode
        #expect(live.verification == .live)
        #expect(!live.isLinkOnly)
        #expect(live.isBookableInApp)
        #expect(live.isTestMode)
        #expect(live.airline == "Duffel Airways")
        #expect(live.refundable == false)
        #expect(live.changePenalty == 30)
        #expect(live.checkedBags == 0)
        #expect(live.carryOnBags == 1)
        #expect(live.perPerson == 90)
        #expect(live.maxStops == 0)
        #expect(live.totalMinutes == 155)
        #expect(live.totalCost?.totalEstimate == 193.2)
        #expect(live.totalCost?.transfersEstimate == 13.2)
        #expect(live.badges == ["Best value", "Fastest"])
        #expect(live.photos.isEmpty)  // the airline logo is an illustration, not a photo
        let slice = try #require(live.slices.first)
        #expect(slice.segments.first?.flightCode == "ZZ101")
        #expect(slice.dayShift == 0)

        let link = offers[1]
        #expect(link.isLinkOnly)
        #expect(link.priceTotal == nil)
        #expect(link.providerName == "Google Flights")
        #expect(link.url?.host() == "www.google.com")
    }

    @Test func missingFieldsAreNeverInvented() {
        let offer = AIOffer(.object(["title": .string("Somewhere")]))
        #expect(offer.priceTotal == nil)
        #expect(offer.verification == nil)
        #expect(offer.slices.isEmpty)
        #expect(offer.rating == nil)
        #expect(offer.refundable == nil)
        #expect(offer.totalMinutes == nil)
        #expect(offer.maxStops == nil)
        #expect(AIComponent(json: .object(["items": .array([])]), index: 0) == nil)
        // Non-http URLs are rejected.
        #expect(JSON.string("javascript:alert(1)").url == nil)
    }

    @Test func storedComponentsRoundTrip() {
        let result = AIResult(json: Self.completedResult)
        let data = JSON.object(["components": result.rawComponents]).data
        let restored = AIComponent.list(from: (try? JSONDecoder().decode(JSON.self, from: data))?["components"])
        #expect(restored.map(\.type) == ["flight_comparison", "evil_widget"])
        #expect(restored.first?.items.count == 2)
    }

    @Test func decodesTripPlan() throws {
        let plan = AIPlan(Self.json("""
        {"ref":"plan:1","kind":"plan","title":"Rome","request":{"adults":2,"budget_total":600,"currency":"EUR","pace":"balanced"},
         "origin":{"name":"London","lat":51.5,"lon":-0.12,"country_code":"GB"},
         "stops":[{"name":"Rome","country_code":"IT","lat":41.89,"lon":12.51,"timezone":"Europe/Rome","arrive":"2027-03-12",
            "depart":"2027-03-14","nights":2,"summary":"Rome is a city.","image":{"url":"https://upload.wikimedia.org/x.jpg","kind":"photo",
            "attribution":"Jane Photographer","license":"CC BY-SA 4.0"},
            "weather":[{"date":"2027-03-12","temp_max_c":15.0,"temp_min_c":7.0,"precipitation_mm":0.2}],"weather_kind":"climate",
            "stay_refs":["offer:5","offer:6"],"stay_choice":null,"place_refs":["place:1"],"experience_refs":[],"airports":["FCO","CIA"]}],
         "legs":[{"from":"London","to":"Rome","date":"2027-03-12","km":1434,"flight_refs":["offer:1","offer:2"],"ground_refs":[],
            "choice":"offer:1","airports":["LON","ROM"]}],
         "days":{"2027-03-13":[{"kind":"activity","title":"Colosseum","start_at":"2027-03-13T10:30:00+01:00","end_at":"2027-03-13T12:30:00+01:00",
               "location":{"name":"Colosseum","lat":41.8902,"lon":12.4922},"indoor":false,"notes":null,"stop":"Rome"},
              {"kind":"activity","title":"Pantheon","start_at":"2027-03-13T09:00:00+01:00","stop":"Rome",
               "travel_from_previous":{"mode":"walk","minutes":12,"meters":900,"verification":"estimate"}}]},
         "budget":{"items":[{"slot":"leg:0","ref":"offer:1","title":"Duffel Airways · LHR → FCO","amount":193.2,"currency":"EUR",
             "verification":"live","verification_level":"price_checked","verified":true,"price_completeness":"complete"}],
           "subtotal":193.2,"verified_subtotal":193.2,"reported_subtotal":0,"total_known":193.2,"currency":"EUR",
           "taxes_pending":[],"unpriced":[{"slot":"stay:0","label":"Accommodation in Rome","kind":"stay"}],
           "unknown":["Accommodation in Rome"],"budget":600,"status":"within_so_far","within_budget":null,"gap":406.8,
           "planning_estimates":[{"label":"Airport transfers for Rome","amount":18.4,"currency":"EUR","verification":"estimate"}],
           "note":"Only prices checked with a provider or seen on a seller's page are added; nothing is estimated."},
         "conflicts":[{"type":"overloaded_day","severity":"info","event_ids":["a"],"message":"Busy day.","suggestion":"Relax."}],
         "notes":[],"sources":["open_meteo","wikipedia"],"errors":[{"provider":"overpass","kind":"http","message":"at capacity"}],
         "generated_at":"2026-11-29T10:00:00Z"}
        """))
        #expect(plan.title == "Rome")
        #expect(plan.adults == 2)
        #expect(plan.totalNights == 2)
        let stop = try #require(plan.stops.first)
        #expect(stop.weatherIsClimate)
        #expect(stop.weather.first?.tempMax == 15)
        #expect(stop.weather.first?.precipitationProbability == nil)
        #expect(stop.stayChoice == nil)
        #expect(stop.image?.license == "CC BY-SA 4.0")
        let leg = try #require(plan.legs.first)
        #expect(leg.alternativeRefs == ["offer:2"])
        let flight = try #require(plan.budget.item(slot: "leg:0"))
        #expect(flight.level == .priceChecked && flight.level?.isVerified == true && !flight.taxesMayBeExtra)
        #expect(plan.budget.item(slot: "stay:0") == nil)
        #expect(plan.budget.unknown == ["Accommodation in Rome"])
        // Accommodation has no price yet, so the plan is not declared within budget.
        #expect(plan.budget.withinBudget == nil && plan.budget.status == .withinSoFar)
        #expect(plan.budget.totalKnown == 193.2 && plan.budget.verifiedSubtotal == 193.2)
        #expect(plan.budget.planningEstimates.first?.amount == 18.4)  // listed apart, never in the total
        #expect(plan.days.count == 1)
        #expect(plan.days[0].events.map(\.title) == ["Pantheon", "Colosseum"])  // sorted by start time
        #expect(plan.days[0].events[0].localTime == "09:00")
        #expect(plan.days[0].events[0].travelMinutes == 12)
        #expect(plan.conflicts.first?.severity == "info")
        #expect(plan.errors.first?.provider == "overpass")
    }

    @Test func decodesTransportChangeAdviceAndWeather() {
        let transport = AITransport(Self.json("""
        {"ref":"transport:1","kind":"transport","source":"transitous","departure":"2027-03-12T09:24:00Z","arrival":"2027-03-12T11:52:00Z",
         "duration_minutes":148,"transfers":0,"verification":"cached","booking_url":"https://rail.example/fares",
         "note":"Seat reservation required on at least one train.","from":"Rome","to":"Florence",
         "legs":[{"mode":"WALK","duration_minutes":7},{"mode":"HIGHSPEED_RAIL","from_name":"Station A","to_name":"Station B",
                  "operator":"Rail Co","line":"HS 9014","headsign":"B","duration_minutes":140}]}
        """))
        #expect(transport.isRail)
        #expect(!transport.isEstimate)
        #expect(transport.rideLegs.count == 1)
        #expect(transport.operators == ["Rail Co"])
        #expect(transport.bookingURL?.host() == "rail.example")
        let estimate = AITransport(Self.json(#"{"source":"triplune_estimate","duration_minutes":210,"verification":"estimate","legs":[{"mode":"DRIVE"}]}"#))
        #expect(estimate.isEstimate)

        let change = AIChange(Self.json("""
        {"ref":"change:1","kind":"change","change_id":"5f0c","summary":"Swap outdoor plans","affects_bookings":false,
         "operations":[{"op":"replace_event","event_id":"e1","fields":{"title":"Galleria Borghese","indoor":true,
            "location":{"name":"Galleria Borghese","lat":41.91,"lon":12.49}}}],
         "suggestions":[{"event_id":"e1","instead_of":"Villa Borghese picnic","alternative":"Galleria Borghese","distance_m":350}],
         "risks":[{"event_id":"e1","title":"Villa Borghese picnic","date":"2026-11-30","summary":"Moderate rain","rain_prob":85,"rain_mm":12.5}]}
        """))
        #expect(change.changeID == "5f0c")
        #expect(change.operations.first?.title == "Galleria Borghese")
        #expect(change.operations.first?.indoor == true)
        #expect(change.swaps.first?.insteadOf == "Villa Borghese picnic")
        #expect(change.risks.first?.rainProbability == 85)

        let advice = AIAdvice(Self.json("""
        {"kind":"advice","country":"Japan","source":"GOV.UK Foreign travel advice (FCDO)","audience":"British nationals",
         "url":"https://www.gov.uk/foreign-travel-advice/japan","updated_at":"2026-11-02T10:00:00Z","alert_status":[],
         "parts":[{"slug":"entry-requirements","title":"Entry requirements","text":"Passport…","url":"https://www.gov.uk/x"},
                  {"slug":"empty","title":"","text":"dropped"}]}
        """))
        #expect(advice.audience == "British nationals")
        #expect(advice.parts.count == 1)
        #expect(advice.updatedAt != nil)

        let weather = AIWeather(Self.json("""
        {"kind":"weather","place":"Lisbon","forecast_kind":"forecast","attribution":"Weather data by Open-Meteo.com (CC BY 4.0)",
         "days":[{"date":"2026-11-30","temp_max_c":16.0,"temp_min_c":8.0,"precipitation_probability":85,"precipitation_mm":12.5,"weather_code":63}]}
        """))
        #expect(!weather.isClimate)
        #expect(weather.days.first?.isWet == true)
        #expect(weather.days.first?.symbol == "cloud.rain.fill")
    }

    // MARK: Job events

    static func event(_ seq: Int, _ type: String, _ payload: String) -> (String, Int?, JSON) {
        (type, seq, json(#"{"seq":\#(seq),"type":"\#(type)","payload":\#(payload),"at":"2026-11-29T10:00:00Z"}"#))
    }

    @Test func reducerBuildsLiveStateFromEvents() {
        var state = AIRunState()
        let events = [
            Self.event(1, "started", #"{"mode":"managed","kind":"assistant"}"#),
            Self.event(2, "thinking", #"{"step":0}"#),
            Self.event(3, "tool_started", #"{"tool":"search_flights","label":"Searching flights","agent":"flight_researcher","call":"ab12"}"#),
            Self.event(4, "partial", #"{"component":{"type":"flight_comparison","refs":["offer:1","offer:2"]}}"#),
            Self.event(5, "tool_finished", #"{"tool":"search_flights","label":"Searching flights","call":"ab12","ok":true}"#),
            Self.event(6, "tool_started", #"{"tool":"search_stays","label":"Searching accommodation","call":"cd34"}"#),
            Self.event(7, "tool_finished", #"{"tool":"search_stays","label":"Searching accommodation","call":"cd34","ok":false,"error":"timeout"}"#),
            Self.event(8, "progress", #"{"step":"compare","label":"Comparing options","progress":0.8}"#),
            Self.event(9, "notice", #"{"message":"AI provider unavailable; using built-in planner."}"#),
        ]
        for (type, id, data) in events { state.apply(event: type, id: id, data: data) }
        #expect(state.mode == "managed")
        #expect(state.phase == .running)
        #expect(state.lastEventID == 9)
        #expect(state.steps.first { $0.id == "think-0" }?.state == .done)
        #expect(state.steps.first { $0.id == "tool-ab12" }?.state == .done)
        #expect(state.steps.first { $0.id == "tool-cd34" }?.state == .failed)
        #expect(state.currentLabel == "Comparing options")
        #expect(state.progress == 0.8)
        #expect(state.partials.count == 1)
        #expect(state.partials.first?.isPartial == true)
        #expect(state.partials.first?.refs == ["offer:1", "offer:2"])
        #expect(state.notices.count == 1)

        // Replayed events after a reconnect are ignored.
        state.apply(event: "tool_started", id: 3, data: events[2].2)
        #expect(state.steps.count == 4)

        let completed = JSON.object(["seq": .number(10), "type": .string("completed"),
                                     "payload": .object(["status": .string("succeeded"), "result": Self.completedResult])])
        state.apply(event: "completed", id: 10, data: completed)
        #expect(state.phase == .finished)
        #expect(state.result?.components.first?.kind == .flightComparison)
        #expect(!state.steps.contains { $0.state == .running })
        state.apply(event: "end", id: nil, data: Self.json(#"{"status":"succeeded"}"#))
        #expect(state.sawEnd)
    }

    @Test func reducerHandlesFailureCancelAndSnapshots() {
        var failed = AIRunState()
        failed.apply(event: "tool_started", id: 1, data: Self.json(#"{"payload":{"label":"Researching the whole trip","call":"x"}}"#))
        failed.apply(event: "failed", id: 2, data: Self.json(#"{"payload":{"status":"failed","result":{"message":"Something went wrong while researching."},"error":"RuntimeError()"}}"#))
        #expect(failed.phase == .failed)
        #expect(failed.errorMessage == "Something went wrong while researching.")
        #expect(failed.steps.first?.state == .failed)

        var cancelled = AIRunState()
        cancelled.apply(event: "completed", id: 4, data: Self.json(#"{"payload":{"status":"cancelled","result":{"message":"Cancelled"}}}"#))
        #expect(cancelled.phase == .cancelled)
        #expect(cancelled.result == nil)

        // A stream that ended without a terminal event is completed from GET /v1/jobs/{id}.
        var resumed = AIRunState()
        resumed.apply(event: "end", id: nil, data: Self.json(#"{"status":"succeeded"}"#))
        #expect(!resumed.phase.isTerminal)
        resumed.apply(job: .object(["id": .string("j1"), "status": .string("partial"), "progress": .number(1),
                                    "result": Self.completedResult]))
        #expect(resumed.phase == .finished)
        #expect(resumed.result?.mode == "byok")

        var running = AIRunState()
        running.apply(job: Self.json(#"{"status":"running","progress":0.4}"#))
        #expect(!running.phase.isTerminal)
        #expect(running.progress == 0.4)
    }

    @Test func modeLabels() {
        #expect(AIModeInfo.isAI("managed") && AIModeInfo.isAI("byok") && AIModeInfo.isAI("siwc"))
        #expect(!AIModeInfo.isAI("rules") && !AIModeInfo.isAI("rules_fallback") && !AIModeInfo.isAI(nil))
    }

    // MARK: Responses API streaming (Sign in with ChatGPT)

    @Test func responsesStreamCollectsFunctionCallsAndText() {
        var acc = ResponsesAccumulator()
        let lines = [
            "event: response.created", #"data: {"type":"response.created","sequence_number":0,"response":{"id":"resp_1","status":"in_progress"}}"#, "",
            "event: response.output_item.done",
            #"data: {"type":"response.output_item.done","output_index":1,"item":{"type":"function_call","id":"fc_1","call_id":"call_9","name":"triplune.search_flights","namespace":"triplune","arguments":"{\"origin\":\"LON\"}"}}"#,
            "",
            #"data: {"type":"response.output_item.done","output_index":0,"item":{"type":"reasoning","id":"rs_1","encrypted_content":"abc"}}"#,
            "",
            "event: response.completed", #"data: {"type":"response.completed","response":{"id":"resp_1","status":"completed","output":[]}}"#,
        ]
        for l in lines { acc.feed(line: l) }
        acc.finish()
        #expect(acc.outcome == .completed)
        #expect(acc.output.count == 2)
        #expect(acc.output.first?["type"]?.string == "reasoning")  // ordered by output_index
        let call = acc.functionCalls.first
        #expect(call?.name == "search_flights")
        #expect(call?.callID == "call_9")
        #expect(call?.arguments == #"{"origin":"LON"}"#)

        var final = ResponsesAccumulator()
        final.feed(line: #"data: {"type":"response.output_text.delta","delta":"{\"message\":"}"#)
        final.feed(line: "")
        final.feed(line: #"data: {"type":"response.completed","response":{"output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"{\"message\":\"Hi\",\"components\":[],\"suggestions\":[]}"}]}]}}"#)
        final.finish()
        #expect(final.functionCalls.isEmpty)
        #expect(Self.json(final.outputText)["message"]?.string == "Hi")
    }

    @Test func responsesStreamSurfacesPreviewErrors() {
        var acc = ResponsesAccumulator()
        acc.feed(line: #"data: {"type":"response.failed","response":{"status":"failed","error":{"code":"subscription_sharing_usage_limit_exceeded","message":"Usage limit reached"}}}"#)
        acc.finish()
        #expect(acc.outcome == .failed(code: "subscription_sharing_usage_limit_exceeded", message: "Usage limit reached"))
        let err = ResponsesError(status: nil, code: "subscription_sharing_usage_limit_exceeded", message: "Usage limit reached")
        #expect(err.errorDescription?.contains("usage limit") == true)
        let http = ResponsesError.parse(status: 403, body: Data(#"{"error":{"code":"subscription_sharing_user_not_eligible","message":"no"}}"#.utf8))
        #expect(http.code == "subscription_sharing_user_not_eligible")
        let detail = ResponsesError.parse(status: 400, body: Data(#"{"detail":"Unsupported parameter: temperature"}"#.utf8))
        #expect(detail.message == "Unsupported parameter: temperature")
        // Optional fields the preview rejects are dropped and retried, never required ones.
        #expect(ResponsesError(status: 400, code: "subscription_sharing_unsupported_capability", message: "x", param: "include").rejectedField == "include")
        #expect(ResponsesError(status: 400, code: nil, message: "Unsupported parameter: 'parallel_tool_calls'").rejectedField == "parallel_tool_calls")
        #expect(ResponsesError(status: 400, code: nil, message: "Unsupported parameter: 'model'").rejectedField == nil)
        #expect(ResponsesError(status: 429, code: "subscription_sharing_usage_limit_exceeded", message: "limit", param: "include").rejectedField == nil)
        #expect(ResponsesAccumulator.toolName("search_stays", namespace: nil) == "search_stays")
        #expect(ResponsesAccumulator.toolName("triplune__get_weather", namespace: "triplune") == "get_weather")
    }

    @Test func requestBodyHonoursPreviewLimits() {
        let orchestrator = OnDeviceOrchestrator(tripID: nil, tripSummary: nil, profile: ["home_city": .string("London")],
                                                currency: "EUR", history: [], emit: { _, _ in })
        let tools: [JSON] = [Self.json(#"{"name":"get_weather","description":"Weather","label":"Checking the weather","parameters":{"type":"object","properties":{},"required":[],"additionalProperties":false}}"#)]
        let body = orchestrator.requestBody(model: "gpt-6.1-sol", input: [.object(["role": .string("user"), "content": .string("Hi")])], tools: tools)
        #expect(body["stream"]?.bool == true)
        #expect(body["store"]?.bool == false)
        #expect(body["input"]?.array.count == 1)
        #expect(body["tools"]?[0]?["type"]?.string == "namespace")
        #expect(body["tools"]?[0]?["tools"]?[0]?["strict"]?.bool == true)
        for unsupported in ["temperature", "max_output_tokens", "metadata", "user", "previous_response_id", "top_p", "truncation"] {
            #expect(body[unsupported] == nil)
        }
        let instructions = body["instructions"]?.string ?? ""
        #expect(instructions.hasPrefix("You are TripLune"))
        #expect(instructions.contains("The user's currency is EUR"))
        #expect(instructions.contains("No trip is open."))
        let schema = OnDeviceOrchestrator.answerSchema
        #expect(schema["required"]?.strings == ["message", "components", "suggestions"])
        #expect(schema["properties"]?["components"]?["items"]?["properties"]?["type"]?["enum"]?.array.count == AIComponentKind.allCases.count)
        #expect(schema["additionalProperties"]?.bool == false)
    }

    // MARK: Sign in with ChatGPT

    @Test func pkceMatchesRFC7636() {
        #expect(JWT.codeChallenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let verifier = JWT.randomURLSafe(bytes: 48)
        #expect(verifier.count == 64)
        #expect(!verifier.contains("=") && !verifier.contains("+") && !verifier.contains("/"))
    }

    @Test func loopbackParsesOnlyTheCallback() {
        let comps = LoopbackServer.parseCallback(requestHead: "GET /auth/callback?code=ac_123&scope=openid+chatgpt.tokens.use.direct&state=xyz&client_id=oaiapp_1 HTTP/1.1\r\nHost: 127.0.0.1:52011\r\n\r\n")
        let items = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["code"] == "ac_123")
        #expect(items["state"] == "xyz")
        #expect(items["client_id"] == "oaiapp_1")
        #expect(LoopbackServer.parseCallback(requestHead: "GET /favicon.ico HTTP/1.1\r\n") == nil)
        #expect(LoopbackServer.parseCallback(requestHead: "POST /auth/callback HTTP/1.1\r\n") == nil)
    }

    /// The in-app listener binds an ephemeral loopback port and hands over the redirect's query.
    @Test func loopbackServerReceivesRedirect() async throws {
        let server = LoopbackServer()
        defer { server.stop() }
        let received = Received()
        let port = try await server.start { comps in received.set(comps) }
        #expect(port > 0)
        let url = URL(string: "http://127.0.0.1:\(port)/auth/callback?code=ac_1&state=s1")!
        let (data, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self).contains("You're connected"))
        let items = received.value?.queryItems ?? []
        #expect(items.first { $0.name == "code" }?.value == "ac_1")
        #expect(items.first { $0.name == "state" }?.value == "s1")
        let (_, notFound) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/other")!)
        #expect((notFound as? HTTPURLResponse)?.statusCode == 404)
    }

    nonisolated final class Received: @unchecked Sendable {
        private let lock = NSLock()
        private var comps: URLComponents?
        func set(_ c: URLComponents) { lock.withLock { comps = c } }
        var value: URLComponents? { lock.withLock { comps } }
    }

    @Test func formBodyIsStrictlyEncoded() {
        let body = String(decoding: ChatGPTAuth.formBody(["redirect_uri": "http://127.0.0.1:1455/auth/callback", "scope": "openid profile",
                                                           "code_verifier": "a-b_c.d~e"]), as: UTF8.self)
        #expect(body == "code_verifier=a-b_c.d~e&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback&scope=openid%20profile")
    }

    @Test func idTokenClaimsAreValidated() throws {
        let claims = Self.json(#"{"iss":"https://auth.openai.com","aud":["oaiapp_1"],"sub":"user-1","nonce":"n1","exp":\#(Int(Date().timeIntervalSince1970) + 600)}"#)
        try JWT.validate(claims: claims, issuer: ChatGPTAuth.issuer, clientID: "oaiapp_1", nonce: "n1")
        #expect(throws: JWT.VerificationError.self) { try JWT.validate(claims: claims, issuer: ChatGPTAuth.issuer, clientID: "other", nonce: "n1") }
        #expect(throws: JWT.VerificationError.self) { try JWT.validate(claims: claims, issuer: ChatGPTAuth.issuer, clientID: "oaiapp_1", nonce: "n2") }
        let expired = Self.json(#"{"iss":"https://auth.openai.com","aud":"oaiapp_1","sub":"u","exp":1000}"#)
        #expect(throws: JWT.VerificationError.self) { try JWT.validate(claims: expired, issuer: ChatGPTAuth.issuer, clientID: "oaiapp_1", nonce: nil) }
    }

    /// End-to-end RS256 check: sign an ID token with a fresh RSA key and verify it against a JWKS built from that key.
    @Test func idTokenSignatureIsVerifiedWithJWKS() throws {
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
        let priv = try #require(SecKeyCreateRandomKey(attrs as CFDictionary, nil))
        let pub = try #require(SecKeyCopyPublicKey(priv))
        let der = try #require(SecKeyCopyExternalRepresentation(pub, nil) as Data?)
        let (n, e) = try #require(Self.rsaComponents(der))
        let jwks = JSON.object(["keys": .array([.object(["kty": .string("RSA"), "kid": .string("k1"), "alg": .string("RS256"),
                                                         "n": .string(JWT.base64url(n)), "e": .string(JWT.base64url(e))])])])
        let header = JWT.base64url(Data(#"{"alg":"RS256","kid":"k1","typ":"JWT"}"#.utf8))
        let payload = JWT.base64url(Data(#"{"iss":"https://auth.openai.com","aud":["oaiapp_1"],"sub":"u1","nonce":"n1","email":"a@b.c","exp":\#(Int(Date().timeIntervalSince1970) + 600)}"#.utf8))
        let input = Data("\(header).\(payload)".utf8)
        let sig = try #require(SecKeyCreateSignature(priv, .rsaSignatureMessagePKCS1v15SHA256, input as CFData, nil) as Data?)
        let token = "\(header).\(payload).\(JWT.base64url(sig))"
        let claims = try JWT.verifyIDToken(token, jwks: jwks, issuer: ChatGPTAuth.issuer, clientID: "oaiapp_1", nonce: "n1")
        #expect(claims["email"]?.string == "a@b.c")
        let tampered = "\(header).\(JWT.base64url(Data(#"{"iss":"https://auth.openai.com","aud":["oaiapp_1"],"sub":"evil","nonce":"n1","exp":9999999999}"#.utf8))).\(JWT.base64url(sig))"
        #expect(throws: JWT.VerificationError.self) {
            try JWT.verifyIDToken(tampered, jwks: jwks, issuer: ChatGPTAuth.issuer, clientID: "oaiapp_1", nonce: "n1")
        }
    }

    /// Minimal PKCS#1 RSAPublicKey parser (SEQUENCE { INTEGER n, INTEGER e }).
    static func rsaComponents(_ der: Data) -> (Data, Data)? {
        let b = [UInt8](der)
        var i = 0
        func length() -> Int? {
            guard i < b.count else { return nil }
            var len = Int(b[i]); i += 1
            if len & 0x80 != 0 {
                let count = len & 0x7f
                len = 0
                for _ in 0..<count { guard i < b.count else { return nil }; len = (len << 8) | Int(b[i]); i += 1 }
            }
            return len
        }
        guard b.first == 0x30 else { return nil }
        i = 1
        _ = length()
        func integer() -> Data? {
            guard i < b.count, b[i] == 0x02 else { return nil }
            i += 1
            guard let len = length(), i + len <= b.count else { return nil }
            defer { i += len }
            return Data(b[i..<(i + len)])
        }
        guard let n = integer(), let e = integer() else { return nil }
        return (n, e)
    }
}
