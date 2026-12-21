import ActivityKit
import CoreLocation
import MapKit
import SwiftData
import SwiftUI

/// Full-screen version of the Today panel (own ScrollView and title) for pushing in a NavigationStack.
struct TodayScreen: View {
    let trip: Trip

    var body: some View {
        ScrollView {
            TodayView(trip: trip)
                .padding(Lune.Space.l)
        }
        .luneScreenBackground()
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The in-trip panel: local time and weather, what's next with a "leave by" time, today's bookings and documents,
/// reminders, budget, free time and nearby ideas. Works offline from local data (weather shows its saved forecast).
/// A non-scrolling stack of cards: embed it in a ScrollView (Home does), or push `TodayScreen`.
struct TodayView: View {
    let trip: Trip

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [TravelerProfile]

    @State private var now = Date()
    @State private var weather: WeatherReport?
    @State private var weatherFailed = false
    @State private var leg: TravelLeg?
    @State private var openRequest: TripDocument?
    @State private var nearby: [TodayNearbyPlace] = []
    @State private var nearbyCategory: TodayNearbyCategory = .cafe
    @State private var nearbyState: TodayNearbyState = .idle
    @State private var chosenSlot: DateInterval?
    @State private var addedPulse = 0
    @AppStorage("liveActivitiesEnabled") private var liveActivities = true
    @State private var activitiesAllowed = ActivityAuthorizationInfo().areActivitiesEnabled

    private var location: LocationService { LocationService.shared }

    // MARK: Derived

    private var stop: Stop? { TripClock.stop(at: now, in: trip) }
    private var zone: TimeZone { TripClock.zone(for: now, in: trip) }
    private var day: DateInterval { TripClock.dayBounds(of: now, in: zone) }

    private var todaysEvents: [TripEvent] {
        trip.liveEvents.filter { e in
            guard e.status != .cancelled, e.kind != .note, let start = e.startAt else { return false }
            let end = max(e.effectiveEnd ?? start, start.addingTimeInterval(60))
            return start < day.end && end > day.start
        }
    }
    private var timedToday: [TripEvent] { todaysEvents.filter { $0.kind != .stay && !$0.allDay } }
    private var staysToday: [TripEvent] { todaysEvents.filter { $0.kind == .stay } }
    private var current: TripEvent? {
        timedToday.first { e in
            guard let s = e.startAt, let end = e.effectiveEnd else { return false }
            return s <= now && now < end
        }
    }
    private var next: TripEvent? {
        trip.liveEvents.first { e in
            guard e.status != .cancelled, e.kind != .note, e.kind != .stay, !e.allDay, let s = e.startAt else { return false }
            return s > now
        }
    }
    private var isActive: Bool { trip.phase(now: now) == .active }
    private var nextIsToday: Bool { next?.startAt.map { $0 < day.end } ?? false }

    private var todayWeather: DayWeather? {
        let key = TripClock.dayKey(now, in: zone)
        return weather?.daily.first { $0.date == key }
    }

    private var outdoorPlansLeft: [TripEvent] {
        timedToday.filter { $0.indoor == false && ($0.effectiveEnd ?? .distantPast) > now }
    }

    private var freeSlots: [DateInterval] {
        let window = DateInterval(start: TripClock.at(hour: 9, on: now, in: zone), end: TripClock.at(hour: 22, on: now, in: zone))
        let busy = timedToday.compactMap { e -> DateInterval? in
            guard let s = e.startAt, let end = e.effectiveEnd, end > s else { return nil }
            return DateInterval(start: s, end: end)
        }
        return FreeTimeFinder.gaps(busy: busy, window: window, now: now)
    }

    private var remindersDue: [ChecklistItem] {
        trip.checklist.filter { $0.listRaw == "todo" && !$0.isDone && ($0.dueDate.map { $0 < day.end } ?? false) }
            .sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }
    }

    // MARK: Body

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                header
                if trip.phase(now: now) == .upcoming, let start = trip.startDate {
                    Label("Your trip starts \(start.formatted(.relative(presentation: .named))).",
                          systemImage: "calendar.badge.clock")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let wet = todayWeather, wet.isWet, !outdoorPlansLeft.isEmpty { rainAlert(wet) }
                nextCard
                planCard
                if isActive, !freeSlots.isEmpty { freeTimeCard(proxy) }
                if !remindersDue.isEmpty { remindersCard }
                if isActive { nearbyCard.id("nearby") }
                budgetCard
                liveActivityCard
                quickLinks
            }
        }
        .vaultOpener($openRequest)
        .sensoryFeedback(.success, trigger: addedPulse)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
        .task(id: stop?.id) { await loadWeather() }
        .task(id: legKey) { await computeLeg() }
        .task(id: nearbyKey) { if isActive { await loadNearby() } }
        .task {
            if location.isAuthorized { location.requestIfNeeded() }
            if let p = profiles.first { await HomeZoneResolver.shared.resolve(lat: p.homeLat, lon: p.homeLon) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                now = .now
                activitiesAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
                if location.isAuthorized { location.requestIfNeeded() }
            }
        }
    }

    // MARK: Header (place, clocks, weather)

    private var header: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(dayLabel).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    Text(stop?.name ?? trip.title).font(.display(30)).foregroundStyle(.white).lineLimit(2)
                }
                Spacer()
                TimelineView(.everyMinute) { ctx in
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(TripClock.time(ctx.date, in: zone)).font(.display(30)).monospacedDigit().foregroundStyle(.white)
                            .contentTransition(.numericText())
                        Text("Local time").font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Local time \(TripClock.time(ctx.date, in: zone))"))
                }
            }
            homeTimeLine
            Divider().overlay(.white.opacity(0.25))
            weatherRow
        }
        .padding(Lune.Space.l)
        .background(Lune.dusk, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .shadow(color: Lune.accent.opacity(0.25), radius: 16, y: 8)
    }

    private var dayLabel: String {
        let days = trip.days
        let key = TripClock.dayKey(now, in: zone)
        if let i = days.firstIndex(where: { ISO8601.day($0) == key }) {
            return String(localized: "Day \(i + 1) of \(days.count) · \(TripClock.day(now, in: zone))")
        }
        return TripClock.day(now, in: zone)
    }

    @ViewBuilder private var homeTimeLine: some View {
        let home = HomeZoneResolver.shared.zone
        if let home, home.secondsFromGMT(for: now) != zone.secondsFromGMT(for: now) {
            Label {
                Text("Home \(TripClock.time(now, in: home)) · here is \(TripClock.offsetDescription(zone, relativeTo: home, at: now))")
            } icon: { Image(systemName: "house.fill") }
            .font(.footnote).foregroundStyle(.white.opacity(0.85))
        } else if home == nil, TripClock.differsFromDevice(zone, at: now) {
            Label {
                Text("This iPhone \(TripClock.time(now, in: .current)) · here is \(TripClock.offsetDescription(zone, relativeTo: .current, at: now))")
            } icon: { Image(systemName: "iphone") }
            .font(.footnote).foregroundStyle(.white.opacity(0.85))
        }
    }

    @ViewBuilder private var weatherRow: some View {
        if let weather {
            let fresh = Date().timeIntervalSince(weather.fetchedAt) < 3 * 3600
            HStack(alignment: .center, spacing: Lune.Space.m) {
                let code = (fresh ? weather.current?.weatherCode : nil) ?? todayWeather?.weatherCode
                Image(systemName: WeatherSymbol.name(for: code, isDay: (weather.current?.isDay ?? 1) == 1))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 34))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if fresh, let t = weather.current?.temperature {
                        Text("\(temp(t)) now").font(.headline).foregroundStyle(.white)
                    }
                    if let d = todayWeather {
                        Text(todayLine(d)).font(.subheadline).foregroundStyle(.white.opacity(0.9))
                    } else {
                        Text("No forecast for today yet").font(.subheadline).foregroundStyle(.white.opacity(0.9))
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 6) {
                if !fresh || weatherFailed || !Connectivity.shared.isOnline {
                    Pill(text: "Cached", systemImage: "clock.arrow.circlepath", tint: .white)
                }
                if weather.kind == "climate" {
                    Pill(text: "Typical climate, not a forecast", systemImage: "chart.bar", tint: .white)
                }
                Text("Updated \(weather.fetchedAt.formatted(.relative(presentation: .named)))")
                if let attribution = weather.attribution { Text("· \(attribution)").lineLimit(1) }
            }
            .font(.caption2).foregroundStyle(.white.opacity(0.75))
        } else if stop?.lat == nil {
            Text("Add a place with a location to see the weather.").font(.footnote).foregroundStyle(.white.opacity(0.8))
        } else if weatherFailed {
            Label("Weather unavailable offline (no saved forecast yet)", systemImage: "icloud.slash").font(.footnote).foregroundStyle(.white.opacity(0.8))
        } else {
            ProgressView().tint(.white)
        }
    }

    private func todayLine(_ d: DayWeather) -> String {
        var parts: [String] = []
        if let hi = d.tempMax, let lo = d.tempMin { parts.append(String(localized: "High \(temp(hi)) · Low \(temp(lo))")) }
        if let p = d.precipitationProbability { parts.append(String(localized: "Rain \(p)%")) }
        if let s = d.summary { parts.append(s) }
        return parts.joined(separator: " · ")
    }

    private func temp(_ c: Double) -> String {
        Measurement(value: c.rounded() == 0 ? 0 : c, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private func rainAlert(_ d: DayWeather) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            Label("Rain expected today", systemImage: "cloud.heavyrain.fill").font(.luneHeadline).foregroundStyle(EventKind.flight.color)
            Text(outdoorPlansLeft.count == 1
                 ? "\(todayLine(d)). You have 1 outdoor plan left: \(outdoorPlansLeft[0].title)."
                 : "\(todayLine(d)). You have \(outdoorPlansLeft.count) outdoor plans left.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button {
                appState.ask("It's going to rain today — swap my outdoor plans for indoor ones nearby", tripID: trip.id)
            } label: { Label("Find indoor alternatives", systemImage: "sparkles") }
            .buttonStyle(.borderedProminent)
            .tint(EventKind.flight.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard()
    }

    // MARK: Next up + leave by

    private var legKey: String {
        let here = location.location.map { String(format: "%.3f,%.3f", $0.coordinate.latitude, $0.coordinate.longitude) } ?? "-"
        return "\(next?.id.uuidString ?? "none")|\(here)|\(location.isAuthorized)"
    }

    private enum Origin {
        case here(CLLocationCoordinate2D)
        case stay(String, CLLocationCoordinate2D)
        case city(String, CLLocationCoordinate2D)

        var coordinate: CLLocationCoordinate2D {
            switch self { case .here(let c), .stay(_, let c), .city(_, let c): c }
        }
        var label: String {
            switch self {
            case .here: String(localized: "from where you are")
            case .stay(let name, _): String(localized: "from \(name)")
            case .city(let name, _): String(localized: "from central \(name)")
            }
        }
    }

    private var origin: Origin? {
        if location.isAuthorized, let loc = location.location, Date().timeIntervalSince(loc.timestamp) < 3600 {
            return .here(loc.coordinate)
        }
        let stays = trip.liveEvents.filter { $0.kind == .stay && $0.status != .cancelled }
        if let stay = stays.last(where: { ($0.startAt ?? .distantFuture) <= now && ($0.effectiveEnd ?? .distantPast) > now }) ?? stays.first(where: { ($0.startAt ?? .distantPast) > now }),
           let lat = stay.location?.lat, let lon = stay.location?.lon {
            return .stay(stay.location?.name ?? stay.title, CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        if let stop, let lat = stop.lat, let lon = stop.lon { return .city(stop.name, CLLocationCoordinate2D(latitude: lat, longitude: lon)) }
        return nil
    }

    private func destination(of e: TripEvent) -> CLLocationCoordinate2D? {
        if let lat = e.location?.lat, let lon = e.location?.lon { return CLLocationCoordinate2D(latitude: lat, longitude: lon) }
        let code = e.location?.iata ?? e.location?.name ?? ""
        if e.kind == .flight, code.count == 3, let a = AirportsDB.get(code) { return CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon) }
        return nil
    }

    private func computeLeg() async {
        guard let next, nextIsToday, let to = destination(of: next), let origin else { leg = nil; return }
        let from = origin.coordinate
        let meters = CLLocation(latitude: from.latitude, longitude: from.longitude).distance(from: CLLocation(latitude: to.latitude, longitude: to.longitude))
        let mode: RoutingService.Mode = next.kind == .flight ? .transit : RoutingService.preferredMode(meters: meters)
        let departure = max(Date(), (next.startAt ?? .now).addingTimeInterval(-3600))
        leg = await RoutingService.eta(from: from, to: to, mode: mode, departure: departure)
    }

    @ViewBuilder private var nextCard: some View {
        if let current, current.id != next?.id {
            HStack(spacing: Lune.Space.m) {
                CategoryIcon(kind: current.kind, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Now").font(.caption.weight(.bold)).foregroundStyle(Lune.coral)
                    Text(current.title).font(.headline)
                    if let end = current.effectiveEnd { Text("Until \(TripClock.time(end, in: zone))").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
            .accessibilityElement(children: .combine)
        }
        if let next, let start = next.startAt {
            let tz = TripClock.zone(for: start, event: next, in: trip)
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                HStack(alignment: .top, spacing: Lune.Space.m) {
                    CategoryIcon(kind: next.kind, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(nextIsToday ? "Next up" : "Next · \(TripClock.day(start, in: tz))")
                            .font(.caption.weight(.bold)).foregroundStyle(Lune.accent)
                        Text(next.title).font(.luneTitle3).lineLimit(3)
                        HStack(spacing: 6) {
                            Text(TripClock.time(start, in: tz)).monospacedDigit()
                            Text("·")
                            Text(start, format: .relative(presentation: .named))
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                        if let place = next.location?.name { Label(place, systemImage: "mappin").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                if nextIsToday { leaveBy(for: next, start: start) }
                HStack(spacing: Lune.Space.s) {
                    directionsMenu(for: next)
                    if let entryCode = BookingLinker.linkedBooking(for: next, in: trip)?.confirmationCode ?? next.confirmationCode {
                        CopyableCodeChip(code: entryCode, compact: true)
                    }
                    Spacer()
                }
                docChips(for: next)
            }
            .luneCard()
        } else if timedToday.isEmpty {
            EmptyStateView(symbol: "sun.max", title: "A free day", message: "Nothing planned today. Nearby ideas are below, or ask TripLune for suggestions.",
                           actionTitle: "Ask for ideas") {
                appState.ask(String(localized: "What should I do today in \(stop?.name ?? trip.title)?"), tripID: trip.id)
            }
        }
    }

    @ViewBuilder private func leaveBy(for event: TripEvent, start: Date) -> some View {
        if let leg {
            let leave = LeaveByCalculator.leaveBy(start: start, travelMinutes: leg.minutes, kind: event.kind)
            let urgency = LeaveByCalculator.urgency(leaveBy: leave, now: now)
            let tint: Color = switch urgency { case .late: Lune.danger; case .now: Lune.coral; case .soon: Lune.warning; case .relaxed: Lune.lagoon }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "figure.walk.departure").foregroundStyle(tint).accessibilityHidden(true)
                    Text(urgency == .late ? "You should have left at \(TripClock.time(leave, in: zone))"
                         : urgency == .now ? "Leave now" : "Leave by \(TripClock.time(leave, in: zone))")
                        .font(.headline).foregroundStyle(tint)
                }
                Text(legDescription(leg, kind: event.kind)).font(.caption).foregroundStyle(.secondary)
            }
            .padding(Lune.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.1), in: .rect(cornerRadius: Lune.Radius.s, style: .continuous))
            .accessibilityElement(children: .combine)
        } else if destination(of: event) == nil {
            Text("Add the place's location to get a leave-by time.").font(.caption).foregroundStyle(.secondary)
        } else if origin == nil {
            locationPrompt
        } else {
            ProgressView().controlSize(.small)
        }
        if case .here = origin {} else if leg != nil { locationPrompt }
    }

    private func legDescription(_ leg: TravelLeg, kind: EventKind) -> String {
        let mode: String = switch leg.mode {
        case "walk": String(localized: "walk"); case "transit": String(localized: "by public transport"); default: String(localized: "drive")
        }
        let source = leg.source == "mapkit" ? String(localized: "Apple Maps") : String(localized: "rough estimate")
        var text = String(localized: "\(leg.minutes) min \(mode) \(origin?.label ?? "") (\(source))")
        let buffer = LeaveByCalculator.bufferMinutes(for: kind)
        text += kind == .flight
            ? String(localized: " + 2 h at the airport — check your airline's advice.")
            : String(localized: " + \(buffer) min to spare.")
        return text
    }

    @ViewBuilder private var locationPrompt: some View {
        if location.authorization == .notDetermined {
            Button { location.requestIfNeeded() } label: { Label("Use my location for leave-by times", systemImage: "location") }
                .font(.footnote.weight(.semibold))
        } else if location.isDenied {
            HStack(spacing: 4) {
                Text("Location is off, so times start from your stay or the city centre.").font(.caption).foregroundStyle(.secondary)
                Button("Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    .font(.caption.weight(.semibold))
            }
        }
    }

    private func directionsMenu(for event: TripEvent) -> some View {
        Menu {
            Button { openDirections(to: event, mode: MKLaunchOptionsDirectionsModeTransit, flag: "r") } label: { Label("Public transport", systemImage: "tram.fill") }
            Button { openDirections(to: event, mode: MKLaunchOptionsDirectionsModeWalking, flag: "w") } label: { Label("Walking", systemImage: "figure.walk") }
            Button { openDirections(to: event, mode: MKLaunchOptionsDirectionsModeDriving, flag: "d") } label: { Label("Driving", systemImage: "car.fill") }
        } label: {
            Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill").font(.subheadline.weight(.semibold))
        } primaryAction: {
            let walk = (leg?.mode == "walk")
            openDirections(to: event, mode: walk ? MKLaunchOptionsDirectionsModeWalking : MKLaunchOptionsDirectionsModeTransit, flag: walk ? "w" : "r")
        }
        .buttonStyle(.borderedProminent)
        .tint(Lune.accent)
        .disabled(event.location == nil)
        .accessibilityHint(Text("Opens Apple Maps"))
    }

    private func openDirections(to event: TripEvent, mode: String, flag: String) {
        if let c = destination(of: event) {
            let item = MKMapItem(location: CLLocation(latitude: c.latitude, longitude: c.longitude), address: nil)
            item.name = event.location?.name ?? event.title
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode])
        } else if let query = event.location?.address ?? event.location?.name,
                  var comps = URLComponents(string: "https://maps.apple.com/") {
            comps.queryItems = [URLQueryItem(name: "daddr", value: query), URLQueryItem(name: "dirflg", value: flag)]
            if let url = comps.url { openURL(url) }
        }
    }

    @ViewBuilder private func docChips(for event: TripEvent) -> some View {
        let docs = BookingLinker.documents(for: BookableEntry(booking: BookingLinker.linkedBooking(for: event, in: trip), event: event), in: trip)
        if !docs.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(docs) { VaultDocumentChip(document: $0) { openRequest = $0 } } }
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Today's plan (bookings with codes and documents)

    @ViewBuilder private var planCard: some View {
        if !todaysEvents.isEmpty {
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                SectionHeader(title: "Today's plan", subtitle: "Times are local (\(TripClock.zoneLabel(zone, at: now)))")
                ForEach(timedToday) { e in planRow(e) }
                ForEach(staysToday) { e in planRow(e, isStay: true) }
            }
            .luneCard()
        }
    }

    private func planRow(_ e: TripEvent, isStay: Bool = false) -> some View {
        let booking = BookingLinker.linkedBooking(for: e, in: trip)
        let code = booking?.confirmationCode ?? e.confirmationCode
        let done = (e.effectiveEnd ?? .distantFuture) < now
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: Lune.Space.m) {
                Text(isStay ? String(localized: "Stay") : (e.startAt.map { TripClock.time($0, in: zone) } ?? ""))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 52, alignment: .leading)
                    .foregroundStyle(done ? .secondary : .primary)
                CategoryIcon(kind: e.kind, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(.subheadline.weight(.semibold)).strikethrough(done, color: .secondary)
                        .foregroundStyle(done ? .secondary : .primary)
                    if let place = e.location?.name, place != e.title { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if e.id == current?.id { Pill(text: "Now", tint: Lune.coral, filled: true) }
                else if e.status != .proposal, e.status != .selected { StatusBadge(status: e.status) }
            }
            if code != nil || !BookingLinker.documents(for: BookableEntry(booking: booking, event: e), in: trip).isEmpty {
                HStack(spacing: 6) {
                    if let code { CopyableCodeChip(code: code, compact: true) }
                    docChips(for: e)
                }
                .padding(.leading, 52 + Lune.Space.m)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Free time

    private func freeTimeCard(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Free time", subtitle: "Gaps of 90 minutes or more")
            ForEach(freeSlots, id: \.start) { slot in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "cup.and.saucer.fill").foregroundStyle(EventKind.rest.color).accessibilityHidden(true)
                        Text("\(TripClock.time(slot.start, in: zone)) – \(TripClock.time(slot.end, in: zone))").font(.headline.monospacedDigit())
                        Text(TripClock.duration(slot.duration)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: Lune.Space.s) {
                        Button {
                            chosenSlot = slot
                            withAnimation { proxy.scrollTo("nearby", anchor: .top) }
                        } label: { Label("Ideas nearby", systemImage: "mappin.and.ellipse") }
                        .buttonStyle(.bordered)
                        Button {
                            appState.ask(String(localized: "I'm free from \(TripClock.time(slot.start, in: zone)) to \(TripClock.time(slot.end, in: zone)) today in \(stop?.name ?? trip.title). What could I do nearby?"),
                                         tripID: trip.id)
                        } label: { Label("Ask TripLune", systemImage: "sparkles") }
                        .buttonStyle(.bordered)
                    }
                    .font(.subheadline)
                    .controlSize(.small)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .luneCard()
    }

    // MARK: Reminders

    private var remindersCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            SectionHeader(title: "Reminders")
            ForEach(remindersDue) { item in
                Button {
                    withAnimation(.snappy) { item.isDone = true }
                    context.saveQuietly()
                    addedPulse += 1
                } label: {
                    HStack(spacing: Lune.Space.m) {
                        Image(systemName: "circle").font(.title3).foregroundStyle(Lune.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.subheadline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            if let due = item.dueDate, due < day.start {
                                Text("Overdue · \(TripClock.day(due, in: zone))").font(.caption).foregroundStyle(Lune.danger)
                            }
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(item.title))
                .accessibilityHint(Text("Marks it as done"))
            }
            NavigationLink { ChecklistView(trip: trip, list: "todo") } label: {
                Text("All tasks").font(.subheadline.weight(.semibold))
            }
        }
        .luneCard()
    }

    // MARK: Nearby

    private var nearbyKey: String {
        let o = origin.map { String(format: "%.3f,%.3f", $0.coordinate.latitude, $0.coordinate.longitude) } ?? "-"
        return "\(nearbyCategory.rawValue)|\(o)|\(Connectivity.shared.isOnline)"
    }

    private var nearbyCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Nearby", subtitle: origin.map { LocalizedStringKey($0.label.prefix(1).uppercased() + $0.label.dropFirst()) })
            HStack(spacing: 8) {
                ForEach(TodayNearbyCategory.allCases) { c in
                    ChoiceChip(title: c.label, symbol: c.symbol, isOn: nearbyCategory == c) { nearbyCategory = c }
                }
            }
            if let chosenSlot {
                HStack {
                    Label("Adding to your free time at \(TripClock.time(chosenSlot.start, in: zone))", systemImage: "clock")
                        .font(.caption.weight(.semibold)).foregroundStyle(Lune.accent)
                    Spacer()
                    Button("Clear") { self.chosenSlot = nil }.font(.caption)
                }
            }
            switch nearbyState {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity)
            case .offline:
                Label("Nearby ideas need a connection.", systemImage: "wifi.slash").font(.subheadline).foregroundStyle(.secondary)
            case .noLocation:
                Text("Add a stop with a location, or allow location, to see places nearby.").font(.subheadline).foregroundStyle(.secondary)
                locationPrompt
            case .failed:
                Label("Couldn't load nearby places.", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.secondary)
            case .loaded:
                if nearby.isEmpty {
                    Text("Nothing found within walking distance.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(nearby) { place in nearbyRow(place) }
                Text("Places from Apple Maps.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .luneCard()
    }

    private func nearbyRow(_ place: TodayNearbyPlace) -> some View {
        HStack(spacing: Lune.Space.m) {
            Image(systemName: place.category.symbol)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(place.category.tint.gradient, in: .rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(Measurement(value: place.meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)) + (place.address.map { " · \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { addToToday(place) } label: { Label("Add to today", systemImage: "plus.circle.fill").labelStyle(.iconOnly).font(.title2) }
                .buttonStyle(.plain)
                .foregroundStyle(Lune.accent)
                .accessibilityLabel(Text("Add \(place.name) to today"))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Add to today")) { addToToday(place) }
    }

    private func loadNearby() async {
        guard let origin else { nearbyState = .noLocation; return }
        guard Connectivity.shared.isOnline else { nearbyState = .offline; return }
        nearbyState = .loading
        let request = MKLocalPointsOfInterestRequest(center: origin.coordinate, radius: 1200)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [nearbyCategory.poi])
        do {
            let response = try await MKLocalSearch(request: request).start()
            let here = CLLocation(latitude: origin.coordinate.latitude, longitude: origin.coordinate.longitude)
            nearby = response.mapItems.compactMap { item -> TodayNearbyPlace? in
                guard let name = item.name else { return nil }
                return TodayNearbyPlace(name: name, category: nearbyCategory, lat: item.location.coordinate.latitude, lon: item.location.coordinate.longitude,
                                   address: item.address?.shortAddress, meters: here.distance(from: item.location), website: item.url?.absoluteString)
            }
            .sorted { $0.meters < $1.meters }
            .prefix(6).map { $0 }
            nearbyState = .loaded
        } catch {
            nearbyState = Connectivity.shared.isOnline ? .failed : .offline
        }
    }

    private func addToToday(_ place: TodayNearbyPlace) {
        let slot = chosenSlot ?? freeSlots.first
        var start = slot?.start ?? now
        if start < now { start = now }
        // Round up to the next quarter hour.
        let quarter = 15.0 * 60
        start = Date(timeIntervalSinceReferenceDate: (start.timeIntervalSinceReferenceDate / quarter).rounded(.up) * quarter)
        var end = start.addingTimeInterval(TimeInterval(place.category.minutes * 60))
        if let slot, end > slot.end, slot.end > start { end = slot.end }
        let event = TripEvent(kind: place.category.eventKind, title: place.name, startAt: start, endAt: end,
                              location: PlaceRef(name: place.name, address: place.address, lat: place.lat, lon: place.lon,
                                                 source: "apple_maps", website: place.website),
                              status: .selected)
        event.timezone = zone.identifier
        event.stopID = stop?.id
        if place.category == .museum { event.indoor = true }
        event.trip = trip
        context.insert(event)
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        Task { await NotificationService.reschedule(for: trip) }
        WidgetBridge.refresh(context: context)
        chosenSlot = nil
        addedPulse += 1
        appState.show(String(localized: "Added \(place.name) at \(TripClock.time(start, in: zone))"), symbol: "calendar.badge.plus")
    }

    // MARK: Budget

    @ViewBuilder private var budgetCard: some View {
        let money = budgetFigures
        if money.budget != nil || money.spent > 0 || money.booked > 0 {
            VStack(alignment: .leading, spacing: Lune.Space.s) {
                SectionHeader(title: "Budget")
                if let left = BudgetMath.remaining(budget: money.budget, spent: money.spent, booked: money.booked), let budget = money.budget {
                    HStack(alignment: .firstTextBaseline) {
                        Text(left, format: .currency(code: trip.currency).precision(.fractionLength(0)))
                            .font(.display(28)).monospacedDigit()
                            .foregroundStyle(left < 0 ? Lune.danger : .primary)
                        Text(left < 0 ? "over budget" : "left of \(budget.formatted(.currency(code: trip.currency).precision(.fractionLength(0))))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressView(value: BudgetMath.usedFraction(budget: budget, spent: money.spent, booked: money.booked))
                        .tint(left < 0 ? Lune.danger : Lune.lagoon)
                    if left > 0, money.daysLeft > 0 {
                        Text("About \((left / Double(money.daysLeft)).formatted(.currency(code: trip.currency).precision(.fractionLength(0)))) a day for the \(money.daysLeft) days left")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("No budget set for this trip.").font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Spent \(money.spent.formatted(.currency(code: trip.currency).precision(.fractionLength(0)))) · Booked \(money.booked.formatted(.currency(code: trip.currency).precision(.fractionLength(0)))) — a simple estimate\(money.skipped > 0 ? String(localized: "; \(money.skipped) amounts without a saved exchange rate aren't counted") : "").")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .luneCard()
        }
    }

    private var budgetFigures: (budget: Double?, spent: Double, booked: Double, skipped: Int, daysLeft: Int) {
        var spent = 0.0, booked = 0.0, skipped = 0
        func inTrip(_ amount: Double, _ currency: String?, rate: Double? = nil) -> Double? {
            let c = currency ?? trip.currency
            if c == trip.currency { return amount }
            if let rate { return amount * rate }
            return CurrencyService.shared.convertCached(amount, from: c, to: trip.currency)
        }
        let expenses = trip.liveExpenses.filter { !$0.isSettlement }
        for x in expenses {
            if let v = inTrip(x.amount, x.currency, rate: x.fxRateToTrip) { spent += v } else { skipped += 1 }
        }
        let paidEvents = Set(expenses.compactMap(\.eventID))
        for b in trip.liveBookings where b.status == .confirmed {
            guard let amount = b.priceAmount else { continue }
            if let e = BookingLinker.linkedEvent(for: b, in: trip.liveEvents), paidEvents.contains(e.id) { continue }
            if let v = inTrip(amount, b.priceCurrency) { booked += v } else { skipped += 1 }
        }
        let key = TripClock.dayKey(now, in: zone)
        let days = trip.days.map(ISO8601.day)
        let daysLeft = days.firstIndex(of: key).map { days.count - $0 } ?? (trip.phase(now: now) == .upcoming ? days.count : 0)
        return (trip.budgetTotal, spent, booked, skipped, daysLeft)
    }

    // MARK: Live Activity + links

    private var liveActivityCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            Toggle(isOn: $liveActivities) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next step on Lock Screen").font(.subheadline.weight(.semibold))
                    Text("A Live Activity shows your next plan and when to leave.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .tint(Lune.accent)
            .disabled(!activitiesAllowed)
            if !activitiesAllowed {
                HStack(spacing: 4) {
                    Text("Live Activities are turned off for TripLune.").font(.caption).foregroundStyle(.secondary)
                    Button("Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.font(.caption.weight(.semibold))
                }
            }
        }
        .luneCard()
        .onChange(of: liveActivities) { _, on in
            Task {
                if on {
                    await WidgetBridge.updateLiveActivity(trip: trip, next: next)
                } else {
                    for activity in Activity<NextStepAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
                }
            }
        }
    }

    private var quickLinks: some View {
        HStack(spacing: Lune.Space.s) {
            NavigationLink { DocumentsView(trip: trip) } label: { quickLink("Documents", "doc.on.doc.fill") }
            NavigationLink { TripBookingsView(trip: trip).navigationTitle("Bookings") } label: { quickLink("Bookings", "ticket.fill") }
            NavigationLink { TravelToolsView(trip: trip) } label: { quickLink("Tools", "wrench.and.screwdriver.fill") }
        }
        .buttonStyle(.pressable)
    }

    private func quickLink(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Lune.accent)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Lune.Space.m)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
    }

    // MARK: Weather loading

    private func loadWeather() async {
        guard let lat = stop?.lat, let lon = stop?.lon else { return }
        if weather == nil { weather = WeatherService.shared.cached(lat: lat, lon: lon) }
        do {
            weather = try await WeatherService.shared.report(lat: lat, lon: lon)
            weatherFailed = false
        } catch {
            weatherFailed = true
        }
        await TripExtraReminders.reschedule(for: trip)
    }
}

// MARK: - Nearby model

enum TodayNearbyState { case idle, loading, loaded, offline, noLocation, failed }

enum TodayNearbyCategory: String, CaseIterable, Identifiable {
    case cafe, restaurant, museum
    var id: String { rawValue }
    var label: LocalizedStringKey { switch self { case .cafe: "Cafés"; case .restaurant: "Restaurants"; case .museum: "Museums" } }
    var symbol: String { switch self { case .cafe: "cup.and.saucer.fill"; case .restaurant: "fork.knife"; case .museum: "building.columns.fill" } }
    var tint: Color { switch self { case .cafe: EventKind.rest.color; case .restaurant: EventKind.restaurant.color; case .museum: EventKind.activity.color } }
    var poi: MKPointOfInterestCategory { switch self { case .cafe: .cafe; case .restaurant: .restaurant; case .museum: .museum } }
    var eventKind: EventKind { self == .museum ? .activity : .restaurant }
    var minutes: Int { switch self { case .cafe: 45; case .restaurant: 90; case .museum: 120 } }
}

struct TodayNearbyPlace: Identifiable {
    let id = UUID()
    let name: String
    let category: TodayNearbyCategory
    let lat: Double
    let lon: Double
    let address: String?
    let meters: Double
    let website: String?
}
