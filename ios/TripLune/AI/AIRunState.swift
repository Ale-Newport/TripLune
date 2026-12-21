import Foundation
import SwiftUI

/// Live state of one assistant request, built from the job's Server-Sent Events (backend app/jobs/events.py).
///
/// Events arrive as `{seq, type, payload, at}`; `end` carries `{status}` directly. The reducer is idempotent per event id
/// so a stream resumed with `after=` (or replayed from 0 after a relaunch) converges to the same state.
struct AIRunState: Equatable {
    enum Phase: Equatable {
        case starting, running, finished, failed, cancelled, interrupted
        var isTerminal: Bool { self == .finished || self == .failed || self == .cancelled }
    }

    var jobID: String?
    var lastEventID = 0
    var phase: Phase = .starting
    var mode: String?
    var steps: [ProgressStep] = []
    var progress: Double?
    var notices: [String] = []
    var partials: [AIComponent] = []
    var result: AIResult?
    var errorMessage: String?
    var terminalStatus: String?
    var sawEnd = false
    var onDevice = false

    static let terminalStatuses: Set<String> = ["succeeded", "partial", "failed", "cancelled"]

    mutating func apply(event: String, id: Int?, data: JSON) {
        if let id {
            guard id > lastEventID || id == 0 else { return }  // already applied (replayed after a reconnect)
            lastEventID = id
        }
        let payload = data["payload"] ?? data
        switch event {
        case "started":
            mode = payload["mode"]?.string ?? mode
            if phase == .starting || phase == .interrupted { phase = .running }
        case "thinking":
            if phase == .starting || phase == .interrupted { phase = .running }
            let step = payload["step"]?.int ?? 0
            finishThinking()
            let label = step == 0 ? String(localized: "Understanding your request") : String(localized: "Reviewing what I found")
            upsert(ProgressStep(id: "think-\(step)", label: label, state: .running))
        case "tool_started":
            if phase == .starting || phase == .interrupted { phase = .running }
            finishThinking()
            let call = payload["call"]?.string ?? UUID().uuidString
            let label = payload["label"]?.string ?? payload["tool"]?.string ?? String(localized: "Working")
            upsert(ProgressStep(id: "tool-\(call)", label: label, state: .running))
        case "tool_finished":
            let call = payload["call"]?.string ?? ""
            let ok = payload["ok"]?.bool ?? true
            let label = payload["label"]?.string ?? steps.first { $0.id == "tool-\(call)" }?.label ?? String(localized: "Step")
            upsert(ProgressStep(id: "tool-\(call)", label: ok ? label : String(localized: "\(label) — unavailable"),
                                state: ok ? .done : .failed))
        case "progress":
            if let p = payload["progress"]?.number { progress = min(1, max(progress ?? 0, p)) }
            if let label = payload["label"]?.string.nonEmpty {
                // Milestones: the previous "Comparing options"-style step is done once the next one arrives.
                for i in steps.indices where steps[i].id.hasPrefix("progress-") && steps[i].state == .running {
                    steps[i].state = .done
                }
                let key = payload["step"]?.string ?? label
                let running = key == "compare"
                upsert(ProgressStep(id: "progress-\(key)-\(label)", label: label, state: running ? .running : .done))
            }
        case "partial":
            if let comp = payload["component"], let c = AIComponent(json: comp, index: partials.count, partial: true) {
                if let i = partials.firstIndex(where: { $0.type == c.type && $0.refs == c.refs }) {
                    partials[i] = c
                } else {
                    partials.append(c)
                }
            }
        case "notice":
            if let m = payload["message"]?.string.nonEmpty, !notices.contains(m) { notices.append(m) }
        case "completed":
            let status = payload["status"]?.string ?? "succeeded"
            terminalStatus = status
            finishAllSteps()
            if status == "cancelled" {
                phase = .cancelled
            } else if status == "failed" {
                phase = .failed
                errorMessage = payload["result"]?["message"]?.string ?? payload["error"]?.string
            } else {
                result = AIResult(json: payload["result"] ?? .null)
                if mode == nil { mode = result?.mode }
                phase = .finished
            }
        case "failed":
            terminalStatus = "failed"
            finishAllSteps(failedRunning: true)
            errorMessage = payload["result"]?["message"]?.string.nonEmpty
                ?? String(localized: "Something went wrong while researching.")
            phase = .failed
        case "end":
            sawEnd = true
            if let status = payload["status"]?.string, terminalStatus == nil { terminalStatus = status }
        default:
            break
        }
    }

    /// Apply a `GET /v1/jobs/{id}` snapshot (used when resuming, or when the stream ended without a terminal event).
    mutating func apply(job: JSON) {
        guard let status = job["status"]?.string else { return }
        if let p = job["progress"]?.number { progress = p }
        guard Self.terminalStatuses.contains(status) else { return }
        terminalStatus = status
        finishAllSteps()
        switch status {
        case "cancelled":
            phase = .cancelled
        case "failed":
            phase = .failed
            errorMessage = job["result"]?["message"]?.string.nonEmpty ?? String(localized: "Something went wrong while researching.")
        default:
            result = AIResult(json: job["result"] ?? .null)
            if mode == nil { mode = result?.mode }
            phase = .finished
        }
    }

    var currentLabel: String? { steps.last { $0.state == .running }?.label }

    // MARK: Helpers

    mutating func upsert(_ step: ProgressStep) {
        if let i = steps.firstIndex(where: { $0.id == step.id }) {
            steps[i] = step
        } else {
            steps.append(step)
        }
    }

    private mutating func finishThinking() {
        for i in steps.indices where steps[i].id.hasPrefix("think-") && steps[i].state == .running {
            steps[i].state = .done
        }
    }

    private mutating func finishAllSteps(failedRunning: Bool = false) {
        for i in steps.indices where steps[i].state == .running {
            steps[i].state = failedRunning ? .failed : .done
        }
    }
}

// MARK: - Modes

/// How an answer was produced. Shown as a small badge on every assistant message.
enum AIModeInfo {
    static func label(for mode: String?) -> LocalizedStringKey {
        switch mode ?? "" {
        case "managed": "TripLune AI"
        case "byok": "Your OpenAI key"
        case "siwc": "ChatGPT plan · Preview"
        case "rules_fallback": "Manual mode — AI unavailable"
        case "rules_budget_exhausted": "Manual mode — AI budget used"
        case "rules", "none", "pipeline": "Manual mode — no AI"
        default: "Assistant"
        }
    }

    static func symbol(for mode: String?) -> String {
        switch mode ?? "" {
        case "managed": "sparkles"
        case "byok": "key.fill"
        case "siwc": "bubble.left.and.text.bubble.right.fill"
        case "rules", "none", "pipeline", "rules_fallback", "rules_budget_exhausted": "list.bullet.rectangle"
        default: "sparkles"
        }
    }

    static func isAI(_ mode: String?) -> Bool { ["managed", "byok", "siwc"].contains(mode ?? "") }

    static func tint(for mode: String?) -> Color {
        switch mode ?? "" {
        case "managed": Lune.accent
        case "byok": Lune.lagoon
        case "siwc": Lune.coral
        case "rules_fallback", "rules_budget_exhausted": Lune.warning
        default: .secondary
        }
    }
}

struct AIModeBadge: View {
    let mode: String?

    var body: some View {
        Label { Text(AIModeInfo.label(for: mode)) } icon: { Image(systemName: AIModeInfo.symbol(for: mode)) }
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(AIModeInfo.tint(for: mode))
            .background(AIModeInfo.tint(for: mode).opacity(0.12), in: .capsule)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Answered in"))
            .accessibilityValue(Text(AIModeInfo.label(for: mode)))
    }
}
