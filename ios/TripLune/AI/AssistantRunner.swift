import Foundation
import Observation
import SwiftData

/// Owns in-flight assistant requests so they survive tab switches and backgrounding.
///
/// Each request is persisted immediately as a `pending` `ChatMessage` carrying the job id. While it runs, live state
/// (steps, partial components) lives here; when the job ends the message becomes `assistant` (with `componentsJSON`),
/// `error` or `cancelled`. After backgrounding or a relaunch `resumePending` checks `GET /v1/jobs/{id}` and re-streams
/// from the last seen event id.
@Observable
final class AssistantRunner {
    static let shared = AssistantRunner()

    private(set) var runs: [UUID: AIRunState] = [:]
    private(set) var stopping: Set<UUID> = []
    /// Increments each time an answer arrives (drives the success haptic).
    private(set) var completions = 0
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var generations: [UUID: Int] = [:]

    func state(for id: UUID) -> AIRunState? { runs[id] }

    /// Starts the work for a message, replacing any previous task for it. A finished task only clears its own entry.
    private func launch(_ id: UUID, _ work: @escaping () async -> Void) {
        let gen = (generations[id] ?? 0) + 1
        generations[id] = gen
        tasks[id] = Task {
            await work()
            if self.generations[id] == gen { self.tasks[id] = nil }
        }
    }
    func isActive(thread: ChatThread) -> Bool { thread.messages.contains { $0.roleRaw == "pending" } }

    // MARK: Send

    @discardableResult
    func send(_ text: String, in thread: ChatThread, trip: Trip?, context: ModelContext) -> UUID {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = ChatMessage(role: "user", text: trimmed)
        user.thread = thread
        context.insert(user)
        let pending = ChatMessage(role: "pending", text: "")
        pending.createdAt = user.createdAt.addingTimeInterval(0.001)
        pending.thread = thread
        context.insert(pending)
        thread.updatedAt = .now
        if thread.title.isEmpty || thread.title == Self.newThreadTitle {
            thread.title = String(trimmed.prefix(70))
        }
        if let trip { thread.tripID = trip.id }
        context.saveQuietly()

        var state = AIRunState()
        state.onDevice = AIModeStore.runsOnDevice
        runs[pending.id] = state
        let history = thread.sortedMessages
            .filter { ($0.roleRaw == "user" || $0.roleRaw == "assistant") && !$0.text.isEmpty && $0.id != user.id }
            .suffix(12).map { (role: $0.roleRaw, text: $0.text) }
        let id = pending.id
        let onDevice = state.onDevice
        launch(id) {
            if onDevice {
                await self.runOnDevice(text: trimmed, message: pending, trip: trip, history: history, context: context)
            } else {
                await self.runOnServer(text: trimmed, message: pending, thread: thread, trip: trip, context: context)
            }
        }
        return id
    }

    static let newThreadTitle = String(localized: "New chat")

    private func runOnServer(text: String, message: ChatMessage, thread: ChatThread, trip: Trip?, context: ModelContext) async {
        let id = message.id
        do {
            // Only trips the server knows can be read by the assistant (local-only trips sync first).
            var serverTripID: UUID?
            if let trip {
                if trip.remoteVersion == 0 { await SyncEngine.shared.sync(context) }
                if trip.remoteVersion > 0 {
                    serverTripID = trip.id
                } else {
                    runs[id]?.notices.append(String(localized: "“\(trip.title)” hasn't synced to your TripLune account yet, so I can't read its itinerary."))
                }
            }
            let started: AssistantAPI.Started
            do {
                started = try await AssistantAPI.sendMessage(text: text, conversationID: thread.remoteConversationID, tripID: serverTripID)
            } catch APIError.notFound where thread.remoteConversationID != nil {
                // The server no longer knows this conversation (other account or reset server): start a new one.
                thread.remoteConversationID = nil
                started = try await AssistantAPI.sendMessage(text: text, conversationID: nil, tripID: serverTripID)
            }
            if let conv = started.conversationID { thread.remoteConversationID = conv }
            message.jobID = started.jobID
            context.saveQuietly()
            runs[id]?.jobID = started.jobID
            runs[id]?.phase = .running
            await stream(message: message, jobID: started.jobID, context: context)
        } catch {
            if Task.isCancelled { return }
            fail(message, error: error, context: context)
        }
    }

    private func runOnDevice(text: String, message: ChatMessage, trip: Trip?, history: [(role: String, text: String)],
                             context: ModelContext) async {
        let id = message.id
        runs[id]?.mode = "siwc"
        runs[id]?.phase = .running
        let profile = Store.profile(in: context)
        let orchestrator = OnDeviceOrchestrator(
            tripID: (trip?.remoteVersion ?? 0) > 0 ? trip?.id : nil,
            tripSummary: trip.map(Self.summary(of:)),
            profile: Self.profileJSON(profile),
            currency: profile.currency,
            history: history,
            emit: { [weak self] event, payload in
                self?.runs[id]?.apply(event: event, id: nil, data: .object(["payload": payload]))
            })
        do {
            let result = try await orchestrator.run(text: text)
            runs[id]?.result = result
            runs[id]?.phase = .finished
            finalize(message, id: id, context: context)
        } catch is CancellationError {
            runs[id]?.phase = .cancelled
            finalize(message, id: id, context: context)
        } catch {
            if Task.isCancelled {
                runs[id]?.phase = .cancelled
                finalize(message, id: id, context: context)
            } else {
                fail(message, error: error, context: context)
            }
        }
    }

    // MARK: Streaming & resume

    private func stream(message: ChatMessage, jobID: String, context: ModelContext) async {
        let id = message.id
        let after = runs[id]?.lastEventID ?? 0
        do {
            for try await event in AssistantAPI.events(jobID, after: after) {
                runs[id]?.apply(event: event.event, id: event.id, data: event.data)
                if runs[id]?.phase.isTerminal == true { break }
            }
        } catch {
            if Task.isCancelled { return }
            runs[id]?.errorMessage = error.localizedDescription
        }
        if Task.isCancelled { return }
        if runs[id]?.phase.isTerminal != true {
            // The stream ended (or dropped) without a final event: ask for the job's current state.
            if let job = try? await AssistantAPI.job(jobID) {
                runs[id]?.apply(job: job)
            }
        }
        if runs[id]?.phase.isTerminal == true {
            finalize(message, id: id, context: context)
        } else {
            runs[id]?.phase = .interrupted
        }
    }

    /// Resume every pending request (call on appear and when the app becomes active).
    func resumePending(context: ModelContext) {
        let pending = (try? context.fetch(FetchDescriptor<ChatMessage>(predicate: #Predicate { $0.roleRaw == "pending" }))) ?? []
        for message in pending where tasks[message.id] == nil {
            resume(message, context: context)
        }
    }

    func resume(_ message: ChatMessage, context: ModelContext) {
        guard tasks[message.id] == nil else { return }
        let id = message.id
        guard let jobID = message.jobID else {
            // On-device runs (and sends that never reached the server) can't be resumed.
            runs[id] = nil
            message.roleRaw = "error"
            message.text = String(localized: "This request was interrupted before it finished.")
            context.saveQuietly()
            return
        }
        guard AssistantAPI.isReady else { return }
        if runs[id] == nil {
            var s = AIRunState()
            s.jobID = jobID
            s.phase = .running
            runs[id] = s
        } else {
            runs[id]?.phase = .running
            runs[id]?.errorMessage = nil
        }
        launch(id) {
            if let job = try? await AssistantAPI.job(jobID) {
                self.runs[id]?.apply(job: job)
                if self.runs[id]?.mode == nil { self.runs[id]?.mode = job["result"]?["mode"]?.string }
            }
            if self.runs[id]?.phase.isTerminal == true {
                self.finalize(message, id: id, context: context)
            } else {
                await self.stream(message: message, jobID: jobID, context: context)
            }
        }
    }

    /// The app went to the background: close server streams (the jobs keep running on TripLune). `resumePending`
    /// re-opens them from the last event id when the app is active again. On-device runs keep going while they can.
    func suspendStreams() {
        for (id, state) in runs where !state.onDevice && state.jobID != nil && !state.phase.isTerminal {
            tasks[id]?.cancel()
            tasks[id] = nil
            generations[id, default: 0] += 1
        }
    }

    /// Stop tracking requests of a conversation that is being deleted (server jobs are cancelled).
    func forget(thread: ChatThread) {
        for message in thread.messages where message.roleRaw == "pending" {
            let id = message.id
            tasks[id]?.cancel()
            tasks[id] = nil
            generations[id, default: 0] += 1
            if let job = message.jobID { Task { try? await AssistantAPI.cancel(job) } }
            runs[id] = nil
            stopping.remove(id)
        }
    }

    // MARK: Cancel & retry

    func cancel(_ message: ChatMessage, context: ModelContext) {
        let id = message.id
        stopping.insert(id)
        if runs[id]?.onDevice == true || message.jobID == nil {
            tasks[id]?.cancel()
            tasks[id] = nil
            runs[id]?.phase = .cancelled
            finalize(message, id: id, context: context)
            return
        }
        guard let jobID = message.jobID else { return }
        Task {
            do {
                try await AssistantAPI.cancel(jobID)
                // The stream delivers the terminal event; make sure we stop even if it's already closed.
                if tasks[id] == nil { resume(message, context: context) }
            } catch {
                stopping.remove(id)
                runs[id]?.notices.append(error.localizedDescription)
            }
        }
    }

    /// Re-send the user request that produced a failed or cancelled message.
    func retry(_ message: ChatMessage, context: ModelContext, trip: Trip?) {
        guard let thread = message.thread else { return }
        let ordered = thread.sortedMessages
        guard let index = ordered.firstIndex(where: { $0.id == message.id }),
              let prompt = ordered[..<index].last(where: { $0.roleRaw == "user" }) else { return }
        let text = prompt.text
        context.delete(message)
        context.delete(prompt)
        context.saveQuietly()
        send(text, in: thread, trip: trip, context: context)
    }

    // MARK: Finish

    private func finalize(_ message: ChatMessage, id: UUID, context: ModelContext) {
        guard let state = runs[id] else { return }  // forgotten (thread deleted) or already finalized
        if message.isDeleted || message.modelContext == nil {
            runs[id] = nil
            stopping.remove(id)
            return
        }
        switch state.phase {
        case .finished:
            let result = state.result ?? AIResult(json: .null)
            message.roleRaw = "assistant"
            message.text = result.message
            var stored: [String: JSON] = ["components": result.rawComponents]
            if !result.flaggedAmounts.isEmpty { stored["flagged_amounts"] = .array(result.flaggedAmounts.map(JSON.string)) }
            if !state.notices.isEmpty { stored["notices"] = .array(state.notices.map(JSON.string)) }
            message.componentsJSON = JSON.object(stored).data
            message.artifactsJSON = result.artifacts.isEmpty ? nil : JSON.object(result.artifacts).data
            message.suggestions = result.suggestions
            message.mode = state.mode ?? result.mode
            completions += 1
        case .cancelled:
            message.roleRaw = "cancelled"
            message.text = String(localized: "Stopped.")
            message.mode = state.mode
        case .failed:
            message.roleRaw = "error"
            message.text = state.errorMessage ?? String(localized: "Something went wrong while researching.")
            message.mode = state.mode
        default:
            return
        }
        message.thread?.updatedAt = .now
        context.saveQuietly()
        runs[id] = nil
        stopping.remove(id)
    }

    private func fail(_ message: ChatMessage, error: Error, context: ModelContext) {
        let id = message.id
        if runs[id] == nil { runs[id] = AIRunState() }
        runs[id]?.phase = .failed
        runs[id]?.errorMessage = Self.describe(error)
        finalize(message, id: id, context: context)
    }

    static func describe(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .notConfigured: return String(localized: "Connect to a TripLune server in Profile to use the assistant.")
            case .unauthorized: return String(localized: "Your TripLune session expired. Sign in again in Profile.")
            default: return api.localizedDescription
            }
        }
        return error.localizedDescription
    }

    // MARK: Context for on-device mode

    /// Same shape as the server's trip summary (`app/jobs/runner.py::_trip_summary`).
    static func summary(of trip: Trip) -> String {
        let stops = trip.liveStops.map(\.name).joined(separator: ", ")
        let start = trip.startDate.map(ISO8601.day) ?? "None"
        let end = trip.endDate.map(ISO8601.day) ?? "None"
        let budget = trip.budgetTotal.map { String($0) } ?? "not set"
        return "“\(trip.title)” (\(start) → \(end)), stops: \(stops.isEmpty ? "none yet" : stops), \(trip.liveEvents.count) itinerary "
            + "items, pace \(trip.paceRaw), budget \(budget) \(trip.currency); use get_trip for details"
    }

    static func profileJSON(_ p: TravelerProfile) -> [String: JSON] {
        var out: [String: JSON] = [:]
        func list(_ k: String, _ v: [String]) { if !v.isEmpty { out[k] = .array(v.map(JSON.string)) } }
        if let city = p.homeCity, !city.isEmpty { out["home_city"] = .string(city) }
        list("home_airports", p.homeAirports)
        out["language"] = .string(p.language)
        out["currency"] = .string(p.currency)
        if let b = p.budgetStyle { out["budget_style"] = .string(b) }
        list("accommodation", p.accommodation)
        list("transport", p.transport)
        list("trip_types", p.tripTypes)
        list("interests", p.interests)
        list("avoid", p.avoid)
        out["pace"] = .string(p.paceRaw)
        list("dietary", p.dietary)
        list("accessibility", p.accessibility)
        if p.directFlightsOnly { out["flight_prefs"] = .object(["direct_only": .bool(true)]) }
        return out
    }
}
