import SafariServices
import SwiftData
import SwiftUI

// MARK: - Environment

/// Sends a follow-up message in the current assistant thread (suggestion chips, "Plan this"…).
struct AssistantSendAction {
    var run: (String) -> Void
    func callAsFunction(_ text: String) { run(text) }
}

/// What a component needs to know about the message it belongs to.
struct AIComponentContext {
    var jobID: String?
    var artifacts: [String: JSON] = [:]
    /// The trip the conversation is about (thread context), used when a component has no `trip_id`.
    var contextTripID: UUID?
    var isPartial = false

    func artifact(_ ref: String?) -> JSON? { ref.flatMap { artifacts[$0] } }
}

extension EnvironmentValues {
    @Entry var assistantSend = AssistantSendAction { _ in }
    @Entry var aiContext = AIComponentContext()
}

// MARK: - Formatting

enum AIFormat {
    static func money(_ amount: Double, _ currency: String?) -> String {
        guard let currency, currency.count == 3, currency.uppercased() == currency else {
            return amount.formatted(.number.precision(.fractionLength(0...2))) + (currency.map { " \($0)" } ?? "")
        }
        let whole = amount.rounded() == amount
        return amount.formatted(.currency(code: currency).precision(.fractionLength(whole ? 0 : 2)))
    }

    static func duration(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    static func distance(km: Double) -> String {
        Measurement(value: km, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    static func distance(meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func temperature(_ c: Double) -> String {
        Measurement(value: c.rounded() == 0 ? 0 : c, unit: UnitTemperature.celsius)  // avoid "-0°"
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
    static func shortDay(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated)) }

    static func dateRange(_ a: Date?, _ b: Date?) -> String? {
        guard let a else { return nil }
        guard let b, b != a else { return day(a) }
        return "\(shortDay(a)) – \(shortDay(b))"
    }

    static func checked(_ d: Date?) -> String? {
        d.map { String(localized: "checked \($0.formatted(.relative(presentation: .named)))") }
    }
}

// MARK: - Shared building blocks

/// Standard card used by every assistant component: header with icon + title, content, optional footer.
struct AICard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String
    var tint: Color = Lune.accent
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(tint.gradient, in: .rect(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.luneHeadline).lineLimit(2)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard(padding: Lune.Space.l, radius: Lune.Radius.l)
    }
}

/// "Provider · Live price · checked 3 min ago" line shown under every price.
struct AIProvenance: View {
    var provider: String?
    var verification: Verification?
    var freshness: String? = nil
    var checkedAt: Date? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let verification { VerificationBadge(verification: verification, freshness: freshness, checkedAt: checkedAt) }
            VStack(alignment: .leading, spacing: 0) {
                if let provider { Text(provider).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                if let text = AIFormat.checked(checkedAt) { Text(text).font(.caption2).foregroundStyle(.tertiary) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Inline price with its basis ("total", "per night", "from, per person").
struct AIPrice: View {
    let amount: Double?
    let currency: String?
    var basis: String? = nil
    var font: Font = .title3.weight(.bold)

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let amount {
                Text(AIFormat.money(amount, currency)).font(font).fontDesign(.rounded).monospacedDigit()
                    .contentTransition(.numericText())
            } else {
                Text("Price unknown").font(.subheadline).foregroundStyle(.secondary)
            }
            if let basis { Text(basis).font(.caption2).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Wrapping row of small tags.
struct AITags: View {
    let tags: [String]
    var tint: Color = .secondary
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text(tag).font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(tint)
                    .background(tint.opacity(0.12), in: .capsule)
            }
        }
    }
}

/// Placeholder shown while a partial component only has refs (results found, details arriving with the answer).
struct AIPartialPlaceholder: View {
    let component: AIComponent

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.subheadline.weight(.semibold))
                if !component.refs.isEmpty {
                    Text("\(component.refs.count) results found — checking details").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(14)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lune.Radius.m, style: .continuous).fill(.clear).shimmering())
        .accessibilityElement(children: .combine)
    }

    private var label: LocalizedStringKey {
        switch component.kind {
        case .flightComparison: "Comparing flights"
        case .stayComparison: "Comparing places to stay"
        case .tripPlan: "Assembling your trip plan"
        default: "Preparing results"
        }
    }
}

// MARK: - Safari

struct AssistantSafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.dismissButtonStyle = .close
        return vc
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

// MARK: - Trip picker

/// Choose which trip an item goes into. The conversation's trip is offered first.
struct AITripPickerSheet: View {
    let preferredID: UUID?
    let title: LocalizedStringKey
    let onPick: (Trip) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }, sort: \Trip.updatedAt, order: .reverse) private var trips: [Trip]

    var body: some View {
        NavigationStack {
            Group {
                if trips.isEmpty {
                    EmptyStateView(symbol: "suitcase", title: "No trips yet",
                                   message: "Create a trip first, then add this to it.",
                                   actionTitle: "Go to Trips") {
                        dismiss()
                        appState.tab = .trips
                    }
                } else {
                    List(ordered) { trip in
                        Button {
                            onPick(trip)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(Lune.tripColor(hue: trip.themeHue).gradient).frame(width: 34, height: 34)
                                    .overlay(Image(systemName: "suitcase.fill").font(.caption).foregroundStyle(.white))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(trip.title).font(.headline).foregroundStyle(.primary)
                                    if let range = AIFormat.dateRange(trip.startDate, trip.endDate) {
                                        Text(range).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if trip.id == preferredID {
                                    Text("This chat").font(.caption2.weight(.semibold)).foregroundStyle(Lune.accent)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var ordered: [Trip] {
        guard let preferredID, let i = trips.firstIndex(where: { $0.id == preferredID }) else { return trips }
        var t = trips
        let p = t.remove(at: i)
        return [p] + t
    }
}

/// Pick a day and time for a place, then add it to the trip.
struct AIAddToDaySheet: View {
    let place: AIPlace
    let preferredTripID: UUID?
    var initialDay: Date? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }, sort: \Trip.updatedAt, order: .reverse) private var trips: [Trip]
    @State private var tripID: UUID?
    @State private var day = Date()
    @State private var time = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: .now) ?? .now

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Place", value: place.name)
                    if let type = place.typeLabel { LabeledContent("Type", value: type) }
                    if let hours = place.openingHours { LabeledContent("Opening hours", value: hours) }
                } footer: {
                    if place.openingHours != nil { Text("Opening hours from OpenStreetMap — check before going.") }
                }
                if trips.isEmpty {
                    Section { Text("Create a trip first, then add places to its days.").foregroundStyle(.secondary) }
                } else {
                    Section("Trip") {
                        Picker("Trip", selection: $tripID) {
                            ForEach(trips) { Text($0.title).tag(Optional($0.id)) }
                        }
                    }
                    Section("When") {
                        if let trip = selectedTrip, !trip.days.isEmpty {
                            Picker("Day", selection: $day) {
                                ForEach(trip.days, id: \.self) { d in Text(AIFormat.day(d)).tag(d) }
                            }
                        } else {
                            DatePicker("Day", selection: $day, displayedComponents: .date)
                        }
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    }
                }
            }
            .navigationTitle("Add to a day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }.disabled(selectedTrip == nil)
                }
            }
            .onAppear {
                tripID = preferredTripID.flatMap { id in trips.first { $0.id == id }?.id } ?? trips.first?.id
                if let initialDay { day = Calendar.current.startOfDay(for: initialDay) }
                else if let first = selectedTrip?.days.first { day = max(first, min(Calendar.current.startOfDay(for: .now), selectedTrip?.days.last ?? first)) }
            }
            .onChange(of: tripID) { _, _ in
                if let days = selectedTrip?.days, !days.isEmpty, !days.contains(day) { day = days[0] }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var selectedTrip: Trip? { trips.first { $0.id == tripID } }

    private func add() {
        guard let trip = selectedTrip else { return }
        let cal = Calendar.current
        let hm = cal.dateComponents([.hour, .minute], from: time)
        let start = cal.date(bySettingHour: hm.hour ?? 10, minute: hm.minute ?? 0, second: 0, of: day) ?? day
        AssistantTripWriter.addPlace(place, to: trip, at: start, context: context)
        appState.show(String(localized: "Added \(place.name) to \(trip.title)"))
        dismiss()
    }
}

// MARK: - Writing to trips

/// Creates itinerary items from verified assistant results. Prices are copied only when the provider returned them.
enum AssistantTripWriter {
    static func addFlight(_ offer: AIOffer, to trip: Trip, context: ModelContext) -> [TripEvent] {
        var created: [TripEvent] = []
        let slices = offer.slices
        for (i, slice) in slices.enumerated() {
            let from = slice.origin ?? "?"
            let to = slice.destination ?? "?"
            let start = slice.departingAtOffset.flatMap(ISO8601.parse) ?? slice.departure
            let end = slice.arrivingAtOffset.flatMap(ISO8601.parse) ?? slice.arrival
            let e = TripEvent(kind: .flight, title: String(localized: "Flight \(from) → \(to)"), startAt: start, endAt: end,
                              location: PlaceRef(name: slice.originName ?? from, iata: slice.origin),
                              status: .selected)
            e.endLocation = PlaceRef(name: slice.destinationName ?? to, iata: slice.destination)
            e.flexibility = .fixed
            e.details = [offer.airline, slice.segments.compactMap(\.flightCode).joined(separator: " · ")]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            if i == 0, let price = offer.priceTotal {  // round trips: count the price once
                e.priceAmount = price
                e.priceCurrency = offer.currency
            }
            fill(e, offer: offer)
            attach(e, to: trip, context: context)
            created.append(e)
        }
        if slices.isEmpty {
            let e = TripEvent(kind: .flight, title: offer.title, status: .selected)
            e.priceAmount = offer.priceTotal
            e.priceCurrency = offer.currency
            fill(e, offer: offer)
            attach(e, to: trip, context: context)
            created.append(e)
        }
        finish(trip, context: context)
        return created
    }

    static func addStay(_ offer: AIOffer, to trip: Trip, context: ModelContext) -> TripEvent {
        let checkIn = offer.checkIn.flatMap(ISO8601.parse).flatMap { Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: $0) }
        let checkOut = offer.checkOut.flatMap(ISO8601.parse).flatMap { Calendar.current.date(bySettingHour: 11, minute: 0, second: 0, of: $0) }
        let location = (offer.lat != nil && offer.lon != nil)
            ? PlaceRef(name: offer.title, address: offer.address, lat: offer.lat, lon: offer.lon) : nil
        let e = TripEvent(kind: .stay, title: offer.title, startAt: checkIn, endAt: checkOut, location: location, status: .selected)
        e.flexibility = .fixed
        e.priceAmount = offer.priceTotal
        e.priceCurrency = offer.priceTotal == nil ? nil : offer.currency
        e.details = [offer.room, offer.board].compactMap { $0 }.joined(separator: " · ")
        e.images = Array(offer.photos.prefix(4))
        fill(e, offer: offer)
        attach(e, to: trip, context: context)
        finish(trip, context: context)
        return e
    }

    /// `day` is the provider's travel date (no time): the item is added as an all-day idea for that date.
    static func addExperience(_ offer: AIOffer, to trip: Trip, onDay day: Date?, context: ModelContext) -> TripEvent {
        let e = TripEvent(kind: .activity, title: offer.title, startAt: day, status: .proposal)
        e.allDay = day != nil
        e.durationMinutes = offer.durationMinutes
        // "From" prices are per person and not a quote: keep them in the notes, not as the item's price.
        if let price = offer.priceTotal, !offer.isFromPrice {
            e.priceAmount = price
            e.priceCurrency = offer.currency
        } else if let price = offer.priceTotal {
            e.notes = String(localized: "From \(AIFormat.money(price, offer.currency)) per person (\(offer.providerName ?? "provider"), not yet confirmed).")
        }
        e.details = offer.summary ?? ""
        e.images = Array(offer.photos.prefix(3))
        fill(e, offer: offer)
        attach(e, to: trip, context: context)
        finish(trip, context: context)
        return e
    }

    /// A train/bus fare read from an operator's or agency's page ("Check live prices").
    static func addTransport(_ offer: AIOffer, to trip: Trip, context: ModelContext) -> TripEvent {
        let kind: EventKind = offer.title.localizedCaseInsensitiveContains("bus") ? .bus : .train
        let day = offer.data["travel_date"]?.string.flatMap(ISO8601.parse)
        let e = TripEvent(kind: kind, title: offer.title, startAt: day, status: .proposal)
        e.allDay = day != nil
        e.durationMinutes = offer.durationMinutes
        e.priceAmount = offer.priceTotal
        e.priceCurrency = offer.priceTotal == nil ? nil : offer.currency
        fill(e, offer: offer)
        attach(e, to: trip, context: context)
        finish(trip, context: context)
        return e
    }

    static func addPlace(_ place: AIPlace, to trip: Trip, at start: Date, context: ModelContext) {
        let kind: EventKind = place.isFood ? .restaurant : (place.category == "nightlife" ? .nightlife : .activity)
        let e = TripEvent(kind: kind, title: place.name, startAt: start, location: place.placeRef, status: .proposal)
        e.durationMinutes = place.isFood ? 75 : 90
        e.endAt = start.addingTimeInterval(Double(e.durationMinutes ?? 90) * 60)
        e.indoor = place.indoor
        if let site = place.website { e.links = [LinkRef(title: String(localized: "Website"), url: site.absoluteString)] }
        if let img = place.image { e.images = [img] }
        e.timezone = trip.liveStops.first?.timezone
        attach(e, to: trip, context: context)
        finish(trip, context: context)
    }

    private static func fill(_ e: TripEvent, offer: AIOffer) {
        e.offerID = offer.offerID
        e.verification = offer.verification?.rawValue
        e.priceCheckedAt = offer.checkedAt
        if let url = offer.url { e.links = [LinkRef(title: offer.providerName ?? String(localized: "Provider"), url: url.absoluteString)] }
        if e.notes.isEmpty, let v = offer.verification, let checked = offer.checkedAt {
            e.notes = String(localized: "\(offer.providerName ?? "Provider") price (\(v.rawValue)) checked \(checked.formatted(date: .abbreviated, time: .shortened)).")
        }
    }

    private static func attach(_ e: TripEvent, to trip: Trip, context: ModelContext) {
        context.insert(e)
        e.trip = trip
        e.touch("title", "kind", "time", "price", "status", "location", "details", "notes", "links")
    }

    private static func finish(_ trip: Trip, context: ModelContext) {
        trip.updatedAt = .now
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
    }
}
