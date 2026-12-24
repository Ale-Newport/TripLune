import MapKit
import SwiftData
import SwiftUI

// MARK: - trip_plan

struct TripPlanComponent: View {
    let component: AIComponent
    var body: some View {
        ForEach(component.items(kind: "plan").map(AIPlan.init)) { TripPlanCard(plan: $0) }
    }
}

struct TripPlanCard: View {
    let plan: AIPlan
    @Environment(\.aiContext) private var ctx
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @AppStorage private var createdTripID: String
    @State private var creating = false
    @State private var error: String?
    @State private var showDays = false
    @State private var mapExpanded = false
    @State private var alternative: String?

    init(plan: AIPlan) {
        self.plan = plan
        _createdTripID = AppStorage(wrappedValue: "", "assistant.plan.\(plan.json["generated_at"]?.string ?? "")-\(plan.ref ?? plan.title)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                if !stopPoints.isEmpty { routeMap }
                if !plan.budget.isEmpty { section("Budget", symbol: "chart.pie.fill") { PlanBudgetView(budget: plan.budget) } }
                if plan.alternatives.count > 1 { section("Proposals", symbol: "square.stack.3d.up.fill") { proposals } }
                if !plan.legs.isEmpty { section("Getting there and around", symbol: "arrow.triangle.swap") { legs } }
                if !plan.stops.isEmpty { section("Where to stay", symbol: "bed.double.fill") { stays } }
                if plan.stops.contains(where: { !$0.weather.isEmpty }) { section("Weather", symbol: "cloud.sun.fill") { weather } }
                if !plan.days.isEmpty { dayByDay }
                if !plan.conflicts.isEmpty {
                    section("Worth checking", symbol: "exclamationmark.triangle.fill") { ConflictList(conflicts: plan.conflicts) }
                }
                if !plan.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.notes, id: \.self) { n in
                            Label(n, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                sources
                createButton
            }
            .padding(Lune.Space.l)
        }
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.xl, style: .continuous))
        .clipShape(.rect(cornerRadius: Lune.Radius.xl, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 18, y: 8)
    }

    // MARK: Hero

    private var hero: some View {
        let image = plan.stops.lazy.compactMap(\.image).first
        return HeroHeader(image: image, height: 240) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Researched plan", systemImage: "sparkles")
                    .font(.caption.weight(.bold)).textCase(.uppercase)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassEffect(.regular, in: .capsule)
                Text(plan.title).font(.display(30)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
                HStack(spacing: 10) {
                    if let range = AIFormat.dateRange(plan.startDate, plan.endDate) { Text(range) }
                    Text(stopsNights)
                    if let a = plan.adults { Text(a == 1 ? String(localized: "1 traveller") : String(localized: "\(a) travellers")) }
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var stopsNights: String {
        let stops = plan.stops.count == 1 ? String(localized: "1 stop") : String(localized: "\(plan.stops.count) stops")
        guard let n = plan.totalNights else { return stops }
        return stops + " · " + (n == 1 ? String(localized: "1 night") : String(localized: "\(n) nights"))
    }

    // MARK: Map

    private struct StopPoint: Identifiable {
        let id: String
        let label: String
        let coordinate: CLLocationCoordinate2D
        let isOrigin: Bool
    }

    private var stopPoints: [StopPoint] {
        var pts: [StopPoint] = []
        if let name = plan.originName, let lat = plan.originLat, let lon = plan.originLon {
            pts.append(StopPoint(id: "origin", label: name, coordinate: .init(latitude: lat, longitude: lon), isOrigin: true))
        }
        for s in plan.stops {
            if let lat = s.lat, let lon = s.lon {
                pts.append(StopPoint(id: "stop-\(s.index)", label: "\(s.index + 1). \(s.name)", coordinate: .init(latitude: lat, longitude: lon), isOrigin: false))
            }
        }
        return pts
    }

    private var routeCoordinates: [CLLocationCoordinate2D] {
        var coords = stopPoints.map(\.coordinate)
        if let first = stopPoints.first, first.isOrigin, plan.legs.count > max(1, plan.stops.count - 1) || plan.stops.count == 1 {
            coords.append(first.coordinate)  // the plan includes a way back
        }
        return coords
    }

    private var routeMap: some View {
        routeMapContent(interactive: false)
            .frame(height: 200)
            .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Button { mapExpanded = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.luneQuiet).padding(8)
                    .accessibilityLabel(Text("Expand map"))
            }
            .onTapGesture { mapExpanded = true }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Route map: \(stopPoints.map(\.label).joined(separator: ", "))"))
            .accessibilityAction { mapExpanded = true }
            .fullScreenCover(isPresented: $mapExpanded) {
                NavigationStack {
                    routeMapContent(interactive: true)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(plan.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { mapExpanded = false } } }
                }
            }
    }

    private func routeMapContent(interactive: Bool) -> some View {
        Map(initialPosition: .automatic, interactionModes: interactive ? .all : []) {
            if routeCoordinates.count > 1 {
                MapPolyline(coordinates: routeCoordinates, contourStyle: .geodesic)
                    .stroke(Lune.accent.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 5]))
            }
            ForEach(stopPoints) { p in
                Annotation(p.label, coordinate: p.coordinate) {
                    Image(systemName: p.isOrigin ? "house.fill" : "mappin")
                        .font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background((p.isOrigin ? Color.gray : Lune.coral).gradient, in: .circle)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .shadow(radius: 2, y: 1)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
    }

    // MARK: Legs

    private var legs: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(plan.legs) { leg in PlanLegView(leg: leg, budget: plan.budget) }
        }
    }

    // MARK: Stays

    private var stays: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(plan.stops) { stop in PlanStayView(stop: stop, budget: plan.budget) }
        }
    }

    // MARK: Weather

    private var weather: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(plan.stops.filter { !$0.weather.isEmpty }) { stop in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(stop.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Pill(text: stop.weatherIsClimate ? "Typical weather" : "Forecast",
                             systemImage: stop.weatherIsClimate ? "chart.line.uptrend.xyaxis" : "dot.radiowaves.up.forward",
                             tint: stop.weatherIsClimate ? .secondary : Lune.lagoon)
                    }
                    WeatherStrip(days: stop.weather, isClimate: stop.weatherIsClimate)
                    if stop.weatherIsClimate {
                        Text("Based on the same dates in past years — not a forecast.").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            Text("Weather data by Open-Meteo.com (CC BY 4.0)").font(.caption2).foregroundStyle(.tertiary)
        }
    }

    // MARK: Days

    private var dayByDay: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { showDays.toggle() }
            } label: {
                HStack {
                    Label("Day-by-day draft", systemImage: "calendar").font(.luneHeadline)
                    Spacer()
                    Text(plan.days.count == 1 ? String(localized: "1 day") : String(localized: "\(plan.days.count) days"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").rotationEffect(.degrees(showDays ? 180 : 0)).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showDays ? Text("Expanded") : Text("Collapsed"))
            if showDays {
                ForEach(plan.days) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ISO8601.parse(day.date).map(AIFormat.day) ?? day.date).font(.subheadline.weight(.bold))
                            .foregroundStyle(Lune.accent)
                        ForEach(day.events) { e in PlanDayEventRow(event: e) }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.03), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
                }
                Text("A draft from real places (OpenStreetMap, Wikipedia) and opening hours where mapped. Walking and transit times are estimates.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Sources

    @ViewBuilder private var sources: some View {
        if !plan.sources.isEmpty || !plan.errors.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    if !plan.sources.isEmpty {
                        Text("Data from: \(plan.sources.map(AIOffer.prettyProvider).joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(plan.errors) { e in
                        Label {
                            Text("\(e.provider.map(AIOffer.prettyProvider) ?? String(localized: "Provider")): \(e.message)")
                        } icon: { Image(systemName: "exclamationmark.circle").foregroundStyle(Lune.warning) }
                        .font(.caption)
                    }
                    if let at = plan.generatedAt {
                        Text("Researched \(at.formatted(.relative(presentation: .named)))").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding(.top, 6)
            } label: {
                Label(plan.errors.isEmpty ? "Sources" : "Sources and \(plan.errors.count) data issues", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(.primary)
        }
    }

    // MARK: Create

    private var createButton: some View {
        VStack(spacing: 8) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Lune.danger)
            }
            if let id = UUID(uuidString: createdTripID) {
                Button { appState.openTrip(id) } label: { Label("Open your trip", systemImage: "suitcase.fill") }
                    .buttonStyle(.lunePrimary(Lune.lagoon))
            } else {
                Button {
                    Task { await create() }
                } label: {
                    HStack {
                        if creating { ProgressView().tint(.white) }
                        Text(creating ? "Creating your trip…" : "Create this trip")
                    }
                }
                .buttonStyle(.lunePrimary)
                .disabled(creating || plan.stops.isEmpty)
                Text("Adds the stops, chosen options and day plan to a new trip you can edit. Nothing is booked.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .sensoryFeedback(.success, trigger: createdTripID)
    }

    private func create() async {
        creating = true
        error = nil
        defer { creating = false }
        do {
            let trip: Trip?
            if let job = ctx.jobID, let ref = plan.ref {
                let chosen = alternative.flatMap { id in plan.alternatives.first { $0.id == id && !$0.isBestValue }?.id }
                let bundle = try await AssistantAPI.acceptPlan(jobID: job, ref: ref, alternative: chosen)
                trip = SyncEngine.shared.importBundle(bundle, context: context)
            } else {
                // On-device answers have no server job: build the trip here from the plan and its artifacts.
                trip = AssistantPlanImporter.createTrip(from: plan, artifacts: ctx.artifacts, context: context)
            }
            guard let trip else { error = String(localized: "The trip couldn't be created."); return }
            createdTripID = trip.id.uuidString
            appState.show(String(localized: "Created “\(trip.title)”"), symbol: "suitcase.fill")
            try? await Task.sleep(for: .milliseconds(500))
            appState.openTrip(trip.id)
        } catch {
            self.error = AssistantRunner.describe(error)
        }
    }

    // MARK: Proposals

    /// Alternative combinations from the server; picking one changes what "Create this trip" uses.
    private var proposals: some View {
        VStack(spacing: 8) {
            ForEach(plan.alternatives) { alt in
                let selected = (alternative ?? plan.alternatives.first(where: \.isBestValue)?.id) == alt.id
                Button { alternative = alt.id } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Lune.accent : .secondary).font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(alt.label).font(.subheadline.weight(.semibold))
                            Text(alt.titles.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            if alt.overBudget {
                                Text("Over budget").font(.caption2.weight(.semibold)).foregroundStyle(Lune.warning)
                            } else if !alt.taxesPending.isEmpty {
                                Text("Taxes may be extra on \(alt.taxesPending.count) item(s)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(AIFormat.money(alt.subtotal, alt.currency)).font(.headline).monospacedDigit()
                            if let minutes = alt.travelMinutes, minutes > 0 {
                                Text("\(minutes / 60)h \(minutes % 60)m travel").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(10)
                    .background(selected ? Lune.accent.opacity(0.10) : Color.clear, in: .rect(cornerRadius: 12, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Text("Prices checked or reported by providers; transfers and taxes listed in the budget are not included.")
                .font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.luneHeadline).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

// MARK: - Legs and stays inside a plan

private struct PlanLegView: View {
    let leg: AIPlanLeg
    let budget: AIPlanBudget
    @Environment(\.aiContext) private var ctx
    @State private var showAlternatives = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(leg.from) → \(leg.to)").font(.subheadline.weight(.semibold))
                Spacer()
                Text([leg.date.map(AIFormat.day), leg.km.map { AIFormat.distance(km: $0) }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            chosen
            let alts = leg.alternativeRefs
            if !alts.isEmpty {
                let resolved = alts.compactMap { ctx.artifact($0) }
                if resolved.isEmpty {
                    Text(alts.count == 1 ? String(localized: "1 other option compared") : String(localized: "\(alts.count) other options compared"))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    DisclosureGroup(isExpanded: $showAlternatives) {
                        VStack(spacing: 10) {
                            ForEach(Array(resolved.prefix(6).enumerated()), id: \.offset) { _, art in artifactView(art, compact: true) }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("\(resolved.count) alternatives").font(.caption.weight(.semibold))
                    }
                    .tint(.primary)
                }
            }
            ForEach(leg.notes, id: \.self) { n in Text(n).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
    }

    @ViewBuilder private var chosen: some View {
        if let art = ctx.artifact(leg.choice) {
            artifactView(art, compact: false)
        } else if let item = budget.item(slot: "leg:\(leg.index)") {
            ChosenBudgetRow(item: item, symbol: "airplane")
        } else if leg.choice?.hasPrefix("transport:") == true {
            Label("Train or bus connection found (timetable from open data; fares on the operator's site)", systemImage: "tram.fill")
                .font(.caption).foregroundStyle(.secondary)
        } else if let choice = leg.choice, choice.hasPrefix("offer:") {
            Label("Flight search links — prices on the providers' sites", systemImage: "link").font(.caption).foregroundStyle(.secondary)
        } else {
            Label("No option found for this leg yet", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func artifactView(_ art: JSON, compact: Bool) -> some View {
        if art["kind"]?.string == "transport" {
            TransportItineraryRow(item: AITransport(art))
        } else if art["kind"]?.string == "offer" {
            let offer = AIOffer(art)
            if offer.isLinkOnly {
                LinkOnlyOffers(offers: [offer])
            } else {
                FlightOfferCard(offer: offer, showActions: !compact)
            }
        }
    }
}

private struct PlanStayView: View {
    let stop: AIPlanStop
    let budget: AIPlanBudget
    @Environment(\.aiContext) private var ctx
    @State private var showAlternatives = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(stop.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text([AIFormat.dateRange(stop.arrive, stop.depart), stop.nights.map { $0 == 1 ? String(localized: "1 night") : String(localized: "\($0) nights") }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let summary = stop.summary {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            if let art = ctx.artifact(stop.stayChoice) {
                StayOfferCard(offer: AIOffer(art))
            } else if let item = budget.item(slot: "stay:\(stop.index)") {
                ChosenBudgetRow(item: item, symbol: "bed.double.fill")
            } else {
                Label(stop.stayRefs.isEmpty ? String(localized: "No accommodation found yet")
                                            : String(localized: "No live hotel price yet — \(stop.stayRefs.count) options to check"),
                      systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            let alts = stop.stayRefs.filter { $0 != stop.stayChoice }.compactMap { ctx.artifact($0) }.map(AIOffer.init)
            let priced = alts.filter { !$0.isLinkOnly }
            if !priced.isEmpty {
                DisclosureGroup(isExpanded: $showAlternatives) {
                    VStack(spacing: 10) { ForEach(priced.prefix(5)) { StayOfferCard(offer: $0) } }.padding(.top, 6)
                } label: {
                    Text("\(priced.count) other stays").font(.caption.weight(.semibold))
                }
                .tint(.primary)
            }
            LinkOnlyOffers(offers: alts.filter(\.isLinkOnly))
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
    }
}

/// The chosen option of a slot, from the plan's budget (title, verified amount, verification level).
private struct ChosenBudgetRow: View {
    let item: AIBudgetItem
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.white).font(.caption.weight(.bold))
                .frame(width: 28, height: 28)
                .background((item.isTransport ? EventKind.flight.color : EventKind.stay.color).gradient, in: .rect(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Chosen").font(.caption2.weight(.bold)).textCase(.uppercase).foregroundStyle(.secondary)
                Text(item.title).font(.subheadline.weight(.semibold))
                if let level = item.level { EvidenceBadge(level: level) } else if let v = item.verification { VerificationBadge(verification: v) }
            }
            Spacer()
            AIPrice(amount: item.amount, currency: item.currency,
                    basis: item.taxesMayBeExtra ? String(localized: "taxes may be extra") : String(localized: "total"), font: .headline)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PlanDayEventRow: View {
    let event: AIPlanDayEvent
    @ScaledMetric(relativeTo: .caption) private var timeWidth: CGFloat = 42

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let mode = event.travelMode, let minutes = event.travelMinutes {
                Label("\(AIFormat.duration(minutes)) \(mode.replacingOccurrences(of: "_", with: " ")) · estimate", systemImage: mode.contains("walk") ? "figure.walk" : "tram")
                    .font(.caption2).foregroundStyle(.tertiary).padding(.leading, timeWidth + 20)
            }
            HStack(alignment: .top, spacing: 10) {
                Text(event.localTime ?? "").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: timeWidth, alignment: .trailing)
                CategoryIcon(kind: event.kind, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.subheadline.weight(.medium))
                    HStack(spacing: 6) {
                        if event.indoor == true { Text("Indoor").font(.caption2.weight(.semibold)).foregroundStyle(Lune.lagoon) }
                        if let notes = event.notes { Text(notes).font(.caption2).foregroundStyle(Lune.warning) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Local plan import (on-device mode)

/// Builds a trip from a researched plan on the device. Mirrors backend `plan_to_trip_payload`: chosen transport and
/// stays become "Selected" items with their verified prices; the day plan becomes "Idea" items.
enum AssistantPlanImporter {
    static func createTrip(from plan: AIPlan, artifacts: [String: JSON], context: ModelContext) -> Trip? {
        guard !plan.stops.isEmpty else { return nil }
        let trip = Trip(title: plan.title, startDate: plan.startDate, endDate: plan.endDate,
                        currency: plan.requestCurrency ?? Store.profile(in: context).currency,
                        pace: Pace(rawValue: plan.json["request"]?["pace"]?.string ?? "") ?? .balanced)
        trip.budgetTotal = plan.requestBudget
        trip.kindRaw = plan.json["request"]?["style"]?.string
        trip.originName = plan.originName
        trip.originLat = plan.originLat
        trip.originLon = plan.originLon
        trip.cover = plan.stops.lazy.compactMap(\.image).first
        context.insert(trip)

        let me = Traveler(name: Store.profile(in: context).displayName.isEmpty ? String(localized: "Me") : Store.profile(in: context).displayName,
                          emoji: Store.profile(in: context).emoji, isMe: true)
        context.insert(me)
        me.trip = trip
        for i in 1..<max(1, plan.adults ?? 1) {
            let t = Traveler(name: String(localized: "Traveller \(i + 1)"))
            context.insert(t)
            t.trip = trip
        }

        var stopIDs: [String: UUID] = [:]
        for s in plan.stops {
            let stop = Stop(name: s.name, position: s.index, lat: s.lat, lon: s.lon, countryCode: s.countryCode, timezone: s.timezone)
            stop.arriveDate = s.arrive
            stop.departDate = s.depart
            stop.image = s.image
            stop.summary = s.summary
            context.insert(stop)
            stop.trip = trip
            stopIDs[s.name] = stop.id
        }
        for leg in plan.legs {
            guard let art = leg.choice.flatMap({ artifacts[$0] }) else { continue }
            if art["kind"]?.string == "offer", art["category"]?.string == "flight", !AIOffer(art).isLinkOnly {
                _ = AssistantTripWriter.addFlight(AIOffer(art), to: trip, context: context)
            } else if art["kind"]?.string == "transport" {
                let t = AITransport(art)
                let e = TripEvent(kind: t.isRail ? .train : .transfer, title: "\(leg.from) → \(leg.to)",
                                  startAt: t.departure ?? leg.date, endAt: t.arrival, status: .proposal)
                e.durationMinutes = t.durationMinutes
                e.notes = ([String(localized: "Timetable from open data; fares not included.")] + [t.note].compactMap { $0 }).joined(separator: " ")
                if let url = t.bookingURL { e.links = [LinkRef(title: String(localized: "Fares & tickets"), url: url.absoluteString)] }
                context.insert(e)
                e.trip = trip
            }
        }
        for s in plan.stops {
            guard let art = s.stayChoice.flatMap({ artifacts[$0] }), !AIOffer(art).isLinkOnly else { continue }
            let e = AssistantTripWriter.addStay(AIOffer(art), to: trip, context: context)
            e.stopID = stopIDs[s.name]
            e.timezone = s.timezone
        }
        for day in plan.days {
            for d in day.events {
                let e = TripEvent(kind: d.kind, title: d.title, startAt: d.startAt, endAt: d.endAt,
                                  location: d.locationName.map { PlaceRef(name: $0, lat: d.lat, lon: d.lon) }, status: .proposal)
                e.durationMinutes = d.json["duration_minutes"]?.int
                e.indoor = d.indoor
                e.priority = d.json["priority"]?.int ?? 2
                e.flexibilityRaw = d.json["flexibility"]?.string ?? Flexibility.flexible.rawValue
                e.notes = d.notes ?? ""
                e.stopID = d.stop.flatMap { stopIDs[$0] }
                e.timezone = plan.stops.first { $0.name == d.stop }?.timezone
                context.insert(e)
                e.trip = trip
            }
        }
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        return trip
    }
}
