import SwiftData
import SwiftUI

// MARK: - Snapshot model

/// A saved version of a trip's plan (stored as JSON under Application Support/snapshots/<tripID>/).
nonisolated struct TripSnapshot: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var tripID: UUID
    var createdAt: Date
    var label: String
    var trip: TripFields
    var stops: [StopFields]
    var travelers: [TravelerFields]
    var events: [EventFields]

    nonisolated struct TripFields: Codable, Hashable, Sendable {
        var title: String
        var statusRaw: String
        var kindRaw: String?
        var startDate: Date?
        var endDate: Date?
        var flexibleMonth: Int?
        var flexibleNights: Int?
        var originName: String?
        var originLat: Double?
        var originLon: Double?
        var currency: String
        var budgetTotal: Double?
        var budgetByCategory: [String: Double]
        var paceRaw: String
        var cover: ImageInfo?
        var notes: String
        var themeHue: Double
    }

    nonisolated struct StopFields: Codable, Hashable, Sendable {
        var id: UUID
        var position: Int
        var name: String
        var countryCode: String?
        var lat: Double?
        var lon: Double?
        var timezone: String?
        var arriveDate: Date?
        var departDate: Date?
        var image: ImageInfo?
        var summary: String?
    }

    nonisolated struct TravelerFields: Codable, Hashable, Sendable {
        var id: UUID
        var name: String
        var emoji: String
        var isChild: Bool
        var isMe: Bool
        var arriveDate: Date?
        var departDate: Date?
    }

    nonisolated struct EventFields: Codable, Hashable, Sendable {
        var id: UUID
        var kindRaw: String
        var title: String
        var details: String
        var startAt: Date?
        var endAt: Date?
        var timezone: String?
        var allDay: Bool
        var durationMinutes: Int?
        var location: PlaceRef?
        var endLocation: PlaceRef?
        var priceAmount: Double?
        var priceCurrency: String?
        var statusRaw: String
        var priority: Int
        var flexibilityRaw: String
        var indoor: Bool?
        var links: [LinkRef]
        var notes: String
        var participantIDs: [UUID]
        var alternatives: [AlternativeRef]
        var travelToNext: TravelLeg?
        var images: [ImageInfo]
        var stopID: UUID?
        var confirmationCode: String?
    }

    var summary: String {
        let dates = trip.startDate.map { TripsUI.dateRangeNonisolated($0, trip.endDate) } ?? String(localized: "No dates")
        return String(localized: "\(dates) · \(stops.count) stops · \(events.count) items")
    }
}

extension TripsUI {
    nonisolated static func dateRangeNonisolated(_ start: Date, _ end: Date?) -> String {
        guard let end, end > start else { return start.formatted(.dateTime.day().month(.abbreviated).year()) }
        return (start..<end).formatted(.interval.day().month(.abbreviated).year())
    }
}

// MARK: - Store

enum SnapshotStore {
    static func directory(for tripID: UUID) throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("snapshots", isDirectory: true).appendingPathComponent(tripID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func capture(_ trip: Trip, label: String) -> TripSnapshot {
        TripSnapshot(
            tripID: trip.id, createdAt: .now, label: label,
            trip: .init(title: trip.title, statusRaw: trip.statusRaw, kindRaw: trip.kindRaw, startDate: trip.startDate,
                        endDate: trip.endDate, flexibleMonth: trip.flexibleMonth, flexibleNights: trip.flexibleNights,
                        originName: trip.originName, originLat: trip.originLat, originLon: trip.originLon, currency: trip.currency,
                        budgetTotal: trip.budgetTotal, budgetByCategory: trip.budgetByCategory, paceRaw: trip.paceRaw,
                        cover: trip.cover, notes: trip.notes, themeHue: trip.themeHue),
            stops: trip.liveStops.map {
                .init(id: $0.id, position: $0.position, name: $0.name, countryCode: $0.countryCode, lat: $0.lat, lon: $0.lon,
                      timezone: $0.timezone, arriveDate: $0.arriveDate, departDate: $0.departDate, image: $0.image, summary: $0.summary)
            },
            travelers: trip.liveTravelers.map {
                .init(id: $0.id, name: $0.name, emoji: $0.emoji, isChild: $0.isChild, isMe: $0.isMe, arriveDate: $0.arriveDate,
                      departDate: $0.departDate)
            },
            events: trip.liveEvents.map { e in
                .init(id: e.id, kindRaw: e.kindRaw, title: e.title, details: e.details, startAt: e.startAt, endAt: e.endAt,
                      timezone: e.timezone, allDay: e.allDay, durationMinutes: e.durationMinutes, location: e.location,
                      endLocation: e.endLocation, priceAmount: e.priceAmount, priceCurrency: e.priceCurrency, statusRaw: e.statusRaw,
                      priority: e.priority, flexibilityRaw: e.flexibilityRaw, indoor: e.indoor, links: e.links, notes: e.notes,
                      participantIDs: e.participantIDs, alternatives: e.alternatives, travelToNext: e.travelToNext,
                      images: e.images, stopID: e.stopID, confirmationCode: e.confirmationCode)
            })
    }

    @discardableResult
    static func save(_ trip: Trip, label: String) throws -> TripSnapshot {
        let snapshot = capture(trip, label: label)
        let data = try JSONEncoder.api.encode(snapshot)
        let url = try directory(for: trip.id).appendingPathComponent("\(snapshot.id.uuidString).json")
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return snapshot
    }

    static func list(for tripID: UUID) -> [TripSnapshot] {
        guard let dir = try? directory(for: tripID),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder.api.decode(TripSnapshot.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    static func delete(_ snapshot: TripSnapshot) throws {
        let url = try directory(for: snapshot.tripID).appendingPathComponent("\(snapshot.id.uuidString).json")
        try FileManager.default.removeItem(at: url)
    }

    /// Restores a version. The current state is saved as a version first so nothing is lost.
    static func restore(_ snapshot: TripSnapshot, into trip: Trip, context: ModelContext) throws {
        try save(trip, label: String(localized: "Before restoring “\(snapshot.label)”"))
        apply(snapshot, to: trip, context: context)
        TripMutations.commit(trip, context: context)
    }

    static func apply(_ s: TripSnapshot, to trip: Trip, context: ModelContext) {
        let f = s.trip
        trip.title = f.title
        trip.statusRaw = f.statusRaw
        trip.kindRaw = f.kindRaw
        trip.startDate = f.startDate
        trip.endDate = f.endDate
        trip.flexibleMonth = f.flexibleMonth
        trip.flexibleNights = f.flexibleNights
        trip.originName = f.originName
        trip.originLat = f.originLat
        trip.originLon = f.originLon
        trip.currency = f.currency
        trip.budgetTotal = f.budgetTotal
        trip.budgetByCategory = f.budgetByCategory
        trip.paceRaw = f.paceRaw
        trip.cover = f.cover
        trip.notes = f.notes
        trip.themeHue = f.themeHue
        trip.touch("title", "status", "kind", "startDate", "endDate", "origin", "currency", "budgetTotal", "budgetByCategory",
                   "pace", "cover", "notes")

        var stopMap: [UUID: UUID] = [:]
        let liveStops = trip.liveStops
        for sf in s.stops {
            let stop = liveStops.first { $0.id == sf.id } ?? {
                let n = Stop(name: sf.name)
                n.trip = trip
                context.insert(n)
                return n
            }()
            stopMap[sf.id] = stop.id
            stop.position = sf.position
            stop.name = sf.name
            stop.countryCode = sf.countryCode
            stop.lat = sf.lat
            stop.lon = sf.lon
            stop.timezone = sf.timezone
            stop.arriveDate = sf.arriveDate
            stop.departDate = sf.departDate
            stop.image = sf.image
            stop.summary = sf.summary
            stop.touch("position", "name", "countryCode", "coordinate", "timezone", "dates", "image")
        }
        for stop in liveStops where !s.stops.contains(where: { $0.id == stop.id }) { stop.remove(from: context) }

        var travelerMap: [UUID: UUID] = [:]
        let liveTravelers = trip.liveTravelers
        for tf in s.travelers {
            let t = liveTravelers.first { $0.id == tf.id } ?? {
                let n = Traveler(name: tf.name, emoji: tf.emoji, isMe: tf.isMe)
                n.trip = trip
                context.insert(n)
                return n
            }()
            travelerMap[tf.id] = t.id
            t.name = tf.name
            t.emoji = tf.emoji
            t.isChild = tf.isChild
            t.arriveDate = tf.arriveDate
            t.departDate = tf.departDate
            t.touch("name", "isChild", "dates")
        }
        for t in liveTravelers where !s.travelers.contains(where: { $0.id == t.id }) && !t.isMe { t.remove(from: context) }

        let liveEvents = trip.liveEvents
        for ef in s.events {
            let e = liveEvents.first { $0.id == ef.id } ?? {
                let n = TripEvent(title: ef.title)
                n.trip = trip
                context.insert(n)
                return n
            }()
            e.kindRaw = ef.kindRaw
            e.title = ef.title
            e.details = ef.details
            e.startAt = ef.startAt
            e.endAt = ef.endAt
            e.timezone = ef.timezone
            e.allDay = ef.allDay
            e.durationMinutes = ef.durationMinutes
            e.location = ef.location
            e.endLocation = ef.endLocation
            e.priceAmount = ef.priceAmount
            e.priceCurrency = ef.priceCurrency
            e.statusRaw = ef.statusRaw
            e.priority = ef.priority
            e.flexibilityRaw = ef.flexibilityRaw
            e.indoor = ef.indoor
            e.links = ef.links
            e.notes = ef.notes
            e.participantIDs = ef.participantIDs.compactMap { travelerMap[$0] }
            e.alternatives = ef.alternatives
            e.travelToNext = ef.travelToNext
            e.images = ef.images
            e.stopID = ef.stopID.flatMap { stopMap[$0] }
            e.confirmationCode = ef.confirmationCode
            e.touch("kind", "title", "details", "time", "allDay", "durationMinutes", "location", "endLocation", "price", "status",
                    "priority", "flexibility", "indoor", "links", "notes", "participants", "alternatives", "travelToNext", "images", "stop")
        }
        for e in liveEvents where !s.events.contains(where: { $0.id == e.id }) { e.remove(from: context) }
    }
}

// MARK: - Variants

enum TripVariants {
    static func rootID(_ trip: Trip) -> UUID { trip.variantOf ?? trip.id }

    static func family(of trip: Trip, in trips: [Trip]) -> [Trip] {
        let root = rootID(trip)
        return trips.filter { !$0.isRemoved && ($0.id == root || $0.variantOf == root) }
            .sorted { a, b in
                if (a.variantOf == nil) != (b.variantOf == nil) { return a.variantOf == nil }
                return a.createdAt < b.createdAt
            }
    }

    static func nextLabel(for trip: Trip, family: [Trip]) -> String {
        let used = Set(family.compactMap(\.variantLabel))
        for letter in "BCDEFGHIJKLMNOPQRSTUVWXYZ" {
            let label = String(localized: "Plan \(String(letter))")
            if !used.contains(label) { return label }
        }
        return String(localized: "Plan \(family.count + 1)")
    }

    static func baseTitle(_ trip: Trip) -> String {
        if let l = trip.variantLabel, trip.title.hasSuffix(" · \(l)") { return String(trip.title.dropLast(l.count + 3)) }
        return trip.title
    }

    /// Server-side duplication when the trip is fully synced (keeps the variant link for collaborators); otherwise a
    /// local deep copy that syncs later.
    static func duplicate(_ trip: Trip, label: String, context: ModelContext) async -> Trip {
        if SyncEngine.shared.isEnabled, Connectivity.shared.isOnline, isFullySynced(trip),
           let bundle: JSON = try? await APIClient.shared.send("POST", "/v1/trips/\(trip.id.uuidString)/variants", body: ["label": label]),
           let copy = SyncEngine.shared.importBundle(bundle, context: context) {
            copy.themeHue = trip.themeHue
            copy.coverImageData = trip.coverImageData
            TripMutations.commit(copy, context: context)
            return copy
        }
        return localCopy(trip, label: label, context: context)
    }

    private static func isFullySynced(_ trip: Trip) -> Bool {
        guard trip.remoteVersion > 0, trip.dirtyFields.isEmpty else { return false }
        return trip.stops.allSatisfy { $0.remoteVersion > 0 && $0.dirtyFields.isEmpty }
            && trip.events.allSatisfy { $0.remoteVersion > 0 && $0.dirtyFields.isEmpty }
            && trip.travelers.allSatisfy { $0.remoteVersion > 0 && $0.dirtyFields.isEmpty }
    }

    static func localCopy(_ trip: Trip, label: String, context: ModelContext) -> Trip {
        let copy = Trip(title: "\(baseTitle(trip)) · \(label)", startDate: trip.startDate, endDate: trip.endDate,
                        currency: trip.currency, pace: trip.pace)
        copy.statusRaw = trip.status == .archived ? TripStatus.planning.rawValue : trip.statusRaw
        copy.kindRaw = trip.kindRaw
        copy.flexibleMonth = trip.flexibleMonth
        copy.flexibleNights = trip.flexibleNights
        copy.originName = trip.originName
        copy.originLat = trip.originLat
        copy.originLon = trip.originLon
        copy.budgetTotal = trip.budgetTotal
        copy.budgetByCategory = trip.budgetByCategory
        copy.cover = trip.cover
        copy.coverImageData = trip.coverImageData
        copy.notes = trip.notes
        copy.themeHue = trip.themeHue
        copy.variantOf = rootID(trip)
        copy.variantLabel = label
        context.insert(copy)
        // Reuse the snapshot logic so stops, travellers and events are deep-copied with new identifiers.
        var snapshot = SnapshotStore.capture(trip, label: label)
        snapshot.trip.title = copy.title
        snapshot.trip.statusRaw = copy.statusRaw
        SnapshotStore.apply(snapshot, to: copy, context: context)
        // Linked booking records stay with the original plan.
        for e in copy.events { e.confirmationCode = nil }
        TripMutations.commit(copy, context: context)
        return copy
    }
}

// MARK: - Version history

struct TripVersionsView: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var snapshots: [TripSnapshot] = []
    @State private var pendingRestore: TripSnapshot?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        do {
                            try SnapshotStore.save(trip, label: String(localized: "Saved version"))
                            reload()
                        } catch { errorText = error.localizedDescription }
                    } label: {
                        Label("Save the current plan", systemImage: "clock.badge.checkmark")
                    }
                } footer: {
                    Text("Versions are stored on this device. Restoring one saves your current plan first.")
                }
                if let errorText {
                    Text(errorText).foregroundStyle(Lune.danger).font(.footnote)
                }
                if snapshots.isEmpty {
                    ContentUnavailableView("No versions yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Save a version before big changes so you can always go back."))
                        .listRowBackground(Color.clear)
                } else {
                    Section("Saved versions") {
                        ForEach(snapshots) { s in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(s.label).font(.headline)
                                Text(s.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text(s.summary).font(.caption).foregroundStyle(.secondary)
                                Text(diff(s)).font(.caption).foregroundStyle(Lune.accent)
                            }
                            .padding(.vertical, 2)
                            .accessibilityElement(children: .combine)
                            .swipeActions {
                                Button(role: .destructive) {
                                    try? SnapshotStore.delete(s)
                                    reload()
                                } label: { Label("Delete", systemImage: "trash") }
                                Button { pendingRestore = s } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                                    .tint(Lune.accent)
                            }
                            .contextMenu {
                                Button { pendingRestore = s } label: { Label("Restore this version", systemImage: "arrow.uturn.backward") }
                                Button(role: .destructive) {
                                    try? SnapshotStore.delete(s)
                                    reload()
                                } label: { Label("Delete version", systemImage: "trash") }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Version history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear(perform: reload)
            .confirmationDialog(Text("Restore “\(pendingRestore?.label ?? "")”?"), isPresented: Binding(
                get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }), titleVisibility: .visible) {
                Button("Restore") {
                    guard let s = pendingRestore else { return }
                    do {
                        try SnapshotStore.restore(s, into: trip, context: context)
                        appState.show(String(localized: "Version restored"), symbol: "arrow.uturn.backward.circle.fill")
                        dismiss()
                    } catch { errorText = error.localizedDescription }
                }
            } message: {
                Text("Your current plan is saved as a version first, so you can undo this.")
            }
        }
    }

    private func reload() { snapshots = SnapshotStore.list(for: trip.id) }

    private func diff(_ s: TripSnapshot) -> String {
        let now = trip.liveEvents.count
        let delta = s.events.count - now
        if delta == 0 { return String(localized: "Same number of items as now") }
        return delta > 0 ? String(localized: "\(delta) more items than now") : String(localized: "\(-delta) fewer items than now")
    }
}

// MARK: - Compare variants

struct CompareVariantsView: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<Trip> { $0.isRemoved == false }) private var trips: [Trip]

    private var family: [Trip] { TripVariants.family(of: trip, in: trips) }
    private var currency: String { family.first?.currency ?? trip.currency }

    struct Metrics {
        var dates: String
        var nights: String
        var stops: String
        var activities: Int
        var items: Int
        var cost: Double
        var unconverted: Int
        var converted: Bool
        var conflicts: Int
        var travellers: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                let metrics = family.map(measure)
                let lowestCost = metrics.filter { $0.cost > 0 }.map(\.cost).min()
                let fewestConflicts = metrics.map(\.conflicts).min()
                Grid(alignment: .topLeading, horizontalSpacing: Lune.Space.m, verticalSpacing: Lune.Space.m) {
                    GridRow {
                        Color.clear.frame(width: 96, height: 1)
                        ForEach(family) { t in header(t) }
                    }
                    row("Dates", metrics.map { Text($0.dates) })
                    row("Nights", metrics.map { Text($0.nights) })
                    row("Stops", metrics.map { Text($0.stops) })
                    row("Activities", metrics.map { Text("\($0.activities)") })
                    row("All items", metrics.map { Text("\($0.items)") })
                    row("Planned cost", metrics.map { m in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(m.cost, format: .currency(code: currency).precision(.fractionLength(0)))
                                if m.cost > 0, m.cost == lowestCost, family.count > 1 { BestMark() }
                            }
                            if m.converted { Text("converted at cached rates").font(.caption2).foregroundStyle(.secondary) }
                            if m.unconverted > 0 { Text("+\(m.unconverted) in other currencies").font(.caption2).foregroundStyle(.secondary) }
                        }
                    })
                    row("Conflicts", metrics.map { m in
                        HStack(spacing: 4) {
                            Text("\(m.conflicts)")
                            if m.conflicts == fewestConflicts, family.count > 1 { BestMark() }
                        }
                    })
                    row("Travellers", metrics.map { Text("\($0.travellers)") })
                }
                .padding(Lune.Space.l)
            }
            .luneScreenBackground()
            .navigationTitle("Compare plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { _ = try? await CurrencyService.shared.rates(base: currency) }
        }
    }

    private func header(_ t: Trip) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TripCoverView(trip: t)
                .frame(width: 180, height: 90)
                .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
            Text(t.variantLabel ?? String(localized: "Original")).font(.caption.weight(.bold)).foregroundStyle(Lune.accent)
            Text(t.title).font(.headline).lineLimit(2)
            if t.id != trip.id {
                Button("Open") {
                    dismiss()
                    appState.tripPath.append(TripRoute.trip(t.id))
                }
                .font(.subheadline.weight(.semibold))
            } else {
                Text("You're here").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 180, alignment: .leading)
    }

    private func row(_ title: LocalizedStringKey, _ values: [some View]) -> some View {
        GridRow {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            ForEach(values.indices, id: \.self) { i in
                values[i].font(.subheadline).frame(width: 180, alignment: .leading)
            }
        }
    }

    private func measure(_ t: Trip) -> Metrics {
        let events = t.liveEvents.filter { $0.status != .cancelled }
        var cost = 0.0, unconverted = 0, converted = false
        for e in events {
            guard let amount = e.priceAmount else { continue }
            let from = e.priceCurrency ?? t.currency
            if from == currency { cost += amount }
            else if let v = CurrencyService.shared.convertCached(amount, from: from, to: currency) { cost += v; converted = true }
            else { unconverted += 1 }
        }
        let busy: Set<EventKind> = [.activity, .tour, .restaurant, .nightlife, .shopping]
        return Metrics(dates: TripsUI.datesText(t), nights: t.nights.map { "\($0)" } ?? "—",
                       stops: t.liveStops.map(\.name).joined(separator: ", ").ifEmpty("—"),
                       activities: events.filter { busy.contains($0.kind) }.count, items: events.count, cost: cost,
                       unconverted: unconverted, converted: converted, conflicts: TripsUI.conflicts(t).count,
                       travellers: t.liveTravelers.count)
    }
}

private struct BestMark: View {
    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .foregroundStyle(Lune.lagoon)
            .accessibilityLabel(Text("Best"))
    }
}

fileprivate extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
