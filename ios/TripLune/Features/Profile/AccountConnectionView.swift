import AuthenticationServices
import SwiftData
import SwiftUI

/// Server URL (validated with GET /health), Sign in with Apple, developer sign-in (DEBUG builds only), sign out and
/// sync status with conflict resolution.
struct AccountConnectionView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var serverDraft = APIClient.shared.baseURL?.absoluteString ?? ""
    @State private var checking = false
    @State private var health: Health?
    @State private var confirmSignOut = false
    @State private var confirmDisconnect = false
    @State private var devHandle = ""
    @State private var devName = ""

    struct Health: Equatable {
        let ok: Bool
        let message: String
    }

    private var api: APIClient { .shared }
    private var auth: AuthService { .shared }
    private var sync: SyncEngine { .shared }
    private static let bundledURL: String? = {
        let s = Bundle.main.object(forInfoDictionaryKey: "TripLuneAPIBaseURL") as? String
        return s?.isEmpty == false ? s : nil
    }()

    var body: some View {
        Form {
            serverSection
            if api.baseURL != nil { accountSection }
            if api.baseURL != nil && api.isSignedIn { syncSection }
        }
        .navigationTitle("Connection & account")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task {
                    await auth.signOut()
                    appState.show(String(localized: "Signed out. Your trips stay on this iPhone."))
                }
            }
        } message: {
            Text("Trips stay on this iPhone. Sharing, sync and AI research pause until you sign in again.")
        }
        .confirmationDialog("Disconnect from this server?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task {
                    if api.isSignedIn { await auth.signOut() }
                    api.baseURL = nil
                    serverDraft = ""
                    health = nil
                }
            }
        } message: {
            Text("TripLune will work on this iPhone only. Your local trips are kept.")
        }
    }

    // MARK: Server

    private var serverSection: some View {
        Section {
            TextField("https://triplune.example.com", text: $serverDraft)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textContentType(.URL)
                .onSubmit { Task { await checkAndSave() } }
            Button {
                Task { await checkAndSave() }
            } label: {
                HStack {
                    Text("Check & save")
                    Spacer()
                    if checking { ProgressView() }
                }
            }
            .disabled(checking || serverDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            if let health {
                Label(health.message, systemImage: health.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(health.ok ? Lune.lagoon : Lune.warning).font(.subheadline)
            }
            if let bundled = Self.bundledURL, bundled != api.baseURL?.absoluteString {
                Button("Use the default server") { serverDraft = bundled; Task { await checkAndSave() } }
            }
            if api.baseURL != nil {
                Button("Disconnect", role: .destructive) { confirmDisconnect = true }
            }
        } header: {
            Text("TripLune server")
        } footer: {
            Text(api.baseURL == nil
                 ? "Not connected: everything works on this iPhone. Connect to a TripLune server for sync, sharing and AI research."
                 : "Connected to \(api.baseURL!.host() ?? api.baseURL!.absoluteString).")
        }
    }

    private func checkAndSave() async {
        var raw = serverDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.contains("://") { raw = "https://" + raw }
        while raw.hasSuffix("/") { raw.removeLast() }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host() != nil else {
            health = Health(ok: false, message: String(localized: "That doesn't look like a web address."))
            return
        }
        checking = true
        defer { checking = false }
        var request = URLRequest(url: url.appendingPathComponent("health"))
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONDecoder().decode(JSON.self, from: data), let status = json["status"]?.string else {
                health = Health(ok: false, message: String(localized: "A server answered, but it isn't a TripLune server."))
                return
            }
            let previousHost = api.baseURL?.host()
            if previousHost != nil, previousHost != url.host(), api.isSignedIn { await auth.signOut() }
            api.baseURL = url
            serverDraft = url.absoluteString
            let env = json["env"]?.string.map { " · \($0)" } ?? ""
            health = status == "ok"
                ? Health(ok: true, message: String(localized: "Connected\(env)"))
                : Health(ok: true, message: String(localized: "Connected, but the server reports problems (\(status))\(env)"))
        } catch {
            health = Health(ok: false, message: String(localized: "Couldn't reach the server: \(error.localizedDescription)"))
        }
    }

    // MARK: Account

    @ViewBuilder
    private var accountSection: some View {
        Section {
            if api.isSignedIn {
                Label("Signed in", systemImage: "person.crop.circle.fill.badge.checkmark").foregroundStyle(Lune.lagoon)
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            } else {
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    Task {
                        if await auth.handleApple(result: result) { await afterSignIn() }
                    }
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 50)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                #if DEBUG
                VStack(alignment: .leading, spacing: 8) {
                    Text("Developer sign-in").font(.subheadline.weight(.semibold))
                    TextField("Handle", text: $devHandle).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Display name", text: $devName)
                    Button("Sign in as developer") {
                        Task {
                            let name = devName.isEmpty ? devHandle : devName
                            if await auth.devSignIn(handle: devHandle.trimmingCharacters(in: .whitespaces), name: name) { await afterSignIn() }
                        }
                    }
                    .disabled(devHandle.trimmingCharacters(in: .whitespaces).isEmpty || auth.isWorking)
                    Text("Debug builds only; accepted by development servers.").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                #endif
            }
            if auth.isWorking { ProgressView() }
            if let error = auth.lastError, !api.isSignedIn {
                Text(error).font(.footnote).foregroundStyle(Lune.warning)
            }
        } header: {
            Text("Account")
        } footer: {
            Text("Signing in enables sync across devices, travelling together, AI research and importing bookings. TripLune never sees your Apple ID password.")
        }
    }

    private func afterSignIn() async {
        let profile = Store.profile(in: context)
        appState.show(String(localized: "Signed in"))
        await auth.pushProfile(profile)
        await sync.sync(context)
    }

    // MARK: Sync

    private var syncSection: some View {
        Section {
            HStack {
                Label {
                    if sync.isSyncing { Text("Syncing…") }
                    else if let last = sync.lastSync { Text("Last synced \(last.formatted(.relative(presentation: .named)))") }
                    else { Text("Not synced yet") }
                } icon: {
                    Image(systemName: sync.lastError == nil ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill")
                        .foregroundStyle(sync.lastError == nil ? Lune.lagoon : Lune.warning)
                }
                Spacer()
                if sync.isSyncing { ProgressView() }
            }
            if let error = sync.lastError { Text(error).font(.footnote).foregroundStyle(Lune.warning) }
            if !Connectivity.shared.isOnline {
                Label("You're offline. Changes sync when you're back online.", systemImage: "wifi.slash").font(.footnote)
            }
            Button("Sync now") { Task { await sync.sync(context) } }
                .disabled(sync.isSyncing || !Connectivity.shared.isOnline)
            NavigationLink {
                SyncConflictsView()
            } label: {
                LabeledContent("Changes to review") {
                    Text("\(sync.conflicts.count)").foregroundStyle(sync.conflicts.isEmpty ? Color.secondary : Lune.warning)
                }
            }
        } header: {
            Text("Sync")
        } footer: {
            Text("Edits sync field by field. If someone changed the same thing at the same time, you'll be asked which version to keep.")
        }
    }
}

// MARK: - Conflicts

struct SyncConflictsView: View {
    @Environment(\.modelContext) private var context
    @State private var resolved = 0

    private var sync: SyncEngine { .shared }

    var body: some View {
        List {
            if sync.conflicts.isEmpty {
                ContentUnavailableView("Nothing to review", systemImage: "checkmark.seal",
                                       description: Text("When two people change the same thing at once, it shows up here."))
            }
            ForEach(sync.conflicts) { c in
                VStack(alignment: .leading, spacing: 10) {
                    Text(c.entityTitle.isEmpty ? String(localized: "Item") : c.entityTitle).font(.headline)
                    Text("\(SyncConflictResolver.fieldName(c.field)) was changed by someone else.").font(.subheadline).foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: 10) {
                        valueBox(title: "On the server", value: c.serverValue, tint: Lune.lagoon)
                        valueBox(title: "Yours", value: c.yourValue, tint: Lune.accent)
                    }
                    if SyncConflictResolver.supports(c.field) {
                        HStack {
                            Button("Keep server version") { resolve(c, useMine: false) }.buttonStyle(.bordered)
                            Spacer()
                            Button("Use mine") { resolve(c, useMine: true) }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        Text("The server version was kept. Open the item to change it by hand if needed.").font(.caption).foregroundStyle(.secondary)
                        Button("OK") { sync.conflicts.removeAll { $0.id == c.id } }.buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Changes to review")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: resolved)
    }

    private func valueBox(title: LocalizedStringKey, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(tint)
            Text(value).font(.subheadline).lineLimit(6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.1), in: .rect(cornerRadius: 10))
    }

    private func resolve(_ c: SyncEngine.Conflict, useMine: Bool) {
        SyncConflictResolver.apply(c, value: useMine ? c.yourValue : c.serverValue, dirty: useMine, context: context)
        sync.conflicts.removeAll { $0.id == c.id }
        context.saveQuietly()
        if useMine { SyncEngine.shared.schedule(context) }
        resolved += 1
    }
}

/// Applies a chosen value for a conflicting field to the local entity (server field names, see `Mapping`).
enum SyncConflictResolver {
    static let supported: Set<String> = ["title", "name", "notes", "description", "status", "amount", "currency", "category",
                                         "priority", "kind", "flexibility", "budget_total", "price_amount", "pace"]

    static func supports(_ field: String) -> Bool { supported.contains(field) }

    static func fieldName(_ field: String) -> String {
        switch field {
        case "title": String(localized: "The title")
        case "name": String(localized: "The name")
        case "notes": String(localized: "The notes")
        case "description": String(localized: "The description")
        case "status": String(localized: "The status")
        case "amount": String(localized: "The amount")
        case "currency": String(localized: "The currency")
        case "start_at", "end_at": String(localized: "The time")
        case "location": String(localized: "The place")
        case "budget_total": String(localized: "The budget")
        default: String(localized: "“\(field.replacingOccurrences(of: "_", with: " "))”")
        }
    }

    private static func number(_ s: String) -> Double? {
        if let d = Double(s) { return d }
        return NumberFormatter().number(from: s)?.doubleValue
    }

    static func apply(_ c: SyncEngine.Conflict, value raw: String, dirty: Bool, context: ModelContext) {
        let value: String? = raw == "—" ? nil : raw
        let id = c.entityID
        func mark(_ e: any SyncableEntity, _ local: String) { if dirty { e.touch(local) } }
        if let t = try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })).first {
            switch c.field {
            case "title": if let value { t.title = value; mark(t, "title") }
            case "notes": t.notes = value ?? ""; mark(t, "notes")
            case "status": if let value { t.statusRaw = value; mark(t, "status") }
            case "currency": if let value { t.currency = value; mark(t, "currency") }
            case "budget_total": t.budgetTotal = value.flatMap(number); mark(t, "budgetTotal")
            case "pace": if let value { t.paceRaw = value; mark(t, "pace") }
            default: break
            }
        } else if let e = try? context.fetch(FetchDescriptor<TripEvent>(predicate: #Predicate { $0.id == id })).first {
            switch c.field {
            case "title": if let value { e.title = value; mark(e, "title") }
            case "notes": e.notes = value ?? ""; mark(e, "notes")
            case "description": e.details = value ?? ""; mark(e, "details")
            case "status": if let value { e.statusRaw = value; mark(e, "status") }
            case "kind": if let value { e.kindRaw = value; mark(e, "kind") }
            case "flexibility": if let value { e.flexibilityRaw = value; mark(e, "flexibility") }
            case "priority": if let v = value.flatMap(number) { e.priority = Int(v); mark(e, "priority") }
            case "price_amount": e.priceAmount = value.flatMap(number); mark(e, "price")
            default: break
            }
        } else if let s = try? context.fetch(FetchDescriptor<Stop>(predicate: #Predicate { $0.id == id })).first {
            if c.field == "name", let value { s.name = value; mark(s, "name") }
        } else if let x = try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.id == id })).first {
            switch c.field {
            case "title": if let value { x.title = value; mark(x, "title") }
            case "amount": if let v = value.flatMap(number) { x.amount = v; mark(x, "amount") }
            case "currency": if let value { x.currency = value; mark(x, "currency") }
            case "category": if let value { x.categoryRaw = value; mark(x, "category") }
            default: break
            }
        } else if let b = try? context.fetch(FetchDescriptor<Booking>(predicate: #Predicate { $0.id == id })).first {
            switch c.field {
            case "title": if let value { b.title = value; mark(b, "title") }
            case "status": if let value { b.statusRaw = value; mark(b, "status") }
            default: break
            }
        } else if let t = try? context.fetch(FetchDescriptor<Traveler>(predicate: #Predicate { $0.id == id })).first {
            if c.field == "name", let value { t.name = value; mark(t, "name") }
        }
    }
}
