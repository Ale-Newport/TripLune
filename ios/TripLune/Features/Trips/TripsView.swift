import SwiftData
import SwiftUI

enum TripRoute: Hashable {
    case trip(UUID)
}

enum TripSegment: String, CaseIterable, Identifiable {
    case now, upcoming, ideas, past
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self { case .now: "Now"; case .upcoming: "Upcoming"; case .ideas: "Ideas"; case .past: "Past" }
    }
}

struct TripsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.isRemoved == false }) private var trips: [Trip]
    @State private var chosenSegment: TripSegment?
    @State private var showNewTrip = false
    @State private var showImport = false
    @State private var pendingDelete: Trip?
    @State private var invite: InviteRequest?
    @State private var showArchived = false

    var body: some View {
        @Bindable var appState = appState
        NavigationStack(path: $appState.tripPath) {
            Group {
                if trips.isEmpty {
                    TripsEmptyState(onCreate: { showNewTrip = true }, onAI: planWithAI, onDemo: seedDemo)
                } else {
                    list
                }
            }
            .luneScreenBackground()
            .navigationTitle("Trips")
            .toolbar { toolbar }
            .navigationDestination(for: TripRoute.self) { route in
                switch route {
                case .trip(let id): TripRouteView(id: id)
                }
            }
        }
        .sheet(isPresented: $showNewTrip) { NewTripView() }
        .sheet(isPresented: $showImport) { NavigationStack { ImportReservationsView(trip: nil) } }
        .sheet(item: $invite) { InviteSheet(token: $0.token) }
        .onChange(of: appState.openTripID, initial: true) { _, _ in openPendingTrip() }
        .onChange(of: appState.pendingInviteToken, initial: true) { _, token in
            if let token, invite?.token != token { invite = InviteRequest(token: token) }
        }
        .confirmationDialog(Text("Delete “\(pendingDelete?.title ?? "")”?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("Delete trip", role: .destructive) {
                if let trip = pendingDelete {
                    withAnimation { TripMutations.deleteTrip(trip, context: context) }
                    appState.show(String(localized: "Trip deleted"), symbol: "trash")
                }
                pendingDelete = nil
            }
        } message: {
            if pendingDelete?.isShared == true {
                Text("The plan is removed from this device and for everyone you shared it with.")
            } else {
                Text("The trip and its plan are removed from this device. This can't be undone.")
            }
        }
    }

    // MARK: Segments

    private var active: [Trip] { trips.filter { $0.status != .archived && $0.phase() == .active } }
    private var upcoming: [Trip] {
        trips.filter { $0.status != .archived && $0.phase() == .upcoming }.sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }
    private var ideas: [Trip] {
        trips.filter { $0.status != .archived && $0.phase() == .undated }.sorted { $0.updatedAt > $1.updatedAt }
    }
    private var past: [Trip] {
        trips.filter { $0.status != .archived && $0.phase() == .past }.sorted { ($0.startDate ?? .distantPast) > ($1.startDate ?? .distantPast) }
    }
    private var archived: [Trip] { trips.filter { $0.status == .archived }.sorted { $0.updatedAt > $1.updatedAt } }

    private var segment: TripSegment {
        if let chosenSegment { return chosenSegment }
        if !active.isEmpty { return .now }
        if !upcoming.isEmpty { return .upcoming }
        if !ideas.isEmpty { return .ideas }
        return .past
    }

    private func trips(in segment: TripSegment) -> [Trip] {
        switch segment {
        case .now: active
        case .upcoming: upcoming
        case .ideas: ideas
        case .past: past
        }
    }

    private var list: some View {
        List {
            Picker("Show", selection: Binding(get: { segment }, set: { chosenSegment = $0 })) {
                ForEach(TripSegment.allCases) { s in Text(s.title).tag(s) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))

            let items = trips(in: segment)
            if items.isEmpty {
                SegmentEmptyRow(segment: segment, onCreate: { showNewTrip = true })
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(items) { trip in
                row(trip, height: segment == .now ? 300 : 220)
            }
            if segment == .past, !archived.isEmpty {
                Button {
                    withAnimation(.spring(duration: 0.35)) { showArchived.toggle() }
                } label: {
                    HStack {
                        Label("Archived (\(archived.count))", systemImage: "archivebox")
                        Spacer()
                        Image(systemName: "chevron.down").rotationEffect(.degrees(showArchived ? 180 : 0))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if showArchived {
                    ForEach(archived) { trip in row(trip, height: 160) }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .animation(.spring(duration: 0.35), value: segment)
    }

    private func row(_ trip: Trip, height: CGFloat) -> some View {
        Button { open(trip) } label: { TripCard(trip: trip, minHeight: height) }
            .buttonStyle(.pressable)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { pendingDelete = trip } label: { Label("Delete", systemImage: "trash") }
                    .tint(Lune.danger)
                Button { toggleArchive(trip) } label: {
                    Label(trip.status == .archived ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
                .tint(.gray)
            }
            .contextMenu {
                Button { open(trip) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                Button { appState.ask(String(localized: "Help me improve my trip “\(trip.title)”."), tripID: trip.id) } label: {
                    Label("Ask about this trip", systemImage: "sparkles")
                }
                Divider()
                Button { toggleArchive(trip) } label: {
                    Label(trip.status == .archived ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
                Button(role: .destructive) { pendingDelete = trip } label: { Label("Delete…", systemImage: "trash") }
            } preview: {
                TripCard(trip: trip, minHeight: 240).frame(width: 340)
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showImport = true } label: { Label("Import reservations", systemImage: "tray.and.arrow.down") }
            Button(action: planWithAI) { Label("Plan with AI", systemImage: "sparkles") }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button { showNewTrip = true } label: { Label("New trip", systemImage: "plus") }
                .buttonStyle(.luneProminent)
        }
    }

    // MARK: Actions

    private func open(_ trip: Trip) {
        appState.tripPath.append(TripRoute.trip(trip.id))
    }

    private func openPendingTrip() {
        guard let id = appState.openTripID else { return }
        appState.openTripID = nil
        var path = NavigationPath()
        path.append(TripRoute.trip(id))
        appState.tripPath = path
    }

    private func toggleArchive(_ trip: Trip) {
        let archive = trip.status != .archived
        withAnimation { TripMutations.setArchived(trip, archive, context: context) }
        appState.show(archive ? String(localized: "Trip archived") : String(localized: "Trip restored"), symbol: "archivebox")
    }

    private func planWithAI() {
        appState.ask(String(localized: "Help me plan a new trip."))
    }

    private func seedDemo() {
        let trip = DemoData.seed(into: context)
        Task { await NotificationService.reschedule(for: trip) }
        WidgetBridge.refresh(context: context)
        open(trip)
    }
}

// MARK: - Card

struct TripCard: View {
    let trip: Trip
    var minHeight: CGFloat = 220

    private var effectiveStatus: TripStatus {
        if trip.status == .archived { return .archived }
        switch trip.phase() {
        case .active: return .active
        case .past: return .completed
        default: return trip.status == .completed ? .planning : trip.status
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: minHeight * 0.38)
            HStack(spacing: 6) {
                Pill(text: TripsUI.statusLabel(effectiveStatus), systemImage: TripsUI.statusSymbol(effectiveStatus), tint: .white)
                if let label = trip.variantLabel { Pill(text: LocalizedStringKey(label), systemImage: "square.on.square", tint: .white) }
                if trip.isShared { Pill(text: "Shared", systemImage: "person.2.fill", tint: .white) }
            }
            Text(trip.title)
                .font(.display(minHeight > 250 ? 34 : 28))
                .foregroundStyle(.white)
                .lineLimit(3)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            Text(TripsUI.datesText(trip))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
            HStack(alignment: .center, spacing: 10) {
                if !trip.liveStops.isEmpty {
                    Text(trip.liveStops.map { [TripsUI.flag($0.countryCode), $0.name].filter { !$0.isEmpty }.joined(separator: " ") }
                        .joined(separator: " · "))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                TravellerFaces(travelers: trip.liveTravelers)
            }
        }
        .padding(Lune.Space.l)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottomLeading)
        .background {
            TripCoverView(trip: trip)
                .overlay(Lune.imageScrim)
        }
        .overlay(alignment: .topLeading) {
            TripCountdownChip(trip: trip).padding(Lune.Space.m)
        }
        .overlay(alignment: .topTrailing) {
            if trip.coverImageData == nil { ImageCredit(image: TripsUI.cover(for: trip)).padding(Lune.Space.m) }
        }
        .clipShape(.rect(cornerRadius: Lune.Radius.xl, style: .continuous))
        .shadow(color: Lune.tripColor(hue: trip.themeHue).opacity(0.25), radius: 16, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

struct TripCountdownChip: View {
    let trip: Trip

    var body: some View {
        TimelineView(.periodic(from: .now, by: 3600)) { context in
            if let text = text(now: context.date) {
                Text(text)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .glassEffect(.regular.tint(Lune.tripColor(hue: trip.themeHue).opacity(0.35)), in: .capsule)
            }
        }
    }

    private func text(now: Date) -> String? {
        if let d = TripsUI.dayOfTrip(trip, now: now) { return String(localized: "Day \(d.day) of \(d.of)") }
        if let n = TripsUI.daysUntil(trip, now: now) {
            if n <= 0 { return String(localized: "Starts today") }
            if n == 1 { return String(localized: "Tomorrow") }
            return String(localized: "In \(n) days")
        }
        return nil
    }
}

struct TravellerFaces: View {
    let travelers: [Traveler]

    var body: some View {
        if !travelers.isEmpty {
            HStack(spacing: -8) {
                ForEach(travelers.prefix(5)) { t in
                    Text(t.emoji)
                        .font(.callout)
                        .frame(width: 30, height: 30)
                        .background(.ultraThinMaterial, in: .circle)
                        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                }
                if travelers.count > 5 {
                    Text("+\(travelers.count - 5)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.35), in: .circle)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Travellers: \(travelers.map(\.name).formatted(.list(type: .and)))"))
        }
    }
}

// MARK: - Empty states

private struct TripsEmptyState: View {
    let onCreate: () -> Void
    let onAI: () -> Void
    let onDemo: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: Lune.Space.xl) {
                ZStack {
                    Circle().fill(Lune.dusk).frame(width: 150, height: 150)
                    Image(systemName: "suitcase.rolling.fill")
                        .font(.system(size: 62, weight: .semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.bounce, options: .nonRepeating)
                }
                .accessibilityHidden(true)
                .padding(.top, Lune.Space.xxl)
                VStack(spacing: Lune.Space.s) {
                    Text("Your next trip starts here").font(.luneTitle).multilineTextAlignment(.center)
                    Text("Plan it yourself, ask the assistant to research it with you, or look around a demo trip first.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: Lune.Space.m) {
                    Button(action: onCreate) { Label("Create a trip", systemImage: "plus") }
                        .buttonStyle(.lunePrimary)
                    Button(action: onAI) {
                        Label("Plan with AI", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.luneQuiet)
                    Button(action: onDemo) { Text("Try a demo trip").font(.subheadline.weight(.semibold)) }
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, Lune.Space.xl)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct SegmentEmptyRow: View {
    let segment: TripSegment
    let onCreate: () -> Void

    var body: some View {
        VStack(spacing: Lune.Space.s) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tertiary)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if segment != .past {
                Button("Create a trip", action: onCreate).font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Lune.Space.xxl)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch segment { case .now: "airplane"; case .upcoming: "calendar"; case .ideas: "lightbulb"; case .past: "clock.arrow.circlepath" }
    }

    private var message: LocalizedStringKey {
        switch segment {
        case .now: "You're not travelling right now."
        case .upcoming: "No upcoming trips with dates yet."
        case .ideas: "Trips without dates show up here — perfect for someday plans."
        case .past: "Finished trips will be kept here with their memories."
        }
    }
}

// MARK: - Routing

struct TripRouteView: View {
    @Query private var matches: [Trip]

    init(id: UUID) {
        _matches = Query(filter: #Predicate<Trip> { $0.id == id })
    }

    var body: some View {
        if let trip = matches.first, !trip.isRemoved {
            TripDetailView(trip: trip)
        } else {
            ContentUnavailableView("Trip not found", systemImage: "suitcase",
                                   description: Text("It may have been deleted, or you no longer have access to it."))
        }
    }
}

// MARK: - Invites

struct InviteRequest: Identifiable {
    let token: String
    var id: String { token }
}

/// Preview and accept an invitation to someone else's trip (triplune://invite/<token>).
struct InviteSheet: View {
    let token: String
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var preview: JSON?
    @State private var errorText: String?
    @State private var joining = false

    var body: some View {
        NavigationStack {
            Group {
                if !ServerRequiredView.isAvailable {
                    ServerRequiredView(feature: "Joining a shared trip needs your TripLune account so everyone's changes stay in sync.")
                } else if let preview {
                    previewContent(preview)
                } else if let errorText {
                    ContentUnavailableView {
                        Label("Can't open this invite", systemImage: "envelope.badge.shield.half.filled")
                    } description: {
                        Text(errorText)
                    } actions: {
                        Button("Try again") { Task { await load() } }.buttonStyle(.luneQuiet)
                    }
                } else {
                    ProgressView("Opening invite…")
                }
            }
            .navigationTitle("Trip invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now", role: .cancel) { dismiss() } }
            }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { appState.pendingInviteToken = nil }
    }

    private func previewContent(_ p: JSON) -> some View {
        VStack(spacing: Lune.Space.l) {
            Image(systemName: "person.2.wave.2.fill")
                .font(.system(size: 44))
                .foregroundStyle(Lune.accent)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                if let by = p["invited_by"]?.string {
                    Text("\(by) invited you to").font(.subheadline).foregroundStyle(.secondary)
                }
                Text(p["trip_title"]?.string ?? String(localized: "A trip")).font(.luneTitle2).multilineTextAlignment(.center)
                if let start = p["start_date"]?.date {
                    Text(start.formatted(date: .long, time: .omitted)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Text(p["role"]?.string == "viewer" ? "You'll be able to see the plan." : "You'll be able to see and edit the plan.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let errorText {
                Text(errorText).font(.footnote).foregroundStyle(Lune.danger).multilineTextAlignment(.center)
            }
            Button {
                Task { await join() }
            } label: {
                if joining { ProgressView().tint(.white) } else { Text("Join trip") }
            }
            .buttonStyle(.lunePrimary)
            .disabled(joining)
        }
        .padding(Lune.Space.xl)
    }

    private func load() async {
        guard ServerRequiredView.isAvailable else { return }
        errorText = nil
        do {
            preview = try await APIClient.shared.send("GET", "/v1/invites/\(token)", authorized: false) as JSON
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func join() async {
        joining = true
        defer { joining = false }
        do {
            let accepted: JSON = try await APIClient.shared.send("POST", "/v1/invites/\(token)/accept")
            guard let tripID = accepted["trip_id"]?.string else { throw APIError.decoding("trip_id") }
            let bundle: JSON = try await APIClient.shared.send("GET", "/v1/trips/\(tripID)")
            guard let trip = SyncEngine.shared.importBundle(bundle, context: context) else { throw APIError.notFound }
            Task { await NotificationService.reschedule(for: trip) }
            WidgetBridge.refresh(context: context)
            appState.show(String(localized: "You joined “\(trip.title)”"), symbol: "person.2.fill")
            dismiss()
            appState.openTrip(trip.id)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
