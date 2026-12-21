import SwiftData
import SwiftUI

struct NewTripPrefill: Hashable {
    var title: String? = nil
    var destination: PlaceRef? = nil
    var countryCode: String? = nil
    var start: Date? = nil
    var end: Date? = nil
}

enum TripDateMode: String, CaseIterable, Identifiable {
    case exact, flexible, open
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self { case .exact: "Exact dates"; case .flexible: "Flexible"; case .open: "Not sure yet" }
    }
}

struct StopDraft: Identifiable, Hashable {
    var id = UUID()
    var existingID: UUID?
    var place: PlaceRef
    var countryCode: String?
    var timeZone: String?
    var nights = 0
}

enum TripTypeOption: String, CaseIterable, Identifiable {
    case city_break, beach, nature, road_trip, culture, food, adventure, family, romantic, ski, wellness, business
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .city_break: "City break"; case .beach: "Beach"; case .nature: "Nature"; case .road_trip: "Road trip"
        case .culture: "Culture"; case .food: "Food"; case .adventure: "Adventure"; case .family: "Family"
        case .romantic: "Romantic"; case .ski: "Snow"; case .wellness: "Wellness"; case .business: "Work"
        }
    }
    var symbol: String {
        switch self {
        case .city_break: "building.2.fill"; case .beach: "beach.umbrella.fill"; case .nature: "leaf.fill"
        case .road_trip: "car.fill"; case .culture: "building.columns.fill"; case .food: "fork.knife"
        case .adventure: "figure.hiking"; case .family: "figure.2.and.child.holdinghands"; case .romantic: "heart.fill"
        case .ski: "snowflake"; case .wellness: "sparkles"; case .business: "briefcase.fill"
        }
    }
}

enum CurrencyChoices {
    static let common = ["EUR", "USD", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "MXN", "BRL", "ARS", "CLP", "COP", "PEN",
                         "SEK", "NOK", "DKK", "ISK", "PLN", "CZK", "HUF", "RON", "TRY", "MAD", "EGP", "ZAR", "AED", "INR",
                         "THB", "VND", "IDR", "MYR", "SGD", "HKD", "CNY", "KRW", "TWD", "PHP"]

    static func list(including extra: String...) -> [String] {
        var out = common
        for c in extra where !c.isEmpty && !out.contains(c) { out.insert(c, at: 0) }
        return out
    }

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code).map { "\(code) · \($0)" } ?? code
    }
}

/// Create a trip in a few taps. Only a destination is required; everything else is optional and editable later.
struct NewTripView: View {
    var prefill: NewTripPrefill? = nil
    var onCreated: ((Trip) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Query private var profiles: [TravelerProfile]

    @State private var title = ""
    @State private var stops: [StopDraft] = []
    @State private var dateMode: TripDateMode = .open
    @State private var start = Calendar.current.startOfDay(for: .now.addingTimeInterval(86400 * 30))
    @State private var end = Calendar.current.startOfDay(for: .now.addingTimeInterval(86400 * 34))
    @State private var flexMonth = Calendar.current.component(.month, from: .now) % 12 + 1
    @State private var flexNights = 5
    @State private var origin: PickedPlace?
    @State private var differentReturn = false
    @State private var returnPlace: PickedPlace?
    @State private var includeMe = true
    @State private var companions: Set<UUID> = []
    @State private var extraTravellers: [CompanionRef] = []
    @State private var budgetOn = false
    @State private var budget: Double?
    @State private var currency = "EUR"
    @State private var pace: Pace = .balanced
    @State private var tripType: TripTypeOption?
    @State private var search: SearchTarget?
    @State private var addingTraveller = false
    @State private var newTravellerName = ""
    @State private var destinationsEditMode: EditMode = .inactive
    @State private var didLoad = false
    @State private var created = 0

    enum SearchTarget: String, Identifiable {
        case destination, origin, returnCity
        var id: String { rawValue }
    }

    private var profile: TravelerProfile? { profiles.first }
    private var totalNights: Int { max(0, DayKey(start).days(to: DayKey(end))) }
    private var autoTitle: String {
        stops.isEmpty ? String(localized: "My next trip") : stops.map(\.place.name).formatted(.list(type: .and))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DestinationHeroCard(stops: stops, title: title.isEmpty ? autoTitle : title) { search = .destination }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                destinationsSection
                Section {
                    TextField("Trip name", text: $title, prompt: Text(autoTitle))
                        .font(.headline)
                        .submitLabel(.done)
                } header: {
                    Text("Name")
                } footer: {
                    Text("Leave it empty to name the trip after its destinations.")
                }
                TripDatesSection(mode: $dateMode, start: $start, end: $end, flexMonth: $flexMonth, flexNights: $flexNights)
                    .onChange(of: totalNights) { _, _ in redistributeNights() }
                    .onChange(of: dateMode) { _, _ in redistributeNights() }
                originSection
                travellersSection
                budgetSection
                styleSection
                Section {
                    Button(action: create) {
                        Label("Create trip", systemImage: "sparkles")
                    }
                    .buttonStyle(.lunePrimary(Lune.coral))
                    .disabled(stops.isEmpty)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    Text(stops.isEmpty ? "Add at least one destination to create the trip." : "You can change everything later.")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("New trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create).disabled(stops.isEmpty)
                }
            }
            .sheet(item: $search) { target in
                PlaceSearchSheet(near: target == .destination ? nil : origin?.place,
                                 prompt: target == .destination ? "Where are you going?" : "City or address") { picked in
                    switch target {
                    case .destination:
                        withAnimation(.spring(duration: 0.4)) { stops.append(StopDraft(place: picked.place, countryCode: picked.countryCode, timeZone: picked.timeZone)) }
                        redistributeNights()
                    case .origin: origin = picked
                    case .returnCity: returnPlace = picked
                    }
                }
            }
            .alert("Add traveller", isPresented: $addingTraveller) {
                TextField("Name", text: $newTravellerName)
                Button("Add") {
                    let name = newTravellerName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { extraTravellers.append(CompanionRef(name: name, emoji: "🙂")) }
                    newTravellerName = ""
                }
                Button("Cancel", role: .cancel) { newTravellerName = "" }
            }
            .sensoryFeedback(.success, trigger: created)
            .onAppear(perform: load)
        }
    }

    // MARK: Sections

    private var destinationsSection: some View {
        Section {
            ForEach($stops) { $stop in
                HStack(spacing: 12) {
                    Text(TripsUI.flag(stop.countryCode).isEmpty ? "📍" : TripsUI.flag(stop.countryCode))
                        .font(.title2)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.place.name).font(.body.weight(.semibold))
                        if let address = stop.place.address { Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    if dateMode == .exact, stops.count > 1 {
                        nightsControl(for: $stop)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .onMove { from, to in
                stops.move(fromOffsets: from, toOffset: to)
                redistributeNights()
            }
            .onDelete { offsets in
                stops.remove(atOffsets: offsets)
                redistributeNights()
            }
            Button {
                search = .destination
            } label: {
                Label(stops.isEmpty ? "Add a destination" : "Add another stop", systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
            }
        } header: {
            HStack {
                Text("Destinations")
                Spacer()
                if stops.count > 1 {
                    Button(destinationsEditMode.isEditing ? "Done" : "Reorder") {
                        withAnimation { destinationsEditMode = destinationsEditMode.isEditing ? .inactive : .active }
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                }
            }
        } footer: {
            if dateMode == .exact, stops.count > 1 {
                Text("\(totalNights) nights split across \(stops.count) stops. The last stop gets the remaining nights.")
            }
        }
        .environment(\.editMode, $destinationsEditMode)
    }

    @ViewBuilder
    private func nightsControl(for stop: Binding<StopDraft>) -> some View {
        let isLast = stop.wrappedValue.id == stops.last?.id
        if isLast {
            Text("^[\(stop.wrappedValue.nights) night](inflect: true)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        } else {
            Stepper(value: Binding(get: { stop.wrappedValue.nights }, set: { setNights($0, for: stop.wrappedValue.id) }),
                    in: 0...max(0, totalNights)) {
                Text("^[\(stop.wrappedValue.nights) night](inflect: true)")
                    .font(.subheadline.monospacedDigit())
            }
            .fixedSize()
        }
    }

    private var originSection: some View {
        Section("Travelling from") {
            Button { search = .origin } label: {
                HStack {
                    Label(origin?.place.name ?? String(localized: "Add a starting point"), systemImage: "house.fill")
                    Spacer()
                    if origin != nil { Text("Change").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Toggle("Return to a different city", isOn: $differentReturn.animation())
            if differentReturn {
                Button { search = .returnCity } label: {
                    Label(returnPlace?.place.name ?? String(localized: "Choose return city"), systemImage: "arrow.uturn.backward.circle.fill")
                }
            }
        }
    }

    private var travellersSection: some View {
        Section {
            FlowLayout(spacing: 8) {
                ChoiceChip(title: LocalizedStringKey(meLabel), isOn: includeMe) { includeMe.toggle() }
                ForEach(profile?.companions ?? []) { c in
                    ChoiceChip(title: LocalizedStringKey("\(c.emoji) \(c.name)"), isOn: companions.contains(c.id)) {
                        if companions.contains(c.id) { companions.remove(c.id) } else { companions.insert(c.id) }
                    }
                }
                ForEach(extraTravellers) { c in
                    ChoiceChip(title: LocalizedStringKey("\(c.emoji) \(c.name)"), symbol: "xmark", isOn: true) {
                        extraTravellers.removeAll { $0.id == c.id }
                    }
                    .accessibilityHint(Text("Removes this traveller"))
                }
                Button { addingTraveller = true } label: {
                    Label("Add", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Who's going")
        }
    }

    private var meLabel: String {
        let name = profile?.displayName.isEmpty == false ? profile!.displayName : String(localized: "Me")
        return "\(profile?.emoji ?? "🧳") \(name)"
    }

    private var budgetSection: some View {
        Section {
            Toggle("Set a budget", isOn: $budgetOn.animation())
            if budgetOn {
                HStack {
                    TextField("Total budget", value: $budget, format: .number.precision(.fractionLength(0...2)))
                        .keyboardType(.decimalPad)
                    Picker("Currency", selection: $currency) {
                        ForEach(CurrencyChoices.list(including: currency, profile?.currency ?? ""), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        } header: {
            Text("Budget")
        } footer: {
            if budgetOn { Text("For the whole trip and every traveller. TripLune compares it with the prices you add.") }
        }
    }

    private var styleSection: some View {
        Section("Style") {
            Picker("Pace", selection: $pace) {
                ForEach(Pace.allCases) { p in Label(p.label, systemImage: p.symbol).tag(p) }
            }
            .pickerStyle(.segmented)
            FlowLayout(spacing: 8) {
                ForEach(TripTypeOption.allCases) { t in
                    ChoiceChip(title: t.label, symbol: t.symbol, isOn: tripType == t) {
                        tripType = tripType == t ? nil : t
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Logic

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let p = profile {
            currency = p.currency
            pace = p.pace
            if let home = p.homeCity, !home.isEmpty {
                origin = PickedPlace(place: PlaceRef(name: home, lat: p.homeLat, lon: p.homeLon), countryCode: nil, timeZone: nil)
            }
        }
        guard let prefill else { return }
        if let t = prefill.title { title = t }
        if let d = prefill.destination { stops = [StopDraft(place: d, countryCode: prefill.countryCode)] }
        if let s = prefill.start {
            dateMode = .exact
            start = Calendar.current.startOfDay(for: s)
            end = Calendar.current.startOfDay(for: prefill.end ?? s.addingTimeInterval(4 * 86400))
            if end < start { end = start }
        }
        redistributeNights()
    }

    private func redistributeNights() {
        let split = ItineraryLogic.splitNights(totalNights, across: stops.count)
        for i in stops.indices { stops[i].nights = split[i] }
    }

    private func setNights(_ value: Int, for id: UUID) {
        guard let idx = stops.firstIndex(where: { $0.id == id }), idx < stops.count - 1 else { return }
        stops[idx].nights = max(0, value)
        let usedBefore = stops[..<(stops.count - 1)].reduce(0) { $0 + $1.nights }
        if usedBefore > totalNights { stops[idx].nights -= usedBefore - totalNights }
        stops[stops.count - 1].nights = max(0, totalNights - stops[..<(stops.count - 1)].reduce(0) { $0 + $1.nights })
    }

    private func create() {
        guard !stops.isEmpty else { return }
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? autoTitle : title.trimmingCharacters(in: .whitespaces)
        let trip = Trip(title: name, currency: currency, pace: pace)
        switch dateMode {
        case .exact:
            trip.startDate = Calendar.current.startOfDay(for: start)
            trip.endDate = Calendar.current.startOfDay(for: max(start, end))
        case .flexible:
            trip.flexibleMonth = flexMonth
            trip.flexibleNights = flexNights
        case .open:
            break
        }
        trip.kindRaw = tripType?.rawValue
        trip.statusRaw = TripStatus.planning.rawValue
        if let origin {
            trip.originName = origin.place.name
            trip.originLat = origin.place.lat
            trip.originLon = origin.place.lon
        }
        if budgetOn, let budget, budget > 0 { trip.budgetTotal = budget }
        context.insert(trip)

        var cursor = trip.startDate
        var createdStops: [Stop] = []
        for (i, draft) in stops.enumerated() {
            let stop = Stop(name: draft.place.name, position: i, lat: draft.place.lat, lon: draft.place.lon,
                            countryCode: draft.countryCode, timezone: draft.timeZone)
            if dateMode == .exact, let c = cursor {
                stop.arriveDate = c
                let depart = Calendar.current.date(byAdding: .day, value: draft.nights, to: c) ?? c
                stop.departDate = i == stops.count - 1 ? trip.endDate : depart
                cursor = depart
            }
            stop.trip = trip
            context.insert(stop)
            createdStops.append(stop)
        }

        if includeMe {
            let me = Traveler(name: profile?.displayName.isEmpty == false ? profile!.displayName : String(localized: "Me"),
                              emoji: profile?.emoji ?? "🧳", isMe: true)
            me.trip = trip
            context.insert(me)
        }
        let chosen = (profile?.companions ?? []).filter { companions.contains($0.id) } + extraTravellers
        for c in chosen {
            let t = Traveler(name: c.name, emoji: c.emoji)
            t.isChild = c.isChild
            t.trip = trip
            context.insert(t)
        }

        if differentReturn, let back = returnPlace {
            trip.returnName = back.place.name
            trip.returnLat = back.place.lat
            trip.returnLon = back.place.lon
            // The trip model has a single origin; a different return city is kept as a note on the last day.
            let note = TripEvent(kind: .note, title: String(localized: "Return to \(back.place.name)"), location: back.place)
            if let last = trip.endDate {
                note.startAt = last
                note.endAt = last.addingTimeInterval(86_399)
                note.allDay = true
            }
            note.flexibilityRaw = Flexibility.fixed.rawValue
            note.trip = trip
            context.insert(note)
        }

        TripMutations.commit(trip, context: context)
        created += 1
        enrich(trip: trip, stops: createdStops)
        if let onCreated {
            onCreated(trip)
            dismiss()
        } else {
            dismiss()
            appState.openTrip(trip.id)
        }
    }

    /// Fills in time zones and real destination photos in the background (works later if offline now).
    private func enrich(trip: Trip, stops: [Stop]) {
        let context = self.context
        Task {
            for stop in stops {
                if (stop.timezone == nil || stop.countryCode == nil), let lat = stop.lat, let lon = stop.lon {
                    let details = await PlaceSearchMapping.details(lat: lat, lon: lon)
                    if stop.timezone == nil, let tz = details.timeZone { stop.timezone = tz; stop.touch("timezone") }
                    if stop.countryCode == nil, let cc = details.countryCode { stop.countryCode = cc; stop.touch("countryCode") }
                }
                if stop.image == nil, let info = await DestinationInfoService.shared.info(for: stop.name), let image = info.image {
                    stop.image = image
                    stop.touch("image")
                    if trip.cover == nil, stop.position == 0 {
                        trip.cover = image
                        trip.touch("cover")
                    }
                }
            }
            context.saveQuietly()
            SyncEngine.shared.schedule(context)
        }
    }
}

// MARK: - Pieces shared with the trip editor

struct TripDatesSection: View {
    @Binding var mode: TripDateMode
    @Binding var start: Date
    @Binding var end: Date
    @Binding var flexMonth: Int
    @Binding var flexNights: Int

    private var months: [(month: Int, label: String)] {
        let cal = Calendar.current
        return (0..<12).compactMap { offset in
            guard let d = cal.date(byAdding: .month, value: offset, to: .now) else { return nil }
            return (cal.component(.month, from: d), d.formatted(.dateTime.month(.wide).year()))
        }
    }

    var body: some View {
        Section {
            Picker("Dates", selection: $mode.animation()) {
                ForEach(TripDateMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            switch mode {
            case .exact:
                DatePicker("Start", selection: $start, displayedComponents: .date)
                    .onChange(of: start) { _, s in if end < s { end = s } }
                DatePicker("End", selection: $end, in: start..., displayedComponents: .date)
                LabeledContent("Length") {
                    let nights = max(0, DayKey(start).days(to: DayKey(end)))
                    Text("^[\(nights + 1) day](inflect: true) · ^[\(nights) night](inflect: true)")
                }
            case .flexible:
                Picker("Month", selection: $flexMonth) {
                    ForEach(months, id: \.month) { m in Text(m.label).tag(m.month) }
                }
                Stepper(value: $flexNights, in: 1...60) {
                    LabeledContent("Length") { Text("^[\(flexNights) night](inflect: true)") }
                }
            case .open:
                Text("Add dates whenever you know them. Undated trips are kept under Ideas.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("When")
        }
    }
}

/// Visual header for the new-trip form: a real photo of the first destination (with credit) or the dusk gradient.
private struct DestinationHeroCard: View {
    let stops: [StopDraft]
    let title: String
    let onAdd: () -> Void
    @State private var info: DestinationInfoService.Info?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let url = info?.image?.url.flatMap(URL.init(string:)) {
                    RemoteImage(url: url)
                } else {
                    Lune.dusk
                }
            }
            .frame(height: 210)
            .frame(maxWidth: .infinity)
            .clipped()
            Lune.imageScrim
            VStack(alignment: .leading, spacing: 6) {
                if stops.isEmpty {
                    Text("Where to?").font(.display(34)).foregroundStyle(.white)
                    Button(action: onAdd) {
                        Label("Add a destination", systemImage: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                    }
                    .buttonStyle(.luneQuiet)
                } else {
                    Text(title).font(.display(30)).foregroundStyle(.white).lineLimit(2)
                    Text(stops.map { "\(TripsUI.flag($0.countryCode)) \($0.place.name)" }.joined(separator: "  ·  "))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                }
            }
            .padding(Lune.Space.l)
        }
        .overlay(alignment: .topTrailing) { ImageCredit(image: info?.image).padding(8) }
        .clipShape(.rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .task(id: stops.first?.place.name) {
            guard let name = stops.first?.place.name else { info = nil; return }
            info = DestinationInfoService.shared.cached(name)
            if info == nil { info = await DestinationInfoService.shared.info(for: name) }
        }
        .animation(.easeInOut(duration: 0.3), value: info)
        .accessibilityElement(children: .contain)
    }
}
