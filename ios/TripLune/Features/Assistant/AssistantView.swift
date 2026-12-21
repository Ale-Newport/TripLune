import SwiftData
import SwiftUI

/// TripLune's assistant: conversational planning whose answers are rich, interactive native components (comparisons,
/// maps, plans, proposals) built only from verified provider data.
struct AssistantView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \ChatThread.updatedAt, order: .reverse) private var threads: [ChatThread]
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }, sort: \Trip.updatedAt, order: .reverse) private var trips: [Trip]
    @AppStorage("assistant.currentThread") private var currentThreadRaw = ""
    @State private var draft = ""
    @State private var contextTripID: UUID?
    @State private var showThreads = false
    @State private var dictation = VoiceDictation()
    @State private var sentCount = 0
    @State private var dictationBase = ""
    @FocusState private var composerFocused: Bool
    private var runner: AssistantRunner { .shared }

    private var thread: ChatThread? { threads.first { $0.id.uuidString == currentThreadRaw } }
    private var messages: [ChatMessage] { thread?.sortedMessages ?? [] }
    private var contextTrip: Trip? { trips.first { $0.id == contextTripID } }
    private var activePending: ChatMessage? { messages.last { $0.roleRaw == "pending" } }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if messages.isEmpty {
                            AssistantWelcome(contextTrip: contextTrip, ready: AssistantAPI.isReady) { send($0) }
                        }
                        ForEach(messages) { message in
                            AssistantMessageRow(message: message, contextTripID: thread?.tripID ?? contextTripID,
                                                onRetry: { runner.retry(message, context: context, trip: contextTrip) },
                                                onCancel: { runner.cancel(message, context: context) },
                                                onResume: { runner.resume(message, context: context) })
                                .id(message.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, Lune.Space.l)
                    .padding(.top, Lune.Space.s)
                    .padding(.bottom, Lune.Space.xl)
                }
                // A conversation opens at its latest message; the welcome page opens at its title.
                .defaultScrollAnchor(messages.isEmpty ? .top : .bottom)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    withAnimation(.spring(duration: 0.4)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: activePending.flatMap { runner.state(for: $0.id)?.steps.count }) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .luneScreenBackground()
            .environment(\.assistantSend, AssistantSendAction { send($0) })
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if !AssistantAPI.isReady { notReadyBanner }
                    AssistantComposer(draft: $draft, contextTripID: $contextTripID, trips: trips, dictation: dictation,
                                      isRunning: activePending != nil, ready: AssistantAPI.isReady, focused: $composerFocused,
                                      onSend: { send(draft) },
                                      onStop: { if let p = activePending { runner.cancel(p, context: context) } })
                }
                .padding(.horizontal, Lune.Space.m)
                .padding(.bottom, Lune.Space.s)
            }
            .navigationTitle(thread?.title ?? String(localized: "Assistant"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showThreads = true } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel(Text("Conversations"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newThread() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel(Text("New conversation"))
                        .disabled(thread == nil)
                }
            }
            .sheet(isPresented: $showThreads) {
                AssistantThreadList(currentID: thread?.id, trips: trips) { picked in
                    currentThreadRaw = picked?.id.uuidString ?? ""
                    contextTripID = picked?.tripID ?? contextTripID
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: sentCount)
            .sensoryFeedback(.success, trigger: runner.completions)
        }
        .task {
            if contextTripID == nil { contextTripID = appState.assistantTripID ?? thread?.tripID }
            consumePendingPrompt()
            runner.resumePending(context: context)
            // Mirror the account's AI mode so the composer knows whether to run on this iPhone (ChatGPT plan).
            if AssistantAPI.isReady, let mode = try? await AssistantAPI.aiStatus()["mode"]?.string { AIModeStore.current = mode }
        }
        .onChange(of: appState.assistantPrompt) { _, _ in consumePendingPrompt() }
        .onChange(of: appState.assistantTripID) { _, id in if let id { contextTripID = id } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { runner.resumePending(context: context) }
            if phase == .background { runner.suspendStreams() }
            if phase != .active, dictation.isListening { dictation.stop() }
        }
        .onChange(of: dictation.isListening) { _, listening in
            if listening { dictationBase = draft.isEmpty ? "" : draft.trimmingCharacters(in: .whitespaces) + " " }
        }
        .onChange(of: dictation.transcript) { _, text in
            if dictation.isListening || !text.isEmpty { draft = dictationBase + text }
        }
    }

    private var notReadyBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.horizontal.circle.fill").font(.title2).foregroundStyle(Lune.coral)
            VStack(alignment: .leading, spacing: 2) {
                Text("Connect TripLune to use the assistant").font(.subheadline.weight(.semibold))
                Text(APIClient.shared.baseURL == nil ? "Add your TripLune server and sign in from Profile."
                                                     : "Sign in from Profile — research and live prices run on your account.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Profile") { appState.tab = .profile }.buttonStyle(.luneProminent)
        }
        .padding(12)
        .luneGlass(radius: Lune.Radius.l)
    }

    // MARK: Actions

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, AssistantAPI.isReady, activePending == nil else { return }
        if dictation.isListening { dictation.stop() }
        let t = thread ?? makeThread()
        if t.tripID == nil || t.tripID != contextTripID { t.tripID = contextTripID }
        runner.send(text, in: t, trip: contextTrip, context: context)
        draft = ""
        dictation.reset()
        sentCount += 1
    }

    private func makeThread() -> ChatThread {
        let t = ChatThread(title: AssistantRunner.newThreadTitle, tripID: contextTripID)
        context.insert(t)
        context.saveQuietly()
        currentThreadRaw = t.id.uuidString
        return t
    }

    private func newThread() {
        currentThreadRaw = ""
        draft = ""
        composerFocused = true
    }

    /// `appState.ask(prompt, tripID:)` from anywhere in the app opens a fresh conversation about that trip and sends it.
    private func consumePendingPrompt() {
        guard let prompt = appState.assistantPrompt else { return }
        appState.assistantPrompt = nil
        contextTripID = appState.assistantTripID  // an explicit request sets (or clears) the trip context
        currentThreadRaw = ""
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { composerFocused = true; return }
        if AssistantAPI.isReady {
            send(text)
        } else {
            draft = text
        }
    }
}

// MARK: - Welcome

private struct AssistantWelcome: View {
    let contextTrip: Trip?
    let ready: Bool
    let send: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false

    private let examples: [(LocalizedStringKey, String, String)] = [
        ("Romantic weekend from London under €600", "heart.fill", "Plan a romantic weekend from London for two under €600"),
        ("Two weeks in Japan by train", "tram.fill", "Plan two weeks in Japan travelling by train"),
        ("It's going to rain tomorrow — swap my outdoor plans", "cloud.rain.fill", "It's going to rain tomorrow — swap my outdoor plans for indoor ones"),
        ("Organise the rest of today without much walking", "figure.walk", "Organise the rest of today without much walking"),
        ("Cheapest way to visit four cities", "point.3.connected.trianglepath.dotted", "What's the cheapest way to visit four cities on one trip?"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.xl) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    Circle().fill(Lune.dusk).frame(width: 64, height: 64)
                        .blur(radius: glow ? 14 : 8).opacity(0.7)
                    Circle().fill(Lune.dusk).frame(width: 56, height: 56)
                    Image(systemName: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(.white)
                        .symbolEffect(.breathe, options: .repeating, isActive: !reduceMotion)
                }
                .accessibilityHidden(true)
                .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 2.4).repeatForever()) { glow = true } } }
                Text("Where to next?").font(.luneTitle)
                Text(contextTrip.map { "Ask about “\($0.title)”, or plan something new. Prices and facts come from live providers — never made up." }
                     ?? "Plan a trip, compare real prices or reshape today's plans. Prices and facts come from live providers — never made up.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.top, Lune.Space.xl)

            VStack(alignment: .leading, spacing: 10) {
                Text("Try").font(.caption.weight(.bold)).textCase(.uppercase).foregroundStyle(.secondary)
                ForEach(Array(examples.enumerated()), id: \.offset) { _, ex in
                    Button { send(ex.2) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: ex.1).font(.subheadline.weight(.semibold)).foregroundStyle(Lune.accent)
                                .frame(width: 30, height: 30)
                                .background(Lune.accent.opacity(0.12), in: .rect(cornerRadius: 9, style: .continuous))
                            Text(ex.0).font(.subheadline.weight(.medium)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
                        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
                    }
                    .buttonStyle(.pressable)
                    .disabled(!ready)
                    .accessibilityHint(Text("Sends this request to the assistant"))
                }
            }
        }
    }
}

// MARK: - Thread list

struct AssistantThreadList: View {
    let currentID: UUID?
    let trips: [Trip]
    let onPick: (ChatThread?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \ChatThread.updatedAt, order: .reverse) private var threads: [ChatThread]

    var body: some View {
        NavigationStack {
            Group {
                if threads.isEmpty {
                    EmptyStateView(symbol: "bubble.left.and.bubble.right", title: "No conversations yet",
                                   message: "Your chats with the assistant appear here.")
                } else {
                    List {
                        ForEach(threads) { t in
                            Button {
                                onPick(t)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(t.title).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                                        HStack(spacing: 6) {
                                            if let trip = trips.first(where: { $0.id == t.tripID }) {
                                                Label(trip.title, systemImage: "suitcase.fill").labelStyle(.titleAndIcon)
                                            }
                                            Text(t.updatedAt.formatted(.relative(presentation: .named)))
                                        }
                                        .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if t.messages.contains(where: { $0.roleRaw == "pending" }) {
                                        ProgressView().controlSize(.small)
                                    } else if t.id == currentID {
                                        Image(systemName: "checkmark").foregroundStyle(Lune.accent)
                                    }
                                }
                            }
                        }
                        .onDelete { idx in
                            for i in idx {
                                let t = threads[i]
                                if t.id == currentID { onPick(nil) }
                                AssistantRunner.shared.forget(thread: t)
                                context.delete(t)
                            }
                            context.saveQuietly()
                        }
                    }
                }
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { onPick(nil); dismiss() } label: { Label("New conversation", systemImage: "square.and.pencil") }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
