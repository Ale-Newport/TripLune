import SwiftData
import SwiftUI

/// Group travel: members & roles, invite links, polls, a comment thread and the activity log (server required).
struct TripCollaborationView: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var model = CollabModel()
    @State private var tab: Tab = .people
    @State private var reloadToken = 0

    enum Tab: String, CaseIterable, Identifiable {
        case people, polls, chat, activity
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self { case .people: "People"; case .polls: "Polls"; case .chat: "Chat"; case .activity: "Activity" }
        }
    }

    var body: some View {
        NavigationStack {
            scroll
                .navigationTitle("Travel together")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                if !ServerGate.isReady {
                    ServerRequiredCard(title: "Plan together",
                                       message: "Invites, roles, polls, comments and the activity log run on your TripLune server, so everyone sees the same trip.")
                } else if trip.remoteVersion == 0 {
                    EnableSharingCard(trip: trip) { reloadToken += 1 }
                } else {
                    content
                }
            }
            .padding(.horizontal, Lune.Space.l)
            .padding(.vertical, Lune.Space.m)
        }
        .luneScreenBackground()
        .refreshable { await model.loadAll(trip.id) }
        .task(id: "\(ServerGate.isReady)-\(trip.remoteVersion > 0)-\(reloadToken)") {
            guard ServerGate.isReady, trip.remoteVersion > 0 else { return }
            await model.loadAll(trip.id)
            if let role = model.myRole, role != trip.myRole { trip.myRole = role }
            let shared = model.members.count > 1
            if shared != trip.isShared { trip.isShared = shared }
        }
    }

    @ViewBuilder
    private var content: some View {
        CollabHeader(trip: trip, model: model)
        Picker("Section", selection: $tab.animation(.snappy)) {
            ForEach(Tab.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Lune.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(Lune.warning.opacity(0.1), in: .rect(cornerRadius: Lune.Radius.s))
        }
        switch tab {
        case .people: CollabPeopleSection(trip: trip, model: model)
        case .polls: CollabPollsSection(trip: trip, model: model)
        case .chat: CollabChatSection(trip: trip, model: model)
        case .activity: CollabActivitySection(trip: trip, model: model)
        }
    }
}

@Observable
final class CollabModel {
    var members: [CollabMember] = []
    var myRole: String?
    var polls: [CollabPoll] = []
    var comments: [CollabComment] = []
    var audit: [CollabAuditEntry] = []
    var loading = false
    var error: String?

    var isOwner: Bool { myRole == "owner" }
    var canEdit: Bool { myRole == "owner" || myRole == "editor" }
    var myUserID: String? { APIClient.shared.userID?.lowercased() }

    func loadAll(_ tripID: UUID) async {
        loading = true
        defer { loading = false }
        do {
            async let b = CollabAPI.bundle(tripID)
            async let p = CollabAPI.polls(tripID)
            async let c = CollabAPI.comments(tripID)
            async let a = CollabAPI.audit(tripID)
            let bundle = try await b
            members = bundle.members.sorted { rank($0.role) == rank($1.role) ? $0.name < $1.name : rank($0.role) < rank($1.role) }
            myRole = bundle.role
            polls = try await p
            comments = try await c
            audit = (try? await a) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func reloadMembers(_ tripID: UUID) async {
        do {
            let bundle = try await CollabAPI.bundle(tripID)
            members = bundle.members.sorted { rank($0.role) == rank($1.role) ? $0.name < $1.name : rank($0.role) < rank($1.role) }
            myRole = bundle.role
        } catch { self.error = error.localizedDescription }
    }

    func reloadComments(_ tripID: UUID) async {
        if let c = try? await CollabAPI.comments(tripID) { comments = c }
    }

    func reloadAudit(_ tripID: UUID) async {
        do { audit = try await CollabAPI.audit(tripID) } catch { self.error = error.localizedDescription }
    }

    func replace(_ poll: CollabPoll) {
        if let i = polls.firstIndex(where: { $0.id == poll.id }) { polls[i] = poll } else { polls.insert(poll, at: 0) }
    }

    private func rank(_ role: String) -> Int { role == "owner" ? 0 : role == "editor" ? 1 : 2 }
}

// MARK: - Header

struct CollabHeader: View {
    let trip: Trip
    let model: CollabModel

    var body: some View {
        HStack(spacing: Lune.Space.m) {
            HStack(spacing: -10) {
                ForEach(model.members.prefix(5)) { m in
                    Text(m.emoji ?? "🙂").font(.title3)
                        .frame(width: 40, height: 40)
                        .background(Lune.surface, in: .circle)
                        .overlay(Circle().stroke(Lune.background, lineWidth: 2))
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.members.count == 1 ? "Just you so far" : "\(model.members.count) people").font(.headline)
                if let role = model.myRole {
                    Text("You're the \(CollabRole.name(role).lowercased())").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.loading { ProgressView() }
        }
        .luneCard(padding: Lune.Space.m)
        .accessibilityElement(children: .combine)
    }
}

enum CollabRole {
    static func name(_ role: String) -> String {
        switch role {
        case "owner": String(localized: "Owner"); case "editor": String(localized: "Editor"); default: String(localized: "Viewer")
        }
    }
    static func explanation(_ role: String) -> String {
        switch role {
        case "owner": String(localized: "Can do everything, including managing people")
        case "editor": String(localized: "Can edit the plan, invite people and run polls")
        default: String(localized: "Can see the plan, vote and comment")
        }
    }
    static func color(_ role: String) -> Color { role == "owner" ? Lune.coral : role == "editor" ? Lune.accent : .secondary }
}

// MARK: - People

struct CollabPeopleSection: View {
    let trip: Trip
    let model: CollabModel
    @State private var inviteRole = "editor"
    @State private var invite: CollabInvite?
    @State private var inviting = false
    @State private var removing: CollabMember?
    @State private var transferring: CollabMember?
    @State private var busy: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.l) {
            VStack(spacing: 0) {
                ForEach(model.members) { m in
                    memberRow(m)
                    if m.id != model.members.last?.id { Divider().padding(.leading, 56) }
                }
            }
            .luneCard(padding: Lune.Space.m)

            if model.canEdit { inviteCard }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(["owner", "editor", "viewer"], id: \.self) { r in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(CollabRole.name(r)).font(.caption.weight(.bold)).foregroundStyle(CollabRole.color(r)).frame(width: 56, alignment: .leading)
                        Text(CollabRole.explanation(r)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .confirmationDialog("Remove from trip?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { m in
            Button("Remove \(m.name)", role: .destructive) { Task { await remove(m) } }
        } message: { m in
            Text("\(m.name) will lose access to this trip. You can invite them again later.")
        }
        .confirmationDialog("Make owner?", isPresented: Binding(get: { transferring != nil }, set: { if !$0 { transferring = nil } }),
                            titleVisibility: .visible, presenting: transferring) { m in
            Button("Make \(m.name) the owner") { Task { await setRole(m, "owner") } }
        } message: { m in
            Text("\(m.name) becomes the owner and you become an editor.")
        }
    }

    private func memberRow(_ m: CollabMember) -> some View {
        let isMe = m.userID.lowercased() == model.myUserID
        return HStack(spacing: Lune.Space.m) {
            Text(m.emoji ?? "🙂").font(.title2).frame(width: 44, height: 44).background(Color.primary.opacity(0.06), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(isMe ? String(localized: "\(m.name) (you)") : m.name).font(.subheadline.weight(.semibold))
                Text(CollabRole.name(m.role)).font(.caption.weight(.semibold)).foregroundStyle(CollabRole.color(m.role))
            }
            Spacer()
            if busy == m.userID {
                ProgressView()
            } else if model.isOwner && !isMe {
                Menu {
                    Picker("Role", selection: Binding(get: { m.role }, set: { r in
                        if r == "owner" { transferring = m } else { Task { await setRole(m, r) } }
                    })) {
                        Text("Editor").tag("editor")
                        Text("Viewer").tag("viewer")
                        Text("Owner").tag("owner")
                    }
                    Divider()
                    Button(role: .destructive) { removing = m } label: { Label("Remove from trip", systemImage: "person.badge.minus") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Manage \(m.name)"))
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private var inviteCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            Label("Invite people", systemImage: "person.badge.plus").font(.luneHeadline)
            Picker("Invite as", selection: $inviteRole) {
                Text("Editor").tag("editor")
                Text("Viewer").tag("viewer")
            }
            .pickerStyle(.segmented)
            if let invite, let url = URL(string: invite.url) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(invite.url).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    if let exp = invite.expiresAt {
                        Text("Works for up to 10 people until \(exp.formatted(date: .abbreviated, time: .omitted)).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        ShareLink(item: url, subject: Text(trip.title),
                                  message: Text("Join my trip “\(trip.title)” on TripLune")) {
                            Label("Send invite", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                        Button { UIPasteboard.general.string = invite.url } label: { Label("Copy", systemImage: "doc.on.doc") }
                            .buttonStyle(.bordered)
                    }
                }
            } else {
                Button {
                    Task { await createInvite() }
                } label: {
                    if inviting { ProgressView().tint(.white) } else { Text("Create invite link") }
                }
                .buttonStyle(.lunePrimary)
                .disabled(inviting)
            }
            Text("Anyone with the link can join as \(CollabRole.name(inviteRole).lowercased()) after signing in. Links expire after 14 days.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: inviteRole) { invite = nil }
        .luneCard()
    }

    private func createInvite() async {
        inviting = true
        defer { inviting = false }
        do { invite = try await CollabAPI.invite(trip.id, role: inviteRole) } catch { model.error = error.localizedDescription }
    }

    private func setRole(_ m: CollabMember, _ role: String) async {
        busy = m.userID
        defer { busy = nil }
        do {
            try await CollabAPI.setRole(trip.id, userID: m.userID, role: role)
            await model.reloadMembers(trip.id)
            if let r = model.myRole { trip.myRole = r }
        } catch { model.error = error.localizedDescription }
    }

    private func remove(_ m: CollabMember) async {
        busy = m.userID
        defer { busy = nil }
        do {
            try await CollabAPI.remove(trip.id, userID: m.userID)
            await model.reloadMembers(trip.id)
        } catch { model.error = error.localizedDescription }
    }
}

// MARK: - Chat

struct CollabChatSection: View {
    let trip: Trip
    let model: CollabModel
    @State private var draft = ""
    @State private var sending = false
    @State private var sentCount = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            if model.comments.isEmpty {
                Text("No messages yet. Ask a question or share an idea with everyone on the trip.")
                    .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, Lune.Space.l)
            }
            ForEach(model.comments) { c in
                bubble(c)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Lune.surface, in: .rect(cornerRadius: 20, style: .continuous))
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: sending ? "ellipsis" : "arrow.up").font(.headline.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).background(Lune.accent.gradient, in: .circle)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                .accessibilityLabel(Text("Send message"))
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: sentCount)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                await model.reloadComments(trip.id)
            }
        }
    }

    private func bubble(_ c: CollabComment) -> some View {
        let mine = c.authorID.lowercased() == model.myUserID
        return HStack(alignment: .bottom, spacing: 8) {
            if mine { Spacer(minLength: 40) } else {
                Text(c.authorEmoji ?? "🙂").font(.title3).accessibilityHidden(true)
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine { Text(c.authorName).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                Text(c.body)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .foregroundStyle(mine ? .white : .primary)
                    .background(mine ? AnyShapeStyle(Lune.accent.gradient) : AnyShapeStyle(Lune.surface),
                                in: .rect(cornerRadius: 18, style: .continuous))
                if let at = c.createdAt {
                    Text(at, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .contextMenu {
                Button { UIPasteboard.general.string = c.body } label: { Label("Copy", systemImage: "doc.on.doc") }
                if mine || model.isOwner {
                    Button(role: .destructive) { Task { await delete(c) } } label: { Label("Delete", systemImage: "trash") }
                }
            }
            if !mine { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true
        defer { sending = false }
        do {
            let c = try await CollabAPI.addComment(trip.id, body: String(text.prefix(2000)))
            model.comments.append(c)
            draft = ""
            sentCount += 1
        } catch { model.error = error.localizedDescription }
    }

    private func delete(_ c: CollabComment) async {
        do {
            try await CollabAPI.deleteComment(trip.id, id: c.id)
            model.comments.removeAll { $0.id == c.id }
        } catch { model.error = error.localizedDescription }
    }
}

// MARK: - Activity

struct CollabActivitySection: View {
    let trip: Trip
    let model: CollabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.audit.isEmpty {
                Text("Changes made by anyone on the trip — and by the assistant — show up here.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, Lune.Space.l)
            }
            ForEach(model.audit) { entry in
                HStack(alignment: .top, spacing: Lune.Space.m) {
                    Image(systemName: symbol(entry)).font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(color(entry).gradient, in: .circle)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sentence(entry)).font(.subheadline)
                        HStack(spacing: 6) {
                            if let at = entry.at { Text(at, format: .relative(presentation: .named)) }
                            let fields = changedFields(entry)
                            if !fields.isEmpty { Text(verbatim: "·"); Text(fields).lineLimit(1) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                Divider().padding(.leading, 40)
            }
        }
        .luneCard(padding: Lune.Space.m)
        .task { await model.reloadAudit(trip.id) }
    }

    private func actor(_ e: CollabAuditEntry) -> String {
        switch e.actorKind {
        case "assistant": String(localized: "The assistant")
        case "import": String(localized: "An import")
        case "system": String(localized: "TripLune")
        default: e.actorName ?? String(localized: "Someone")
        }
    }

    private func target(_ e: CollabAuditEntry) -> String {
        if let raw = e.entityID, let id = UUID(uuidString: raw) {
            if let ev = trip.events.first(where: { $0.id == id }) { return "“\(ev.title)”" }
            if let s = trip.stops.first(where: { $0.id == id }) { return "“\(s.name)”" }
            if let x = trip.expenses.first(where: { $0.id == id }) { return String(localized: "the expense “\(x.title)”") }
            if let b = trip.bookings.first(where: { $0.id == id }) { return "“\(b.title)”" }
            if let t = trip.travelers.first(where: { $0.id == id }) { return t.name }
        }
        if let title = e.changes["title"]?.string ?? e.changes["question"]?.string { return "“\(title)”" }
        switch e.entity {
        case "trip": return String(localized: "the trip")
        case "event": return String(localized: "a plan")
        case "stop": return String(localized: "a stop")
        case "expense": return String(localized: "an expense")
        case "booking": return String(localized: "a booking")
        case "traveler": return String(localized: "a traveller")
        case "poll": return String(localized: "a poll")
        default: return e.entity
        }
    }

    private func sentence(_ e: CollabAuditEntry) -> String {
        let who = actor(e)
        switch (e.entity, e.action) {
        case ("member", "join"): return String(localized: "\(who) joined the trip")
        case ("member", "leave"):
            if let a = e.actorID, a.lowercased() == e.entityID?.lowercased() { return String(localized: "\(who) left the trip") }
            return String(localized: "\(who) removed someone from the trip")
        case ("member", "role"): return String(localized: "\(who) changed someone's role to \(CollabRole.name(e.changes["role"]?.string ?? "").lowercased())")
        case (_, "create"): return String(localized: "\(who) added \(target(e))")
        case (_, "delete"): return String(localized: "\(who) removed \(target(e))")
        case (_, "restore"): return String(localized: "\(who) restored a saved version")
        default: return String(localized: "\(who) changed \(target(e))")
        }
    }

    private func changedFields(_ e: CollabAuditEntry) -> String {
        guard e.action == "update" else { return "" }
        return e.changes.keys.sorted().prefix(4).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
    }

    private func symbol(_ e: CollabAuditEntry) -> String {
        switch e.action {
        case "create": "plus"; case "delete": "minus"; case "join": "person.fill.badge.plus"; case "leave": "person.fill.badge.minus"
        case "role": "person.badge.key.fill"; case "restore": "clock.arrow.circlepath"; default: "pencil"
        }
    }

    private func color(_ e: CollabAuditEntry) -> Color {
        if e.actorKind == "assistant" { return Lune.accent }
        switch e.action {
        case "create", "join": return Lune.lagoon
        case "delete", "leave": return Lune.coral
        default: return .gray
        }
    }
}
