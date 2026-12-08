import SwiftData
import SwiftUI

/// Edit a trip's details: name, dates (optionally moving the whole plan with them), stops and nights, origin,
/// travellers, budget, pace, type and cover.
struct TripEditSheet: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    struct TravellerDraft: Identifiable, Hashable {
        var id = UUID()
        var existingID: UUID?
        var name: String
        var emoji: String
        var isMe = false
        var isChild = false
    }

    @State private var title = ""
    @State private var dateMode: TripDateMode = .open
    @State private var start = Calendar.current.startOfDay(for: .now)
    @State private var end = Calendar.current.startOfDay(for: .now)
    @State private var flexMonth = 1
    @State private var flexNights = 5
    @State private var moveItinerary = true
    @State private var stops: [StopDraft] = []
    @State private var origin: PickedPlace?
    @State private var travellers: [TravellerDraft] = []
    @State private var budgetOn = false
    @State private var budget: Double?
    @State private var currency = "EUR"
    @State private var pace: Pace = .balanced
    @State private var tripType: TripTypeOption?
    @State private var search: Search?
    @State private var addingTraveller = false
    @State private var newTravellerName = ""
    @State private var refreshingCover = false
    @State private var loaded = false
    @State private var stopsEditMode: EditMode = .inactive

    enum Search: String, Identifiable { case stop, origin; var id: String { rawValue } }

    private static let emojis = ["🙂", "😎", "🧳", "🌞", "🧭", "🎒", "🏄", "🧗", "📸", "🍷", "👶", "🧒", "👵", "🐶"]

    private var totalNights: Int { max(0, DayKey(start).days(to: DayKey(end))) }
    private var startShiftDays: Int? {
        guard dateMode == .exact, let old = trip.startDate else { return nil }
        let d = DayKey(old).days(to: DayKey(start))
        return d == 0 ? nil : d
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Trip name", text: $title)
                        .font(.headline)
                }
                TripDatesSection(mode: $dateMode, start: $start, end: $end, flexMonth: $flexMonth, flexNights: $flexNights)
                    .onChange(of: totalNights) { _, _ in rebalanceLast() }
                if let shift = startShiftDays, !trip.liveEvents.filter({ $0.startAt != nil }).isEmpty {
                    Section {
                        Toggle(isOn: $moveItinerary) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Move the plan with the dates")
                                Text(shift > 0 ? "Every scheduled item moves \(shift) days later." : "Every scheduled item moves \(-shift) days earlier.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                stopsSection
                Section("Travelling from") {
                    Button { search = .origin } label: {
                        Label(origin?.place.name ?? String(localized: "Add a starting point"), systemImage: "house.fill")
                    }
                    if origin != nil {
                        Button("Remove starting point", role: .destructive) { origin = nil }
                    }
                }
                travellersSection
                Section("Budget") {
                    Toggle("Set a budget", isOn: $budgetOn.animation())
                    if budgetOn {
                        TextField("Total budget", value: $budget, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                    }
                    Picker("Trip currency", selection: $currency) {
                        ForEach(CurrencyChoices.list(including: currency), id: \.self) { Text(CurrencyChoices.name($0)).tag($0) }
                    }
                }
                Section("Style") {
                    Picker("Pace", selection: $pace) {
                        ForEach(Pace.allCases) { p in Label(p.label, systemImage: p.symbol).tag(p) }
                    }
                    .pickerStyle(.segmented)
                    FlowLayout(spacing: 8) {
                        ForEach(TripTypeOption.allCases) { t in
                            ChoiceChip(title: t.label, symbol: t.symbol, isOn: tripType == t) { tripType = tripType == t ? nil : t }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Button {
                        Task { await refreshCover() }
                    } label: {
                        HStack {
                            Label("Use a photo of \(stops.first?.place.name ?? String(localized: "the first stop"))", systemImage: "photo")
                            if refreshingCover { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(stops.isEmpty || refreshingCover)
                    Button("Use the trip colour instead") {
                        trip.cover = ImageInfo(url: nil, kind: "none")
                        trip.coverImageData = nil
                        trip.touch("cover")
                        TripMutations.commit(trip, context: context, itinerary: false)
                        appState.show(String(localized: "Cover updated"), symbol: "paintpalette")
                    }
                } header: {
                    Text("Cover")
                } footer: {
                    Text("Photos come from Wikipedia and are credited on the cover.")
                }
            }
            .navigationTitle("Edit trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(item: $search) { which in
                PlaceSearchSheet(near: which == .stop ? stops.last?.place : nil) { picked in
                    switch which {
                    case .stop:
                        stops.append(StopDraft(place: picked.place, countryCode: picked.countryCode, timeZone: picked.timeZone))
                        rebalanceLast()
                    case .origin:
                        origin = picked
                    }
                }
            }
            .alert("Add traveller", isPresented: $addingTraveller) {
                TextField("Name", text: $newTravellerName)
                Button("Add") {
                    let n = newTravellerName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { travellers.append(TravellerDraft(name: n, emoji: "🙂")) }
                    newTravellerName = ""
                }
                Button("Cancel", role: .cancel) { newTravellerName = "" }
            }
            .onAppear(perform: load)
        }
    }

    // MARK: Sections

    private var stopsSection: some View {
        Section {
            ForEach($stops) { $stop in
                HStack {
                    Text(TripsUI.flag(stop.countryCode).ifEmptyPin).accessibilityHidden(true)
                    Text(stop.place.name).font(.body.weight(.medium))
                    Spacer()
                    if dateMode == .exact {
                        if stop.id == stops.last?.id {
                            Text("^[\(stop.nights) night](inflect: true)").foregroundStyle(.secondary).font(.subheadline)
                        } else {
                            Stepper(value: Binding(get: { stop.nights }, set: { v in
                                stop.nights = max(0, v)
                                rebalanceLast()
                            }), in: 0...max(0, totalNights)) {
                                Text("^[\(stop.nights) night](inflect: true)").font(.subheadline.monospacedDigit())
                            }
                            .fixedSize()
                        }
                    }
                }
            }
            .onMove { stops.move(fromOffsets: $0, toOffset: $1); rebalanceLast() }
            .onDelete { stops.remove(atOffsets: $0); rebalanceLast() }
            Button { search = .stop } label: { Label("Add a stop", systemImage: "plus.circle.fill") }
        } header: {
            HStack {
                Text("Stops")
                Spacer()
                if stops.count > 1 {
                    Button(stopsEditMode.isEditing ? "Done" : "Reorder") {
                        withAnimation { stopsEditMode = stopsEditMode.isEditing ? .inactive : .active }
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                }
            }
        } footer: {
            if dateMode == .exact, stops.count > 1 {
                Text("The last stop gets the remaining nights of the trip.")
            }
        }
        .environment(\.editMode, $stopsEditMode)
    }

    private var travellersSection: some View {
        Section("Travellers") {
            ForEach($travellers) { $t in
                HStack {
                    Menu {
                        ForEach(Self.emojis, id: \.self) { e in Button(e) { t.emoji = e } }
                    } label: {
                        Text(t.emoji).font(.title2)
                    }
                    .accessibilityLabel(Text("Change emoji for \(t.name)"))
                    TextField("Name", text: $t.name)
                    if t.isMe { Text("You").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    Toggle("Child", isOn: $t.isChild).labelsHidden().toggleStyle(.button).font(.caption)
                }
            }
            .onDelete { offsets in
                travellers.remove(atOffsets: IndexSet(offsets.filter { !travellers[$0].isMe }))
            }
            Button { addingTraveller = true } label: { Label("Add traveller", systemImage: "person.badge.plus") }
        }
    }

    // MARK: Load & save

    private func load() {
        guard !loaded else { return }
        loaded = true
        title = trip.title
        if let s = trip.startDate {
            dateMode = .exact
            start = s
            end = trip.endDate ?? s
        } else if trip.flexibleMonth != nil || trip.flexibleNights != nil {
            dateMode = .flexible
            flexMonth = trip.flexibleMonth ?? Calendar.current.component(.month, from: .now)
            flexNights = trip.flexibleNights ?? 5
        }
        stops = trip.liveStops.map {
            StopDraft(existingID: $0.id, place: PlaceRef(name: $0.name, lat: $0.lat, lon: $0.lon), countryCode: $0.countryCode,
                      timeZone: $0.timezone, nights: TripsUI.nights($0) ?? 0)
        }
        if stops.allSatisfy({ $0.nights == 0 }) { redistribute() } else { rebalanceLast() }
        if let name = trip.originName {
            origin = PickedPlace(place: PlaceRef(name: name, lat: trip.originLat, lon: trip.originLon))
        }
        travellers = trip.liveTravelers.map {
            TravellerDraft(existingID: $0.id, name: $0.name, emoji: $0.emoji, isMe: $0.isMe, isChild: $0.isChild)
        }
        budgetOn = trip.budgetTotal != nil
        budget = trip.budgetTotal
        currency = trip.currency
        pace = trip.pace
        tripType = trip.kindRaw.flatMap(TripTypeOption.init(rawValue:))
    }

    private func redistribute() {
        let split = ItineraryLogic.splitNights(totalNights, across: stops.count)
        for i in stops.indices { stops[i].nights = split[i] }
    }

    private func rebalanceLast() {
        guard !stops.isEmpty else { return }
        var used = 0
        for i in 0..<(stops.count - 1) {
            stops[i].nights = min(stops[i].nights, max(0, totalNights - used))
            used += stops[i].nights
        }
        stops[stops.count - 1].nights = max(0, totalNights - used)
    }

    private func save() {
        let newTitle = title.trimmingCharacters(in: .whitespaces)
        if newTitle != trip.title { trip.title = newTitle; trip.touch("title") }

        // Dates
        let oldStart = trip.startDate
        switch dateMode {
        case .exact:
            let s = Calendar.current.startOfDay(for: start), e = Calendar.current.startOfDay(for: max(start, end))
            if trip.startDate != s || trip.endDate != e {
                if moveItinerary, let shift = startShiftDays, oldStart != nil { shiftItinerary(by: shift) }
                trip.startDate = s
                trip.endDate = e
                trip.touch("startDate", "endDate")
            }
            trip.flexibleMonth = nil
            trip.flexibleNights = nil
        case .flexible:
            if trip.startDate != nil { trip.startDate = nil; trip.endDate = nil; trip.touch("startDate", "endDate") }
            trip.flexibleMonth = flexMonth
            trip.flexibleNights = flexNights
        case .open:
            if trip.startDate != nil { trip.startDate = nil; trip.endDate = nil; trip.touch("startDate", "endDate") }
            trip.flexibleMonth = nil
            trip.flexibleNights = nil
        }

        // Stops
        let existing = trip.liveStops
        var cursor = dateMode == .exact ? trip.startDate : nil
        var newStops: [Stop] = []
        for (i, draft) in stops.enumerated() {
            let stop: Stop
            if let id = draft.existingID, let s = existing.first(where: { $0.id == id }) {
                stop = s
            } else {
                stop = Stop(name: draft.place.name, position: i, lat: draft.place.lat, lon: draft.place.lon,
                            countryCode: draft.countryCode, timezone: draft.timeZone)
                stop.trip = trip
                context.insert(stop)
                newStops.append(stop)
            }
            if stop.position != i { stop.position = i; stop.touch("position") }
            var arrive: Date?, depart: Date?
            if let c = cursor {
                arrive = c
                let d = Calendar.current.date(byAdding: .day, value: draft.nights, to: c) ?? c
                depart = i == stops.count - 1 ? trip.endDate : d
                cursor = d
            }
            if stop.arriveDate != arrive || stop.departDate != depart {
                stop.arriveDate = arrive
                stop.departDate = depart
                stop.touch("dates")
            }
        }
        for s in existing where !stops.contains(where: { $0.existingID == s.id }) { s.remove(from: context) }

        // Origin
        if trip.originName != origin?.place.name || trip.originLat != origin?.place.lat {
            trip.originName = origin?.place.name
            trip.originLat = origin?.place.lat
            trip.originLon = origin?.place.lon
            trip.touch("origin")
        }

        // Travellers
        let liveTravellers = trip.liveTravelers
        for draft in travellers {
            let name = draft.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            if let id = draft.existingID, let t = liveTravellers.first(where: { $0.id == id }) {
                if t.name != name { t.name = name; t.touch("name") }
                if t.emoji != draft.emoji { t.emoji = draft.emoji }
                if t.isChild != draft.isChild { t.isChild = draft.isChild; t.touch("isChild") }
            } else {
                let t = Traveler(name: name, emoji: draft.emoji)
                t.isChild = draft.isChild
                t.trip = trip
                context.insert(t)
            }
        }
        for t in liveTravellers where !t.isMe && !travellers.contains(where: { $0.existingID == t.id }) { t.remove(from: context) }

        // Budget & style
        let newBudget = budgetOn ? budget.flatMap { $0 > 0 ? $0 : nil } : nil
        if trip.budgetTotal != newBudget { trip.budgetTotal = newBudget; trip.touch("budgetTotal") }
        if trip.currency != currency { trip.currency = currency; trip.touch("currency") }
        if trip.pace != pace { trip.pace = pace }
        if trip.kindRaw != tripType?.rawValue { trip.kindRaw = tripType?.rawValue; trip.touch("kind") }

        TripMutations.commit(trip, context: context)
        enrich(newStops)
        appState.show(String(localized: "Trip updated"))
        dismiss()
    }

    private func shiftItinerary(by days: Int) {
        let cal = Calendar.current
        for e in trip.liveEvents {
            guard let s = e.startAt else { continue }
            let tzCal = DayKey.calendar(e.timeZone)
            let ns = tzCal.date(byAdding: .day, value: days, to: s) ?? s
            let ne = e.endAt.flatMap { tzCal.date(byAdding: .day, value: days, to: $0) }
            e.startAt = ns
            e.endAt = ne
            e.touch("time")
        }
        for t in trip.liveTravelers where t.arriveDate != nil || t.departDate != nil {
            t.arriveDate = t.arriveDate.flatMap { cal.date(byAdding: .day, value: days, to: $0) }
            t.departDate = t.departDate.flatMap { cal.date(byAdding: .day, value: days, to: $0) }
            t.touch("dates")
        }
    }

    private func enrich(_ stops: [Stop]) {
        let context = self.context
        Task {
            for stop in stops {
                if stop.timezone == nil || stop.countryCode == nil, let lat = stop.lat, let lon = stop.lon {
                    let d = await PlaceSearchMapping.details(lat: lat, lon: lon)
                    if stop.timezone == nil, let tz = d.timeZone { stop.timezone = tz; stop.touch("timezone") }
                    if stop.countryCode == nil, let cc = d.countryCode { stop.countryCode = cc; stop.touch("countryCode") }
                }
                if stop.image == nil, let image = await DestinationInfoService.shared.info(for: stop.name)?.image {
                    stop.image = image
                    stop.touch("image")
                }
            }
            context.saveQuietly()
            SyncEngine.shared.schedule(context)
        }
    }

    private func refreshCover() async {
        guard let name = stops.first?.place.name else { return }
        refreshingCover = true
        defer { refreshingCover = false }
        if let image = await DestinationInfoService.shared.info(for: name)?.image {
            trip.cover = image
            trip.coverImageData = nil
            trip.touch("cover")
            TripMutations.commit(trip, context: context, itinerary: false)
        } else {
            appState.show(String(localized: "No photo found for \(name)."), symbol: "photo", error: true)
        }
    }
}

private extension String {
    var ifEmptyPin: String { isEmpty ? "📍" : self }
}
