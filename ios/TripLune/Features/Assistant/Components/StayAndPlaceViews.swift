import MapKit
import SwiftData
import SwiftUI

// MARK: - stay_comparison

struct StayComparisonComponent: View {
    let component: AIComponent
    @State private var showMap = false
    @State private var showAll = false
    @State private var selected: String?

    private var offers: [AIOffer] { component.items(kind: "offer").map(AIOffer.init) }
    private var priced: [AIOffer] { offers.filter { !$0.isLinkOnly } }
    private var links: [AIOffer] { offers.filter(\.isLinkOnly) }
    private var places: [AIPlace] { component.items(kind: "place").map(AIPlace.init) }

    var body: some View {
        AICard(title: component.title ?? String(localized: "Places to stay"), subtitle: subtitle, symbol: "bed.double.fill",
               tint: EventKind.stay.color) {
            if !priced.isEmpty || !places.isEmpty {
                Picker("View", selection: $showMap) {
                    Label("List", systemImage: "list.bullet").tag(false)
                    Label("Map", systemImage: "map").tag(true)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: showMap)
            }
            if showMap {
                StayMap(offers: priced, places: places, selected: $selected)
                    .frame(height: 280)
                    .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
                if let sel = selected, let offer = priced.first(where: { $0.id == sel }) {
                    StayOfferCard(offer: offer)
                } else if let sel = selected, let place = places.first(where: { $0.id == sel }) {
                    PlaceRow(place: place)
                }
            } else {
                ForEach(showAll ? priced : Array(priced.prefix(3))) { StayOfferCard(offer: $0) }
                if priced.count > 3 {
                    Button(showAll ? "Show fewer" : "Show all \(priced.count) stays") { withAnimation(.snappy) { showAll.toggle() } }
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                if !places.isEmpty {
                    DisclosureGroup {
                        VStack(spacing: 0) {
                            ForEach(places.prefix(12)) { p in
                                PlaceRow(place: p)
                                if p.id != places.prefix(12).last?.id { Divider() }
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(places.count) more stays nearby").font(.subheadline.weight(.semibold))
                            Text("From OpenStreetMap — no prices or availability").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                }
            }
            if priced.isEmpty && !links.isEmpty {
                Text("No live hotel prices are available right now.").font(.subheadline).foregroundStyle(.secondary)
            }
            LinkOnlyOffers(offers: links)
        }
        .animation(.snappy, value: showMap)
    }

    private var subtitle: String? {
        guard let o = offers.first(where: { $0.checkIn != nil }), let a = o.checkIn.flatMap(ISO8601.parse) else {
            return priced.isEmpty ? nil : String(localized: "\(priced.count) options")
        }
        return [AIFormat.dateRange(a, o.checkOut.flatMap(ISO8601.parse)), priced.isEmpty ? nil : String(localized: "\(priced.count) priced")]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct StayOfferCard: View {
    let offer: AIOffer
    var showActions = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !offer.photos.isEmpty {
                PhotoCarousel(images: offer.photos)
                    .frame(height: 170)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: Lune.Radius.m, topTrailingRadius: Lune.Radius.m, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(offer.title).font(.headline).lineLimit(2)
                        HStack(spacing: 8) {
                            if let stars = offer.stars, stars > 0 {
                                HStack(spacing: 1) {
                                    ForEach(0..<min(Int(stars), 5), id: \.self) { _ in Image(systemName: "star.fill") }
                                }
                                .font(.caption2).foregroundStyle(Lune.gold)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text("\(Int(stars)) stars"))
                            }
                            if let rating = offer.rating {
                                Text("\(rating.formatted(.number.precision(.fractionLength(1))))\(offer.reviewCount.map { " · \($0.formatted()) reviews" } ?? "")")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        AIPrice(amount: offer.priceTotal, currency: offer.currency, basis: priceBasis)
                        if let pn = offer.perNight {
                            Text("\(AIFormat.money(pn, offer.currency)) / night").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                FlowLayout(spacing: 6) {
                    if let d = offer.distanceToCenterKm {
                        tag("\(AIFormat.distance(km: d)) from centre", "mappin.and.ellipse")
                    }
                    if let board = offer.board { tag(LocalizedStringKey(board), "fork.knife") }
                    if let r = offer.refundable { tag(r ? "Free cancellation" : "Non-refundable", r ? "checkmark.shield" : "nosign") }
                    if let room = offer.room { tag(LocalizedStringKey(room), "door.left.hand.closed") }
                }
                if !offer.badges.isEmpty { AITags(tags: offer.badges, tint: Lune.coral) }
                if !offer.pros.isEmpty || !offer.cons.isEmpty { ProsCons(pros: Array(offer.pros.prefix(2)), cons: Array(offer.cons.prefix(2))) }
                if offer.siteRates.count > 1 { SiteRatesList(offer: offer) }
                if offer.taxesIncluded == false, offer.priceTotal != nil {
                    Label("Taxes and fees may be extra", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
                AIProvenance(provider: provenanceName, verification: offer.verification, freshness: offer.freshness, checkedAt: offer.checkedAt)
                if showActions { OfferActionButtons(offer: offer) }
            }
            .padding(14)
        }
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lune.Radius.m, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    private func tag(_ text: LocalizedStringKey, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: .capsule)
    }

    private var priceBasis: String? {
        guard offer.priceTotal != nil else { return nil }
        if offer.priceBasis == "as_shown" { return String(localized: "as shown on site") }
        return offer.nights.map { String(localized: "total · \($0) nights") } ?? String(localized: "total")
    }

    /// "Agoda.com via Tripadvisor" reads better than the data source's name for meta-search rates.
    private var provenanceName: String? {
        if let site = offer.cheapestSite, offer.provider == "xotelo" { return String(localized: "\(site) via Tripadvisor") }
        return offer.providerName
    }
}

/// The same hotel, same dates, on every booking site we could read — cheapest first.
struct SiteRatesList: View {
    let offer: AIOffer
    @State private var expanded = false
    @State private var browsing: LivePriceRequest?

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 0) {
                ForEach(Array(offer.siteRates.enumerated()), id: \.element.id) { i, rate in
                    Button {
                        if let url = rate.url { browsing = LivePriceRequest(url: url, category: "stay", siteName: rate.provider, offer: offer) }
                    } label: {
                        HStack {
                            Text(rate.provider).font(.subheadline)
                            if i == 0 { Pill(text: "Cheapest", tint: Lune.lagoon) }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 0) {
                                if let total = rate.total {
                                    Text(AIFormat.money(total, offer.currency)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                                if let pn = rate.perNight {
                                    Text("\(AIFormat.money(pn, offer.currency)) / night").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 7)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(rate.url == nil)
                    .accessibilityHint(Text("Opens this site's prices in TripLune"))
                    if i < offer.siteRates.count - 1 { Divider() }
                }
            }
            .padding(.top, 4)
        } label: {
            Label("Compare \(offer.siteRates.count) booking sites", systemImage: "list.bullet.rectangle")
                .font(.subheadline.weight(.semibold))
        }
        .tint(.primary)
        .sheet(item: $browsing) { LivePriceBrowser(request: $0) }
    }
}

/// Swipeable photos with the credit of the visible photo.
struct PhotoCarousel: View {
    let images: [ImageInfo]
    @State private var index = 0

    var body: some View {
        TabView(selection: $index) {
            ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                RemoteImage(url: img.url.flatMap(URL.init(string:)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
        .overlay(alignment: .bottomLeading) {
            if images.indices.contains(index) { ImageCredit(image: images[index]).padding(8) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Photo \(index + 1) of \(images.count)"))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: index = min(images.count - 1, index + 1)
            case .decrement: index = max(0, index - 1)
            @unknown default: break
            }
        }
    }
}

struct StayMap: View {
    let offers: [AIOffer]
    let places: [AIPlace]
    @Binding var selected: String?

    var body: some View {
        Map(selection: $selected) {
            ForEach(offers.filter { $0.lat != nil && $0.lon != nil }) { o in
                Annotation(o.title, coordinate: CLLocationCoordinate2D(latitude: o.lat!, longitude: o.lon!)) {
                    Text(o.priceTotal.map { AIFormat.money($0, o.currency) } ?? "—")
                        .font(.caption.weight(.bold)).monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .foregroundStyle(selected == o.id ? .white : .primary)
                        .background(selected == o.id ? AnyShapeStyle(EventKind.stay.color) : AnyShapeStyle(.regularMaterial), in: .capsule)
                        .shadow(radius: 2, y: 1)
                }
                .tag(o.id)
            }
            ForEach(places.filter { $0.lat != nil && $0.lon != nil }) { p in
                Marker(p.name, systemImage: "bed.double", coordinate: CLLocationCoordinate2D(latitude: p.lat!, longitude: p.lon!))
                    .tint(.gray)
                    .tag(p.id)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
    }
}

// MARK: - experience_carousel

struct ExperienceCarouselComponent: View {
    let component: AIComponent
    @State private var addingPlace: AIPlace?
    @Environment(\.aiContext) private var ctx

    private var offers: [AIOffer] { component.items(kind: "offer").map(AIOffer.init) }
    private var priced: [AIOffer] { offers.filter { !$0.isLinkOnly } }
    private var links: [AIOffer] { offers.filter(\.isLinkOnly) }
    private var places: [AIPlace] { component.items(kind: "place").map(AIPlace.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: LocalizedStringKey(component.title ?? String(localized: "Things to do")),
                          subtitle: priced.isEmpty ? nil : "Tours and tickets with provider prices")
            if !priced.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(priced) { ExperienceCard(offer: $0).frame(width: 270) }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
            if !places.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Sights nearby").font(.subheadline.weight(.semibold)).padding(.bottom, 4)
                    ForEach(places.prefix(10)) { p in
                        PlaceRow(place: p) { addingPlace = p }
                        if p.id != places.prefix(10).last?.id { Divider() }
                    }
                }
                .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
            }
            LinkOnlyOffers(offers: links)
        }
        .sheet(item: $addingPlace) { AIAddToDaySheet(place: $0, preferredTripID: component.tripID ?? ctx.contextTripID) }
    }
}

struct ExperienceCard: View {
    let offer: AIOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let img = offer.photos.first, let url = img.url.flatMap(URL.init(string:)) { RemoteImage(url: url) } else { Lune.dusk.opacity(0.8) }
                }
                .frame(height: 150).frame(maxWidth: .infinity).clipped()
                ImageCredit(image: offer.photos.first).padding(6)
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Lune.Radius.m, topTrailingRadius: Lune.Radius.m, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text(offer.title).font(.subheadline.weight(.semibold)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if let r = offer.rating {
                        Label("\(r.formatted(.number.precision(.fractionLength(1))))\(offer.reviewCount.map { " (\($0.formatted()))" } ?? "")",
                              systemImage: "star.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Lune.gold)
                    }
                    if let m = offer.durationMinutes {
                        Label(AIFormat.duration(m), systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if offer.freeCancellation == true {
                    Label("Free cancellation", systemImage: "checkmark.shield").font(.caption).foregroundStyle(Lune.lagoon)
                }
                HStack(alignment: .bottom) {
                    AIProvenance(provider: offer.providerName, verification: offer.verification, freshness: offer.freshness)
                    Spacer()
                    AIPrice(amount: offer.priceTotal, currency: offer.currency,
                            basis: offer.isFromPrice ? String(localized: "from, per person") : nil, font: .headline)
                }
                OfferActionButtons(offer: offer)
            }
            .padding(12)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }
}

// MARK: - place_list

struct PlaceListComponent: View {
    let component: AIComponent
    @Environment(\.aiContext) private var ctx
    @State private var adding: AIPlace?
    @State private var showAll = false

    private var places: [AIPlace] { component.items(kind: "place").map(AIPlace.init) }

    var body: some View {
        AICard(title: component.title ?? String(localized: "Places"), subtitle: String(localized: "\(places.count) places · OpenStreetMap"),
               symbol: "mappin.and.ellipse", tint: Lune.coral) {
            VStack(spacing: 0) {
                ForEach(showAll ? places : Array(places.prefix(6))) { p in
                    PlaceRow(place: p) { adding = p }
                    if p.id != (showAll ? places : Array(places.prefix(6))).last?.id { Divider() }
                }
            }
            if places.count > 6 {
                Button(showAll ? "Show fewer" : "Show all \(places.count)") { withAnimation(.snappy) { showAll.toggle() } }
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $adding) { AIAddToDaySheet(place: $0, preferredTripID: component.tripID ?? ctx.contextTripID) }
    }
}

struct PlaceRow: View {
    let place: AIPlace
    var onAdd: (() -> Void)? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let url = place.image?.url.flatMap(URL.init(string:)) {
                    RemoteImage(url: url)
                } else {
                    Image(systemName: place.isFood ? "fork.knife" : (place.indoor == true ? "building.columns.fill" : "mappin"))
                        .font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background((place.isFood ? EventKind.restaurant.color : Lune.coral).gradient)
                }
            }
            .frame(width: 46, height: 46)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(place.name).font(.subheadline.weight(.semibold))
                let meta = [place.typeLabel, place.distanceM.map { AIFormat.distance(meters: $0) },
                            place.indoor == true ? String(localized: "Indoor") : nil, place.cuisine?.capitalized].compactMap { $0 }
                if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                if let hours = place.openingHours {
                    Label(hours, systemImage: "clock").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                if let details = place.details { Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 4)
            Menu {
                if let onAdd { Button("Add to a day", systemImage: "calendar.badge.plus", action: onAdd) }
                if let lat = place.lat, let lon = place.lon {
                    Button("Open in Maps", systemImage: "map") {
                        let item = MKMapItem(location: CLLocation(latitude: lat, longitude: lon), address: nil)
                        item.name = place.name
                        item.openInMaps()
                    }
                }
                if let site = place.website { Button("Website", systemImage: "safari") { openURL(site) } }
                if let src = place.sourceURL { Button("Source", systemImage: "info.circle") { openURL(src) } }
            } label: {
                Image(systemName: onAdd != nil ? "plus.circle.fill" : "ellipsis.circle")
                    .font(.title2).symbolRenderingMode(.hierarchical).foregroundStyle(Lune.accent)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Actions for \(place.name)"))
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - trip_map

struct TripMapComponent: View {
    let component: AIComponent
    @Environment(\.aiContext) private var ctx
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }) private var trips: [Trip]
    @State private var expanded = false

    struct Point: Identifiable, Hashable {
        let id: String
        let name: String
        let lat: Double
        let lon: Double
        let symbol: String
        let tint: Color
        static func == (a: Point, b: Point) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }

    private var points: [Point] {
        var out: [Point] = []
        for item in component.items {
            switch item["kind"]?.string {
            case "place":
                let p = AIPlace(item)
                if let lat = p.lat, let lon = p.lon { out.append(Point(id: p.id, name: p.name, lat: lat, lon: lon, symbol: p.isFood ? "fork.knife" : "mappin", tint: Lune.coral)) }
            case "offer":
                let o = AIOffer(item)
                if let lat = o.lat, let lon = o.lon { out.append(Point(id: o.id, name: o.title, lat: lat, lon: lon, symbol: "bed.double.fill", tint: EventKind.stay.color)) }
            case "guide":
                let d = AIDestination(item)
                if let lat = d.lat, let lon = d.lon { out.append(Point(id: d.id, name: d.name, lat: lat, lon: lon, symbol: "star.fill", tint: Lune.accent)) }
            case "plan":
                for s in AIPlan(item).stops {
                    if let lat = s.lat, let lon = s.lon { out.append(Point(id: "stop-\(s.index)", name: s.name, lat: lat, lon: lon, symbol: "\(s.index + 1).circle.fill", tint: Lune.accent)) }
                }
            default: break
            }
        }
        if out.isEmpty, let trip {
            for e in trip.liveEvents {
                if let lat = e.location?.lat, let lon = e.location?.lon {
                    out.append(Point(id: e.id.uuidString, name: e.title, lat: lat, lon: lon, symbol: e.kind.symbol, tint: e.kind.color))
                }
            }
        }
        return out
    }

    private var trip: Trip? {
        let id = component.tripID ?? ctx.contextTripID
        return trips.first { $0.id == id }
    }

    var body: some View {
        let pts = points
        if !pts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let title = component.title ?? trip?.title { Text(title).font(.luneTitle3).accessibilityAddTraits(.isHeader) }
                map(pts, interactive: false)
                    .frame(height: 230)
                    .clipShape(.rect(cornerRadius: Lune.Radius.l, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Button { expanded = true } label: { Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right") }
                            .buttonStyle(.luneQuiet).padding(10)
                    }
                    .onTapGesture { expanded = true }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Map with \(pts.count) places"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { expanded = true }
            }
            .fullScreenCover(isPresented: $expanded) {
                NavigationStack {
                    map(pts, interactive: true)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(component.title ?? String(localized: "Map"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } } }
                }
            }
        }
    }

    private func map(_ pts: [Point], interactive: Bool) -> some View {
        Map(initialPosition: .automatic, interactionModes: interactive ? .all : []) {
            ForEach(pts) { p in
                Marker(p.name, systemImage: p.symbol, coordinate: p.coordinate).tint(p.tint)
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls { if interactive { MapUserLocationButton(); MapCompass(); MapScaleView() } }
    }
}
