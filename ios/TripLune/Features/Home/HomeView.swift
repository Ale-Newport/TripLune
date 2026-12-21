import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \Trip.startDate) private var allTrips: [Trip]
    @Query(sort: \WishlistItem.createdAt, order: .reverse) private var wishlist: [WishlistItem]
    @Query private var profiles: [TravelerProfile]
    @State private var sheet: Sheet?
    @State private var connectivity = Connectivity.shared

    enum Sheet: Identifiable {
        case newTrip, importBooking, tools
        var id: Int { hashValue }
    }

    private var trips: [Trip] { allTrips.filter { !$0.isRemoved && $0.status != .archived } }
    private var activeTrip: Trip? { trips.first { $0.phase() == .active } }
    private var nextTrip: Trip? {
        trips.filter { $0.phase() == .upcoming }.min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }
    private var pastTrip: Trip? { trips.filter { $0.phase() == .past }.max { ($0.endDate ?? .distantPast) < ($1.endDate ?? .distantPast) } }
    private var profile: TravelerProfile? { profiles.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    if !connectivity.isOnline { OfflineBanner() }
                    if let trip = activeTrip {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Today", subtitle: LocalizedStringKey(trip.title),
                                          action: ("Open trip", { appState.openTrip(trip.id) }))
                            TodayView(trip: trip)
                        }
                    } else if let trip = nextTrip {
                        NextTripHero(trip: trip) { appState.openTrip(trip.id) }
                    } else {
                        PlanFirstTripCard(onAI: { appState.ask("") }, onManual: { sheet = .newTrip })
                    }
                    quickActions
                    InspirationSection(excludingCountry: nil)
                    if !wishlist.isEmpty { wishlistSection }
                    if let past = pastTrip { MemoriesTeaser(trip: past) { appState.openTrip(past.id) } }
                }
                .padding(.horizontal, Lune.Space.l)
                .padding(.bottom, 40)
            }
            .luneScreenBackground()
            .navigationDestination(for: DestinationRoute.self) { DestinationDetailView(route: $0) }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .newTrip: NewTripView { trip in self.sheet = nil; appState.openTrip(trip.id) }
                case .importBooking: NavigationStack { ImportReservationsView(trip: activeTrip ?? nextTrip) }
                case .tools: NavigationStack { TravelToolsView(trip: activeTrip ?? nextTrip) }
                }
            }
            .refreshable { await SyncEngine.shared.sync(context) }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide)).luneEyebrow()
                Text(greeting).font(.luneTitle).foregroundStyle(Lune.ink)
            }
            Spacer()
            Button { appState.tab = .profile } label: {
                Group {
                    if let emoji = profile?.emoji, !emoji.isEmpty { Text(emoji).font(.title) } else { LuneMark(size: 30) }
                }
                .frame(width: 48, height: 48)
                .background(Lune.surface, in: .circle)
                .overlay(Circle().strokeBorder(Lune.hairline, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile")
        }
        .padding(.top, 8)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let name = profile?.displayName.isEmpty == false ? ", \(profile!.displayName)" : ""
        switch hour {
        case 5..<12: return String(localized: "Good morning\(name)")
        case 12..<19: return String(localized: "Good afternoon\(name)")
        default: return String(localized: "Good evening\(name)")
        }
    }

    private var quickActions: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            QuickAction(title: "Plan with AI", subtitle: "Real options, compared", symbol: "sparkles", tint: Lune.accent) { appState.ask("") }
            QuickAction(title: "New trip", subtitle: "Start from a destination", symbol: "plus.circle.fill", tint: Lune.coral) { sheet = .newTrip }
            QuickAction(title: "Import booking", subtitle: "Email, PDF or screenshot", symbol: "tray.and.arrow.down.fill", tint: Lune.lagoon) { sheet = .importBooking }
            QuickAction(title: "Travel tools", subtitle: "Currency, phrases, SOS", symbol: "wrench.and.screwdriver.fill", tint: Lune.gold) { sheet = .tools }
        }
    }

    private var wishlistSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Your wishlist", action: ("See all", { appState.tab = .profile }))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(wishlist.prefix(10)) { item in
                        NavigationLink(value: DestinationRoute(name: item.title, countryCode: item.countryCode)) {
                            WishlistChip(item: item)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Pieces

struct OfflineBanner: View {
    var body: some View {
        Label("Offline — your trips, tickets and saved maps still work.", systemImage: "wifi.slash")
            .font(.subheadline.weight(.medium))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Lune.gold.opacity(0.18), in: .rect(cornerRadius: Lune.Radius.m))
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct QuickAction: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.title2).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .luneCard(padding: 14, radius: Lune.Radius.l)
        }
        .buttonStyle(.pressable)
    }
}

/// Big immersive card for the next trip: real destination photo, countdown and what's next.
struct NextTripHero: View {
    let trip: Trip
    var onOpen: () -> Void
    @State private var info: DestinationInfoService.Info?
    @State private var weather: WeatherReport?

    private var firstStop: Stop? { trip.liveStops.first }

    var body: some View {
        Button(action: onOpen) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 360)
                .imageFill((trip.cover?.url ?? info?.image?.url).flatMap(URL.init(string:)),
                           fallback: LinearGradient(colors: [Lune.tripColor(hue: trip.themeHue), Lune.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Lune.imageScrim }
                .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    Pill(text: "Next trip", systemImage: "airplane.departure", tint: .white, filled: false)
                    Text(trip.title).font(.display(32)).lineLimit(2)
                    if let start = trip.startDate {
                        HStack(spacing: 14) {
                            CountdownView(target: start)
                            Spacer()
                            if let w = weather?.daily.first(where: { $0.day.map { Calendar.current.isDate($0, inSameDayAs: start) } ?? false }) ?? weather?.daily.first {
                                VStack(alignment: .trailing) {
                                    Image(systemName: WeatherSymbol.name(for: w.weatherCode)).font(.title2).symbolRenderingMode(.multicolor)
                                    if let max = w.tempMax { Text("\(Int(max.rounded()))°").font(.headline) }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        Text(dateRange(start, trip.endDate)).font(.subheadline.weight(.medium)).opacity(0.9)
                    }
                    if let next = trip.liveEvents.first(where: { ($0.startAt ?? .distantPast) > .now }) {
                        HStack(spacing: 8) {
                            Image(systemName: next.kind.symbol)
                            Text(next.title).lineLimit(1)
                            Spacer()
                            if let at = next.startAt { Text(at, format: .dateTime.weekday().hour().minute()) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(10)
                        .glassEffect(.regular, in: .rect(cornerRadius: 14))
                    }
                }
                .foregroundStyle(.white)
                .padding(18)
                }
            .clipShape(.rect(cornerRadius: Lune.Radius.xl, style: .continuous))
            .overlay(alignment: .topTrailing) { ImageCredit(image: trip.cover ?? info?.image).padding(10) }
            .shadow(color: .black.opacity(0.15), radius: 20, y: 10)
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Opens the trip")
        .task(id: trip.id) {
            if let stop = firstStop {
                info = await DestinationInfoService.shared.info(for: stop.name)
                if let lat = stop.lat, let lon = stop.lon {
                    weather = WeatherService.shared.cached(lat: lat, lon: lon)
                    if let start = trip.startDate, start.timeIntervalSinceNow < 15 * 86400 {
                        weather = (try? await WeatherService.shared.report(lat: lat, lon: lon)) ?? weather
                    }
                }
            }
        }
    }

    private func dateRange(_ s: Date, _ e: Date?) -> String {
        guard let e else { return s.formatted(.dateTime.day().month(.wide)) }
        return (s..<e).formatted(.interval.day().month(.abbreviated))
    }
}

private struct PlanFirstTripCard: View {
    var onAI: () -> Void
    var onManual: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MoonMark().frame(width: 70, height: 70)
            Text("Where to next?").font(.display(30))
            Text("Describe the trip you want — dates, budget, who's coming — and TripLune researches real options, or build it yourself.")
                .foregroundStyle(.white.opacity(0.85))
            HStack {
                Button(action: onAI) { Label("Plan with AI", systemImage: "sparkles") }.buttonStyle(.lunePrimary(Lune.coral))
                Button(action: onManual) { Label("Create", systemImage: "plus") }.buttonStyle(.luneQuiet).frame(height: 52)
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(Lune.dusk, in: .rect(cornerRadius: Lune.Radius.xl, style: .continuous))
    }
}

private struct MemoriesTeaser: View {
    let trip: Trip
    var onOpen: () -> Void
    @State private var info: DestinationInfoService.Info?

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 14) {
                Color.clear.frame(width: 84, height: 84)
                    .imageFill((trip.cover?.url ?? info?.image?.thumbURL ?? info?.image?.url).flatMap(URL.init(string:)))
                    .clipShape(.rect(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Relive your trip").font(.caption.weight(.semibold)).foregroundStyle(Lune.coral)
                    Text(trip.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                    Text("\(trip.photos.count) photos · \(trip.journal.count) journal notes").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .luneCard(padding: 12)
        }
        .buttonStyle(.pressable)
        .task { if let s = trip.liveStops.first { info = await DestinationInfoService.shared.info(for: s.name) } }
    }
}

private struct WishlistChip: View {
    let item: WishlistItem
    @State private var info: DestinationInfoService.Info?

    var body: some View {
        Color.clear.frame(width: 140, height: 170)
            .imageFill((item.image?.thumbURL ?? item.image?.url ?? info?.image?.thumbURL).flatMap(URL.init(string:)))
            .overlay { Lune.imageScrim }
            .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 2) {
                if let cc = item.countryCode { Text(DestinationCatalog.flag(cc)) }
                Text(item.title).font(.headline).foregroundStyle(.white).lineLimit(2)
            }
            .padding(10)
        }
        .frame(width: 140, height: 170)
        .clipShape(.rect(cornerRadius: Lune.Radius.l))
        .task { if item.image == nil { info = await DestinationInfoService.shared.info(for: item.title) } }
    }
}
