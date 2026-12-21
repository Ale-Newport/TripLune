import SwiftData
import SwiftUI

// MARK: - Message row

struct AssistantMessageRow: View {
    let message: ChatMessage
    let contextTripID: UUID?
    let onRetry: () -> Void
    let onCancel: () -> Void
    let onResume: () -> Void

    var body: some View {
        switch message.roleRaw {
        case "user": UserBubble(text: message.text)
        case "pending": PendingAnswerView(message: message, contextTripID: contextTripID, onCancel: onCancel, onResume: onResume)
        case "assistant": AssistantAnswerView(message: message, contextTripID: contextTripID)
        case "cancelled":
            HStack(spacing: 10) {
                Label("Stopped", systemImage: "stop.circle").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Try again", action: onRetry).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 4)
        default: ErrorAnswerView(text: message.text, onRetry: onRetry)
        }
    }
}

private struct UserBubble: View {
    let text: String
    var body: some View {
        HStack {
            Spacer(minLength: 48)
            Text(text)
                .font(.body)
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(
                    LinearGradient(colors: [Lune.accent, Lune.accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous))
                .textSelection(.enabled)
                .accessibilityLabel(Text("You said: \(text)"))
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Small header above every assistant answer: avatar + mode badge.
private struct AssistantHeader: View {
    let mode: String?
    var date: Date?
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Lune.dusk, in: .circle)
                .accessibilityHidden(true)
            Text("TripLune").font(.caption.weight(.bold))
            if let mode { AIModeBadge(mode: mode) }
            Spacer()
            if let date { Text(date.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}

// MARK: - Finished answer

private struct AssistantAnswerView: View {
    let message: ChatMessage
    let contextTripID: UUID?
    @Environment(\.assistantSend) private var send

    /// Stored as `{components, flagged_amounts, notices}`; older rows may hold the bare components array.
    private struct Stored {
        var components: [AIComponent] = []
        var flagged: [String] = []
        var notices: [String] = []
        var artifacts: [String: JSON] = [:]

        init(_ message: ChatMessage) {
            if let json = message.componentsJSON.flatMap({ try? JSONDecoder().decode(JSON.self, from: $0) }) {
                if case .array = json {
                    components = AIComponent.list(from: json)
                } else {
                    components = AIComponent.list(from: json["components"])
                    flagged = json["flagged_amounts"]?.strings ?? []
                    notices = json["notices"]?.strings ?? []
                }
            }
            artifacts = message.artifactsJSON.flatMap { try? JSONDecoder().decode(JSON.self, from: $0) }?.object ?? [:]
        }
    }

    var body: some View {
        let stored = Stored(message)
        VStack(alignment: .leading, spacing: 14) {
            AssistantHeader(mode: message.mode, date: message.createdAt)
            if !message.text.isEmpty {
                Text(AssistantText.attributed(message.text))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !stored.flagged.isEmpty {
                Label("Amounts marked “unverified” didn't come from a provider. Treat them as unconfirmed.",
                      systemImage: "exclamationmark.shield.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(Lune.warning)
            }
            ForEach(stored.notices, id: \.self) { n in Label(n, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
            ForEach(stored.components) { c in
                AIComponentView(component: c)
                    .environment(\.aiContext, AIComponentContext(jobID: message.jobID, artifacts: stored.artifacts,
                                                                  contextTripID: c.tripID ?? message.thread?.tripID ?? contextTripID))
            }
            if !message.suggestions.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(message.suggestions, id: \.self) { s in
                            Button { send(s) } label: {
                                Label(s, systemImage: "arrow.turn.down.right").font(.subheadline.weight(.medium)).lineLimit(1)
                            }
                            .buttonStyle(.luneQuiet)
                            .accessibilityHint(Text("Sends this follow-up"))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

enum AssistantText {
    /// Light Markdown (bold, italics, links) from the model; plain text when it isn't valid Markdown.
    static func attributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

// MARK: - In-flight answer

private struct PendingAnswerView: View {
    let message: ChatMessage
    let contextTripID: UUID?
    let onCancel: () -> Void
    let onResume: () -> Void
    private var runner: AssistantRunner { .shared }

    var body: some View {
        let state = runner.state(for: message.id)
        VStack(alignment: .leading, spacing: 14) {
            AssistantHeader(mode: state?.mode)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title(state)).font(.subheadline.weight(.semibold))
                        .contentTransition(.opacity)
                    Spacer()
                    if state?.phase == .interrupted {
                        Button("Resume", action: onResume).buttonStyle(.luneProminent)
                    } else if runner.stopping.contains(message.id) {
                        Text("Stopping…").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button(action: onCancel) { Label("Stop", systemImage: "stop.fill") }
                            .buttonStyle(.luneQuiet)
                            .accessibilityHint(Text("Cancels this request"))
                    }
                }
                if let steps = state?.steps, !steps.isEmpty {
                    ResearchProgressView(steps: steps, progress: state?.progress)
                } else if state?.phase != .interrupted {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(state?.jobID == nil && state?.onDevice != true ? "Sending…" : "Starting research…")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if state?.phase == .interrupted {
                    Text(state?.errorMessage ?? String(localized: "The connection dropped. Your request keeps running on TripLune — resume to see the results."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(state?.notices ?? [], id: \.self) { n in Label(n, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
                if state?.onDevice == true {
                    Label("Using ChatGPT plan · Preview", systemImage: "bubble.left.and.text.bubble.right").font(.caption2).foregroundStyle(Lune.coral)
                }
            }
            .padding(14)
            .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Lune.Radius.l, style: .continuous).strokeBorder(Lune.accent.opacity(0.25)))
            .accessibilityElement(children: .contain)

            ForEach(state?.partials ?? []) { c in
                AIComponentView(component: c)
                    .environment(\.aiContext, AIComponentContext(jobID: message.jobID, contextTripID: c.tripID ?? message.thread?.tripID ?? contextTripID,
                                                                  isPartial: true))
            }
        }
        .animation(.spring(duration: 0.35), value: state?.partials.count)
    }

    private func title(_ s: AIRunState?) -> String {
        if s?.phase == .interrupted { return String(localized: "Connection lost") }
        return s?.currentLabel ?? String(localized: "Researching")
    }
}

private struct ErrorAnswerView: View {
    let text: String
    let onRetry: () -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(text.isEmpty ? String(localized: "Something went wrong.") : text).font(.subheadline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Lune.warning)
            }
            HStack {
                Button("Try again", action: onRetry).buttonStyle(.luneQuiet)
                if needsProfile {
                    Button("Open Profile") { appState.tab = .profile }.buttonStyle(.luneQuiet)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Lune.warning.opacity(0.08), in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
    }

    private var needsProfile: Bool { !AssistantAPI.isReady || text.contains("Profile") || text.contains("Settings") }
}

// MARK: - Composer

struct AssistantComposer: View {
    @Binding var draft: String
    @Binding var contextTripID: UUID?
    let trips: [Trip]
    let dictation: VoiceDictation
    let isRunning: Bool
    let ready: Bool
    var focused: FocusState<Bool>.Binding
    let onSend: () -> Void
    let onStop: () -> Void
    @Environment(\.openURL) private var openURL

    private var contextTrip: Trip? { trips.first { $0.id == contextTripID } }
    private var canSend: Bool { ready && !isRunning && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    Button { contextTripID = nil } label: {
                        Label("No specific trip", systemImage: contextTripID == nil ? "checkmark" : "globe")
                    }
                    if !trips.isEmpty {
                        Section("Your trips") {
                            ForEach(trips.prefix(12)) { trip in
                                Button { contextTripID = trip.id } label: {
                                    Label(trip.title, systemImage: trip.id == contextTripID ? "checkmark" : "suitcase")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: contextTrip == nil ? "globe" : "suitcase.fill")
                        Text(contextTrip.map { String(localized: "About: \($0.title)") } ?? String(localized: "About: anything")).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                .accessibilityLabel(Text("Conversation context"))
                .accessibilityValue(Text(contextTrip?.title ?? String(localized: "No specific trip")))
                if AIModeStore.runsOnDevice {
                    Button { openURL(ChatGPTAuth.manageUsageURL) } label: {
                        Label("Using ChatGPT plan", systemImage: "bubble.left.and.text.bubble.right").font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .foregroundStyle(Lune.coral)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityHint(Text("Opens ChatGPT usage settings"))
                }
                Spacer()
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField(dictation.isListening ? "Listening…" : "Ask TripLune…", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .focused(focused)
                    .submitLabel(.send)
                    .onSubmit { if canSend { onSend() } }
                    .padding(.leading, 16).padding(.vertical, 12)
                    .disabled(!ready)
                    .accessibilityLabel(Text("Message"))
                    .accessibilityIdentifier("assistant.input")

                Button {
                    Task { await dictation.toggle() }
                } label: {
                    Image(systemName: dictation.isListening ? "waveform" : "mic.fill")
                        .font(.body.weight(.semibold))
                        .symbolEffect(.variableColor.iterative, isActive: dictation.isListening)
                        .scaleEffect(dictation.isListening ? 1 + dictation.level * 0.25 : 1)
                        .frame(width: 40, height: 40)
                        .foregroundStyle(dictation.isListening ? Lune.coral : .secondary)
                }
                .disabled(!ready || isRunning)
                .accessibilityLabel(dictation.isListening ? Text("Stop dictation") : Text("Dictate"))
                .padding(.bottom, 2)

                if isRunning {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill").font(.body.weight(.bold)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.luneProminent)
                    .buttonBorderShape(.circle)
                    .tint(Lune.coral)
                    .accessibilityLabel(Text("Stop the current request"))
                    .padding(.trailing, 4).padding(.bottom, 4)
                } else {
                    Button(action: onSend) {
                        Image(systemName: "arrow.up").font(.body.weight(.bold)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.luneProminent)
                    .buttonBorderShape(.circle)
                    .disabled(!canSend)
                    .accessibilityLabel(Text("Send"))
                    .accessibilityIdentifier("assistant.send")
                    .padding(.trailing, 4).padding(.bottom, 4)
                }
            }
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26, style: .continuous))

            dictationStatus
        }
        .animation(.snappy, value: dictation.isListening)
        .animation(.snappy, value: isRunning)
    }

    @ViewBuilder private var dictationStatus: some View {
        switch dictation.status {
        case .denied:
            HStack {
                Label("Allow microphone and speech recognition in Settings to dictate.", systemImage: "mic.slash").font(.caption2)
                Spacer()
                Button("Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
        case .unavailable(let reason):
            Label(reason, systemImage: "mic.slash").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 8)
        case .listening where dictation.isOnDevice:
            Label("Transcribing on this iPhone", systemImage: "lock.fill").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 8)
        default:
            EmptyView()
        }
    }
}
