import MapKit
import PhotosUI
import SwiftData
import SwiftUI
import Vision

struct DestinationRoute: Hashable {
    var name: String
    var countryCode: String?
    var lat: Double? = nil
    var lon: Double? = nil
}

struct ExploreView: View {
    @Environment(AppState.self) private var appState
    @State private var search = CitySearchModel()
    @State private var path = NavigationPath()
    @State private var theme: String?
    @State private var showGenerator = false
    @State private var showInspiration = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    CitySearchField(model: $search, prompt: "Search destinations") { place in
                        path.append(DestinationRoute(name: place.name, countryCode: place.countryCode, lat: place.lat, lon: place.lon))
                    }
                    GenerateCard { showGenerator = true }
                    themes
                    InspirationSection(excludingCountry: nil, theme: theme)
                    InspirationFromContentCard { showInspiration = true }
                }
                .padding(.horizontal, Lune.Space.l)
                .padding(.bottom, 40)
            }
            .luneScreenBackground()
            .navigationTitle("Explore")
            .navigationDestination(for: DestinationRoute.self) { DestinationDetailView(route: $0) }
            .sheet(isPresented: $showGenerator) { TripGeneratorSheet() }
            .sheet(isPresented: $showInspiration) { InspirationImportSheet() }
        }
    }

    private var themes: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Browse by mood")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DestinationCatalog.themes, id: \.tag) { t in
                        ChoiceChip(title: LocalizedStringKey(t.title), symbol: t.symbol, isOn: theme == t.tag) {
                            withAnimation(.snappy) { theme = theme == t.tag ? nil : t.tag }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Inspiration

/// Editorial picks for the coming months, with live Wikipedia photos. Labelled as editorial.
struct InspirationSection: View {
    var excludingCountry: String?
    var theme: String? = nil
    @State private var month = Calendar.current.component(.month, from: Calendar.current.date(byAdding: .month, value: 1, to: .now)!)

    private var picks: [DestinationCatalog.Entry] {
        DestinationCatalog.picks(month: month, tags: theme.map { [$0] } ?? [], excluding: excludingCountry.map { [$0] } ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Great in \(monthName)").font(.luneTitle3)
                    Text("Editorial picks · photos from Wikimedia").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Picker("Month", selection: $month) {
                        ForEach(1...12, id: \.self) { m in Text(Calendar.current.monthSymbols[m - 1]).tag(m) }
                    }
                } label: {
                    Label("Month", systemImage: "calendar").labelStyle(.iconOnly).font(.title3)
                }
                .accessibilityLabel("Choose month")
            }
            if picks.isEmpty {
                Text("No editorial picks for this mood in \(monthName). Try another month or ask the assistant.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(picks) { entry in
                            NavigationLink(value: DestinationRoute(name: entry.name, countryCode: entry.countryCode)) {
                                DestinationCard(entry: entry)
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private var monthName: String { Calendar.current.monthSymbols[month - 1] }
}

struct DestinationCard: View {
    let entry: DestinationCatalog.Entry
    @State private var info: DestinationInfoService.Info?

    var body: some View {
        Color.clear.frame(width: 220, height: 280)
            .imageFill((info?.image?.url).flatMap(URL.init(string:)))
            .overlay { Lune.imageScrim }
            .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.flag).font(.title2)
                Text(entry.name).font(.display(24)).foregroundStyle(.white)
                FlowLayout(spacing: 4) {
                    ForEach(entry.tags.prefix(3), id: \.self) { tag in
                        Text(tag.capitalized).font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.white.opacity(0.22), in: .capsule).foregroundStyle(.white)
                    }
                }
            }
            .padding(14)
        }
        .frame(width: 220, height: 280)
        .clipShape(.rect(cornerRadius: Lune.Radius.xl, style: .continuous))
        .overlay(alignment: .topTrailing) { ImageCredit(image: info?.image).padding(8) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(entry.name), \(entry.tags.prefix(3).joined(separator: ", "))"))
        .task { info = await DestinationInfoService.shared.info(for: entry.name) }
    }
}

private struct GenerateCard: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: "wand.and.stars").font(.system(size: 30)).foregroundStyle(.white)
                    .frame(width: 60, height: 60).background(.white.opacity(0.18), in: .rect(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Generate a trip").font(.luneTitle3)
                    Text("From, when, how long, budget — we research the rest.").font(.subheadline).opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(Lune.dusk, in: .rect(cornerRadius: Lune.Radius.xl, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
}

private struct InspirationFromContentCard: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "text.viewfinder").font(.title2).foregroundStyle(Lune.lagoon)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inspired by a post or screenshot?").font(.headline).foregroundStyle(.primary)
                    Text("Paste a link or text, or pick a screenshot — we'll find the places and verify them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .luneCard(padding: 14)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - Destination detail

struct DestinationDetailView: View {
    let route: DestinationRoute
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query private var wishlist: [WishlistItem]
    @State private var info: DestinationInfoService.Info?
    @State private var weather: WeatherReport?
    @State private var sights: [PlaceRef] = []
    @State private var sightsSource: String?
    @State private var advice: JSON?
    @State private var newTrip: NewTripPrefill?
    @State private var loading = true

    private var entry: DestinationCatalog.Entry? { DestinationCatalog.entry(named: route.name) }
    private var lat: Double? { route.lat ?? info?.lat }
    private var lon: Double? { route.lon ?? info?.lon }
    private var saved: Bool { wishlist.contains { $0.title == route.name } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeroHeader(image: info?.image, height: 380) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let cc = route.countryCode { Text(DestinationCatalog.flag(cc)).font(.largeTitle) }
                        Text(route.name).font(.display(40)).foregroundStyle(.white)
                        if let entry {
                            Text("Best months: \(entry.bestMonths.map { Calendar.current.shortMonthSymbols[$0 - 1] }.joined(separator: ", "))")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 24) {
                    actions
                    if let summary = info?.summary {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(summary).font(.body).lineSpacing(3)
                            if let url = info?.url.flatMap(URL.init(string:)) {
                                Link("Source: Wikipedia (CC BY-SA)", destination: url).font(.caption)
                            }
                        }
                    } else if loading {
                        RoundedRectangle(cornerRadius: 12).fill(.quaternary).frame(height: 90).shimmering()
                    }
                    if let weather, !weather.daily.isEmpty { weatherStrip(weather) }
                    if !sights.isEmpty { sightsSection }
                    if let lat, let lon { mapSection(lat: lat, lon: lon) }
                    airportsSection
                    if let advice { adviceSection(advice) }
                }
                .padding(Lune.Space.l)
            }
        }
        .ignoresSafeArea(edges: .top)
        .luneScreenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $newTrip) { prefill in
            NewTripView(prefill: prefill) { trip in newTrip = nil; appState.openTrip(trip.id) }
        }
        .task { await load() }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                newTrip = NewTripPrefill(title: route.name, destination: PlaceRef(name: route.name, lat: lat, lon: lon), countryCode: route.countryCode)
            } label: { Label("Plan a trip", systemImage: "plus") }
            .buttonStyle(.lunePrimary)
            Button { appState.ask(String(localized: "Plan 4 days in \(route.name) for me, with the best way to get there")) } label: {
                Image(systemName: "sparkles").frame(width: 52, height: 52)
            }
            .buttonStyle(.luneQuiet)
            .accessibilityLabel("Ask the assistant to plan \(route.name)")
            Button { toggleWishlist() } label: {
                Image(systemName: saved ? "heart.fill" : "heart").frame(width: 52, height: 52).foregroundStyle(saved ? Lune.coral : .primary)
            }
            .buttonStyle(.luneQuiet)
            .sensoryFeedback(.success, trigger: saved)
            .accessibilityLabel(saved ? "Remove from wishlist" : "Save to wishlist")
        }
    }

    private func weatherStrip(_ report: WeatherReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: report.kind == "forecast" ? "Next days" : "Typical weather",
                          subtitle: report.kind == "forecast" ? "Forecast" : "Average of past years")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(report.daily.prefix(10)) { d in
                        VStack(spacing: 6) {
                            Text(d.day?.formatted(.dateTime.weekday(.abbreviated)) ?? "").font(.caption.weight(.semibold))
                            Image(systemName: WeatherSymbol.name(for: d.weatherCode)).symbolRenderingMode(.multicolor).font(.title3)
                            Text(d.tempMax.map { "\(Int($0.rounded()))°" } ?? "–").font(.headline)
                            Text(d.tempMin.map { "\(Int($0.rounded()))°" } ?? "").font(.caption).foregroundStyle(.secondary)
                            if let p = d.precipitationProbability, p >= 30 {
                                Text("\(p)%").font(.caption2).foregroundStyle(Lune.info)
                            }
                        }
                        .frame(width: 56)
                        .padding(.vertical, 10)
                        .background(Lune.surface, in: .rect(cornerRadius: 14))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let attribution = report.attribution { Text(attribution).font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private var sightsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Top sights", subtitle: sightsSource.map { LocalizedStringKey($0) })
            ForEach(sights.prefix(8), id: \.self) { place in
                HStack(spacing: 12) {
                    Image(systemName: "star.circle.fill").font(.title2).foregroundStyle(EventKind.activity.color)
                    VStack(alignment: .leading) {
                        Text(place.name).font(.headline)
                        if let address = place.address { Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .luneCard()
    }

    private func mapSection(lat: Double, lon: Double) -> some View {
        Map(initialPosition: .region(MKCoordinateRegion(center: .init(latitude: lat, longitude: lon),
                                                       span: .init(latitudeDelta: 0.12, longitudeDelta: 0.12)))) {
            ForEach(sights.prefix(12), id: \.self) { p in
                if let la = p.lat, let lo = p.lon {
                    Marker(p.name, systemImage: "star.fill", coordinate: .init(latitude: la, longitude: lo)).tint(EventKind.activity.color)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .including([.museum, .nationalPark, .park, .landmark])))
        .frame(height: 240)
        .clipShape(.rect(cornerRadius: Lune.Radius.l))
        .accessibilityLabel("Map of \(route.name)")
    }

    @ViewBuilder private var airportsSection: some View {
        if let lat, let lon {
            let near = AirportsDB.nearest(lat: lat, lon: lon, limit: 3, maxKm: 160)
            if !near.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Nearest airports")
                    ForEach(near, id: \.0) { airport, km in
                        HStack {
                            Text(airport.iata).font(.headline.monospaced()).frame(width: 52, alignment: .leading)
                            Text(airport.name).font(.subheadline).lineLimit(1)
                            Spacer()
                            Text("\(Int(km)) km").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .luneCard()
            }
        }
    }

    private func adviceSection(_ adv: JSON) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Official travel advice", systemImage: "checkmark.shield.fill").font(.headline).foregroundStyle(Lune.lagoon)
            Text("UK FCDO · written for British nationals · updated \(adv["updated_at"]?.date?.formatted(date: .abbreviated, time: .omitted) ?? "—")")
                .font(.caption).foregroundStyle(.secondary)
            if let alerts = adv["alert_status"]?.array, !alerts.isEmpty {
                Text(alerts.compactMap(\.string).joined(separator: ", ").replacingOccurrences(of: "_", with: " "))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Lune.warning)
            }
            if let entryPart = adv["parts"]?.array.first(where: { $0["slug"]?.string == "entry-requirements" }) {
                Text(String((entryPart["text"]?.string ?? "").prefix(420)) + "…").font(.subheadline)
            }
            if let url = adv["url"]?.string.flatMap(URL.init(string:)) { Link("Read on GOV.UK", destination: url).font(.subheadline.weight(.semibold)) }
            Text("Check the official source for your nationality before you travel.").font(.caption2).foregroundStyle(.secondary)
        }
        .luneCard()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        info = await DestinationInfoService.shared.info(for: route.name)
        guard let lat, let lon else { return }
        async let w: WeatherReport? = try? WeatherService.shared.report(lat: lat, lon: lon)
        async let s: Void = loadSights(lat: lat, lon: lon)
        weather = await w
        _ = await s
        if APIClient.shared.isSignedIn, let cc = route.countryCode {
            let country = Locale(identifier: "en_GB").localizedString(forRegionCode: cc) ?? cc
            advice = try? await APIClient.shared.send("GET", "/v1/advice/\(country.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? country)")
        }
    }

    private func loadSights(lat: Double, lon: Double) async {
        if APIClient.shared.isSignedIn,
           let list: [JSON] = try? await APIClient.shared.send("GET", "/v1/places/nearby", query: ["lat": String(lat), "lon": String(lon), "category": "sights", "radius_m": "6000", "limit": "20"]) {
            sights = list.map { PlaceRef(name: $0["name"]?.string ?? "", address: $0["description"]?.string ?? $0["address"]?.string,
                                         lat: $0["lat"]?.double, lon: $0["lon"]?.double, source: $0["source"]?.string,
                                         sourceID: $0["source_id"]?.string, openingHours: $0["opening_hours"]?.string, website: $0["website"]?.string) }
            sightsSource = "Ranked by Wikipedia readership · OpenStreetMap"
            return
        }
        // On-device fallback: Apple Maps points of interest (no ranking by popularity).
        let request = MKLocalPointsOfInterestRequest(center: .init(latitude: lat, longitude: lon), radius: 5000)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.museum, .landmark, .nationalPark, .park, .castle, .aquarium])
        if let items = try? await MKLocalSearch(request: request).start().mapItems {
            sights = items.prefix(12).map { PlaceRef(name: $0.name ?? "", address: $0.address?.shortAddress, lat: $0.location.coordinate.latitude,
                                                     lon: $0.location.coordinate.longitude, source: "apple_maps") }
            sightsSource = "Points of interest from Apple Maps"
        }
    }

    private func toggleWishlist() {
        if let existing = wishlist.first(where: { $0.title == route.name }) {
            context.delete(existing)
        } else {
            let item = WishlistItem(kind: "city", title: route.name, subtitle: route.countryCode.flatMap { Locale.current.localizedString(forRegionCode: $0) })
            item.countryCode = route.countryCode
            item.lat = lat
            item.lon = lon
            item.image = info?.image
            context.insert(item)
        }
        context.saveQuietly()
    }
}

extension NewTripPrefill: Identifiable {
    public var id: String { "\(title ?? "")-\(destination?.name ?? "")" }
}

// MARK: - Generator

/// Structured trip request → the assistant (the same research pipeline works with or without an AI model).
struct TripGeneratorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Query private var profiles: [TravelerProfile]
    @State private var origin = ""
    @State private var destination = ""
    @State private var whenMode = 0
    @State private var start = Calendar.current.date(byAdding: .day, value: 30, to: .now)!
    @State private var month = Calendar.current.component(.month, from: .now) % 12 + 1
    @State private var nights = 3
    @State private var people = 2
    @State private var budget = ""
    @State private var interests: Set<String> = []
    @State private var pace: Pace = .balanced
    @State private var directOnly = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Route") {
                    TextField("From (city or airport)", text: $origin).textInputAutocapitalization(.words)
                    TextField("To — or leave empty for ideas", text: $destination).textInputAutocapitalization(.words)
                }
                Section("When") {
                    Picker("Dates", selection: $whenMode) {
                        Text("Exact").tag(0); Text("A month").tag(1)
                    }.pickerStyle(.segmented)
                    if whenMode == 0 {
                        DatePicker("Start", selection: $start, in: Date.now..., displayedComponents: .date)
                    } else {
                        Picker("Month", selection: $month) {
                            ForEach(1...12, id: \.self) { Text(Calendar.current.monthSymbols[$0 - 1]).tag($0) }
                        }
                    }
                    Stepper("\(nights) nights", value: $nights, in: 1...60)
                }
                Section("Who & budget") {
                    Stepper("\(people) travellers", value: $people, in: 1...12)
                    TextField("Total budget (optional)", text: $budget).keyboardType(.decimalPad)
                    Picker("Pace", selection: $pace) { ForEach(Pace.allCases) { Text($0.label).tag($0) } }
                    Toggle("Direct flights only", isOn: $directOnly)
                }
                Section("Interests") {
                    FlowLayout {
                        ForEach(OnboardingView.interests.prefix(9), id: \.0) { key, title, symbol in
                            ChoiceChip(title: LocalizedStringKey(title), symbol: symbol, isOn: interests.contains(key)) {
                                if interests.contains(key) { interests.remove(key) } else { interests.insert(key) }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Generate a trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Research") { submit() }.disabled(origin.isEmpty && destination.isEmpty)
                }
            }
            .onAppear { if origin.isEmpty { origin = profiles.first?.homeCity ?? "" } }
        }
    }

    private func submit() {
        let currency = profiles.first?.currency ?? "EUR"
        var parts: [String] = []
        parts.append(destination.isEmpty ? String(localized: "Suggest a destination and plan") : String(localized: "Plan a trip to \(destination)"))
        if !origin.isEmpty { parts.append(String(localized: "from \(origin)")) }
        if whenMode == 0 {
            parts.append(String(localized: "on \(start.formatted(.iso8601.year().month().day()))"))
        } else {
            parts.append(String(localized: "in \(Calendar(identifier: .gregorian).monthSymbols[month - 1])"))
        }
        parts.append(String(localized: "for \(nights) nights"))
        parts.append(String(localized: "for \(people) people"))
        if let b = Double(budget.replacingOccurrences(of: ",", with: ".")) {
            parts.append(String(localized: "under \(Int(b)) \(currency)"))
        }
        parts.append(String(localized: "\(pace.rawValue) pace"))
        if directOnly { parts.append(String(localized: "direct flights only")) }
        if !interests.isEmpty { parts.append(String(localized: "interests: \(interests.sorted().joined(separator: ", "))")) }
        dismiss()
        appState.ask(parts.joined(separator: " "))
    }
}

// MARK: - Inspiration from content

/// Paste a link/text or pick a screenshot: text is read on device (Vision) and the assistant identifies and verifies
/// the places mentioned before anything is added to a trip.
struct InspirationImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var text = ""
    @State private var item: PhotosPickerItem?
    @State private var reading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Paste a link, caption or list of places", text: $text, axis: .vertical).lineLimit(4...10)
                    PhotosPicker(selection: $item, matching: .screenshots) {
                        Label(reading ? "Reading screenshot…" : "Pick a screenshot", systemImage: "photo.on.rectangle.angled")
                    }
                    .disabled(reading)
                } footer: {
                    Text("Screenshots are read on this iPhone. Only the recognised text is sent to the assistant.")
                }
                if let error { Text(error).foregroundStyle(Lune.danger) }
            }
            .navigationTitle("Find places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Find places") {
                        dismiss()
                        appState.ask(String(localized: "Identify the destinations, places and activities mentioned in this content, verify each one exists and where it is, and suggest how to visit them: \(text)"))
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                }
            }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task { await read(new) }
            }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        reading = true
        defer { reading = false }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data)?.cgImage else {
            error = String(localized: "Couldn't open that image.")
            return
        }
        let recognized = await Task.detached(priority: .userInitiated) { () -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
        if recognized.isEmpty { error = String(localized: "No text found in that screenshot.") }
        text = [text, recognized].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
