import MapKit
import SwiftData
import SwiftUI

/// The traveller's own space: travel stats on a world map, "My year in travel", wishlist, preferences, account &
/// sync, AI connection, notifications, privacy & data, and licences.
struct ProfileView: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [TravelerProfile]
    @Query(sort: \Trip.startDate) private var trips: [Trip]
    @Query(sort: \WishlistItem.createdAt, order: .reverse) private var wishlist: [WishlistItem]
    @State private var showYear = false
    @State private var showCountries = false
    @State private var showWishlistEditor = false
    @State private var showProfileEditor = false

    private var profile: TravelerProfile? { profiles.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Lune.Space.xl) {
                    header
                    statsSection
                    yearCard
                    wishlistSection
                    settingsSection
                }
                .padding(.horizontal, Lune.Space.l)
                .padding(.bottom, Lune.Space.xxl)
            }
            .luneScreenBackground()
            .navigationTitle("Profile")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showProfileEditor = true } label: { Label("Edit profile", systemImage: "pencil") }
                }
            }
            .sheet(isPresented: $showYear) { NavigationStack { ProfileYearInTravelSheet(trips: liveTrips, profile: profile) } }
            .sheet(isPresented: $showCountries) {
                NavigationStack { ProfileCountriesEditor(fromTrips: ProfileTravelStats.tripCountries(liveTrips)) }
            }
            .sheet(isPresented: $showWishlistEditor) { NavigationStack { ProfileWishlistEditor(item: nil) } }
            .sheet(isPresented: $showProfileEditor) { NavigationStack { ProfilePreferencesView(standalone: true) } }
        }
    }

    private var liveTrips: [Trip] { trips.filter { !$0.isRemoved && $0.variantOf == nil } }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Lune.Space.l) {
            Text(profile?.emoji ?? "🧳").font(.system(size: 44))
                .frame(width: 84, height: 84)
                .background(Lune.dusk, in: .circle)
                .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 2))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(profile?.displayName.isEmpty == false ? profile!.displayName : String(localized: "Traveller")).font(.luneTitle2)
                if let home = profile?.homeCity, !home.isEmpty {
                    Label(home, systemImage: "house.fill").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Button("Add your home city") { showProfileEditor = true }.font(.subheadline)
                }
                ProfileAccountBadge()
            }
            Spacer()
        }
        .padding(.top, Lune.Space.s)
        .accessibilityElement(children: .combine)
    }

    // MARK: Stats

    private var statsSection: some View {
        let stats = ProfileTravelStats.compute(trips: liveTrips, manualCountries: profile?.visitedCountries ?? [])
        return VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Your travels", subtitle: "From past trips and the countries you've added",
                          action: (title: "Edit countries", run: { showCountries = true }))
            ProfileWorldMap(countries: stats.countries)
                .frame(height: 220)
                .clipShape(.rect(cornerRadius: Lune.Radius.l, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(stats.countries.count)").font(.display(28)).monospacedDigit()
                        Text(stats.countries.count == 1 ? "country" : "countries").font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .luneGlass(radius: 18)
                    .padding(10)
                    .accessibilityElement(children: .combine)
                }
            if !stats.countries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(stats.countries, id: \.self) { code in
                            Text("\(ProfileCountryCentroids.flag(code)) \(ProfileCountryCentroids.name(code))")
                                .font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Lune.surface, in: .capsule)
                        }
                    }
                }
                .scrollClipDisabled()
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                StatTile(value: "\(stats.trips)", label: "Trips", symbol: "suitcase.fill", tint: Lune.accent)
                StatTile(value: "\(stats.nights)", label: "Nights away", symbol: "moon.stars.fill", tint: Lune.accent)
                StatTile(value: "\(stats.cities)", label: "Cities", symbol: "building.2.fill", tint: Lune.coral)
                StatTile(value: Int(stats.km.rounded()).formatted(), label: "km between stops",
                         symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", tint: Lune.lagoon)
                StatTile(value: "\(stats.flights)", label: "Flights", symbol: "airplane", tint: EventKind.flight.color)
                StatTile(value: "\(stats.trains)", label: "Trains", symbol: "tram.fill", tint: EventKind.train.color)
            }
        }
    }

    private var yearCard: some View {
        Button { showYear = true } label: {
            HStack(spacing: Lune.Space.m) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("My year in travel").font(.luneTitle3).foregroundStyle(.white)
                    Text("A shareable card of your \(String(Calendar.current.component(.year, from: .now))) adventures")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
                Image(systemName: "sparkles").font(.title).foregroundStyle(.white)
            }
            .padding(Lune.Space.l)
            .background(Lune.dusk, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
        }
        .buttonStyle(.pressable)
    }

    // MARK: Wishlist

    private var wishlistSection: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Wishlist", subtitle: wishlist.isEmpty ? "Places and experiences you dream about" : nil,
                          action: (title: "Add", run: { showWishlistEditor = true }))
            if wishlist.isEmpty {
                Button { showWishlistEditor = true } label: {
                    Label("Save a country, city, stay, experience or restaurant", systemImage: "heart.text.square")
                        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                }
                .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
            } else {
                VStack(spacing: 0) {
                    ForEach(wishlist.prefix(4)) { item in
                        NavigationLink { ProfileWishlistEditor(item: item) } label: { ProfileWishlistRow(item: item) }
                            .buttonStyle(.plain)
                        if item.id != wishlist.prefix(4).last?.id { Divider().padding(.leading, 52) }
                    }
                    NavigationLink { ProfileWishlistView() } label: {
                        HStack {
                            Text(wishlist.count > 4 ? "See all \(wishlist.count)" : "Open wishlist").font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(.top, 10)
                    }
                    .buttonStyle(.plain)
                }
                .luneCard(padding: Lune.Space.m)
            }
        }
    }

    // MARK: Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Settings")
            VStack(spacing: 0) {
                row("Travel preferences", "slider.horizontal.3", Lune.accent) { ProfilePreferencesView(standalone: false) }
                Divider().padding(.leading, 52)
                row("Connection & account", "person.crop.circle.badge.checkmark", Lune.lagoon) { AccountConnectionView() }
                Divider().padding(.leading, 52)
                row("AI assistant", "sparkles", Lune.accentFill) { AIConnectionView() }
                Divider().padding(.leading, 52)
                row("Notifications", "bell.badge.fill", Lune.coral) { NotificationSettingsView() }
                Divider().padding(.leading, 52)
                row("Privacy & data", "hand.raised.fill", Lune.info) { ProfilePrivacyView() }
                Divider().padding(.leading, 52)
                row("About & licences", "info.circle.fill", Lune.secondaryText) { ProfileAboutView() }
                Divider().padding(.leading, 52)
                row("Developer Studio", "wrench.and.screwdriver.fill", Lune.atlas) { DeveloperStudioView() }
            }
            .luneCard(padding: Lune.Space.m)
        }
    }

    private func row<Destination: View>(_ title: LocalizedStringKey, _ symbol: String, _ tint: Color,
                                        @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: Lune.Space.m) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32).background(tint, in: .rect(cornerRadius: 9, style: .continuous))
                Text(title).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct ProfileAccountBadge: View {
    var body: some View {
        let sync = SyncEngine.shared
        Group {
            if APIClient.shared.baseURL == nil {
                Label("On this device only", systemImage: "iphone")
            } else if !APIClient.shared.isSignedIn {
                Label("Not signed in", systemImage: "person.crop.circle.badge.questionmark")
            } else if sync.isSyncing {
                Label("Syncing…", systemImage: "arrow.triangle.2.circlepath")
            } else if !sync.conflicts.isEmpty {
                Label("\(sync.conflicts.count) to review", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Lune.warning)
            } else {
                Label("Synced", systemImage: "checkmark.icloud.fill")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

// MARK: - Stats

struct ProfileTravelStats {
    var countries: [String] = []
    var trips = 0
    var nights = 0
    var cities = 0
    var km: Double = 0
    var flights = 0
    var trains = 0
    var topCities: [String] = []

    static func pastTrips(_ trips: [Trip], year: Int? = nil) -> [Trip] {
        trips.filter { t in
            guard !t.isRemoved, t.variantOf == nil, t.phase() == .past else { return false }
            guard let year else { return true }
            return t.startDate.map { Calendar.current.component(.year, from: $0) == year } ?? false
        }
    }

    static func tripCountries(_ trips: [Trip]) -> Set<String> {
        Set(pastTrips(trips).flatMap { $0.liveStops.compactMap { $0.countryCode?.uppercased() } }.filter { $0.count == 2 })
    }

    static func compute(trips all: [Trip], manualCountries: [String], year: Int? = nil) -> ProfileTravelStats {
        let trips = pastTrips(all, year: year)
        var s = ProfileTravelStats()
        var countries = Set(trips.flatMap { $0.liveStops.compactMap { $0.countryCode?.uppercased() } }.filter { $0.count == 2 })
        if year == nil { countries.formUnion(manualCountries.map { $0.uppercased() }) }
        s.countries = countries.sorted { ProfileCountryCentroids.name($0) < ProfileCountryCentroids.name($1) }
        s.trips = trips.count
        s.nights = trips.compactMap(\.nights).reduce(0, +)
        var cityCounts: [String: Int] = [:]
        for t in trips {
            for stop in t.liveStops where !stop.name.isEmpty { cityCounts[stop.name, default: 0] += 1 }
            let st = MemoryModelBridge.stats(t, includeOrigin: true)
            s.km += st.kmBetweenStops
            s.flights += st.flights
            s.trains += st.trains
        }
        s.cities = Set(cityCounts.keys.map { $0.lowercased() }).count
        s.topCities = cityCounts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
        return s
    }
}

struct ProfileWorldMap: View {
    let countries: [String]
    @State private var position: MapCameraPosition = .rect(MKMapRect.world)

    var body: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(countries, id: \.self) { code in
                if let c = ProfileCountryCentroids.centroid(code) {
                    Annotation(ProfileCountryCentroids.name(code), coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)) {
                        Text(ProfileCountryCentroids.flag(code)).font(.system(size: 18))
                            .frame(width: 30, height: 30)
                            .background(.white, in: .circle)
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .accessibilityLabel(Text("World map of visited countries"))
        .accessibilityValue(Text(countries.map(ProfileCountryCentroids.name).joined(separator: ", ")))
    }
}

struct ProfileCountriesEditor: View {
    let fromTrips: Set<String>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var profiles: [TravelerProfile]
    @State private var query = ""

    var body: some View {
        let manual = Set(profiles.first?.visitedCountries.map { $0.uppercased() } ?? [])
        List {
            Section {
                ForEach(filtered, id: \.self) { code in
                    let fromTrip = fromTrips.contains(code)
                    let on = fromTrip || manual.contains(code)
                    Button {
                        toggle(code)
                    } label: {
                        HStack {
                            Text(ProfileCountryCentroids.flag(code))
                            Text(ProfileCountryCentroids.name(code)).foregroundStyle(.primary)
                            Spacer()
                            if fromTrip {
                                Text("From your trips").font(.caption).foregroundStyle(.secondary)
                            } else if on {
                                Image(systemName: "checkmark").foregroundStyle(Lune.accent)
                            }
                        }
                    }
                    .disabled(fromTrip)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            } footer: {
                Text("Countries from past trips are added automatically. Add the ones you visited before TripLune.")
            }
        }
        .searchable(text: $query, prompt: Text("Country"))
        .navigationTitle("Countries visited")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private var filtered: [String] {
        let all = ProfileCountryCentroids.codes
        guard !query.isEmpty else { return all }
        return all.filter { ProfileCountryCentroids.name($0).localizedCaseInsensitiveContains(query) || $0.localizedCaseInsensitiveContains(query) }
    }

    private func toggle(_ code: String) {
        let p = Store.profile(in: context)
        if let i = p.visitedCountries.firstIndex(where: { $0.uppercased() == code }) { p.visitedCountries.remove(at: i) }
        else { p.visitedCountries.append(code) }
        p.updatedAt = .now
        context.saveQuietly()
    }
}

// MARK: - Year in travel

struct ProfileYearInTravelSheet: View {
    let trips: [Trip]
    let profile: TravelerProfile?
    @Environment(\.dismiss) private var dismiss
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var showName = true
    @State private var hue = 0.72
    @State private var rendered: KeepsakeRenderer.Rendered?
    @State private var saveState: MemorySaveState = .idle

    private var years: [Int] {
        let ys = Set(ProfileTravelStats.pastTrips(trips).compactMap { $0.startDate.map { Calendar.current.component(.year, from: $0) } })
        return ys.union([Calendar.current.component(.year, from: .now)]).sorted(by: >)
    }

    var body: some View {
        let stats = ProfileTravelStats.compute(trips: trips, manualCountries: [], year: year)
        let card = ProfileYearCard(year: year, stats: stats, name: showName ? profile?.displayName : nil, emoji: profile?.emoji ?? "🧳", hue: hue)
        ScrollView {
            VStack(spacing: Lune.Space.l) {
                Color.clear.aspectRatio(9 / 16, contentMode: .fit).frame(maxHeight: 500)
                    .overlay {
                        GeometryReader { geo in
                            card.frame(width: 360, height: 640).scaleEffect(geo.size.width / 360, anchor: .topLeading)
                        }
                    }
                    .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("My year in travel \(String(year)): \(stats.trips) trips, \(stats.countries.count) countries"))
                if stats.trips == 0 {
                    Text("No finished trips in \(String(year)) yet.").font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    Picker("Year", selection: $year) { ForEach(years, id: \.self) { Text(String($0)).tag($0) } }
                        .padding(.vertical, 6)
                    Toggle("Show my name", isOn: $showName).padding(.vertical, 6)
                    Slider(value: $hue, in: 0...1) { Text("Colour") }.tint(Lune.tripColor(hue: hue)).padding(.vertical, 6)
                }
                .luneCard(padding: Lune.Space.m)
                if let rendered {
                    HStack(spacing: Lune.Space.m) {
                        ShareLink(item: rendered.url, preview: SharePreview(Text("My year in travel"), image: Image(uiImage: rendered.image))) {
                            Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        MemorySaveButton(state: $saveState) { try await MemoryLibrarySaver.saveImage(rendered.png) }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("My year in travel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task(id: "\(year)-\(showName)-\(Int(hue * 100))") {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            saveState = .idle
            rendered = KeepsakeRenderer.render(card, size: CGSize(width: 360, height: 640), filename: "TripLune-\(year)-in-travel.png")
        }
    }
}

struct ProfileYearCard: View {
    let year: Int
    let stats: ProfileTravelStats
    let name: String?
    let emoji: String
    let hue: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.12), Lune.tripColor(hue: hue), Color(red: 0.71, green: 0.33, blue: 0.18)],
                           startPoint: .top, endPoint: .bottomTrailing)
            Circle().fill(.white.opacity(0.07)).frame(width: 420).offset(x: 140, y: -160)
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(emoji).font(.system(size: 28))
                    if let name, !name.isEmpty { Text(name).font(.system(size: 15, weight: .bold)) }
                    Spacer()
                    Label("TripLune", systemImage: "moon.stars.fill").font(.system(size: 11, weight: .bold)).opacity(0.85)
                }
                VStack(alignment: .leading, spacing: -6) {
                    Text(String(year)).font(.system(size: 92, weight: .bold, design: .serif)).monospacedDigit()
                    Text("My year in travel").font(.system(size: 22, weight: .bold, design: .serif)).opacity(0.9)
                }
                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 16) {
                    GridRow { stat("\(stats.trips)", stats.trips == 1 ? "trip" : "trips"); stat("\(stats.countries.count)", stats.countries.count == 1 ? "country" : "countries") }
                    GridRow { stat("\(stats.cities)", stats.cities == 1 ? "city" : "cities"); stat("\(stats.nights)", stats.nights == 1 ? "night away" : "nights away") }
                    GridRow { stat(Int(stats.km.rounded()).formatted(), "km"); stat("\(stats.flights + stats.trains)", "flights & trains") }
                }
                if !stats.countries.isEmpty {
                    Text(stats.countries.prefix(14).map(ProfileCountryCentroids.flag).joined(separator: " ")).font(.system(size: 24))
                        .lineLimit(2)
                }
                if !stats.topCities.isEmpty {
                    Text(stats.topCities.prefix(5).joined(separator: " · ")).font(.system(size: 13, weight: .semibold))
                        .opacity(0.85).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(28)
            .padding(.top, 20)
        }
        .frame(width: 360, height: 640)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 34, weight: .bold, design: .serif)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
            Text(label).font(.system(size: 12, weight: .semibold)).opacity(0.8)
        }
        .frame(width: 130, alignment: .leading)
    }
}
