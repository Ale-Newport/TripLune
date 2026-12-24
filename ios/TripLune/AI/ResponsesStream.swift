import Foundation

/// Incremental parser for OpenAI Responses API Server-Sent Events (`stream: true`).
///
/// Collects finished output items (`response.output_item.done`), prefers the authoritative `response.completed`
/// payload, and turns `response.failed` / `response.incomplete` / `error` events into typed failures (which can arrive
/// mid-stream, e.g. `subscription_sharing_usage_limit_exceeded`).
nonisolated struct ResponsesAccumulator {
    enum Outcome: Equatable {
        case pending
        case completed
        case incomplete(String)
        case failed(code: String?, message: String)
    }

    private(set) var itemsByIndex: [Int: JSON] = [:]
    private(set) var completedOutput: [JSON]?
    private(set) var outcome: Outcome = .pending
    private(set) var textDelta = ""

    // SSE framing
    private var eventName: String?
    private var dataLines: [String] = []

    /// Feed one line of the stream (without the trailing newline).
    mutating func feed(line: String) {
        if line.isEmpty {
            flush()
        } else if line.hasPrefix(":") {
            return
        } else if line.hasPrefix("event:") {
            eventName = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
        } else if line.hasPrefix("data:") {
            dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
        }
    }

    /// Call at end of stream to process a trailing event without a blank separator.
    mutating func finish() { flush() }

    private mutating func flush() {
        defer { eventName = nil; dataLines = [] }
        guard !dataLines.isEmpty else { return }
        let raw = dataLines.joined(separator: "\n")
        if raw == "[DONE]" { return }
        guard let json = try? JSONDecoder().decode(JSON.self, from: Data(raw.utf8)) else { return }
        apply(event: json["type"]?.string ?? eventName ?? "", json: json)
    }

    mutating func apply(event: String, json: JSON) {
        switch event {
        case "response.output_item.done":
            if let item = json["item"] {
                let index = json["output_index"]?.int ?? (itemsByIndex.keys.max() ?? -1) + 1
                itemsByIndex[index] = item
            }
        case "response.output_text.delta":
            textDelta += json["delta"]?.string ?? ""
        case "response.completed":
            if let output = json["response"]?["output"]?.array, !output.isEmpty { completedOutput = output }
            outcome = .completed
        case "response.incomplete":
            if let output = json["response"]?["output"]?.array, !output.isEmpty { completedOutput = output }
            outcome = .incomplete(json["response"]?["incomplete_details"]?["reason"]?.string ?? "unknown")
        case "response.failed":
            let err = json["response"]?["error"] ?? .null
            outcome = .failed(code: err["code"]?.string, message: err["message"]?.string ?? String(localized: "The model couldn't finish."))
        case "error":
            let err = json["error"] ?? json
            outcome = .failed(code: err["code"]?.string, message: err["message"]?.string ?? String(localized: "The model returned an error."))
        default:
            break
        }
    }

    /// Output items in order (the completed payload when present, otherwise the streamed items).
    var output: [JSON] {
        if let completedOutput { return completedOutput }
        return itemsByIndex.keys.sorted().compactMap { itemsByIndex[$0] }
    }

    var functionCalls: [(callID: String, name: String, arguments: String)] {
        output.compactMap { item in
            guard item["type"]?.string == "function_call", let call = item["call_id"]?.string, let name = item["name"]?.string
            else { return nil }
            return (call, Self.toolName(name, namespace: item["namespace"]?.string), item["arguments"]?.string ?? "{}")
        }
    }

    /// Final assistant text (`output_text` parts of message items).
    var outputText: String {
        var parts: [String] = []
        for item in output where item["type"]?.string == "message" {
            let content: [JSON] = item["content"]?.array ?? []
            for part in content where part["type"]?.string == "output_text" {
                if let text = part["text"]?.string { parts.append(text) }
            }
        }
        return parts.isEmpty ? textDelta : parts.joined()
    }

    var refusal: String? {
        output.filter { $0["type"]?.string == "message" }.flatMap { $0["content"]?.array ?? [] }
            .first { $0["type"]?.string == "refusal" }?["refusal"]?.string
    }

    /// Functions are wrapped in the `triplune` namespace; calls may come back qualified ("triplune.search_flights").
    static func toolName(_ raw: String, namespace: String?) -> String {
        for sep in [".", "__", "/"] {
            if let r = raw.range(of: sep, options: .backwards) { return String(raw[r.upperBound...]) }
        }
        return raw
    }
}

/// Errors from the ChatGPT plan inference path, with user-facing explanations of the documented preview codes.
nonisolated struct ResponsesError: LocalizedError, Equatable {
    let status: Int?
    let code: String?
    let message: String
    var param: String? = nil

    var errorDescription: String? {
        switch code {
        case "subscription_sharing_usage_limit_exceeded":
            String(localized: "You've reached your ChatGPT plan's usage limit for now. Try again later or switch AI mode in Settings.")
        case "subscription_sharing_user_not_eligible":
            String(localized: "Your ChatGPT plan isn't eligible for use in other apps. Choose another AI mode in Settings.")
        case "subscription_sharing_route_not_supported", "subscription_sharing_unsupported_capability":
            String(localized: "ChatGPT plan usage doesn't support this request yet (Preview limitation: \(message)).")
        default:
            status == 401 ? String(localized: "ChatGPT didn't accept the sign-in. Sign in again in Settings.") : message
        }
    }

    static func parse(status: Int, body: Data) -> ResponsesError {
        let json = (try? JSONDecoder().decode(JSON.self, from: body)) ?? .null
        let err = json["error"] ?? .null
        let message = err["message"]?.string ?? json["detail"]?.string ?? json["detail"]?["message"]?.string
            ?? String(localized: "OpenAI error \(status)")
        return ResponsesError(status: status, code: err["code"]?.string ?? json["detail"]?["code"]?.string, message: message,
                              param: err["param"]?.string ?? json["detail"]?["param"]?.string)
    }

    /// Optional request fields the preview might not accept (docs §2.3 lists them as uncertain). When OpenAI rejects
    /// one, the orchestrator drops it and retries instead of failing the whole request.
    static let droppableFields = ["include", "parallel_tool_calls", "text"]

    var rejectedField: String? {
        guard status == 400 || code == "subscription_sharing_unsupported_capability" else { return nil }
        if let param, let field = Self.droppableFields.first(where: { param == $0 || param.hasPrefix($0 + ".") }) { return field }
        return Self.droppableFields.first { message.contains("'\($0)") || message.contains(": \($0)") || message.contains("`\($0)") }
    }
}
