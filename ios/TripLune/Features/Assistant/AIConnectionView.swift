import SwiftUI

/// Choose how TripLune's assistant thinks: no AI (built-in planner), TripLune AI (server key), your own OpenAI key, or
/// your ChatGPT plan via Sign in with ChatGPT (experimental, on this iPhone). Embedded by Profile; works inside a
/// NavigationStack (it sets its own title).
struct AIConnectionView: View {
    @Environment(AppState.self) private var appState
    @State private var status: JSON?
    @State private var loading = false
    @State private var working: String?
    @State private var message: String?
    @State private var errorText: String?
    @State private var keyDraft = ""
    @State private var showPlanIntro = false
    @State private var confirmDisconnect = false
    @AppStorage("siwc.introShown") private var planIntroShown = false
    private var auth: ChatGPTAuth { .shared }

    private var mode: String { status?["mode"]?.string ?? AIModeStore.current }
    private var managedAvailable: Bool { status?["managed_available"]?.bool == true }
    private var byokConfigured: Bool { status?["byok_configured"]?.bool == true }

    var body: some View {
        Form {
            if !AssistantAPI.isReady {
                notReadySection
            } else {
                currentSection
                modesSection
                if mode == "byok" || byokConfigured || working == "byok-edit" { keySection }
                chatGPTSection
            }
            dataSection
        }
        .navigationTitle("AI assistant")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .alert("You're using your ChatGPT plan", isPresented: $showPlanIntro) {
            Button("Manage usage") { UIApplication.shared.open(ChatGPTAuth.manageUsageURL) }
            Button("OK", role: .cancel) {}
        } message: {
            Text("TripLune's assistant now runs on this iPhone with your ChatGPT plan. Requests count towards your plan's usage limits. Prices and facts still come from TripLune's providers.")
        }
        .confirmationDialog("Disconnect ChatGPT?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await disconnectChatGPT() } }
        } message: {
            Text("TripLune revokes its access to your ChatGPT plan and removes the sign-in from this iPhone.")
        }
    }

    // MARK: Sections

    private var notReadySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Sign in to TripLune first", systemImage: "person.crop.circle.badge.exclamationmark").font(.headline)
                Text("Every AI mode uses your TripLune account: research tools, live prices and trip sync run on the TripLune server. Connect a server and sign in to choose how the assistant thinks.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if appState.tab != .profile {
                    Button("Open Profile") { appState.tab = .profile }.buttonStyle(.luneProminent)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var currentSection: some View {
        Section {
            HStack {
                AIModeBadge(mode: mode == "none" ? "rules" : mode)
                Spacer()
                if loading { ProgressView() }
            }
            if mode == "managed", let spend = status?["monthly_spend_usd"]?.number {
                let budget = status?["monthly_budget_usd"]?.number
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("This month")
                        Spacer()
                        Text(budget.map { "\(spend.formatted(.currency(code: "USD"))) of \($0.formatted(.currency(code: "USD")))" }
                             ?? spend.formatted(.currency(code: "USD")))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let budget, budget > 0 {
                        ProgressView(value: min(spend, budget), total: budget).tint(spend >= budget ? Lune.warning : Lune.accent)
                    }
                    Text("When the monthly allowance is used up, the assistant switches to manual mode until next month.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(Lune.lagoon).font(.footnote) }
            if let errorText { Label(errorText, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Lune.warning).font(.footnote) }
        } header: {
            Text("Current mode")
        }
    }

    private var modesSection: some View {
        Section {
            modeRow("none", title: "Manual — no AI", symbol: "list.bullet.rectangle",
                    detail: "Built-in planner using the same live providers. Your messages aren't sent to any AI model.")
            modeRow("managed", title: "TripLune AI", symbol: "sparkles",
                    detail: managedAvailable ? "Runs on the TripLune server with its OpenAI account, within a monthly allowance."
                                             : "Not enabled on this server (it has no OpenAI key).",
                    enabled: managedAvailable)
            modeRow("byok", title: "Your OpenAI key", symbol: "key.fill",
                    detail: byokConfigured ? "Billed to your own OpenAI account. Key ending in \(status?["byok_hint"]?.string ?? "••••")."
                                           : "Billed to your own OpenAI account. Add a key below.")
            modeRow("siwc", title: "ChatGPT plan · Preview", symbol: "bubble.left.and.text.bubble.right.fill",
                    detail: auth.isConnected ? "Runs on this iPhone with your ChatGPT plan." : "Sign in with ChatGPT below (experimental).",
                    enabled: auth.isConnected)
        } header: {
            Text("How the assistant thinks")
        } footer: {
            Text("In every mode, prices, availability, weather and entry rules come from TripLune's providers — never from the AI. Bookings always need your confirmation of the re-checked price.")
        }
    }

    private func modeRow(_ value: String, title: LocalizedStringKey, symbol: String, detail: LocalizedStringKey, enabled: Bool = true) -> some View {
        Button {
            if value == "byok" && !byokConfigured { working = "byok-edit"; return }
            Task { await select(value) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.headline).foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(AIModeInfo.tint(for: value == "none" ? "rules" : value).gradient, in: .rect(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(enabled ? .primary : .secondary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if working == value {
                    ProgressView()
                } else if mode == value {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Lune.accent).font(.title3)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || working != nil && working != "byok-edit")
        .accessibilityAddTraits(mode == value ? [.isSelected, .isButton] : .isButton)
    }

    private var keySection: some View {
        Section {
            if byokConfigured {
                LabeledContent("Saved key", value: "••••\(status?["byok_hint"]?.string ?? "")")
            }
            SecureField(byokConfigured ? "Replace with a new key" : "sk-…", text: $keyDraft)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            Button {
                Task { await saveKey() }
            } label: {
                if working == "byok" { ProgressView() } else { Text(byokConfigured ? "Replace key" : "Save key and use it") }
            }
            .disabled(!keyLooksValid || working != nil && working != "byok-edit")
            if byokConfigured {
                Button("Remove key", role: .destructive) { Task { await deleteKey() } }
                    .disabled(working != nil && working != "byok-edit")
            }
        } header: {
            Text("Your OpenAI API key")
        } footer: {
            Text("Stored encrypted on your TripLune server and in this iPhone's Keychain. It's only used for your requests and you can remove it any time. Create keys at platform.openai.com.")
        }
    }

    private var keyLooksValid: Bool {
        let k = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.hasPrefix("sk-") && k.count >= 20 && k.count <= 300
    }

    private var chatGPTSection: some View {
        Section {
            if auth.hasTokens {
                VStack(alignment: .leading, spacing: 4) {
                    Label(auth.accountName ?? auth.accountEmail ?? String(localized: "Connected"), systemImage: "person.crop.circle.badge.checkmark")
                        .font(.body.weight(.semibold))
                    if let email = auth.accountEmail, auth.accountName != nil { Text(email).font(.caption).foregroundStyle(.secondary) }
                    if !auth.planUsageAllowed {
                        Text("Signed in, but plan usage wasn't granted. Sign in again and allow TripLune to use your plan, or pick another mode.")
                            .font(.caption).foregroundStyle(Lune.warning)
                    }
                }
                if !auth.availableModels.isEmpty {
                    Picker("Model", selection: Binding(get: { auth.preferredModel ?? "" }, set: { auth.preferredModel = $0.isEmpty ? nil : $0 })) {
                        Text("Automatic").tag("")
                        ForEach(auth.availableModels, id: \.slug) { Text($0.name).tag($0.slug) }
                    }
                }
                Link(destination: ChatGPTAuth.manageUsageURL) { Label("Manage usage", systemImage: "gauge.with.dots.needle.50percent") }
                Button("Disconnect ChatGPT", role: .destructive) { confirmDisconnect = true }
                    .disabled(auth.isWorking)
            } else {
                Button {
                    Task { await connectChatGPT() }
                } label: {
                    HStack {
                        if auth.isWorking { ProgressView() }
                        Label("Sign in with ChatGPT", systemImage: "bubble.left.and.text.bubble.right")
                    }
                }
                .disabled(auth.isWorking)
            }
            if let err = auth.lastError { Text(err).font(.caption).foregroundStyle(Lune.warning) }
        } header: {
            HStack {
                Text("ChatGPT plan")
                Text("Preview").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Lune.coral.opacity(0.18), in: .capsule).foregroundStyle(Lune.coral)
            }
        } footer: {
            Text("Experimental. You sign in on OpenAI's own page — TripLune never asks for or sees your ChatGPT password. Tokens stay in this iPhone's Keychain and requests go from this iPhone straight to OpenAI; TripLune's server only runs the travel tools. Eligibility and limits depend on your ChatGPT plan.")
        }
    }

    private var dataSection: some View {
        Section("Your data") {
            Label("With AI on, your message, recent messages in the conversation, the trip you're asking about and your travel preferences are sent to OpenAI to plan an answer. OpenAI doesn't use API data for training by default.", systemImage: "hand.raised.fill")
                .font(.footnote)
            Label("Manual mode sends nothing to AI providers.", systemImage: "lock.fill").font(.footnote)
            Label("Voice dictation is transcribed on this iPhone when your language supports it.", systemImage: "mic.fill").font(.footnote)
        }
        .foregroundStyle(.secondary)
    }

    // MARK: Actions

    private func load() async {
        guard AssistantAPI.isReady else { return }
        loading = true
        defer { loading = false }
        do {
            let s = try await AssistantAPI.aiStatus()
            status = s
            if let m = s["mode"]?.string { AIModeStore.current = m }
            errorText = nil
        } catch {
            errorText = AssistantRunner.describe(error)
        }
        if auth.hasTokens && auth.availableModels.isEmpty { await auth.loadModels() }
    }

    private func select(_ value: String) async {
        guard value != mode else { return }
        working = value
        message = nil
        errorText = nil
        defer { working = nil }
        do {
            status = try await AssistantAPI.setMode(value)
            AIModeStore.current = value
            message = String(localized: "Assistant mode updated.")
            if value == "siwc" && !planIntroShown { planIntroShown = true; showPlanIntro = true }
        } catch APIError.conflict {
            errorText = value == "managed"
                ? String(localized: "TripLune AI isn't enabled on this server — it has no OpenAI key configured. Use your own key or ChatGPT plan instead.")
                : String(localized: "That mode isn't available right now.")
        } catch {
            errorText = AssistantRunner.describe(error)
        }
    }

    private func saveKey() async {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        working = "byok"
        message = nil
        errorText = nil
        defer { working = nil }
        do {
            try await AssistantAPI.storeOpenAIKey(key)
            Keychain.set(key, for: .openAIKey)
            keyDraft = ""
            AIModeStore.current = "byok"
            status = try? await AssistantAPI.aiStatus()
            message = String(localized: "Your OpenAI key is saved and in use.")
        } catch {
            errorText = AssistantRunner.describe(error)
        }
    }

    private func deleteKey() async {
        working = "byok"
        message = nil
        errorText = nil
        defer { working = nil }
        do {
            try await AssistantAPI.deleteOpenAIKey()
            Keychain.set(nil, for: .openAIKey)
            status = try? await AssistantAPI.aiStatus()
            AIModeStore.current = status?["mode"]?.string ?? "none"
            message = String(localized: "Your OpenAI key was removed from TripLune and this iPhone.")
        } catch {
            errorText = AssistantRunner.describe(error)
        }
    }

    private func connectChatGPT() async {
        await auth.connect()
        if auth.isConnected { await select("siwc") }
    }

    private func disconnectChatGPT() async {
        await auth.disconnect()
        if mode == "siwc" { await select("none") }
        else { AIModeStore.current = mode }
    }
}
