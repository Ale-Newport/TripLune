import SwiftData
import SwiftUI

struct TripOverviewView: View {
    let trip: Trip
    @Environment(TripSelection.self) private var selection
    @Environment(TripWeather.self) private var weather
    @Environment(\.modelContext) private var context
    @State private var addingEvent = false
    @State private var editingNotes = false
    @State private var editingTrip = false
    @State private var showChecklist = false
    @State private var showCollaboration = false

    private var conflicts: [ItineraryLogic.Conflict] { TripsUI.conflicts(trip) }

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: Lune.Space.l) {
                TripHero(trip: trip)
                cards
                    .padding(.horizontal, Lune.Space.l)
            }
            .padding(.bottom, Lune.Space.xxl)
        }
        .ignoresSafeArea(edges: .top)
        .luneScreenBackground()
        .sheet(isPresented: $addingEvent) { EventEditorView(trip: trip, defaultDay: defaultNewDay) }
        .sheet(isPresented: $editingNotes) { TripNotesEditor(trip: trip) }
        .sheet(isPresented: $editingTrip) { TripEditSheet(trip: trip) }
        .sheet(isPresented: $showCollaboration) { TripCollaborationView(trip: trip) }
        .navigationDestination(isPresented: $showChecklist) { ChecklistView(trip: trip, list: "packing") }
    }

    @ViewBuilder
    private var cards: some View {
        let conflicts = self.conflicts
        VStack(spacing: Lune.Space.l) {
            if !conflicts.isEmpty {
                ConflictsBanner(conflicts: conflicts) { c in reveal(c) }
            }
            NextUpCard(trip: trip, onOpen: { e in selection.show(e, in: .plan) }, onAdd: { addingEvent = true })
            if !trip.liveStops.isEmpty { stopsStrip }
            BudgetGlance(trip: trip, onOpenMoney: { selection.section = .money }, onSetBudget: { editingTrip = true })
            HStack(alignment: .top, spacing: Lune.Space.m) {
                ChecklistGlance(trip: trip, onOpen: { showChecklist = true })
                TravellersGlance(trip: trip, onInvite: { showCollaboration = true })
            }
            NotesCard(trip: trip, onEdit: { editingNotes = true })
        }
    }

    private func reveal(_ c: ItineraryLogic.Conflict) {
        guard let id = c.eventIDs.first, let e = trip.liveEvents.first(where: { $0.id == id }) else { return }
        selection.show(e, in: .plan)
    }

    private var defaultNewDay: Date? {
        guard let s = trip.startDate else { return nil }
        return max(s, Calendar.current.startOfDay(for: .now))
    }

    private var stopsStrip: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            SectionHeader(title: trip.liveStops.count == 1 ? "Destination" : "Route",
                          subtitle: trip.liveStops.count > 1 ? "^[\(trip.liveStops.count) stop](inflect: true)" : nil,
                          action: ("Map", { selection.section = .map }))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Lune.Space.m) {
                    if let origin = trip.originName {
                        OriginChip(name: origin)
                    }
                    ForEach(trip.liveStops) { stop in
                        Button {
                            if let a = stop.arriveDate { selection.revealDay = DayKey(a) }
                            selection.planMode = .list
                            selection.section = .plan
                        } label: {
                            StopCard(stop: stop, trip: trip)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Hero

private struct TripHero: View {
    let trip: Trip

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 200)
            HStack {
                if let label = trip.variantLabel {
                    Pill(text: LocalizedStringKey(label), systemImage: "square.on.square", tint: .white)
                }
                Spacer()
                if trip.coverImageData == nil { ImageCredit(image: TripsUI.cover(for: trip)) }
            }
            Text(trip.title)
                .font(.display(38))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                .accessibilityAddTraits(.isHeader)
            Text(TripsUI.datesText(trip))
                .font(.headline)
                .foregroundStyle(.white.opacity(0.92))
            HStack(alignment: .bottom) {
                status
                Spacer()
                TravellerFaces(travelers: trip.liveTravelers)
            }
            .padding(.top, 4)
        }
        .padding(Lune.Space.l)
        .padding(.bottom, Lune.Space.s)
        .frame(maxWidth: .infinity, minHeight: 400, alignment: .bottomLeading)
        .background {
            TripCoverView(trip: trip)
                .overlay(Lune.imageScrim)
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom).frame(height: 160)
                }
        }
        .clipped()
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var status: some View {
        switch trip.phase() {
        case .upcoming:
            if let s = trip.startDate { CountdownView(target: s).foregroundStyle(.white) }
        case .active:
            if let d = TripsUI.dayOfTrip(trip) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Day").font(.subheadline.weight(.semibold))
                    Text("\(d.day)").font(.display(44)).monospacedDigit()
                    Text("of \(d.of)").font(.subheadline.weight(.semibold))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Day \(d.day) of \(d.of)"))
            }
        case .past:
            Label("Trip completed", systemImage: "flag.checkered").font(.subheadline.weight(.semibold))
        case .undated:
            Label("No dates yet", systemImage: "calendar.badge.questionmark").font(.subheadline.weight(.semibold))
        }
    }
}

// MARK: - Next up

private struct NextUpCard: View {
    let trip: Trip
    let onOpen: (TripEvent) -> Void
    let onAdd: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let now = ctx.date
            let next = trip.liveEvents.first { e in
                guard e.status != .cancelled, e.kind != .note, let end = e.effectiveEnd else { return false }
                return end > now && !(e.kind == .stay && (e.startAt ?? now) < now)
            }
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                HStack {
                    Text(next.map { ($0.startAt ?? now) <= now ? "Happening now" : "Next up" } ?? "Next up")
                        .font(.luneTitle3)
                    Spacer()
                }
                if let e = next {
                    Button { onOpen(e) } label: {
                        HStack(spacing: Lune.Space.m) {
                            CategoryIcon(kind: e.kind, size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(e.title).font(.headline).multilineTextAlignment(.leading)
                                if let s = e.startAt {
                                    Text(whenText(s, e: e, now: now)).font(.subheadline).foregroundStyle(.secondary)
                                }
                                if let place = e.location?.name, place != e.title {
                                    Label(place, systemImage: "mappin").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            StatusBadge(status: e.status)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(Text("Shows it in the plan"))
                    if let place = e.location, place.hasCoordinate {
                        Button { TripsUI.openInMaps(place, directions: true) } label: {
                            Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                } else {
                    Text(trip.liveEvents.isEmpty ? "Nothing planned yet. Add flights, stays and ideas as you go." : "Nothing else coming up.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if TripsUI.canEdit(trip) {
                        Button(action: onAdd) { Label("Add to the plan", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold)) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .luneCard()
        }
    }

    private func whenText(_ s: Date, e: TripEvent, now: Date) -> String {
        let time = TripsUI.timeText(e) ?? ""
        if Calendar.current.isDateInToday(s) { return String(localized: "Today · \(time)") }
        if Calendar.current.isDateInTomorrow(s) { return String(localized: "Tomorrow · \(time)") }
        return s.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · " + time
    }
}

// MARK: - Stops

private struct OriginChip: View {
    let name: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "house.fill").font(.title3).foregroundStyle(Lune.accent)
            Text(name).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
            Text("Start").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: 84)
        .frame(maxHeight: .infinity)
        .luneCard(padding: Lune.Space.s, radius: Lune.Radius.m)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Starting from \(name)"))
    }
}

private struct StopCard: View {
    let stop: Stop
    let trip: Trip
    @Environment(TripWeather.self) private var weather

    private var image: ImageInfo? {
        if let i = stop.image, i.url != nil { return i }
        return DestinationInfoService.shared.cached(stop.name)?.image
    }

    private var weatherDay: DayKey {
        let today = DayKey(.now)
        guard let a = stop.arriveDate else { return today }
        let arrive = DayKey(a)
        if let d = stop.departDate, arrive <= today, today <= DayKey(d) { return today }
        return arrive
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let url = (image?.thumbURL ?? image?.url).flatMap(URL.init(string:)) {
                        RemoteImage(url: url)
                    } else {
                        TripsUI.gradient(hue: trip.themeHue)
                    }
                }
                .frame(width: 180, height: 104)
                .clipped()
                Text("\(stop.position + 1)")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .glassEffect(.regular.tint(TripsUI.tint(hue: trip.themeHue).opacity(0.5)), in: .circle)
                    .padding(8)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(TripsUI.flag(stop.countryCode)) \(stop.name)").font(.headline).lineLimit(1)
                if let a = stop.arriveDate {
                    Text(stayText(a)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                weatherRow
            }
            .padding(Lune.Space.m)
        }
        .frame(width: 180)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Shows these days in the plan"))
        .task(id: stop.name) { if image == nil { _ = await DestinationInfoService.shared.info(for: stop.name) } }
    }

    private func stayText(_ a: Date) -> String {
        let n = TripsUI.nights(stop) ?? 0
        let nights = n == 0 ? String(localized: "Day visit") : Plural.nights(n)
        return nights + " · " + TripsUI.dateRange(a, stop.departDate)
    }

    @ViewBuilder
    private var weatherRow: some View {
        if let w = weather.day(weatherDay, stop: stop) {
            HStack(spacing: 6) {
                Image(systemName: WeatherSymbol.name(for: w.weather.weatherCode))
                    .symbolRenderingMode(.multicolor)
                if let hi = w.weather.tempMax, let lo = w.weather.tempMin {
                    Text("\(Int(hi.rounded()))° / \(Int(lo.rounded()))°").monospacedDigit()
                }
                Text(w.source.label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: .capsule)
            }
            .font(.caption)
        } else if trip.phase() != .past, let a = stop.arriveDate, a.timeIntervalSinceNow > 15 * 86400 {
            Text("Forecast about 2 weeks before").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Budget

private struct BudgetGlance: View {
    let trip: Trip
    let onOpenMoney: () -> Void
    let onSetBudget: () -> Void

    struct Totals {
        var confirmed = 0.0
        var toBook = 0.0
        var ideas = 0.0
        var unconverted = 0
        var converted = false
        var priced = 0
        var total: Double { confirmed + toBook + ideas }
    }

    private var totals: Totals {
        var t = Totals()
        for e in trip.liveEvents where e.status != .cancelled {
            guard let amount = e.priceAmount else { continue }
            let from = e.priceCurrency ?? trip.currency
            let value: Double
            if from == trip.currency { value = amount }
            else if let v = CurrencyService.shared.convertCached(amount, from: from, to: trip.currency) { value = v; t.converted = true }
            else { t.unconverted += 1; continue }
            t.priced += 1
            switch e.status {
            case .confirmed: t.confirmed += value
            case .proposal: t.ideas += value
            default: t.toBook += value
            }
        }
        return t
    }

    var body: some View {
        let t = totals
        let budget = trip.budgetTotal
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Budget", action: ("Money", onOpenMoney))
            if t.priced == 0, budget == nil {
                Text("Add prices to flights, stays and plans to see how the trip adds up.").font(.subheadline).foregroundStyle(.secondary)
                if TripsUI.canEdit(trip) {
                    Button("Set a budget", action: onSetBudget).font(.subheadline.weight(.semibold))
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.total, format: .currency(code: trip.currency).precision(.fractionLength(0)))
                            .font(.display(28)).monospacedDigit()
                        Text("planned").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let budget {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(budget, format: .currency(code: trip.currency).precision(.fractionLength(0)))
                                .font(.headline).monospacedDigit()
                            Text(t.total > budget ? "over budget" : "budget")
                                .font(.caption.weight(t.total > budget ? .bold : .regular))
                                .foregroundStyle(t.total > budget ? Lune.coral : .secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                BudgetBar(totals: t, budget: budget)
                HStack(spacing: Lune.Space.m) {
                    legend(color: Lune.lagoon, title: "Confirmed", value: t.confirmed)
                    legend(color: Lune.gold, title: "To book", value: t.toBook)
                    legend(color: .secondary, title: "Ideas", value: t.ideas)
                }
                if t.converted || t.unconverted > 0 {
                    Text(t.unconverted > 0
                         ? "Some prices are in other currencies without a saved exchange rate (\(t.unconverted)); they're not included."
                         : "Prices in other currencies are converted with the latest saved ECB rates.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard()
        .task { _ = try? await CurrencyService.shared.rates(base: trip.currency) }
    }

    private func legend(color: Color, title: LocalizedStringKey, value: Double) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(value, format: .currency(code: trip.currency).precision(.fractionLength(0))).font(.caption.weight(.semibold)).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BudgetBar: View {
    let totals: BudgetGlance.Totals
    let budget: Double?

    var body: some View {
        GeometryReader { geo in
            let scale = max(budget ?? 0, totals.total, 1)
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                HStack(spacing: 2) {
                    segment(Lune.lagoon, totals.confirmed / scale * w)
                    segment(Lune.gold, totals.toBook / scale * w)
                    segment(Color.secondary.opacity(0.5), totals.ideas / scale * w)
                }
                .clipShape(.capsule)
                if let budget, totals.total > budget {
                    Rectangle().fill(Lune.coral).frame(width: 2).offset(x: budget / scale * w)
                }
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    private func segment(_ color: Color, _ width: Double) -> some View {
        Rectangle().fill(color).frame(width: max(0, width))
    }
}

// MARK: - Checklist, travellers, notes

private struct ChecklistGlance: View {
    let trip: Trip
    let onOpen: () -> Void

    var body: some View {
        let items = trip.checklist.filter { $0.listRaw == "packing" }
        let done = items.filter(\.isDone).count
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Packing", systemImage: "suitcase.fill").font(.headline).foregroundStyle(Lune.accent)
                if items.isEmpty {
                    Text("Start a packing list").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("\(done) of \(items.count)").font(.display(24)).monospacedDigit()
                    ProgressView(value: Double(done), total: Double(max(items.count, 1))).tint(Lune.lagoon)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(items.isEmpty ? "Packing list, empty" : "Packing list, \(done) of \(items.count) packed"))
    }
}

private struct TravellersGlance: View {
    let trip: Trip
    let onInvite: () -> Void

    var body: some View {
        Button(action: onInvite) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Travellers", systemImage: "person.2.fill").font(.headline).foregroundStyle(Lune.coral)
                if trip.liveTravelers.isEmpty {
                    Text("Add who's coming").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(trip.liveTravelers.map { "\($0.emoji) \($0.isMe ? String(localized: "You") : $0.name)" }.joined(separator: "\n"))
                        .font(.subheadline)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Text(trip.isShared ? "Shared" : "Invite to plan together").font(.caption.weight(.semibold)).foregroundStyle(Lune.accent)
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
    }
}

private struct NotesCard: View {
    let trip: Trip
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            SectionHeader(title: "Notes", action: TripsUI.canEdit(trip) ? ("Edit", onEdit) : nil)
            if trip.notes.isEmpty {
                Text("Door codes, ideas, things to remember…").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(trip.notes).font(.body).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard()
    }
}

struct TripNotesEditor: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .padding(.horizontal)
                .navigationTitle("Notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if text != trip.notes {
                                trip.notes = text
                                trip.touch("notes")
                                TripMutations.commit(trip, context: context, itinerary: false)
                            }
                            dismiss()
                        }
                    }
                }
                .onAppear { text = trip.notes }
        }
    }
}
