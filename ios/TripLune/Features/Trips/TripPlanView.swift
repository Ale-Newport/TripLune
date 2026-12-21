import SwiftData
import SwiftUI

/// The Plan section: the day-by-day itinerary plus calendar views (day, week, month, timeline, cities), sharing the
/// same filters, colours and icons.
struct TripPlanView: View {
    let trip: Trip
    @Environment(TripSelection.self) private var selection
    @State private var editor: EditorRequest?
    @State private var searching = false
    @FocusState private var searchFocused: Bool

    struct EditorRequest: Identifiable {
        let id = UUID()
        var event: TripEvent?
        var day: Date?
    }

    var body: some View {
        @Bindable var selection = selection
        VStack(spacing: 0) {
            controls
            Group {
                switch selection.planMode {
                case .list:
                    ItineraryListView(trip: trip, onEdit: edit, onAdd: add)
                case .day:
                    DayCalendarView(trip: trip, onEdit: edit, onAdd: add)
                case .week:
                    WeekCalendarView(trip: trip, onEdit: edit)
                case .month:
                    MonthCalendarView(trip: trip)
                case .timeline:
                    TripTimelineView(trip: trip, onEdit: edit)
                case .cities:
                    TripCitiesView(trip: trip)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .luneScreenBackground()
        .sheet(item: $editor) { r in EventEditorView(trip: trip, event: r.event, defaultDay: r.day) }
    }

    private func edit(_ e: TripEvent) { editor = EditorRequest(event: e) }
    private func add(_ day: Date?) { editor = EditorRequest(day: day) }

    private var controls: some View {
        @Bindable var selection = selection
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("View", selection: $selection.planMode) {
                    ForEach(PlanMode.allCases) { m in
                        Image(systemName: m.symbol).accessibilityLabel(Text(m.title)).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                Button {
                    withAnimation(.spring(duration: 0.3)) { searching.toggle() }
                    searchFocused = searching
                    if !searching { selection.search = "" }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 32)
                        .foregroundStyle(selection.search.isEmpty ? Color.primary : Lune.accent)
                }
                .accessibilityLabel(Text("Search the plan"))
                filterMenu
                if TripsUI.canEdit(trip) {
                    Button { add(defaultAddDay) } label: {
                        Image(systemName: "plus").font(.body.weight(.bold)).frame(width: 32, height: 32)
                    }
                    .buttonStyle(.luneProminent)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel(Text("Add to the plan"))
                }
            }
            Text(selection.planMode.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search this trip", text: $selection.search)
                        .focused($searchFocused)
                        .submitLabel(.search)
                    if !selection.search.isEmpty {
                        Button { selection.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .accessibilityLabel(Text("Clear search"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(.quaternary.opacity(0.6), in: .capsule)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !selection.kindGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(KindGroup.allCases.filter { selection.kindGroups.contains($0) }) { g in
                            Button { selection.kindGroups.remove(g) } label: {
                                Pill(text: g.label, systemImage: "xmark", tint: g.color)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Remove filter"))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Lune.Space.l)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private var filterMenu: some View {
        @Bindable var selection = selection
        return Menu {
            Button { selection.kindGroups = [] } label: { Label("Show everything", systemImage: "square.grid.2x2") }
            Divider()
            ForEach(KindGroup.allCases) { g in
                Toggle(isOn: Binding(get: { selection.kindGroups.contains(g) }, set: { on in
                    if on { selection.kindGroups.insert(g) } else { selection.kindGroups.remove(g) }
                })) {
                    Label(g.label, systemImage: g.symbol)
                }
            }
        } label: {
            Image(systemName: selection.kindGroups.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.title3)
                .frame(width: 36, height: 32)
                .foregroundStyle(selection.kindGroups.isEmpty ? Color.primary : Lune.accent)
        }
        .accessibilityLabel(Text("Filter by category"))
    }

    private var defaultAddDay: Date? {
        if let d = selection.day { return d.start(in: .current) }
        guard let s = trip.startDate else { return nil }
        let today = Calendar.current.startOfDay(for: .now)
        if let e = trip.endDate, today >= s, today <= e { return today }
        return s
    }
}

// MARK: - Itinerary list

struct ItineraryListView: View {
    let trip: Trip
    let onEdit: (TripEvent) -> Void
    let onAdd: (Date?) -> Void

    @Environment(TripSelection.self) private var selection
    @Environment(TripWeather.self) private var weather
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTarget: DropTarget?
    @State private var pendingDelete: TripEvent?
    @State private var optimising: DayKey?
    @State private var highlighted: UUID?
    @State private var drops = 0
    @State private var editingTrip = false

    enum DropTarget: Hashable {
        case event(UUID), dayEnd(DayKey), ideas
    }

    var body: some View {
        let all = trip.liveEvents
        let visible = all.filter(selection.matches)
        let ideas = visible.filter { $0.startAt == nil }
        let byDay = Dictionary(grouping: visible.filter { $0.startAt != nil }) { $0.dayKey! }
        let allDays = TripsUI.dayKeys(for: trip, events: all)
        let days = selection.isFiltering ? allDays.filter { byDay[$0] != nil } : allDays
        let tripDays = trip.days.map { DayKey($0) }
        let conflicts = TripsUI.conflicts(trip)
        let rowConflicts = Self.rowConflicts(conflicts)
        let overloadedDays = Set(conflicts.filter { $0.kind == .overloadedDay }
            .compactMap { c in c.eventIDs.first.flatMap { id in all.first { $0.id == id }?.dayKey } })

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if !conflicts.isEmpty, !selection.isFiltering {
                        ConflictsBanner(conflicts: conflicts) { c in
                            if let id = c.eventIDs.first { reveal(id, proxy: proxy) }
                        }
                        .padding(.horizontal, Lune.Space.l)
                        .padding(.vertical, Lune.Space.s)
                    }
                    if all.isEmpty {
                        emptyPlan
                    } else if selection.isFiltering, days.isEmpty, ideas.isEmpty {
                        ContentUnavailableView.search(text: selection.search)
                            .padding(.top, 40)
                    }
                    if trip.startDate == nil, !all.isEmpty {
                        undatedHint
                    }
                    ForEach(days) { day in
                        let items = (byDay[day] ?? []).sorted(by: TripEvent.chronological)
                        Section {
                            dayContent(day: day, items: items, rowConflicts: rowConflicts, days: allDays)
                        } header: {
                            DayHeader(day: day,
                                      index: tripDays.firstIndex(of: day).map { $0 + 1 },
                                      city: TripsUI.cityLine(day, in: trip),
                                      weather: weather.day(day, stop: TripsUI.stop(for: day, in: trip)),
                                      itemCount: items.count,
                                      overloaded: overloadedDays.contains(day),
                                      canEdit: TripsUI.canEdit(trip),
                                      onAdd: { onAdd(day.start(in: .current)) },
                                      onOptimise: { optimising = day },
                                      onMap: {
                                          selection.day = day
                                          selection.section = .map
                                      },
                                      onDayView: {
                                          selection.day = day
                                          selection.planMode = .day
                                      })
                        }
                    }
                    if !ideas.isEmpty || (!all.isEmpty && !selection.isFiltering) {
                        Section {
                            ideasContent(ideas, days: allDays)
                        } header: {
                            ideasHeader
                        }
                    }
                }
                .padding(.bottom, 60)
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: selection.revealInPlan, initial: true) { _, id in
                guard let id else { return }
                selection.revealInPlan = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    reveal(id, proxy: proxy)
                }
            }
            .onChange(of: selection.revealDay, initial: true) { _, day in
                guard let day else { return }
                selection.revealDay = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(day.id, anchor: .top) }
                }
            }
        }
        .sensoryFeedback(.success, trigger: drops)
        .sheet(item: $optimising) { OptimiseDaySheet(trip: trip, day: $0) }
        .sheet(isPresented: $editingTrip) { TripEditSheet(trip: trip) }
        .confirmationDialog(Text("Delete “\(pendingDelete?.title ?? "")”?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let e = pendingDelete { withAnimation { TripMutations.delete(e, context: context) } }
                pendingDelete = nil
            }
        }
    }

    // MARK: Day content

    @ViewBuilder
    private func dayContent(day: DayKey, items: [TripEvent], rowConflicts: [UUID: ItineraryLogic.Conflict],
                            days: [DayKey]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty {
                Text(selection.isFiltering ? "Nothing matches on this day." : "Free day — nothing planned yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Lune.Space.l)
                    .padding(.vertical, Lune.Space.m)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, e in
                row(e, day: day, conflict: rowConflicts[e.id], days: days)
                if i + 1 < items.count, let leg = connectorLeg(e, items[i + 1]) {
                    TravelConnector(leg: leg, destination: items[i + 1].location,
                                    tight: gapMinutes(e, items[i + 1]).map { $0 < leg.minutes } ?? false)
                }
            }
            addToDay(day)
                .task(id: TravelTimes.signature(items)) { await TravelTimes.update(items, context: context) }
        }
        .padding(.vertical, 6)
    }

    private func row(_ e: TripEvent, day: DayKey?, conflict: ItineraryLogic.Conflict?, days: [DayKey]) -> some View {
        Button { onEdit(e) } label: {
            EventRow(event: e, tripCurrency: trip.currency, conflict: conflict,
                     highlighted: highlighted == e.id || selection.eventID == e.id)
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, Lune.Space.l)
        .padding(.vertical, 4)
        .overlay(alignment: .top) {
            if dropTarget == .event(e.id) { DropIndicator().padding(.horizontal, Lune.Space.l) }
        }
        .draggable(e.id.uuidString) { EventDragPreview(event: e) }
        .dropDestination(for: String.self) { items, _ in
            handleDrop(items, day: day ?? e.dayKey, before: e)
        } isTargeted: { targeted in
            updateTarget(.event(e.id), targeted)
        }
        .contextMenu {
            EventActionsMenu(event: e, trip: trip, days: days, onEdit: { onEdit(e) }, onDelete: { pendingDelete = e })
        }
        .accessibilityHint(Text("Opens the item. More actions in the actions rotor."))
        .accessibilityActions {
            if TripsUI.canEdit(trip) {
                Button("Duplicate") { TripMutations.duplicate(e, context: context) }
                if let d = e.dayKey, let next = days.first(where: { $0 > d }) {
                    Button("Move to next day") { TripMutations.move(e, to: next, in: trip, context: context) }
                }
                if let d = e.dayKey, let prev = days.last(where: { $0 < d }) {
                    Button("Move to previous day") { TripMutations.move(e, to: prev, in: trip, context: context) }
                }
                Button("Delete") { pendingDelete = e }
            }
            if e.location?.hasCoordinate == true {
                Button("Show on map") { selection.show(e, in: .map) }
            }
        }
        .id(e.id)
    }

    private func addToDay(_ day: DayKey) -> some View {
        Button { onAdd(day.start(in: .current)) } label: {
            Label("Add to this day", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    RoundedRectangle(cornerRadius: Lune.Radius.m, style: .continuous)
                        .strokeBorder(dropTarget == .dayEnd(day) ? Lune.accent : Color.secondary.opacity(0.25),
                                      style: StrokeStyle(lineWidth: dropTarget == .dayEnd(day) ? 2 : 1, dash: [5, 4]))
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Lune.accent)
        .disabled(!TripsUI.canEdit(trip))
        .padding(.horizontal, Lune.Space.l)
        .padding(.top, 6)
        .padding(.bottom, Lune.Space.m)
        .dropDestination(for: String.self) { items, _ in
            handleDrop(items, day: day, before: nil)
        } isTargeted: { updateTarget(.dayEnd(day), $0) }
    }

    // MARK: Ideas

    private var ideasHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ideas").font(.headline)
                Text("Not scheduled yet — drag onto a day").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, Lune.Space.l)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func ideasContent(_ ideas: [TripEvent], days: [DayKey]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ideas) { e in row(e, day: nil, conflict: nil, days: days) }
            Button { onAdd(nil) } label: {
                Label("Add an idea", systemImage: "lightbulb")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background {
                        RoundedRectangle(cornerRadius: Lune.Radius.m, style: .continuous)
                            .strokeBorder(dropTarget == .ideas ? Lune.accent : Color.secondary.opacity(0.25),
                                          style: StrokeStyle(lineWidth: dropTarget == .ideas ? 2 : 1, dash: [5, 4]))
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Lune.accent)
            .disabled(!TripsUI.canEdit(trip))
            .padding(.horizontal, Lune.Space.l)
            .padding(.vertical, Lune.Space.s)
            .dropDestination(for: String.self) { items, _ in
                guard let e = event(from: items), e.startAt != nil, TripsUI.canEdit(trip) else { return false }
                withAnimation { TripMutations.unschedule(e, context: context) }
                drops += 1
                return true
            } isTargeted: { updateTarget(.ideas, $0) }
        }
        .padding(.vertical, 6)
    }

    // MARK: Empty states

    private var emptyPlan: some View {
        VStack(spacing: Lune.Space.m) {
            Image(systemName: "list.bullet.rectangle.portrait").font(.system(size: 44)).foregroundStyle(Lune.accent)
            Text("Your plan is empty").font(.luneTitle3)
            Text("Add flights, stays, visits and restaurants — or ask the assistant to draft the days for you.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if TripsUI.canEdit(trip) {
                Button { onAdd(trip.startDate) } label: { Label("Add the first item", systemImage: "plus") }
                    .buttonStyle(.luneProminent)
                Button {
                    appState.ask(String(localized: "Plan the days of my trip “\(trip.title)” with things to do, places to eat and realistic travel times."),
                                 tripID: trip.id)
                } label: { Label("Plan the days with AI", systemImage: "sparkles") }
                    .buttonStyle(.luneQuiet)
            }
        }
        .padding(Lune.Space.xl)
        .frame(maxWidth: .infinity)
    }

    private var undatedHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.plus").font(.title3).foregroundStyle(Lune.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("No dates yet").font(.subheadline.weight(.semibold))
                Text("Add dates to plan day by day.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if TripsUI.canEdit(trip) {
                Button("Add dates") { editingTrip = true }.font(.subheadline.weight(.semibold))
            }
        }
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        .padding(.horizontal, Lune.Space.l)
        .padding(.vertical, Lune.Space.s)
    }

    // MARK: Helpers

    /// One inline message per row: overlaps and tight connections are shown on the later item.
    static func rowConflicts(_ conflicts: [ItineraryLogic.Conflict]) -> [UUID: ItineraryLogic.Conflict] {
        var out: [UUID: ItineraryLogic.Conflict] = [:]
        for c in conflicts where c.kind != .overloadedDay {
            guard let id = c.eventIDs.last else { continue }
            if let existing = out[id], existing.severity >= c.severity { continue }
            out[id] = c
        }
        return out
    }

    private func connectorLeg(_ a: TripEvent, _ b: TripEvent) -> TravelLeg? {
        guard a.startAt != nil, b.startAt != nil, !a.allDay, !b.allDay, a.kind != .stay, b.kind != .stay else { return nil }
        return TravelTimes.leg(from: a, to: b)
    }

    private func gapMinutes(_ a: TripEvent, _ b: TripEvent) -> Int? {
        guard let end = a.effectiveEnd, let start = b.startAt else { return nil }
        return Int(start.timeIntervalSince(end) / 60)
    }

    private func event(from items: [String]) -> TripEvent? {
        guard let first = items.first, let id = UUID(uuidString: first) else { return nil }
        return trip.liveEvents.first { $0.id == id }
    }

    private func updateTarget(_ target: DropTarget, _ targeted: Bool) {
        if targeted { dropTarget = target } else if dropTarget == target { dropTarget = nil }
    }

    private func handleDrop(_ items: [String], day: DayKey?, before target: TripEvent?) -> Bool {
        dropTarget = nil
        guard TripsUI.canEdit(trip), let e = event(from: items), e.id != target?.id else { return false }
        guard let day else {
            // Dropped onto an idea: unschedule.
            guard e.startAt != nil else { return false }
            withAnimation { TripMutations.unschedule(e, context: context) }
            drops += 1
            return true
        }
        if e.flexibility == .fixed, e.dayKey == day {
            appState.show(String(localized: "Fixed-time items keep their time. Edit it to change."), symbol: "lock.fill")
            return false
        }
        let moved = withAnimation(reduceMotion ? nil : .spring(duration: 0.35)) {
            TripMutations.move(e, to: day, before: target?.startAt == nil ? nil : target, in: trip, context: context)
        }
        if moved { drops += 1 }
        return moved
    }

    private func reveal(_ id: UUID, proxy: ScrollViewProxy) {
        highlighted = id
        Task {
            // Days are lazy: bring the day in first so the row exists, then centre the row.
            if let day = trip.liveEvents.first(where: { $0.id == id })?.dayKey {
                proxy.scrollTo(day.id, anchor: .top)
                try? await Task.sleep(for: .milliseconds(120))
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { proxy.scrollTo(id, anchor: .center) }
            try? await Task.sleep(for: .seconds(2))
            withAnimation { if highlighted == id { highlighted = nil } }
        }
    }
}

private struct DropIndicator: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle().fill(Lune.accent).frame(width: 8, height: 8)
            Rectangle().fill(Lune.accent).frame(height: 2)
        }
        .offset(y: -2)
        .accessibilityHidden(true)
    }
}
