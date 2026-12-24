import MapKit
import SwiftData
import SwiftUI

// MARK: - Event row

struct EventRow: View {
    let event: TripEvent
    var tripCurrency: String
    var conflict: ItineraryLogic.Conflict?
    var highlighted = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            timeColumn
            HStack(alignment: .top, spacing: 12) {
                CategoryIcon(kind: event.kind, size: 40)
                VStack(alignment: .leading, spacing: 5) {
                    Text(event.title)
                        .font(.headline)
                        .foregroundStyle(event.status == .cancelled ? .secondary : .primary)
                        .strikethrough(event.status == .cancelled)
                        .multilineTextAlignment(.leading)
                    if let place = event.location?.name, place != event.title {
                        Label(place, systemImage: event.kind.isTransport ? "arrow.up.right" : "mappin")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if let to = event.endLocation?.name, event.kind.isTransport {
                        Label(to, systemImage: "arrow.down.right").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    FlowLayout(spacing: 6) {
                        StatusBadge(status: event.status)
                        if let minutes = TripsUI.durationMinutes(event), minutes > 0, !event.allDay, event.kind != .stay {
                            Pill(text: LocalizedStringKey(TripsUI.duration(minutes: minutes)), systemImage: "hourglass", tint: .secondary)
                        }
                        switch event.flexibility {
                        case .fixed: Pill(text: "Fixed time", systemImage: "lock.fill", tint: .secondary)
                        case .optional: Pill(text: "Optional", systemImage: "questionmark.circle", tint: Lune.gold)
                        case .flexible: EmptyView()
                        }
                        if event.indoor == true { Pill(text: "Indoor", systemImage: "house", tint: .secondary) }
                    }
                    if let conflict {
                        Label(conflict.message, systemImage: ConflictStyle.symbol(conflict.severity))
                            .font(.caption)
                            .foregroundStyle(ConflictStyle.color(conflict.severity))
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                if let amount = event.priceAmount {
                    PriceText(amount: amount, currency: event.priceCurrency ?? tripCurrency, font: .subheadline.weight(.semibold))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Lune.Radius.m, style: .continuous)
                .strokeBorder(highlighted ? Lune.accent : (conflict.map { ConflictStyle.color($0.severity).opacity(0.5) } ?? .clear),
                              lineWidth: highlighted ? 2 : 1)
        }
        .overlay(alignment: .leading) {
            if event.flexibility == .optional {
                RoundedRectangle(cornerRadius: 2).fill(Lune.gold.opacity(0.7)).frame(width: 3).padding(.vertical, 10)
            }
        }
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
        .opacity(event.flexibility == .optional || event.status == .cancelled ? 0.78 : 1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var timeColumn: some View {
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            if let s = event.startAt {
                if event.allDay {
                    Text("All day").font(.caption.weight(.semibold))
                } else if event.kind == .stay {
                    Text("Check-in").font(.caption2).foregroundStyle(.secondary)
                    Text(TripsUI.time(s, event.timeZone)).font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text(TripsUI.time(s, event.timeZone)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    if let e = event.effectiveEnd, e > s {
                        Text(TripsUI.time(e, event.timeZone)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if event.timeZone.secondsFromGMT(for: s) != TimeZone.current.secondsFromGMT(for: s),
                       let abbr = event.timeZone.abbreviation(for: s) {
                        Text(abbr).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            } else {
                Image(systemName: "lightbulb").foregroundStyle(.secondary).accessibilityLabel(Text("Not scheduled"))
            }
        }
        .frame(minWidth: typeSize.isAccessibilitySize ? nil : 54, alignment: .trailing)
    }
}

struct EventDragPreview: View {
    let event: TripEvent
    var body: some View {
        HStack(spacing: 8) {
            CategoryIcon(kind: event.kind, size: 28)
            Text(event.title).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: .capsule)
    }
}

// MARK: - Day header

struct DayHeader: View {
    let day: DayKey
    let index: Int?
    let city: String?
    let weather: (weather: DayWeather, source: TripWeather.Source)?
    let itemCount: Int
    let overloaded: Bool
    var canEdit = true
    let onAdd: () -> Void
    let onOptimise: () -> Void
    let onMap: () -> Void
    let onDayView: () -> Void

    private var isToday: Bool { day == DayKey(.now) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(TripsUI.dayTitle(day)).font(.headline)
                    if isToday { Pill(text: "Today", tint: Lune.coral, filled: true) }
                    if overloaded {
                        Image(systemName: "gauge.with.dots.needle.67percent").foregroundStyle(Lune.gold)
                            .accessibilityLabel(Text("Busy day"))
                    }
                }
                HStack(spacing: 6) {
                    if let index { Text("Day \(index)").font(.subheadline.weight(.semibold)).foregroundStyle(Lune.accent) }
                    if let city { Text(city).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            Spacer(minLength: 4)
            if let w = weather {
                VStack(alignment: .trailing, spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: WeatherSymbol.name(for: w.weather.weatherCode)).symbolRenderingMode(.multicolor)
                        if let hi = w.weather.tempMax { Text("\(Int(hi.rounded()))°").monospacedDigit() }
                    }
                    .font(.subheadline.weight(.semibold))
                    Text(w.source.label).font(.caption2).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Menu {
                if canEdit {
                    Button(action: onAdd) { Label("Add to this day", systemImage: "plus") }
                    Button(action: onOptimise) { Label("Optimise day", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                        .disabled(itemCount < 2)
                }
                Button(action: onMap) { Label("Show day on map", systemImage: "map") }
                Button(action: onDayView) { Label("Open day view", systemImage: "calendar.day.timeline.left") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .accessibilityLabel(Text("Day options"))
        }
        .padding(.horizontal, Lune.Space.l)
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Travel between items

struct TravelConnector: View {
    let leg: TravelLeg
    let destination: PlaceRef?
    let tight: Bool

    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(tight ? Lune.warning : Color.secondary.opacity(0.35))
                .frame(width: 2, height: 26)
                .padding(.leading, 82)
                .accessibilityHidden(true)
            Button {
                if let destination { TripsUI.openInMaps(destination, directions: true) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: TripsUI.legSymbol(leg.mode))
                    Text(TripsUI.duration(minutes: leg.minutes))
                    if let m = leg.meters {
                        Text("·")
                        Text(Measurement(value: m, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)))
                    }
                    if leg.source != "mapkit" { Text("est.").italic() }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(tight ? Lune.warning : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(accessibilityText))
            .accessibilityHint(Text("Opens directions in Maps"))
            Spacer()
        }
    }

    private var accessibilityText: String {
        let mode = switch leg.mode {
        case "walk": String(localized: "walk")
        case "transit": String(localized: "by public transport")
        default: String(localized: "by car")
        }
        let est = leg.source == "mapkit" ? "" : String(localized: ", estimate")
        return String(localized: "\(TripsUI.duration(minutes: leg.minutes)) \(mode) to the next item\(est)")
    }
}

/// Keeps `travelToNext` on each item up to date with MapKit ETAs (falls back to labelled estimates).
enum TravelTimes {
    static func timedItems(_ list: [TripEvent]) -> [TripEvent] {
        list.filter { $0.startAt != nil && !$0.allDay && $0.kind != .stay && $0.status != .cancelled }
            .sorted(by: TripEvent.chronological)
    }

    /// The leg to show between two consecutive items (stored one if it still matches, otherwise an estimate).
    static func leg(from a: TripEvent, to b: TripEvent) -> TravelLeg? {
        if a.kind.isTransport && a.endLocation == nil { return nil }
        guard let pa = TripsUI.point(a.endLocation ?? a.location), let pb = TripsUI.point(b.location) else { return nil }
        let straight = ItineraryLogic.meters(pa, pb)
        guard straight < ItineraryLogic.maxCityLegMeters, straight > 30 else { return nil }
        if let leg = a.travelToNext, plausible(leg, straight: straight) { return leg }
        let e = ItineraryLogic.bestCityLeg(pa, pb)
        return TravelLeg(mode: e.mode.rawValue, minutes: e.minutes, meters: e.meters, source: "triplune_estimate")
    }

    static func plausible(_ leg: TravelLeg, straight: Double) -> Bool {
        guard let m = leg.meters else { return false }
        if leg.source == "mapkit" { return m >= straight * 0.8 && m <= max(straight * 3, straight + 1500) }
        return abs(m - straight * 1.3) <= max(80, straight * 0.12) || abs(m - straight * 1.4) <= max(80, straight * 0.12)
            || abs(m - straight * 1.35) <= max(80, straight * 0.12)
    }

    static func signature(_ list: [TripEvent]) -> String {
        timedItems(list).map { e in
            "\(e.id.uuidString.prefix(6))\(e.location?.lat ?? 0)\(e.endLocation?.lat ?? 0)"
        }.joined(separator: "|")
    }

    static func update(_ list: [TripEvent], context: ModelContext) async {
        let timed = timedItems(list)
        guard timed.count > 1 else { return }
        var changed = false
        for (a, b) in zip(timed, timed.dropFirst()) {
            if Task.isCancelled { return }
            if a.kind.isTransport && a.endLocation == nil { continue }
            guard let pa = TripsUI.point(a.endLocation ?? a.location), let pb = TripsUI.point(b.location) else { continue }
            let straight = ItineraryLogic.meters(pa, pb)
            guard straight < ItineraryLogic.maxCityLegMeters, straight > 30 else { continue }
            if let leg = a.travelToNext, plausible(leg, straight: straight),
               leg.source == "mapkit" || !Connectivity.shared.isOnline { continue }
            let mode = RoutingService.preferredMode(meters: straight * 1.3)
            let leg = await RoutingService.eta(from: CLLocationCoordinate2D(latitude: pa.lat, longitude: pa.lon),
                                               to: CLLocationCoordinate2D(latitude: pb.lat, longitude: pb.lon),
                                               mode: mode, departure: max(.now, a.effectiveEnd ?? .now))
            if Task.isCancelled { return }
            if a.travelToNext != leg {
                a.travelToNext = leg
                a.touch("travelToNext")
                changed = true
            }
        }
        if changed {
            context.saveQuietly()
            SyncEngine.shared.schedule(context)
        }
    }
}

// MARK: - Optimise day

struct OptimiseDaySheet: View {
    let trip: Trip
    let day: DayKey
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    private var events: [TripEvent] { trip.liveEvents.filter { $0.dayKey == day } }

    /// Start from the stay for that night, else the city centre of the stop.
    private var origin: ItineraryLogic.Point? {
        let dayStart = day.start(in: TripsUI.timeZone(for: day, in: trip))
        let dayEnd = dayStart.addingTimeInterval(86400)
        if let stay = trip.liveEvents.first(where: { e in
            guard e.kind == .stay, e.status != .cancelled, let s = e.startAt, let end = e.effectiveEnd else { return false }
            return s < dayEnd && end > dayStart
        }), let p = TripsUI.point(stay.location) { return p }
        if let stop = TripsUI.stop(for: day, in: trip), let lat = stop.lat, let lon = stop.lon { return .init(lat: lat, lon: lon) }
        return nil
    }

    var body: some View {
        let plan = ItineraryLogic.optimiseDay(events.map(\.planItem), from: origin)
        NavigationStack {
            List {
                if let plan, plan.orderChanged || plan.timesChanged {
                    Section {
                        LabeledContent("Distance between stops") {
                            Text("\(distance(plan.metersBefore)) → \(distance(plan.metersAfter))").monospacedDigit()
                        }
                        Text("Straight-line estimate from \(origin == nil ? String(localized: "the first item") : String(localized: "where you're staying")). Fixed-time items stay where they are.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("New order") {
                        ForEach(plan.slots) { slot in
                            if let e = events.first(where: { $0.id == slot.id }) {
                                HStack(spacing: 12) {
                                    CategoryIcon(kind: e.kind, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(e.title).font(.subheadline.weight(.semibold))
                                        HStack(spacing: 4) {
                                            Text(TripsUI.time(slot.oldStart, e.timeZone)).strikethrough(slot.oldStart != slot.newStart)
                                                .foregroundStyle(.secondary)
                                            if slot.oldStart != slot.newStart {
                                                Image(systemName: "arrow.right").font(.caption2)
                                                Text(TripsUI.time(slot.newStart, e.timeZone)).foregroundStyle(Lune.accent).fontWeight(.semibold)
                                            }
                                        }
                                        .font(.caption)
                                        .monospacedDigit()
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label(plan == nil ? "Nothing to optimise" : "Already in a good order", systemImage: "checkmark.circle")
                    } description: {
                        Text(plan == nil
                             ? "Optimising needs at least two flexible items with a location on this day."
                             : "Reordering wouldn't shorten the distance between your stops.")
                    }
                }
            }
            .navigationTitle(TripsUI.dayTitle(day))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { apply(plan) }
                        .disabled(!(plan.map { $0.orderChanged || $0.timesChanged } ?? false))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func distance(_ m: Double) -> String {
        Measurement(value: m, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    private func apply(_ plan: ItineraryLogic.OptimisePlan?) {
        guard let plan else { return }
        for slot in plan.slots {
            if let e = events.first(where: { $0.id == slot.id }) { TripMutations.setTimes(e, start: slot.newStart, end: slot.newEnd) }
        }
        TripMutations.commit(trip, context: context)
        appState.show(String(localized: "Day reordered"), symbol: "point.topleft.down.to.point.bottomright.curvepath")
        dismiss()
    }
}

// MARK: - Event actions (context menus)

struct EventActionsMenu: View {
    let event: TripEvent
    let trip: Trip
    let days: [DayKey]
    let onEdit: () -> Void
    let onDelete: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(TripSelection.self) private var selection
    @Environment(AppState.self) private var appState

    var body: some View {
        if TripsUI.canEdit(trip) {
            Button(action: onEdit) { Label("Edit", systemImage: "pencil") }
            Button { TripMutations.duplicate(event, context: context) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Menu {
                ForEach(days, id: \.self) { d in
                    Button(TripsUI.dayTitle(d)) { move(to: d) }
                        .disabled(d == event.dayKey)
                }
                if event.startAt != nil {
                    Divider()
                    Button { TripMutations.unschedule(event, context: context) } label: { Label("Back to ideas", systemImage: "lightbulb") }
                }
            } label: {
                Label("Move to day", systemImage: "calendar")
            }
            Menu {
                Picker("Timing", selection: Binding(get: { event.flexibility }, set: {
                    event.flexibility = $0
                    TripMutations.commit(trip, context: context)
                })) {
                    Label("Fixed time", systemImage: "lock").tag(Flexibility.fixed)
                    Label("Flexible", systemImage: "arrow.left.and.right").tag(Flexibility.flexible)
                    Label("Optional", systemImage: "questionmark.circle").tag(Flexibility.optional)
                }
            } label: {
                Label(event.flexibility == .optional ? "Optional" : "Mark optional", systemImage: "questionmark.circle")
            }
            Menu {
                Picker("Status", selection: Binding(get: { event.status }, set: {
                    event.status = $0
                    TripMutations.commit(trip, context: context)
                })) {
                    ForEach(BookingStatus.allCases) { s in Label(s.label, systemImage: s.symbol).tag(s) }
                }
            } label: {
                Label("Status", systemImage: event.status.symbol)
            }
            Divider()
        }
        if event.location?.hasCoordinate == true {
            Button { selection.show(event, in: .map) } label: { Label("Show on map", systemImage: "map") }
        }
        if let place = event.location {
            Button { TripsUI.openInMaps(place) } label: { Label("Open in Apple Maps", systemImage: "map.fill") }
            Button { TripsUI.openInMaps(place, directions: true) } label: {
                Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond")
            }
        }
        if TripsUI.canEdit(trip) {
            Divider()
            Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
        }
    }

    private func move(to day: DayKey) {
        if !TripMutations.move(event, to: day, in: trip, context: context) {
            appState.show(String(localized: "Couldn't move it there."), symbol: "exclamationmark.triangle", error: true)
        } else {
            appState.show(String(localized: "Moved to \(TripsUI.dayTitle(day))"), symbol: "calendar")
        }
    }
}
