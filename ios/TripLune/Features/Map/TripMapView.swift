import MapKit
import SwiftData
import SwiftUI

/// The trip on a map: stops and legs between them (geodesic for flights), items as category-coloured markers, real
/// routes for the selected day, a realistic-elevation 3D style and an animated fly-through of the route.
struct TripMapView: View {
    let trip: Trip

    @Environment(TripSelection.self) private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: MapCameraPosition = .automatic
    @State private var mapSelection: UUID?
    @State private var realistic = false
    @State private var routes: [RouteSegment] = []
    @State private var loadingRoutes = false
    @State private var camera: MapCamera?
    @State private var flyTrigger = 0
    @State private var flyPath = FlyPath.empty
    @State private var flying = false
    @State private var editing: TripEvent?
    private var location: LocationService { LocationService.shared }

    struct RouteSegment: Identifiable {
        let id: String
        let route: MKRoute?
        let a: CLLocationCoordinate2D
        let b: CLLocationCoordinate2D
    }

    struct StopLeg: Identifiable {
        let id: String
        let a: CLLocationCoordinate2D
        let b: CLLocationCoordinate2D
        let geodesic: Bool
    }

    struct FlyPath {
        var coords: [CLLocationCoordinate2D]
        var headings: [Double]
        var distance: Double
        var segment: Double
        static let empty = FlyPath(coords: [], headings: [], distance: 2000, segment: 2)
        var total: Double { Double(max(coords.count, 1)) * segment }
    }

    private var tint: Color { TripsUI.tint(hue: trip.themeHue) }
    private var stops: [Stop] { trip.liveStops.filter { TripsUI.coordinate($0) != nil } }

    private var visibleEvents: [TripEvent] {
        trip.liveEvents.filter { e in
            guard e.location?.hasCoordinate == true, selection.matches(e), e.status != .cancelled || e.id == selection.eventID else { return false }
            if let day = selection.day { return e.dayKey == day || (e.kind == .stay && covers(e, day)) }
            return true
        }
    }

    private var days: [DayKey] { TripsUI.dayKeys(for: trip, events: trip.liveEvents) }

    var body: some View {
        let events = visibleEvents
        let hasContent = !events.isEmpty || !stops.isEmpty
        Map(position: $position, selection: $mapSelection) {
            if location.isAuthorized { UserAnnotation() }
            ForEach(stopLegs) { leg in
                MapPolyline(coordinates: [leg.a, leg.b], contourStyle: leg.geodesic ? .geodesic : .straight)
                    .stroke(tint.opacity(selection.day == nil ? 0.85 : 0.35),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: leg.geodesic ? [1, 7] : [8, 6]))
            }
            ForEach(routes) { r in
                if let route = r.route {
                    MapPolyline(route)
                        .stroke(Lune.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                } else {
                    MapPolyline(coordinates: [r.a, r.b])
                        .stroke(Lune.accent.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 6]))
                }
            }
            if let origin = originCoordinate, selection.day == nil {
                Annotation(trip.originName ?? "", coordinate: origin, anchor: .center) {
                    Image(systemName: "house.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.gray.gradient, in: .circle)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .accessibilityLabel(Text("Starting point: \(trip.originName ?? "")"))
                }
            }
            ForEach(Array(stops.enumerated()), id: \.element.id) { i, s in
                Annotation(s.name, coordinate: TripsUI.coordinate(s)!, anchor: .center) {
                    StopPin(number: i + 1, tint: tint, selected: mapSelection == s.id)
                }
                .tag(s.id)
            }
            ForEach(events) { e in
                Marker(e.title, systemImage: e.kind.symbol, coordinate: TripsUI.coordinate(e.location)!)
                    .tint(e.kind.color)
                    .tag(e.id)
            }
        }
        .mapStyle(realistic ? .hybrid(elevation: .realistic) : .standard(pointsOfInterest: .all))
        .mapControls {
            MapCompass()
            MapScaleView()
            if location.isAuthorized { MapUserLocationButton() }
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in camera = ctx.camera }
        .mapCameraKeyframeAnimator(trigger: flyTrigger) { _ in
            let path = flyPath
            KeyframeTrack(\MapCamera.centerCoordinate) {
                for c in path.coords { CubicKeyframe(c, duration: path.segment) }
            }
            KeyframeTrack(\MapCamera.heading) {
                for h in path.headings { CubicKeyframe(h, duration: path.segment) }
            }
            KeyframeTrack(\MapCamera.distance) {
                CubicKeyframe(path.distance, duration: path.segment)
                LinearKeyframe(path.distance, duration: max(0.1, path.total - path.segment))
            }
            KeyframeTrack(\MapCamera.pitch) {
                CubicKeyframe(62, duration: path.segment)
                LinearKeyframe(62, duration: max(0.1, path.total - path.segment))
            }
        }
        .ignoresSafeArea(edges: .vertical)
        .overlay(alignment: .topTrailing) { controls }
        .overlay {
            if !hasContent {
                ContentUnavailableView("Nothing on the map yet", systemImage: "map",
                                       description: Text("Add places to your stops and plans to see them here."))
                    .padding()
                    .background(.regularMaterial, in: .rect(cornerRadius: Lune.Radius.l))
                    .padding(Lune.Space.xl)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { filterBar }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomCard }
        .task(id: routeKey) { await loadRoutes() }
        .onChange(of: mapSelection) { _, id in
            guard let id else { return }
            if trip.liveEvents.contains(where: { $0.id == id }) { selection.eventID = id }
        }
        .onChange(of: selection.eventID, initial: true) { _, id in
            guard let id, mapSelection != id else { return }
            mapSelection = id
            focus(on: id)
        }
        .onChange(of: selection.day) { _, _ in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) { position = .automatic }
        }
        .sheet(item: $editing) { EventEditorView(trip: trip, event: $0) }
        .sensoryFeedback(.selection, trigger: mapSelection)
    }

    // MARK: Overlays

    private var filterBar: some View {
        @Bindable var selection = selection
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        chip(String(localized: "All days"), isOn: selection.day == nil) { selection.day = nil }
                        ForEach(Array(days.enumerated()), id: \.element) { i, d in
                            let tripIndex = trip.days.map { DayKey($0) }.firstIndex(of: d)
                            chip(tripIndex.map { String(localized: "Day \($0 + 1)") } ?? TripsUI.dayTitle(d, style: .dateTime.day().month(.abbreviated)),
                                 isOn: selection.day == d) { selection.day = d }
                                .accessibilityLabel(Text(TripsUI.dayTitle(d)))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
            Menu {
                Button { selection.kindGroups = [] } label: { Label("Show everything", systemImage: "square.grid.2x2") }
                Divider()
                ForEach(KindGroup.allCases) { g in
                    Toggle(isOn: Binding(get: { selection.kindGroups.contains(g) }, set: { on in
                        if on { selection.kindGroups.insert(g) } else { selection.kindGroups.remove(g) }
                    })) { Label(g.label, systemImage: g.symbol) }
                }
            } label: {
                Image(systemName: selection.kindGroups.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .accessibilityLabel(Text("Filter by category"))
        }
        .padding(.horizontal, Lune.Space.l)
        .padding(.bottom, 4)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? .white : .primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? .regular.tint(tint).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                controlButton(realistic ? "view.2d" : "view.3d", label: realistic ? "Flat map" : "3D map") {
                    realistic.toggle()
                    if let c = camera {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8)) {
                            position = .camera(MapCamera(centerCoordinate: c.centerCoordinate, distance: c.distance,
                                                         heading: c.heading, pitch: realistic ? 60 : 0))
                        }
                    }
                }
                if !reduceMotion {
                    controlButton(flying ? "airplane.circle.fill" : "airplane.circle", label: "Fly through the route", action: flyThrough)
                        .disabled(flying || flyCoordinates.count < 2)
                }
                controlButton("arrow.up.left.and.arrow.down.right", label: "Show everything") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) { position = .automatic }
                }
                if !location.isAuthorized, !location.isDenied {
                    controlButton("location", label: "Show my location") { location.requestIfNeeded() }
                }
            }
        }
        .padding(.trailing, Lune.Space.m)
        .padding(.top, Lune.Space.s)
    }

    private func controlButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(Text(label))
    }

    @ViewBuilder
    private var bottomCard: some View {
        Group {
            if let id = mapSelection, let e = trip.liveEvents.first(where: { $0.id == id }) {
                MapEventCard(event: e, trip: trip, onClose: { close() }, onEdit: { editing = e },
                             onShowInPlan: { selection.show(e, in: .plan) })
            } else if let id = mapSelection, let s = trip.liveStops.first(where: { $0.id == id }) {
                MapStopCard(stop: s, trip: trip, onClose: { close() }) { day in
                    selection.revealDay = day
                    selection.planMode = .list
                    selection.section = .plan
                }
            } else if loadingRoutes {
                Label("Calculating routes…", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .padding(.horizontal, Lune.Space.l)
        .padding(.bottom, Lune.Space.s)
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: mapSelection)
    }

    private func close() {
        mapSelection = nil
        selection.eventID = nil
    }

    // MARK: Geometry

    private var originCoordinate: CLLocationCoordinate2D? {
        guard let lat = trip.originLat, let lon = trip.originLon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private var stopLegs: [StopLeg] {
        var points: [(id: String, c: CLLocationCoordinate2D, arrive: DayKey?)] = []
        if let o = originCoordinate { points.append(("origin", o, nil)) }
        for s in stops { points.append((s.id.uuidString, TripsUI.coordinate(s)!, s.arriveDate.map { DayKey($0) })) }
        guard points.count > 1 else { return [] }
        let flightDays = Set(trip.liveEvents.filter { $0.kind == .flight }.compactMap(\.dayKey))
        return (1..<points.count).map { i in
            let a = points[i - 1], b = points[i]
            let km = ItineraryLogic.meters(.init(lat: a.c.latitude, lon: a.c.longitude), .init(lat: b.c.latitude, lon: b.c.longitude)) / 1000
            let flight = km > 800 || (b.arrive.map { flightDays.contains($0) } ?? false)
            return StopLeg(id: "\(a.id)-\(b.id)", a: a.c, b: b.c, geodesic: flight)
        }
    }

    private func covers(_ e: TripEvent, _ day: DayKey) -> Bool {
        guard let s = e.startAt, let end = e.effectiveEnd else { return false }
        let start = day.start(in: e.timeZone)
        return s < start.addingTimeInterval(86400) && end > start
    }

    private var dayItemsForRoute: [TripEvent] {
        guard let day = selection.day else { return [] }
        return TravelTimes.timedItems(trip.liveEvents.filter { $0.dayKey == day && selection.matches($0) })
            .filter { $0.location?.hasCoordinate == true }
    }

    private var routeKey: String {
        (selection.day?.description ?? "all") + TravelTimes.signature(dayItemsForRoute)
    }

    private func loadRoutes() async {
        let items = dayItemsForRoute
        guard items.count > 1 else { routes = []; return }
        loadingRoutes = true
        defer { loadingRoutes = false }
        var out: [RouteSegment] = []
        for (a, b) in zip(items, items.dropFirst()) {
            if a.kind.isTransport && a.endLocation == nil { continue }
            guard let ca = TripsUI.coordinate(a.endLocation ?? a.location), let cb = TripsUI.coordinate(b.location) else { continue }
            let meters = ItineraryLogic.meters(.init(lat: ca.latitude, lon: ca.longitude), .init(lat: cb.latitude, lon: cb.longitude))
            guard meters > 30, meters < ItineraryLogic.maxCityLegMeters else { continue }
            var route: MKRoute?
            if Connectivity.shared.isOnline {
                route = await RoutingService.route(from: ca, to: cb, mode: meters < 1600 ? .walk : .drive)
            }
            if Task.isCancelled { return }
            out.append(RouteSegment(id: "\(a.id)-\(b.id)", route: route, a: ca, b: cb))
            routes = out
        }
        routes = out
    }

    private func focus(on id: UUID) {
        let coordinate = trip.liveEvents.first { $0.id == id }.flatMap { TripsUI.coordinate($0.location) }
            ?? trip.liveStops.first { $0.id == id }.flatMap { TripsUI.coordinate($0) }
        guard let coordinate else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.7)) {
            position = .camera(MapCamera(centerCoordinate: coordinate, distance: 1800, heading: 0, pitch: realistic ? 55 : 0))
        }
    }

    // MARK: Fly-through

    private var flyCoordinates: [CLLocationCoordinate2D] {
        if selection.day != nil {
            return dayItemsForRoute.compactMap { TripsUI.coordinate($0.location) }
        }
        var coords: [CLLocationCoordinate2D] = []
        if let o = originCoordinate { coords.append(o) }
        coords += stops.compactMap { TripsUI.coordinate($0) }
        return coords
    }

    private func flyThrough() {
        let coords = Array(flyCoordinates.prefix(14))
        guard coords.count > 1, !reduceMotion else { return }
        var headings: [Double] = []
        var last = camera?.heading ?? 0
        var maxMeters = 0.0
        for i in coords.indices {
            let next = i + 1 < coords.count ? coords[i + 1] : nil
            var h = next.map { Self.bearing(coords[i], $0) } ?? last
            while h - last > 180 { h -= 360 }
            while last - h > 180 { h += 360 }
            headings.append(h)
            last = h
            if let next {
                maxMeters = max(maxMeters, ItineraryLogic.meters(.init(lat: coords[i].latitude, lon: coords[i].longitude),
                                                                 .init(lat: next.latitude, lon: next.longitude)))
            }
        }
        flyPath = FlyPath(coords: coords, headings: headings, distance: min(2_500_000, max(900, maxMeters * 1.6)),
                          segment: maxMeters > 200_000 ? 3.2 : 2.6)
        realistic = true
        flying = true
        mapSelection = nil
        flyTrigger += 1
        let total = flyPath.total
        Task {
            try? await Task.sleep(for: .seconds(total + 0.5))
            flying = false
        }
    }

    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
}

// MARK: - Pins & cards

private struct StopPin: View {
    let number: Int
    let tint: Color
    let selected: Bool

    var body: some View {
        Text("\(number)")
            .font(.subheadline.weight(.heavy))
            .foregroundStyle(.white)
            .frame(width: selected ? 40 : 32, height: selected ? 40 : 32)
            .background(tint.gradient, in: .circle)
            .overlay(Circle().strokeBorder(.white, lineWidth: 3))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .animation(.spring(duration: 0.3), value: selected)
    }
}

private struct MapEventCard: View {
    let event: TripEvent
    let trip: Trip
    let onClose: () -> Void
    let onEdit: () -> Void
    let onShowInPlan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .top, spacing: Lune.Space.m) {
                CategoryIcon(kind: event.kind, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.headline)
                    if let s = event.startAt {
                        Text(s.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · " + (TripsUI.timeText(event) ?? ""))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Not scheduled yet").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let address = event.location?.address {
                        Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 30, height: 30)
                        .background(.quaternary, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Close"))
            }
            HStack(spacing: 8) {
                StatusBadge(status: event.status)
                if let leg = event.travelToNext {
                    Pill(text: leg.source == "mapkit" ? "\(TripsUI.duration(minutes: leg.minutes)) to next" : "\(TripsUI.duration(minutes: leg.minutes)) to next · estimate",
                         systemImage: TripsUI.legSymbol(leg.mode))
                }
                Spacer()
                if let amount = event.priceAmount {
                    PriceText(amount: amount, currency: event.priceCurrency ?? trip.currency, font: .subheadline.weight(.semibold))
                }
            }
            HStack(spacing: 8) {
                if TripsUI.canEdit(trip) {
                    Button(action: onEdit) { Label("Edit", systemImage: "pencil").frame(maxWidth: .infinity) }
                }
                if let place = event.location {
                    Button { TripsUI.openInMaps(place, directions: true) } label: {
                        Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill").frame(maxWidth: .infinity)
                    }
                }
                Button(action: onShowInPlan) { Label("Plan", systemImage: "list.bullet").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.semibold))
            .labelStyle(.titleAndIcon)
        }
        .luneCard()
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}

private struct MapStopCard: View {
    let stop: Stop
    let trip: Trip
    let onClose: () -> Void
    let onShowDays: (DayKey) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Lune.Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(TripsUI.flag(stop.countryCode)) \(stop.name)").font(.headline)
                if let a = stop.arriveDate {
                    Text(TripsUI.dateRange(a, stop.departDate)).font(.subheadline).foregroundStyle(.secondary)
                }
                let count = trip.liveEvents.filter { $0.stopID == stop.id }.count
                Text("^[\(count) item](inflect: true) planned here").font(.caption).foregroundStyle(.secondary)
                if let a = stop.arriveDate {
                    Button("Show these days") { onShowDays(DayKey(a)) }.font(.subheadline.weight(.semibold)).padding(.top, 4)
                }
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 30, height: 30).background(.quaternary, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close"))
        }
        .luneCard()
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
