import SwiftData
import SwiftUI

/// Create or edit an itinerary item. Times are edited in the item's own time zone (defaulting to the stop's).
struct EventEditorView: View {
    let trip: Trip
    var event: TripEvent? = nil
    var defaultDay: Date? = nil

    init(trip: Trip, event: TripEvent? = nil, defaultDay: Date? = nil) {
        self.trip = trip
        self.event = event
        self.defaultDay = defaultDay
        let d = Self.makeDraft(trip: trip, event: event, defaultDay: defaultDay)
        _draft = State(initialValue: d)
        _original = State(initialValue: d)
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    struct Draft: Equatable {
        var kind: EventKind = .activity
        var title = ""
        var details = ""
        var scheduled = true
        var allDay = false
        var start = Date()
        var end = Date().addingTimeInterval(3600)
        var timeZoneID = TimeZone.current.identifier
        var location: PlaceRef?
        var endLocation: PlaceRef?
        var price: Double?
        var currency = "EUR"
        var status: BookingStatus = .proposal
        var priority = 2
        var flexibility: Flexibility = .flexible
        var indoor: Bool?
        var links: [LinkRef] = []
        var notes = ""
        var participants: Set<UUID> = []
        var alternatives: [AlternativeRef] = []
        var confirmationCode = ""
    }

    enum PlaceTarget: String, Identifiable {
        case location, endLocation, alternative
        var id: String { rawValue }
    }

    @State private var draft: Draft
    @State private var original: Draft
    @State private var search: PlaceTarget?
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var addingLink = false
    @State private var linkTitle = ""
    @State private var linkURL = ""
    @State private var addingAlternativeName = false
    @State private var alternativeName = ""
    @State private var saves = 0

    private var tz: TimeZone { TimeZone(identifier: draft.timeZoneID) ?? .current }
    private var canEdit: Bool { TripsUI.canEdit(trip) }
    private var isNew: Bool { event == nil }

    private var timeError: LocalizedStringKey? {
        guard draft.scheduled else { return nil }
        if draft.allDay { return DayKey(draft.end, timeZone: tz) < DayKey(draft.start, timeZone: tz) ? "The last day must be on or after the first day." : nil }
        return draft.end <= draft.start ? "The end must be after the start." : nil
    }

    private var canSave: Bool {
        canEdit && !draft.title.trimmingCharacters(in: .whitespaces).isEmpty && timeError == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                kindSection
                Section {
                    TextField("Title", text: $draft.title, prompt: Text(titlePrompt))
                        .font(.headline)
                    placeRow(draft.kind.isTransport ? "From" : "Place", place: draft.location, target: .location) {
                        draft.location = nil
                    }
                    if draft.kind.isTransport {
                        placeRow("To", place: draft.endLocation, target: .endLocation) { draft.endLocation = nil }
                    }
                }
                whenSection
                bookingSection
                planningSection
                if trip.liveTravelers.count > 1 { participantsSection }
                alternativesSection
                linksSection
                Section("Notes") {
                    TextField("Description", text: $draft.details, axis: .vertical).lineLimit(2...6)
                    TextField("Private notes", text: $draft.notes, axis: .vertical).lineLimit(2...8)
                }
                if !isNew, canEdit {
                    Section {
                        Button("Delete item", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .disabled(!canEdit)
            .navigationTitle(isNew ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        if draft != original { confirmDiscard = true } else { dismiss() }
                    }
                }
                if canEdit {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isNew ? "Add" : "Save", action: save).disabled(!canSave)
                    }
                }
            }
            .interactiveDismissDisabled(draft != original)
            .sheet(item: $search) { target in
                PlaceSearchSheet(near: draft.location ?? stopPlace) { picked in
                    switch target {
                    case .location:
                        draft.location = picked.place
                        if draft.title.trimmingCharacters(in: .whitespaces).isEmpty { draft.title = picked.place.name }
                        if let tzID = picked.timeZone, event?.timezone == nil, original.location == nil { draft.timeZoneID = tzID }
                    case .endLocation:
                        draft.endLocation = picked.place
                    case .alternative:
                        draft.alternatives.append(AlternativeRef(title: picked.place.name, location: picked.place, kind: draft.kind.rawValue))
                    }
                }
            }
            .alert("Add a link", isPresented: $addingLink) {
                TextField("Title", text: $linkTitle)
                TextField("https://…", text: $linkURL).keyboardType(.URL).textInputAutocapitalization(.never)
                Button("Add") { addLink() }
                Button("Cancel", role: .cancel) { linkTitle = ""; linkURL = "" }
            }
            .alert("Add an alternative", isPresented: $addingAlternativeName) {
                TextField("Name", text: $alternativeName)
                Button("Add") {
                    let n = alternativeName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { draft.alternatives.append(AlternativeRef(title: n, location: nil, kind: draft.kind.rawValue)) }
                    alternativeName = ""
                }
                Button("Cancel", role: .cancel) { alternativeName = "" }
            }
            .confirmationDialog(Text("Delete “\(event?.title ?? "")”?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    if let event {
                        let context = context
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            TripMutations.delete(event, context: context)
                        }
                    }
                }
            }
            .confirmationDialog(Text("Discard your changes?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
            }
            .sensoryFeedback(.success, trigger: saves)
        }
    }

    // MARK: Sections

    private var kindSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(EventKind.allCases) { k in
                        Button {
                            withAnimation(.spring(duration: 0.25)) { draft.kind = k }
                        } label: {
                            VStack(spacing: 4) {
                                CategoryIcon(kind: k, size: 40)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(draft.kind == k ? Color.primary : .clear, lineWidth: 2)
                                            .padding(-3)
                                    }
                                    .opacity(draft.kind == k ? 1 : 0.55)
                                Text(k.label).font(.caption2).foregroundStyle(draft.kind == k ? .primary : .secondary).lineLimit(1)
                            }
                            .frame(minWidth: 62)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(k.label))
                        .accessibilityAddTraits(draft.kind == k ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
            }
            .sensoryFeedback(.selection, trigger: draft.kind)
        } header: {
            Text("Type")
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }

    private var whenSection: some View {
        Section {
            Toggle("Scheduled", isOn: $draft.scheduled.animation())
            if draft.scheduled {
                Toggle("All day", isOn: $draft.allDay.animation())
                DatePicker(draft.allDay ? "First day" : "Starts", selection: $draft.start,
                           displayedComponents: draft.allDay ? .date : [.date, .hourAndMinute])
                    .onChange(of: draft.start) { old, new in
                        draft.end = draft.end.addingTimeInterval(new.timeIntervalSince(old))
                    }
                DatePicker(draft.allDay ? "Last day" : "Ends", selection: $draft.end,
                           displayedComponents: draft.allDay ? .date : [.date, .hourAndMinute])
                if !draft.allDay {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach([30, 60, 90, 120, 180, 240], id: \.self) { m in
                                let isOn = Int(draft.end.timeIntervalSince(draft.start) / 60) == m
                                Button(TripsUI.duration(minutes: m)) { draft.end = draft.start.addingTimeInterval(Double(m * 60)) }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .foregroundStyle(isOn ? .white : .primary)
                                    .background(isOn ? AnyShapeStyle(Lune.accent) : AnyShapeStyle(.quaternary), in: .capsule)
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    if draft.end > draft.start {
                        LabeledContent("Duration", value: TripsUI.duration(minutes: Int(draft.end.timeIntervalSince(draft.start) / 60)))
                    }
                }
                if let timeError {
                    Label(timeError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Lune.danger).font(.footnote)
                }
                NavigationLink {
                    TimeZonePicker(selection: $draft.timeZoneID, suggestions: suggestedZones)
                } label: {
                    LabeledContent("Time zone", value: zoneName(draft.timeZoneID))
                }
            }
        } header: {
            Text("When")
        } footer: {
            if !draft.scheduled { Text("Unscheduled items stay in Ideas until you give them a day.") }
            else if tz.identifier != TimeZone.current.identifier { Text("Times are local to \(zoneName(draft.timeZoneID)).") }
        }
        .environment(\.timeZone, tz)
    }

    private var bookingSection: some View {
        Section("Booking") {
            Picker("Status", selection: $draft.status) {
                ForEach(BookingStatus.allCases) { s in Label(s.label, systemImage: s.symbol).tag(s) }
            }
            HStack {
                TextField("Price", value: $draft.price, format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                Picker("Currency", selection: $draft.currency) {
                    ForEach(CurrencyChoices.list(including: draft.currency, trip.currency), id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            TextField("Confirmation code", text: $draft.confirmationCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .monospaced()
        }
    }

    private var planningSection: some View {
        Section {
            Picker("Timing", selection: $draft.flexibility) {
                Text("Fixed").tag(Flexibility.fixed)
                Text("Flexible").tag(Flexibility.flexible)
                Text("Optional").tag(Flexibility.optional)
            }
            .pickerStyle(.segmented)
            Picker("Priority", selection: $draft.priority) {
                Text("Must do").tag(1)
                Text("Nice to do").tag(2)
                Text("If time allows").tag(3)
            }
            Picker("Setting", selection: $draft.indoor) {
                Text("Not set").tag(Bool?.none)
                Label("Indoor", systemImage: "house").tag(Bool?.some(true))
                Label("Outdoor", systemImage: "sun.max").tag(Bool?.some(false))
            }
        } header: {
            Text("Planning")
        } footer: {
            Text("Fixed items keep their time when you reorder or optimise a day. Indoor items help plan around rain.")
        }
    }

    private var participantsSection: some View {
        Section {
            FlowLayout(spacing: 8) {
                ForEach(trip.liveTravelers) { t in
                    ChoiceChip(title: LocalizedStringKey("\(t.emoji) \(t.isMe ? String(localized: "You") : t.name)"),
                               isOn: draft.participants.contains(t.id)) {
                        if draft.participants.contains(t.id) { draft.participants.remove(t.id) } else { draft.participants.insert(t.id) }
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Who's going")
        } footer: {
            Text(draft.participants.isEmpty ? "Nobody selected means everyone." : "Only the selected travellers.")
        }
    }

    private var alternativesSection: some View {
        Section {
            ForEach(Array(draft.alternatives.enumerated()), id: \.offset) { i, alt in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alt.title).font(.subheadline.weight(.medium))
                        if let address = alt.location?.address { Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    Button("Swap") { swapAlternative(i) }
                        .buttonStyle(.bordered)
                        .font(.caption.weight(.semibold))
                        .accessibilityLabel(Text("Use \(alt.title) instead"))
                }
            }
            .onDelete { draft.alternatives.remove(atOffsets: $0) }
            Menu {
                Button { search = .alternative } label: { Label("Search a place", systemImage: "magnifyingglass") }
                Button { addingAlternativeName = true } label: { Label("Just a name", systemImage: "textformat") }
            } label: {
                Label("Add an alternative", systemImage: "arrow.triangle.swap")
            }
        } header: {
            Text("Alternatives")
        } footer: {
            Text("Keep a plan B — swap it in with one tap.")
        }
    }

    private var linksSection: some View {
        Section("Links") {
            ForEach(draft.links) { link in
                if let url = URL(string: link.url) {
                    Link(destination: url) {
                        Label(link.title.isEmpty ? link.url : link.title, systemImage: "link")
                    }
                }
            }
            .onDelete { draft.links.remove(atOffsets: $0) }
            Button { addingLink = true } label: { Label("Add a link", systemImage: "plus") }
        }
    }

    private func placeRow(_ title: LocalizedStringKey, place: PlaceRef?, target: PlaceTarget, clear: @escaping () -> Void) -> some View {
        HStack {
            Button { search = target } label: {
                HStack {
                    Image(systemName: target == .endLocation ? "flag.checkered" : "mappin.and.ellipse").foregroundStyle(Lune.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        if let place {
                            Text(place.name).foregroundStyle(.primary)
                            if let a = place.address { Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        } else {
                            Text(title).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if place != nil {
                Button(action: clear) { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove place"))
            }
        }
    }

    // MARK: Helpers

    private var titlePrompt: String {
        switch draft.kind {
        case .flight: String(localized: "Flight Lisbon → Porto")
        case .stay: String(localized: "Hotel or apartment")
        case .restaurant: String(localized: "Restaurant or café")
        case .train, .bus, .ferry: String(localized: "Route")
        default: String(localized: "What's the plan?")
        }
    }

    private var stopPlace: PlaceRef? {
        let day = draft.scheduled ? DayKey(draft.start, timeZone: tz) : nil
        guard let stop = day.flatMap({ TripsUI.stop(for: $0, in: trip) }) ?? trip.liveStops.first else { return nil }
        return PlaceRef(name: stop.name, lat: stop.lat, lon: stop.lon)
    }

    private var suggestedZones: [String] {
        var out: [String] = []
        for z in trip.liveStops.compactMap(\.timezone) + [TimeZone.current.identifier] where !out.contains(z) { out.append(z) }
        return out
    }

    private func zoneName(_ id: String) -> String {
        let zone = TimeZone(identifier: id) ?? .current
        let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
        return "\(city) (\(zone.abbreviation() ?? ""))"
    }

    private static func makeDraft(trip: Trip, event: TripEvent?, defaultDay: Date?) -> Draft {
        var d = Draft()
        d.currency = trip.currency
        if let e = event {
            d.kind = e.kind
            d.title = e.title
            d.details = e.details
            d.scheduled = e.startAt != nil
            d.allDay = e.allDay
            d.timeZoneID = e.timezone ?? TripsUI.timeZone(for: e.dayKey, in: trip).identifier
            let zone = TimeZone(identifier: d.timeZoneID) ?? .current
            let start = e.startAt ?? defaultStart(trip: trip, defaultDay: defaultDay, tz: zone)
            d.start = start
            d.end = e.effectiveEnd ?? start.addingTimeInterval(TimeInterval((e.durationMinutes ?? 60) * 60))
            if e.allDay { d.end = max(start, d.end.addingTimeInterval(-1)) }
            d.location = e.location
            d.endLocation = e.endLocation
            d.price = e.priceAmount
            d.currency = e.priceCurrency ?? trip.currency
            d.status = e.status
            d.priority = e.priority
            d.flexibility = e.flexibility
            d.indoor = e.indoor
            d.links = e.links
            d.notes = e.notes
            d.participants = Set(e.participantIDs)
            d.alternatives = e.alternatives
            d.confirmationCode = e.confirmationCode ?? ""
        } else {
            let zone = TripsUI.timeZone(for: defaultDay.map { DayKey($0) }, in: trip)
            d.timeZoneID = zone.identifier
            d.scheduled = defaultDay != nil
            d.start = defaultStart(trip: trip, defaultDay: defaultDay, tz: zone)
            d.end = d.start.addingTimeInterval(3600)
        }
        return d
    }

    /// The requested time, or the first free slot after 10:00 on the requested day.
    private static func defaultStart(trip: Trip, defaultDay: Date?, tz zone: TimeZone) -> Date {
        guard let defaultDay else { return ItineraryLogic.roundUp(.now, minutes: 15) }
        let local = Calendar.current.dateComponents([.hour, .minute], from: defaultDay)
        if (local.hour ?? 0) != 0 || (local.minute ?? 0) != 0 { return defaultDay }
        let day = DayKey(defaultDay)
        let tenAM = day.start(in: zone).addingTimeInterval(10 * 3600)
        let busy = trip.liveEvents.filter { $0.dayKey == day && $0.kind != .stay && !$0.allDay }.compactMap { e -> DateInterval? in
            guard let s = e.startAt, let end = e.effectiveEnd, end > s else { return nil }
            return DateInterval(start: s, end: end)
        }
        return ItineraryLogic.firstFreeStart(desired: tenAM, duration: 3600, busy: busy,
                                             latestEnd: day.adding(days: 1).start(in: zone))
    }

    private func swapAlternative(_ i: Int) {
        guard draft.alternatives.indices.contains(i) else { return }
        let alt = draft.alternatives[i]
        let current = AlternativeRef(title: draft.title, location: draft.location, kind: draft.kind.rawValue)
        withAnimation {
            draft.title = alt.title
            draft.location = alt.location
            if let k = alt.kind.flatMap(EventKind.init(rawValue:)) { draft.kind = k }
            draft.alternatives[i] = current
        }
    }

    private func addLink() {
        var raw = linkURL.trimmingCharacters(in: .whitespaces)
        if !raw.isEmpty, !raw.contains("://") { raw = "https://" + raw }
        guard let url = URL(string: raw), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            appState.show(String(localized: "That doesn't look like a web address."), symbol: "link", error: true)
            return
        }
        let title = linkTitle.trimmingCharacters(in: .whitespaces)
        draft.links.append(LinkRef(title: title.isEmpty ? (url.host ?? raw) : title, url: url.absoluteString))
        linkTitle = ""
        linkURL = ""
    }

    // MARK: Save

    private func save() {
        guard canSave else { return }
        let e = event ?? TripEvent(kind: draft.kind, title: draft.title)
        if event == nil {
            e.trip = trip
            context.insert(e)
        }
        var touched: [String] = []
        func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<TripEvent, T>, _ value: T, _ field: String) {
            if e[keyPath: kp] != value {
                e[keyPath: kp] = value
                if !touched.contains(field) { touched.append(field) }
            }
        }
        let zone = tz
        var start: Date?, end: Date?, minutes: Int?
        if draft.scheduled {
            if draft.allDay {
                let first = DayKey(draft.start, timeZone: zone), last = DayKey(max(draft.start, draft.end), timeZone: zone)
                start = first.start(in: zone)
                end = last.adding(days: 1).start(in: zone).addingTimeInterval(-1)
            } else {
                start = draft.start
                end = draft.end
            }
            minutes = max(1, Int((end! .timeIntervalSince(start!) + 1) / 60))
        } else {
            minutes = event.flatMap { TripsUI.durationMinutes($0) } ?? 60
        }
        let locationChanged = e.location != draft.location || e.endLocation != draft.endLocation
        set(\.kindRaw, draft.kind.rawValue, "kind")
        set(\.title, draft.title.trimmingCharacters(in: .whitespaces), "title")
        set(\.details, draft.details, "details")
        set(\.startAt, start, "time")
        set(\.endAt, end, "time")
        set(\.timezone, draft.scheduled ? draft.timeZoneID : e.timezone, "time")
        set(\.allDay, draft.scheduled && draft.allDay, "allDay")
        set(\.durationMinutes, minutes, "durationMinutes")
        set(\.location, draft.location, "location")
        set(\.endLocation, draft.kind.isTransport ? draft.endLocation : nil, "endLocation")
        set(\.priceAmount, draft.price, "price")
        set(\.priceCurrency, draft.price == nil ? nil : draft.currency, "price")
        set(\.statusRaw, draft.status.rawValue, "status")
        set(\.priority, draft.priority, "priority")
        set(\.flexibilityRaw, draft.flexibility.rawValue, "flexibility")
        set(\.indoor, draft.indoor, "indoor")
        set(\.links, draft.links, "links")
        set(\.notes, draft.notes, "notes")
        set(\.participantIDs, draft.participants.sorted { $0.uuidString < $1.uuidString }, "participants")
        set(\.alternatives, draft.alternatives, "alternatives")
        let code = draft.confirmationCode.trimmingCharacters(in: .whitespaces)
        set(\.confirmationCode, code.isEmpty ? nil : code, "confirmationCode")
        if let s = start, !draft.kind.isTransport, let stop = TripsUI.stop(for: DayKey(s, timeZone: zone), in: trip) {
            set(\.stopID, Optional(stop.id), "stop")
        }
        if locationChanged, e.travelToNext != nil {
            e.travelToNext = nil
            touched.append("travelToNext")
        }
        if event != nil { for f in touched { e.touch(f) } }
        TripMutations.commit(trip, context: context)
        saves += 1
        dismiss()
    }
}

// MARK: - Time zone picker

struct TimeZonePicker: View {
    @Binding var selection: String
    let suggestions: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var all: [String] {
        let ids = TimeZone.knownTimeZoneIdentifiers
        guard !query.isEmpty else { return ids }
        return ids.filter { $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if query.isEmpty, !suggestions.isEmpty {
                Section("This trip") { ForEach(suggestions, id: \.self, content: row) }
            }
            Section(query.isEmpty ? "All time zones" : "Results") { ForEach(all, id: \.self, content: row) }
        }
        .searchable(text: $query, prompt: Text("City or region"))
        .navigationTitle("Time zone")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ id: String) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id)
                    Text(id).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(TimeZone(identifier: id)?.abbreviation() ?? "").font(.caption).foregroundStyle(.secondary)
                if id == selection { Image(systemName: "checkmark").foregroundStyle(Lune.accent) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(id == selection ? .isSelected : [])
    }
}
