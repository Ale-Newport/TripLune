import MapKit
import SwiftData
import SwiftUI

/// Add a booking by hand (works offline) or edit one. A new booking also creates its itinerary item, linked to it.
struct BookingEditorView: View {
    let trip: Trip
    var booking: Booking? = nil
    /// An itinerary item to book: the new booking is linked to it instead of creating another item.
    var event: TripEvent? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState

    @State private var kind: EventKind = .flight
    @State private var title = ""
    @State private var provider = ""
    @State private var status: BookingStatus = .confirmed
    @State private var code = ""
    @State private var hasDate = true
    @State private var start = Date()
    @State private var hasEnd = false
    @State private var end = Date()
    @State private var zoneID = TimeZone.current.identifier
    @State private var price: Double?
    @State private var currency = "EUR"
    @State private var manage = ""
    @State private var travelers = ""
    @State private var flightNumber = ""
    @State private var from = ""
    @State private var to = ""
    @State private var address = ""
    @State private var loaded = false
    @State private var confirmDelete = false

    private var zone: TimeZone { TimeZone(identifier: zoneID) ?? .current }
    private var isTransport: Bool { kind.isTransport && kind != .car_rental }
    private var linkedEvent: TripEvent? {
        if let booking { return BookingLinker.linkedEvent(for: booking, in: trip.liveEvents) }
        return event
    }

    private var validationMessage: LocalizedStringKey? {
        if effectiveTitle.nonBlankOrNil == nil { return "Add a name." }
        if status == .confirmed && code.nonBlankOrNil == nil { return "A confirmed booking needs its confirmation code." }
        if hasDate && hasEnd && end < start { return "The end is before the start." }
        if let link = manage.nonBlankOrNil, BookingLinker.webURL(link) == nil { return "The manage link must start with https://" }
        return nil
    }

    private var effectiveTitle: String {
        if let t = title.nonBlankOrNil { return t }
        if kind == .flight, let n = flightNumber.nonBlankOrNil {
            return [String(localized: "Flight \(n)"), [from.nonBlankOrNil, to.nonBlankOrNil].compactMap { $0 }.joined(separator: " → ")]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        return ""
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("What") {
                    Picker("Type", selection: $kind) {
                        ForEach(BookingLinker.bookableKinds) { k in Label(k.label, systemImage: k.symbol).tag(k) }
                    }
                    TextField(kind == .flight ? "Name (optional, e.g. Flight to Lisbon)" : "Name", text: $title)
                    TextField("Provider (airline, hotel, operator)", text: $provider)
                }
                if kind == .flight {
                    Section("Flight") {
                        TextField("Flight number", text: $flightNumber).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("From (airport code or city)", text: $from).textInputAutocapitalization(.characters)
                        TextField("To (airport code or city)", text: $to).textInputAutocapitalization(.characters)
                    }
                } else if isTransport {
                    Section("Route") {
                        TextField("From", text: $from)
                        TextField("To", text: $to)
                    }
                } else {
                    Section("Where") {
                        TextField("Address", text: $address, axis: .vertical).textContentType(.fullStreetAddress)
                    }
                }
                Section {
                    Toggle("Has a date", isOn: $hasDate.animation())
                    if hasDate {
                        DatePicker(kind == .stay ? "Check-in" : "Starts", selection: $start)
                        Toggle(kind == .stay ? "Check-out" : "Ends", isOn: $hasEnd.animation())
                        if hasEnd { DatePicker(kind == .stay ? "Check-out" : "Ends", selection: $end, in: start...) }
                        Picker("Time zone", selection: $zoneID) {
                            ForEach(zoneChoices, id: \.self) { id in
                                Text("\(id.replacingOccurrences(of: "_", with: " ")) (\(TripClock.zoneLabel(TimeZone(identifier: id) ?? .current)))").tag(id)
                            }
                        }
                    }
                } header: {
                    Text("When")
                } footer: {
                    if hasDate { Text("Times are the local time where it happens.") }
                }
                .environment(\.timeZone, zone)
                Section {
                    Picker("Status", selection: $status) {
                        ForEach(BookingLinker.pipeline + [.cancelled]) { s in Label(s.label, systemImage: s.symbol).tag(s) }
                    }
                    TextField(status == .confirmed ? "Confirmation code (required)" : "Confirmation code", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    TextField("Manage booking link", text: $manage)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("Booking")
                } footer: {
                    Text("Only mark it confirmed once the provider has given you a confirmation code.")
                }
                Section("Price & travellers") {
                    HStack {
                        TextField("Price", value: $price, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                        Picker("Currency", selection: $currency) {
                            ForEach(currencyChoices, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                    TextField("Travellers (comma separated)", text: $travelers).textContentType(.name)
                }
                if booking != nil {
                    Section {
                        Button("Delete booking", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(booking == nil ? "New booking" : "Edit booking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(validationMessage != nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    if let validationMessage { Text(validationMessage).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .confirmationDialog("Delete this booking?", isPresented: $confirmDelete, titleVisibility: .visible) {
                if linkedEvent != nil {
                    Button("Delete booking and itinerary item", role: .destructive) { delete(includingEvent: true) }
                }
                Button("Delete booking only", role: .destructive) { delete(includingEvent: false) }
            } message: {
                Text("This can't be undone. It doesn't cancel anything with the provider.")
            }
            .onAppear(perform: load)
        }
    }

    private var zoneChoices: [String] {
        var ids = trip.liveStops.compactMap(\.timezone)
        ids.append(TimeZone.current.identifier)
        ids.append(zoneID)
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    private var currencyChoices: [String] {
        var list = [currency, trip.currency, Locale.current.currency?.identifier ?? "EUR", "EUR", "USD", "GBP", "JPY", "CHF", "AUD", "CAD"]
        list += trip.liveStops.compactMap { $0.countryCode.flatMap { Locale(identifier: "en_\($0)").currency?.identifier } }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    // MARK: Load / save

    private func load() {
        guard !loaded else { return }
        loaded = true
        currency = trip.currency
        zoneID = TripClock.zone(for: trip.startDate, in: trip).identifier
        if let start = trip.startDate, start > .now {
            self.start = TripClock.at(hour: 9, on: start, in: zone)
            end = self.start.addingTimeInterval(2 * 3600)
        }
        if booking == nil, let e = event {
            kind = e.kind
            title = e.title
            status = e.status == .confirmed ? .confirmed : e.status
            code = e.confirmationCode ?? ""
            hasDate = e.startAt != nil
            start = e.startAt ?? start
            hasEnd = e.endAt != nil
            end = e.endAt ?? start
            price = e.priceAmount
            currency = e.priceCurrency ?? trip.currency
            manage = e.links.first?.url ?? ""
            if let tz = e.timezone { zoneID = tz }
            if e.kind.isTransport && e.kind != .car_rental {
                from = e.location?.iata ?? e.location?.name ?? ""
                to = e.endLocation?.iata ?? e.endLocation?.name ?? ""
            } else {
                address = e.location?.address ?? ""
            }
            return
        }
        guard let b = booking else { return }
        kind = b.category
        title = b.title
        provider = b.provider ?? ""
        status = b.status
        code = b.confirmationCode ?? ""
        hasDate = b.startAt != nil
        start = b.startAt ?? start
        hasEnd = b.endAt != nil
        end = b.endAt ?? start
        price = b.priceAmount
        currency = b.priceCurrency ?? trip.currency
        manage = b.manageURL ?? ""
        travelers = b.travelerNames.joined(separator: ", ")
        flightNumber = b.details["flight_number"] ?? ""
        from = b.details["origin"] ?? ""
        to = b.details["destination"] ?? ""
        address = b.details["address"] ?? ""
        if let tz = linkedEvent?.timezone { zoneID = tz }
    }

    private var details: [String: String] {
        var d = booking?.details ?? [:]
        func set(_ key: String, _ value: String) { d[key] = value.nonBlankOrNil }
        set("flight_number", kind == .flight ? flightNumber.uppercased() : "")
        set("origin", isTransport ? from : "")
        set("destination", isTransport ? to : "")
        set("address", isTransport ? "" : address)
        return d
    }

    private var startPlace: PlaceRef? {
        if isTransport, let f = from.nonBlankOrNil { return place(named: f) }
        if !isTransport, let a = address.nonBlankOrNil { return PlaceRef(name: provider.nonBlankOrNil ?? effectiveTitle, address: a) }
        return nil
    }

    private var endPlace: PlaceRef? {
        guard isTransport, let t = to.nonBlankOrNil else { return nil }
        return place(named: t)
    }

    /// Airport codes resolve offline from the bundled airport list.
    private func place(named name: String) -> PlaceRef {
        if kind == .flight, name.count == 3, let a = AirportsDB.get(name) {
            return PlaceRef(name: name.uppercased(), lat: a.lat, lon: a.lon, source: "airports", iata: name.uppercased())
        }
        return PlaceRef(name: name)
    }

    private func save() {
        let names = travelers.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let startAt = hasDate ? start : nil
        let endAt = hasDate && hasEnd ? end : nil
        let b: Booking
        if let existing = booking {
            b = existing
            if b.categoryRaw != kind.rawValue { b.categoryRaw = kind.rawValue; b.touch("category") }
            if b.title != effectiveTitle { b.title = effectiveTitle; b.touch("title") }
            if b.provider != provider.nonBlankOrNil { b.provider = provider.nonBlankOrNil; b.touch("provider") }
            if b.status != status { b.status = status }
            if b.confirmationCode != code.nonBlankOrNil { b.confirmationCode = code.nonBlankOrNil; b.touch("confirmationCode") }
            if b.startAt != startAt || b.endAt != endAt { b.startAt = startAt; b.endAt = endAt; b.touch("startAt", "endAt") }
            if b.priceAmount != price || b.priceCurrency != currency { b.priceAmount = price; b.priceCurrency = price == nil ? nil : currency; b.touch("price") }
            if b.manageURL != manage.nonBlankOrNil { b.manageURL = manage.nonBlankOrNil; b.touch("manageURL") }
            if b.travelerNames != names { b.travelerNames = names; b.touch("travelerNames") }
            if b.details != details { b.details = details; b.touch("details") }
        } else {
            b = Booking(category: kind, title: effectiveTitle, confirmationCode: code.nonBlankOrNil, source: "manual")
            b.statusRaw = status.rawValue
            b.provider = provider.nonBlankOrNil
            b.startAt = startAt
            b.endAt = endAt
            b.priceAmount = price
            b.priceCurrency = price == nil ? nil : currency
            b.manageURL = manage.nonBlankOrNil
            b.travelerNames = names
            b.details = details
            b.trip = trip
            context.insert(b)
        }
        let item: TripEvent
        if let e = linkedEvent {
            item = e
            if e.kind != kind { e.kind = kind }
            if e.title != effectiveTitle { e.title = effectiveTitle; e.touch("title") }
            if e.startAt != startAt || e.endAt != endAt || (hasDate && e.timezone != zoneID) {
                e.startAt = startAt; e.endAt = endAt; e.timezone = hasDate ? zoneID : e.timezone; e.touch("time")
            }
            if e.status != status { e.status = status }
            if e.priceAmount != price { e.priceAmount = price; e.priceCurrency = price == nil ? nil : currency; e.touch("price") }
            if let p = startPlace, e.location?.name != p.name || e.location?.address != p.address { e.location = p; e.touch("location") }
            if let p = endPlace, e.endLocation?.name != p.name { e.endLocation = p; e.touch("endLocation") }
            e.confirmationCode = code.nonBlankOrNil
            if e.bookingID != b.id { e.bookingID = b.id }
            if b.details["event_id"] != e.id.uuidString {
                var d = b.details
                d["event_id"] = e.id.uuidString
                b.details = d
                b.touch("details")
            }
        } else {
            item = makeEvent(for: b, startAt: startAt, endAt: endAt)
        }
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        Task { await NotificationService.reschedule(for: trip) }
        if item.location?.hasCoordinate == false, let query = item.location?.address ?? item.location?.name {
            Task { await geocode(item, query: query) }
        }
        appState.show(booking == nil ? String(localized: "Booking saved") : String(localized: "Booking updated"))
        dismiss()
    }

    private func makeEvent(for b: Booking, startAt: Date?, endAt: Date?) -> TripEvent {
        let e = TripEvent(kind: kind, title: effectiveTitle, startAt: startAt, endAt: endAt, location: startPlace, status: status)
        e.endLocation = endPlace
        e.timezone = hasDate ? zoneID : nil
        e.flexibilityRaw = Flexibility.fixed.rawValue
        e.priceAmount = price
        e.priceCurrency = price == nil ? nil : currency
        e.bookingID = b.id
        e.confirmationCode = code.nonBlankOrNil
        e.stopID = TripClock.stop(at: startAt ?? trip.startDate ?? .now, in: trip)?.id
        if let link = b.manageURL { e.links = [LinkRef(title: String(localized: "Manage booking"), url: link)] }
        e.trip = trip
        context.insert(e)
        var d = b.details
        d["event_id"] = e.id.uuidString
        b.details = d
        b.touch("details")
        return e
    }

    /// Places typed by hand get coordinates (for "leave by" and maps) when Apple Maps can find them.
    private func geocode(_ event: TripEvent, query: String) async {
        guard Connectivity.shared.isOnline, let request = MKGeocodingRequest(addressString: query),
              let item = try? await request.mapItems.first else { return }
        guard var place = event.location else { return }
        place.lat = item.location.coordinate.latitude
        place.lon = item.location.coordinate.longitude
        place.source = place.source ?? "apple_maps"
        event.location = place
        event.touch("location")
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
    }

    private func delete(includingEvent: Bool) {
        guard let b = booking else { return }
        if includingEvent, let e = linkedEvent { e.remove(from: context) } else if let e = linkedEvent, e.bookingID == b.id {
            e.bookingID = nil
        }
        for doc in trip.documents where doc.bookingID == b.id { doc.bookingID = nil }
        b.remove(from: context)
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        Task { await NotificationService.reschedule(for: trip) }
        appState.show(String(localized: "Booking deleted"), symbol: "trash.fill")
        dismiss()
    }
}
