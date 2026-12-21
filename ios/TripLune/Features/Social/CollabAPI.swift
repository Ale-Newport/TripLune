import Foundation
import SwiftData
import SwiftUI

// MARK: - Models (decoded from the backend's collab/trips routes)

nonisolated struct CollabMember: Identifiable, Hashable, Sendable {
    var userID: String
    var role: String
    var name: String
    var emoji: String?
    var id: String { userID }

    init(json: JSON) {
        userID = json["user_id"]?.string ?? ""
        role = json["role"]?.string ?? "viewer"
        name = json["display_name"]?.string ?? "?"
        emoji = json["avatar_emoji"]?.string
    }
}

nonisolated struct CollabPoll: Identifiable, Hashable, Sendable {
    nonisolated struct Option: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var detail: String?
        var eventID: String?
    }

    var id: String
    var question: String
    var kind: String
    var options: [Option]
    var multiple: Bool
    var closed: Bool
    var closesAt: Date?
    var counts: [String: Int]
    var voters: [String: [String]]
    var myVote: [String]
    var totalVotes: Int
    var leader: String?
    var createdAt: Date?

    init(json: JSON) {
        id = json["id"]?.string ?? UUID().uuidString
        question = json["question"]?.string ?? ""
        kind = json["kind"]?.string ?? "generic"
        options = json["options"]?.array.map {
            Option(id: $0["id"]?.string ?? "", label: $0["label"]?.string ?? "", detail: $0["detail"]?.string, eventID: $0["event_id"]?.string)
        } ?? []
        multiple = json["multiple"]?.bool ?? false
        closed = json["closed"]?.bool ?? false
        closesAt = json["closes_at"]?.date
        counts = json["counts"]?.object.compactMapValues(\.int) ?? [:]
        voters = json["voters"]?.object.mapValues { $0.array.compactMap(\.string) } ?? [:]
        myVote = json["my_vote"]?.array.compactMap(\.string) ?? []
        totalVotes = json["total_votes"]?.int ?? 0
        leader = json["leader"]?.string
        createdAt = json["created_at"]?.date
    }

    var kindSymbol: String {
        switch kind {
        case "destination": "globe.europe.africa.fill"; case "stay": "bed.double.fill"; case "activity": "star.fill"
        case "date": "calendar"; default: "chart.bar.fill"
        }
    }
}

nonisolated struct CollabComment: Identifiable, Hashable, Sendable {
    var id: String
    var body: String
    var authorID: String
    var authorName: String
    var authorEmoji: String?
    var createdAt: Date?

    init(json: JSON) {
        id = json["id"]?.string ?? UUID().uuidString
        body = json["body"]?.string ?? ""
        authorID = json["author_id"]?.string ?? ""
        authorName = json["author_name"]?.string ?? "?"
        authorEmoji = json["author_emoji"]?.string
        createdAt = json["created_at"]?.date
    }
}

nonisolated struct CollabAuditEntry: Identifiable, Hashable, Sendable {
    var id: Int
    var actorID: String?
    var actorName: String?
    var actorKind: String
    var entity: String
    var entityID: String?
    var action: String
    var changes: [String: JSON]
    var at: Date?

    init(json: JSON) {
        id = json["id"]?.int ?? 0
        actorID = json["actor_id"]?.string
        actorName = json["actor_name"]?.string
        actorKind = json["actor_kind"]?.string ?? "user"
        entity = json["entity"]?.string ?? ""
        entityID = json["entity_id"]?.string
        action = json["action"]?.string ?? ""
        changes = json["changes"]?.object ?? [:]
        at = json["at"]?.date
    }
}

nonisolated struct CollabShareLink: Identifiable, Hashable, Sendable {
    var id: String
    var options: [String: JSON]
    var expiresAt: Date?
    var revoked: Bool
    var createdAt: Date?

    init(json: JSON) {
        id = json["id"]?.string ?? ""
        options = json["options"]?.object ?? [:]
        expiresAt = json["expires_at"]?.date
        revoked = json["revoked"]?.bool ?? false
        createdAt = json["created_at"]?.date
    }

    var isExpired: Bool { expiresAt.map { $0 < .now } ?? false }
}

nonisolated struct CollabInvite: Hashable, Sendable {
    var url: String
    var role: String
    var expiresAt: Date?
}

// MARK: - API

enum CollabAPI {
    static func path(_ tripID: UUID, _ rest: String = "") -> String { "/v1/trips/\(tripID.uuidString.lowercased())\(rest)" }

    static func bundle(_ tripID: UUID) async throws -> (role: String?, members: [CollabMember]) {
        let json: JSON = try await APIClient.shared.perform("GET", path(tripID))
        return (json["trip"]?["role"]?.string, json["members"]?.array.map(CollabMember.init(json:)) ?? [])
    }

    static func invite(_ tripID: UUID, role: String) async throws -> CollabInvite {
        let body: JSON = .object(["role": .string(role), "expires_in_days": .number(14), "max_uses": .number(10)])
        let json: JSON = try await APIClient.shared.perform("POST", path(tripID, "/invites"), body: body.data)
        let token = json["token"]?.string ?? ""
        return CollabInvite(url: json["url"]?.string ?? "triplune://invite/\(token)", role: json["role"]?.string ?? role,
                            expiresAt: json["expires_at"]?.date)
    }

    static func setRole(_ tripID: UUID, userID: String, role: String) async throws {
        let _: JSON = try await APIClient.shared.perform("PATCH", path(tripID, "/members/\(userID)"),
                                                          body: JSON.object(["role": .string(role)]).data)
    }

    static func remove(_ tripID: UUID, userID: String) async throws {
        let _: Empty = try await APIClient.shared.perform("DELETE", path(tripID, "/members/\(userID)"))
    }

    static func polls(_ tripID: UUID) async throws -> [CollabPoll] {
        let json: JSON = try await APIClient.shared.perform("GET", path(tripID, "/polls"))
        return json.array.map(CollabPoll.init(json:))
    }

    nonisolated struct NewOption: Hashable, Sendable {
        var label: String
        var detail: String?
        var eventID: UUID?
    }

    static func createPoll(_ tripID: UUID, question: String, kind: String, options: [NewOption], multiple: Bool,
                           closesAt: Date?) async throws -> CollabPoll {
        let body: JSON = .object([
            "question": .string(question), "kind": .string(kind), "multiple": .bool(multiple),
            "closes_at": closesAt.map { .string(ISO8601.string($0)) } ?? .null,
            "options": .array(options.map { o in
                var obj: [String: JSON] = ["label": .string(o.label)]
                if let d = o.detail, !d.isEmpty { obj["detail"] = .string(String(d.prefix(300))) }
                if let e = o.eventID { obj["event_id"] = .string(e.uuidString.lowercased()) }
                return .object(obj)
            }),
        ])
        let json: JSON = try await APIClient.shared.perform("POST", path(tripID, "/polls"), body: body.data)
        return CollabPoll(json: json)
    }

    static func vote(_ tripID: UUID, pollID: String, optionIDs: [String]) async throws -> CollabPoll {
        let json: JSON = try await APIClient.shared.perform("POST", path(tripID, "/polls/\(pollID)/vote"),
                                                             body: JSON.object(["option_ids": .array(optionIDs.map(JSON.string))]).data)
        return CollabPoll(json: json)
    }

    static func close(_ tripID: UUID, pollID: String) async throws -> CollabPoll {
        let json: JSON = try await APIClient.shared.perform("POST", path(tripID, "/polls/\(pollID)/close"))
        return CollabPoll(json: json)
    }

    static func comments(_ tripID: UUID) async throws -> [CollabComment] {
        let json: JSON = try await APIClient.shared.perform("GET", path(tripID, "/comments"))
        return json.array.map(CollabComment.init(json:))
    }

    static func addComment(_ tripID: UUID, body: String) async throws -> CollabComment {
        let json: JSON = try await APIClient.shared.perform("POST", path(tripID, "/comments"),
                                                             body: JSON.object(["body": .string(body), "target_type": .string("trip")]).data)
        return CollabComment(json: json)
    }

    static func deleteComment(_ tripID: UUID, id: String) async throws {
        let _: Empty = try await APIClient.shared.perform("DELETE", path(tripID, "/comments/\(id)"))
    }

    static func audit(_ tripID: UUID) async throws -> [CollabAuditEntry] {
        let json: JSON = try await APIClient.shared.perform("GET", path(tripID, "/audit"), query: ["limit": "150"])
        return json.array.map(CollabAuditEntry.init(json:))
    }

    nonisolated struct ShareOptions: Hashable, Sendable {
        var hideStays = true
        var hideBookings = true
        var hidePrices = true
        var hideTravelers = true
        var exactLocations = false
        var expiresInDays: Int? = 30
    }

    static func shareLinks(_ tripID: UUID) async throws -> [CollabShareLink] {
        let json: JSON = try await APIClient.shared.perform("GET", path(tripID, "/share-links"))
        return json.array.map(CollabShareLink.init(json:)).filter { !$0.revoked }
    }

    static func createShareLink(_ tripID: UUID, options o: ShareOptions) async throws -> (url: String, link: CollabShareLink) {
        let body: JSON = .object([
            "hide_stays": .bool(o.hideStays), "hide_bookings": .bool(o.hideBookings), "hide_prices": .bool(o.hidePrices),
            "hide_travelers": .bool(o.hideTravelers), "location_precision": .string(o.exactLocations ? "exact" : "city"),
            "expires_in_days": o.expiresInDays.map { .number(Double($0)) } ?? .null, "show_photos": .bool(false),
        ])
        let json: JSON = try await APIClient.shared.perform("POST", path(tripID, "/share-links"), body: body.data)
        let url = json["url"]?.string ?? ""
        let link = CollabShareLink(json: json)
        CollabLinkStore.remember(url: url, for: link.id)
        return (url, link)
    }

    static func revokeShareLink(_ tripID: UUID, id: String) async throws {
        let _: Empty = try await APIClient.shared.perform("DELETE", path(tripID, "/share-links/\(id)"))
        CollabLinkStore.forget(id)
    }
}

/// The server only returns a share link's token once; remember the URLs created on this device so they can be re-shared.
enum CollabLinkStore {
    private static let key = "collab.shareLinkURLs"
    static func url(for id: String) -> String? { (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[id] }
    static func remember(url: String, for id: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[id] = url
        UserDefaults.standard.set(all, forKey: key)
    }
    static func forget(_ id: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[id] = nil
        UserDefaults.standard.set(all, forKey: key)
    }
}

// MARK: - Server gate

enum ServerGate {
    static var isReady: Bool { APIClient.shared.baseURL != nil && APIClient.shared.isSignedIn }
}

/// Explains why a feature needs the TripLune server and offers to connect / sign in.
struct ServerRequiredCard: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @State private var showAccount = false

    var body: some View {
        VStack(spacing: Lune.Space.m) {
            Image(systemName: "person.2.wave.2.fill").font(.system(size: 40)).foregroundStyle(Lune.accent)
                .accessibilityHidden(true)
            Text(title).font(.luneTitle3).multilineTextAlignment(.center)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Label(APIClient.shared.baseURL == nil ? "Not connected to a TripLune server" : "Not signed in",
                  systemImage: "exclamationmark.circle")
                .font(.caption.weight(.semibold)).foregroundStyle(Lune.warning)
            Button { showAccount = true } label: {
                Text(APIClient.shared.baseURL == nil ? "Connect to a server" : "Sign in")
            }
            .buttonStyle(.lunePrimary)
            Text("Everything else keeps working offline, on this device.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .luneCard(padding: Lune.Space.xl)
        .sheet(isPresented: $showAccount) {
            NavigationStack {
                AccountConnectionView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAccount = false } } }
            }
        }
    }
}

/// For trips that have never synced: upload to the user's server so it can be shared.
struct EnableSharingCard: View {
    let trip: Trip
    var onEnabled: () -> Void = {}
    @Environment(\.modelContext) private var context
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: Lune.Space.m) {
            Image(systemName: "icloud.and.arrow.up.fill").font(.system(size: 40)).foregroundStyle(Lune.lagoon)
                .accessibilityHidden(true)
            Text("Enable sharing for this trip").font(.luneTitle3).multilineTextAlignment(.center)
            Text("This trip hasn't reached your TripLune server yet. While you're signed in, your trips sync there automatically — sync now to start inviting people, voting and commenting together. Only people you invite can see it.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Lune.warning)
            }
            Button {
                Task { await enable() }
            } label: {
                if working { ProgressView().tint(.white) } else { Text("Enable sharing") }
            }
            .buttonStyle(.lunePrimary(Lune.lagoon))
            .disabled(working)
        }
        .frame(maxWidth: .infinity)
        .luneCard(padding: Lune.Space.xl)
    }

    private func enable() async {
        working = true
        defer { working = false }
        error = nil
        context.saveQuietly()
        await SyncEngine.shared.sync(context)
        if trip.remoteVersion > 0 {
            onEnabled()
        } else {
            error = SyncEngine.shared.lastError ?? (Connectivity.shared.isOnline ? String(localized: "The trip couldn't be saved to the server yet. Try again in a moment.")
                                                    : String(localized: "You're offline."))
        }
    }
}
