import Foundation

/// TripLune backend calls used by the assistant (routes in backend app/api/v1/assistant.py, bookings.py, me.py).
enum AssistantAPI {
    static var client: APIClient { APIClient.shared }

    /// Server configured and signed in — required for every assistant mode (even on-device mode uses TripLune's tools).
    static var isReady: Bool { client.baseURL != nil && client.isSignedIn }

    static var language: String {
        Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
    }

    // MARK: Messages & jobs

    struct Started {
        let conversationID: String?
        let jobID: String
    }

    static func sendMessage(text: String, conversationID: String?, tripID: UUID?) async throws -> Started {
        var body: [String: JSON] = ["text": .string(text), "language": .string(language)]
        if let conversationID { body["conversation_id"] = .string(conversationID) }
        if let tripID { body["trip_id"] = .string(tripID.uuidString.lowercased()) }
        let json: JSON = try await client.perform("POST", "/v1/assistant/messages", body: JSON.object(body).data)
        guard let job = json["job_id"]?.string else { throw APIError.decoding("job_id") }
        return Started(conversationID: json["conversation_id"]?.string, jobID: job)
    }

    static func job(_ id: String) async throws -> JSON {
        try await client.perform("GET", "/v1/jobs/\(id)")
    }

    static func cancel(_ id: String) async throws {
        let _: JSON = try await client.perform("POST", "/v1/jobs/\(id)/cancel")
    }

    static func events(_ id: String, after: Int) -> AsyncThrowingStream<APIClient.ServerEvent, Error> {
        client.events(path: "/v1/jobs/\(id)/events", after: after)
    }

    /// Create a real trip from a researched plan; returns the trip bundle.
    /// `alternative`: accept one of the plan's other proposals ("cheapest", "comfort"…) instead of the main one.
    static func acceptPlan(jobID: String, ref: String, alternative: String? = nil) async throws -> JSON {
        let escaped = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? ref
        let query = alternative.map { "?alternative=\($0)" } ?? ""
        return try await client.perform("POST", "/v1/jobs/\(jobID)/plans/\(escaped)/accept\(query)")
    }

    static func applyChange(_ id: String) async throws -> JSON {
        try await client.perform("POST", "/v1/changes/\(id)/apply")
    }

    static func rejectChange(_ id: String) async throws {
        let _: JSON = try await client.perform("POST", "/v1/changes/\(id)/reject")
    }

    // MARK: Tools (on-device orchestration)

    static func tools() async throws -> [JSON] {
        let json: JSON = try await client.perform("GET", "/v1/tools")
        return json.array
    }

    static func callTool(name: String, arguments: JSON, tripID: UUID?, artifacts: [String: JSON]) async throws -> JSON {
        var body: [String: JSON] = ["arguments": arguments, "language": .string(language), "artifacts": .object(artifacts)]
        if let tripID { body["trip_id"] = .string(tripID.uuidString.lowercased()) }
        return try await client.perform("POST", "/v1/tools/\(name)", body: JSON.object(body).data)
    }

    static func render(answer: JSON, artifacts: [String: JSON]) async throws -> JSON {
        try await client.perform("POST", "/v1/assistant/render",
                                 body: JSON.object(["answer": answer, "artifacts": .object(artifacts)]).data)
    }

    // MARK: Live prices (in-app browser)

    /// Sends the result cards read from a provider page the user has open; returns observed offers as artifacts.
    static func capturePrices(url: String, category: String, query: [String: JSON], tripID: UUID?, pageTitle: String?,
                              items: [JSON]) async throws -> JSON {
        var body: [String: JSON] = [
            "url": .string(url), "category": .string(category), "query": .object(query), "items": .array(items),
            "language": .string(language), "captured_at": .string(ISO8601.string(.now)),
        ]
        if let tripID { body["trip_id"] = .string(tripID.uuidString.lowercased()) }
        if let pageTitle { body["page_title"] = .string(String(pageTitle.prefix(300))) }
        if let currency = Locale.current.currency?.identifier { body["currency"] = .string(currency) }
        return try await client.perform("POST", "/v1/captures", body: JSON.object(body).data)
    }

    // MARK: Checkout

    static func prepareCheckout(offerID: String, tripID: UUID, eventID: UUID?) async throws -> JSON {
        var body: [String: JSON] = ["trip_id": .string(tripID.uuidString.lowercased())]
        if let eventID { body["event_id"] = .string(eventID.uuidString.lowercased()) }
        return try await client.perform("POST", "/v1/offers/\(offerID)/checkout/prepare", body: JSON.object(body).data)
    }

    /// `idempotencyKey`: reuse the same key when retrying the same confirmation, so it is never booked twice.
    static func confirmCheckout(quoteID: String, tripID: UUID, eventID: UUID?, expectedTotal: String, currency: String,
                                passengers: [JSON], idempotencyKey: String? = nil) async throws -> JSON {
        var body: [String: JSON] = [
            "trip_id": .string(tripID.uuidString.lowercased()), "confirm": .bool(true),
            "expected_total": .string(expectedTotal), "expected_currency": .string(currency), "passengers": .array(passengers),
        ]
        if let idempotencyKey { body["idempotency_key"] = .string(idempotencyKey) }
        if let eventID { body["event_id"] = .string(eventID.uuidString.lowercased()) }
        return try await client.perform("POST", "/v1/offers/\(quoteID)/checkout/confirm", body: JSON.object(body).data)
    }

    // MARK: AI settings

    static func aiStatus() async throws -> JSON { try await client.perform("GET", "/v1/me/ai") }

    static func setMode(_ mode: String) async throws -> JSON {
        try await client.perform("PUT", "/v1/me/ai", body: JSON.object(["mode": .string(mode)]).data)
    }

    static func storeOpenAIKey(_ key: String) async throws {
        let _: Empty = try await client.perform("PUT", "/v1/me/ai/openai-key", body: JSON.object(["api_key": .string(key)]).data)
    }

    static func deleteOpenAIKey() async throws {
        let _: Empty = try await client.perform("DELETE", "/v1/me/ai/openai-key")
    }

    static func me() async throws -> JSON { try await client.perform("GET", "/v1/me") }
}

/// The AI mode chosen in Settings, mirrored locally so the composer knows whether to run on device.
enum AIModeStore {
    private static let key = "assistant.aiMode"

    static var current: String {
        get { UserDefaults.standard.string(forKey: key) ?? "none" }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Sign in with ChatGPT runs on the iPhone; everything else runs on the TripLune server.
    static var runsOnDevice: Bool { current == "siwc" && ChatGPTAuth.shared.isConnected }
}
