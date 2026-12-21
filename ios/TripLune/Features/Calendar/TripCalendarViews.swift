import SwiftData
import SwiftUI

// MARK: - Shared layout logic

/// Places a day's timed items on an hour grid: minutes from local midnight (in each item's own time zone) and
/// side-by-side columns for overlapping items.
enum CalendarLayout {
    struct Placed: Identifiable {
        let event: TripEvent
        let startMinute: Double
        let endMinute: Double
        var column = 0
        var columns = 1
        var id: UUID { event.id }
    }

    static func minutes(of date: Date, on day: DayKey, tz: TimeZone) -> Double {
        date.timeIntervalSince(day.start(in: tz)) / 60
    }

    static func place(_ events: [TripEvent], on day: DayKey) -> [Placed] {
        var placed = events.compactMap { e -> Placed? in
            guard let s = e.startAt else { return nil }
            let start = max(0, minutes(of: s, on: day, tz: e.timeZone))
            let end = min(24 * 60, max(start + 20, minutes(of: e.effectiveEnd ?? s.addingTimeInterval(3600), on: day, tz: e.timeZone)))
            guard start < 24 * 60 else { return nil }
            return Placed(event: e, startMinute: start, endMinute: end)
        }
        .sorted { $0.startMinute < $1.startMinute }

        var clusterStart = 0
        var columnEnds: [Double] = []
        var clusterEnd = -1.0
        func closeCluster(_ upTo: Int) {
            guard upTo > clusterStart else { return }
            for i in clusterStart..<upTo { placed[i].columns = max(1, columnEnds.count) }
        }
        for i in placed.indices {
            if placed[i].startMinute >= clusterEnd {
                closeCluster(i)
                clusterStart = i
                columnEnds = []
            }
            if let col = columnEnds.firstIndex(where: { $0 <= placed[i].startMinute }) {
                placed[i].column = col
                columnEnds[col] = placed[i].endMinute
            } else {
                placed[i].column = columnEnds.count
                columnEnds.append(placed[i].endMinute)
            }
            clusterEnd = max(clusterEnd, placed[i].endMinute)
        }
        closeCluster(placed.count)
        return placed
    }

    static func defaultDay(for trip: Trip, days: [DayKey]) -> DayKey {
        let today = DayKey(.now)
        if days.contains(today) { return today }
        return days.first ?? today
    }
}

private struct HourGrid: View {
    let day: DayKey
    let tz: TimeZone
    let hourHeight: CGFloat
    let labelWidth: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                HStack(alignment: .top, spacing: 6) {
                    Text(label(h))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth, alignment: .trailing)
                        .offset(y: -7)
                    Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.5)
                }
                .frame(height: hourHeight, alignment: .top)
                .id(h)
            }
        }
        .accessibilityHidden(true)
    }

    private func label(_ h: Int) -> String {
        guard h > 0 else { return "" }
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = tz
        return day.start(in: tz).addingTimeInterval(Double(h) * 3600).formatted(style)
    }
}

private struct DayStrip: View {
    let days: [DayKey]
    let selected: DayKey
    let tripDays: Set<DayKey>
    let onSelect: (DayKey) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days) { d in
                        let isOn = d == selected
                        Button { onSelect(d) } label: {
                            VStack(spacing: 2) {
                                Text(d.start(in: .current).formatted(.dateTime.weekday(.abbreviated)))
                                    .font(.caption2.weight(.semibold))
                                Text("\(d.day)").font(.headline.monospacedDigit())
                            }
                            .frame(width: 46, height: 52)
                            .foregroundStyle(isOn ? .white : (tripDays.contains(d) ? .primary : .secondary))
                            .background {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isOn ? AnyShapeStyle(Lune.accent.gradient) : AnyShapeStyle(Color.secondary.opacity(0.08)))
                            }
                            .overlay(alignment: .bottom) {
                                if d == DayKey(.now), !isOn { Circle().fill(Lune.coral).frame(width: 5, height: 5).padding(.bottom, 4) }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(TripsUI.dayTitle(d)))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .id(d)
                    }
                }
                .padding(.horizontal, Lune.Space.l)
                .padding(.vertical, 6)
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, d in withAnimation { proxy.scrollTo(d, anchor: .center) } }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

// MARK: - Day

struct DayCalendarView: View {
    let trip: Trip
    let onEdit: (TripEvent) -> Void
    let onAdd: (Date?) -> Void

    @Environment(TripSelection.self) private var selection
    @Environment(TripWeather.self) private var weather
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @ScaledMetric(relativeTo: .body) private var hourHeight: CGFloat = 60
    @State private var moves = 0

    private let labelWidth: CGFloat = 44

    var body: some View {
        let all = trip.liveEvents
        let days = TripsUI.dayKeys(for: trip, events: all)
        let day = selection.day.flatMap { days.contains($0) ? $0 : nil } ?? CalendarLayout.defaultDay(for: trip, days: days)
        let dayEvents = all.filter { $0.dayKey == day && selection.matches($0) }
        let tz = TripsUI.timeZone(for: day, in: trip)
        let banner = bannerItems(day: day, tz: tz, dayEvents: dayEvents)
        let timed = dayEvents.filter { !$0.allDay && $0.kind != .stay }
        let placed = CalendarLayout.place(timed, on: day)

        VStack(spacing: 0) {
            if days.isEmpty {
                ContentUnavailableView("No dates yet", systemImage: "calendar",
                                       description: Text("Add dates to the trip, or schedule an item, to see it on the calendar."))
            } else {
                DayStrip(days: days, selected: day, tripDays: Set(trip.days.map { DayKey($0) })) { selection.day = $0 }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TripsUI.dayTitle(day, style: .dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                        if let city = TripsUI.cityLine(day, in: trip) { Text(city).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if let w = weather.day(day, stop: TripsUI.stop(for: day, in: trip)) {
                        Label {
                            Text(w.weather.tempMax.map { "\(Int($0.rounded()))°" } ?? "")
                        } icon: {
                            Image(systemName: WeatherSymbol.name(for: w.weather.weatherCode)).symbolRenderingMode(.multicolor)
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.horizontal, Lune.Space.l)
                .padding(.bottom, 6)
                if !banner.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(banner) { e in
                                Button { onEdit(e) } label: {
                                    Label(e.kind == .stay && e.dayKey != day ? String(localized: "Staying at \(e.title)") : e.title,
                                          systemImage: e.kind.symbol)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .foregroundStyle(e.kind.color)
                                        .background(e.kind.color.opacity(0.14), in: .capsule)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Lune.Space.l)
                    }
                    .padding(.bottom, 6)
                }
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        GeometryReader { geo in
                            let columnArea = geo.size.width - labelWidth - 14
                            ZStack(alignment: .topLeading) {
                                HourGrid(day: day, tz: tz, hourHeight: hourHeight, labelWidth: labelWidth)
                                Color.clear
                                    .contentShape(.rect)
                                    .frame(width: columnArea, height: hourHeight * 24)
                                    .offset(x: labelWidth + 6)
                                    .onTapGesture(count: 2) { location in
                                        guard TripsUI.canEdit(trip) else { return }
                                        let minutes = Double(Int(location.y / hourHeight * 60 / 15) * 15)
                                        onAdd(day.start(in: tz).addingTimeInterval(minutes * 60))
                                    }
                                    .accessibilityHidden(true)
                                ForEach(placed) { p in
                                    let width = columnArea / CGFloat(p.columns)
                                    CalendarBlock(placed: p, hourHeight: hourHeight, width: width - 3,
                                                  canDrag: TripsUI.canEdit(trip) && p.event.flexibility != .fixed,
                                                  onTap: { onEdit(p.event) },
                                                  onMove: { move(p.event, by: $0) })
                                        .offset(x: labelWidth + 6 + CGFloat(p.column) * width)
                                }
                                if day == DayKey(.now) {
                                    NowLine(day: day, tz: tz, hourHeight: hourHeight, labelWidth: labelWidth)
                                }
                            }
                        }
                        .frame(height: hourHeight * 24)
                        .padding(.vertical, 10)
                        .padding(.trailing, 8)
                    }
                    .onAppear { scroll(proxy, placed) }
                    .onChange(of: day) { _, _ in scroll(proxy, CalendarLayout.place(timed, on: day)) }
                }
                Text("Long-press and drag an item to move it in 15-minute steps. Double-tap empty space to add.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: moves)
    }

    private func bannerItems(day: DayKey, tz: TimeZone, dayEvents: [TripEvent]) -> [TripEvent] {
        let start = day.start(in: tz), end = start.addingTimeInterval(86400)
        let staysCovering = trip.liveEvents.filter { e in
            guard e.kind == .stay, selection.matches(e), let s = e.startAt, let en = e.effectiveEnd else { return false }
            return s < end && en > start
        }
        let allDay = dayEvents.filter(\.allDay)
        var seen = Set<UUID>()
        return (staysCovering + allDay).filter { seen.insert($0.id).inserted }
    }

    private func scroll(_ proxy: ScrollViewProxy, _ placed: [CalendarLayout.Placed]) {
        let first = placed.map(\.startMinute).min().map { max(0, Int($0 / 60) - 1) } ?? 8
        proxy.scrollTo(min(first, 20), anchor: .top)
    }

    private func move(_ e: TripEvent, by minutes: Int) {
        guard let s = e.startAt else { return }
        let end = e.effectiveEnd ?? s.addingTimeInterval(3600)
        TripMutations.setTimes(e, start: s.addingTimeInterval(Double(minutes * 60)), end: end.addingTimeInterval(Double(minutes * 60)))
        TripMutations.commit(trip, context: context)
        moves += 1
    }
}

private struct NowLine: View {
    let day: DayKey
    let tz: TimeZone
    let hourHeight: CGFloat
    let labelWidth: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let y = CalendarLayout.minutes(of: ctx.date, on: day, tz: tz) / 60 * hourHeight
            HStack(spacing: 0) {
                Circle().fill(Lune.coral).frame(width: 8, height: 8)
                Rectangle().fill(Lune.coral).frame(height: 1.5)
            }
            .offset(x: labelWidth + 2, y: y - 4)
            .accessibilityHidden(true)
        }
    }
}

private struct CalendarBlock: View {
    let placed: CalendarLayout.Placed
    let hourHeight: CGFloat
    let width: CGFloat
    let canDrag: Bool
    let onTap: () -> Void
    let onMove: (Int) -> Void

    @GestureState private var drag: CGFloat = 0
    @GestureState private var pressing = false

    private var event: TripEvent { placed.event }
    private var minutesPerPoint: Double { 60 / Double(hourHeight) }
    private var snappedMinutes: Int { Int((Double(drag) * minutesPerPoint / 15).rounded()) * 15 }

    var body: some View {
        let height = max(24, CGFloat((placed.endMinute - placed.startMinute) / 60) * hourHeight - 2)
        let dragging = drag != 0
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: event.kind.symbol).font(.caption2.weight(.bold))
                Text(event.title).font(.caption.weight(.semibold)).lineLimit(height > 44 ? 2 : 1)
                if event.flexibility == .fixed { Image(systemName: "lock.fill").font(.system(size: 8)) }
            }
            if height > 40, let s = event.startAt {
                Text(dragging ? TripsUI.time(s.addingTimeInterval(Double(snappedMinutes * 60)), event.timeZone) : (TripsUI.timeText(event) ?? ""))
                    .font(.caption2.monospacedDigit())
                    .opacity(0.85)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(event.kind.color)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(event.kind.color.opacity(dragging ? 0.3 : 0.16), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(event.kind.color).frame(width: 3).padding(.vertical, 3)
        }
        .overlay {
            if event.flexibility == .optional {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(event.kind.color.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .scaleEffect(pressing || dragging ? 1.03 : 1)
        .shadow(color: .black.opacity(dragging ? 0.2 : 0), radius: 8, y: 4)
        .offset(y: CGFloat(placed.startMinute / 60) * hourHeight + (dragging ? CGFloat(Double(snappedMinutes) / minutesPerPoint) : 0))
        .zIndex(dragging ? 10 : 0)
        .animation(.spring(duration: 0.2), value: snappedMinutes)
        .onTapGesture(perform: onTap)
        .gesture(dragGesture, including: canDrag ? .all : .subviews)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(event.title), \(TripsUI.timeText(event) ?? "")"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
        .accessibilityActions {
            if canDrag {
                Button("15 minutes later") { onMove(15) }
                Button("15 minutes earlier") { onMove(-15) }
                Button("1 hour later") { onMove(60) }
                Button("1 hour earlier") { onMove(-60) }
            }
        }
    }

    private var dragGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($pressing) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .updating($drag) { value, state, _ in
                if case .second(true, let d?) = value { state = d.translation.height }
            }
            .onEnded { value in
                guard case .second(true, let d?) = value else { return }
                let delta = Int((Double(d.translation.height) * minutesPerPoint / 15).rounded()) * 15
                if delta != 0 { onMove(delta) }
            }
    }
}

// MARK: - Week

struct WeekCalendarView: View {
    let trip: Trip
    let onEdit: (TripEvent) -> Void
    @Environment(TripSelection.self) private var selection
    @State private var weekIndex: Int?
    @ScaledMetric(relativeTo: .caption) private var hourHeight: CGFloat = 34

    var body: some View {
        let all = trip.liveEvents
        let days = TripsUI.dayKeys(for: trip, events: all)
        let weeks = Self.weeks(days)
        let defaultIndex = weeks.firstIndex { $0.contains(selection.day ?? DayKey(.now)) } ?? 0
        let index = min(weekIndex ?? defaultIndex, max(weeks.count - 1, 0))
        VStack(spacing: 0) {
            if weeks.isEmpty {
                ContentUnavailableView("No dates yet", systemImage: "calendar", description: Text("Add dates to see the week."))
            } else {
                let week = weeks[index]
                HStack {
                    Button { weekIndex = max(0, index - 1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36) }
                        .disabled(index == 0)
                        .accessibilityLabel(Text("Previous week"))
                    Spacer()
                    Text(TripsUI.dateRange(week.first!.start(in: .current), week.last!.start(in: .current)))
                        .font(.headline)
                    Spacer()
                    Button { weekIndex = min(weeks.count - 1, index + 1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36) }
                        .disabled(index >= weeks.count - 1)
                        .accessibilityLabel(Text("Next week"))
                }
                .padding(.horizontal, Lune.Space.m)
                GeometryReader { geo in
                    let labelWidth: CGFloat = 30
                    let colWidth = (geo.size.width - labelWidth - 8) / CGFloat(week.count)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: labelWidth + 4)
                            ForEach(week) { d in
                                Button {
                                    selection.day = d
                                    selection.planMode = .day
                                } label: {
                                    VStack(spacing: 0) {
                                        Text(d.start(in: .current).formatted(.dateTime.weekday(.narrow))).font(.caption2)
                                        Text("\(d.day)").font(.subheadline.weight(.bold).monospacedDigit())
                                            .foregroundStyle(d == DayKey(.now) ? Lune.coral : .primary)
                                    }
                                    .frame(width: colWidth, height: 38)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(TripsUI.dayTitle(d)))
                                .accessibilityHint(Text("Opens the day view"))
                            }
                        }
                        Divider()
                        ScrollView {
                            ZStack(alignment: .topLeading) {
                                VStack(spacing: 0) {
                                    ForEach(0..<24, id: \.self) { h in
                                        HStack(alignment: .top, spacing: 4) {
                                            Text(h == 0 ? "" : "\(h)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                                .frame(width: labelWidth, alignment: .trailing).offset(y: -6)
                                            Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5)
                                        }
                                        .frame(height: hourHeight, alignment: .top)
                                        .id(h)
                                    }
                                }
                                .accessibilityHidden(true)
                                ForEach(Array(week.enumerated()), id: \.element) { col, d in
                                    let items = all.filter { $0.dayKey == d && selection.matches($0) && !$0.allDay && $0.kind != .stay }
                                    ForEach(CalendarLayout.place(items, on: d)) { p in
                                        // Typed constants keep this cheap to type-check on older compilers (Xcode 26).
                                        let w: CGFloat = colWidth / CGFloat(p.columns)
                                        let blockWidth: CGFloat = max(8, w - 2)
                                        let hours = CGFloat((p.endMinute - p.startMinute) / 60)
                                        let blockHeight: CGFloat = max(14, hours * hourHeight - 1)
                                        let x: CGFloat = labelWidth + 4 + CGFloat(col) * colWidth + CGFloat(p.column) * w
                                        let y: CGFloat = CGFloat(p.startMinute / 60) * hourHeight
                                        let color: Color = p.event.kind.color
                                        Button { onEdit(p.event) } label: {
                                            Text(p.event.title)
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(color)
                                                .lineLimit(3)
                                                .padding(2)
                                                .frame(width: blockWidth, height: blockHeight, alignment: .topLeading)
                                                .background(color.opacity(0.18), in: .rect(cornerRadius: 4))
                                                .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 2) }
                                        }
                                        .buttonStyle(.plain)
                                        .offset(x: x, y: y)
                                        .accessibilityLabel(Text("\(p.event.title), \(TripsUI.dayTitle(d)), \(TripsUI.timeText(p.event) ?? "")"))
                                    }
                                }
                            }
                            .frame(height: hourHeight * 24, alignment: .top)
                            .padding(.vertical, 8)
                        }
                        .defaultScrollAnchor(UnitPoint(x: 0.5, y: 0.3))
                    }
                }
            }
        }
    }

    static func weeks(_ days: [DayKey]) -> [[DayKey]] {
        guard let first = days.first, let last = days.last else { return [] }
        var all: [DayKey] = []
        var d = first
        while d <= last, all.count < 400 { all.append(d); d = d.adding(days: 1) }
        return stride(from: 0, to: all.count, by: 7).map { Array(all[$0..<min($0 + 7, all.count)]) }
    }
}

// MARK: - Month

struct MonthCalendarView: View {
    let trip: Trip
    @Environment(TripSelection.self) private var selection

    var body: some View {
        let all = trip.liveEvents.filter(selection.matches)
        let days = TripsUI.dayKeys(for: trip, events: trip.liveEvents)
        let tripDays = Set(trip.days.map { DayKey($0) })
        let byDay = Dictionary(grouping: all.filter { $0.startAt != nil }) { $0.dayKey! }
        let months = Self.months(days)
        ScrollView {
            VStack(spacing: Lune.Space.xl) {
                if months.isEmpty {
                    ContentUnavailableView("No dates yet", systemImage: "calendar", description: Text("Add dates to see the month."))
                }
                ForEach(months, id: \.self) { m in
                    MonthGrid(year: m.year, month: m.month, tripDays: tripDays, byDay: byDay,
                              tint: TripsUI.tint(hue: trip.themeHue)) { d in
                        selection.day = d
                        selection.planMode = .day
                    }
                }
                KindLegend(kinds: Set(all.map { KindGroup.of($0.kind) }))
            }
            .padding(Lune.Space.l)
        }
    }

    struct YearMonth: Hashable { var year: Int; var month: Int }

    static func months(_ days: [DayKey]) -> [YearMonth] {
        var seen: [YearMonth] = []
        for d in days {
            let ym = YearMonth(year: d.year, month: d.month)
            if !seen.contains(ym) { seen.append(ym) }
        }
        return seen.sorted { ($0.year, $0.month) < ($1.year, $1.month) }
    }
}

private struct MonthGrid: View {
    let year: Int
    let month: Int
    let tripDays: Set<DayKey>
    let byDay: [DayKey: [TripEvent]]
    let tint: Color
    let onSelect: (DayKey) -> Void

    var body: some View {
        let cal = Calendar.current
        let first = DayKey(year: year, month: month, day: 1)
        let firstDate = first.start(in: .current)
        let count = cal.range(of: .day, in: .month, for: firstDate)?.count ?? 30
        let weekday = cal.component(.weekday, from: firstDate)
        let leading = (weekday - cal.firstWeekday + 7) % 7
        let symbols = Array(cal.veryShortStandaloneWeekdaySymbols[(cal.firstWeekday - 1)...] + cal.veryShortStandaloneWeekdaySymbols[..<(cal.firstWeekday - 1)])
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            Text(firstDate.formatted(.dateTime.month(.wide).year())).font(.luneTitle3)
            LazyVGrid(columns: columns, spacing: 4) {
                // Distinct ids per section: plain Ints here would collide (header 0–6, blanks 0–6, days 1–31) and
                // SwiftUI would drop the first days of the month.
                ForEach(symbols.indices.map { "header-\($0)" }, id: \.self) { key in
                    Text(symbols[Int(key.dropFirst(7)) ?? 0]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                ForEach((0..<leading).map { "blank-\($0)" }, id: \.self) { _ in Color.clear.frame(height: 44) }
                ForEach(1...count, id: \.self) { n in
                    let key = DayKey(year: year, month: month, day: n)
                    let events = byDay[key] ?? []
                    let inTrip = tripDays.contains(key)
                    Button { onSelect(key) } label: {
                        VStack(spacing: 3) {
                            Text("\(n)")
                                .font(.subheadline.weight(inTrip ? .bold : .regular).monospacedDigit())
                                .foregroundStyle(inTrip ? .primary : .secondary)
                            HStack(spacing: 2) {
                                ForEach(Array(Set(events.map { KindGroup.of($0.kind) })).sorted { $0.rawValue < $1.rawValue }.prefix(4), id: \.self) { g in
                                    Circle().fill(g.color).frame(width: 5, height: 5)
                                }
                            }
                            .frame(height: 5)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(inTrip ? tint.opacity(0.14) : .clear)
                        }
                        .overlay {
                            if key == DayKey(.now) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Lune.coral, lineWidth: 1.5)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!inTrip && events.isEmpty)
                    .accessibilityLabel(Text(TripsUI.dayTitle(key)))
                    .accessibilityValue(Text(inTrip ? "^[\(events.count) item](inflect: true), during the trip" : "^[\(events.count) item](inflect: true)"))
                }
            }
        }
        .luneCard()
    }
}

private struct KindLegend: View {
    let kinds: Set<KindGroup>
    var body: some View {
        if !kinds.isEmpty {
            FlowLayout(spacing: 10) {
                ForEach(KindGroup.allCases.filter { kinds.contains($0) }) { g in
                    HStack(spacing: 4) {
                        Circle().fill(g.color).frame(width: 8, height: 8)
                        Text(g.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Timeline

struct TripTimelineView: View {
    let trip: Trip
    let onEdit: (TripEvent) -> Void
    @Environment(TripSelection.self) private var selection

    var body: some View {
        let all = trip.liveEvents
        let visible = all.filter(selection.matches)
        let byDay = Dictionary(grouping: visible.filter { $0.startAt != nil }) { $0.dayKey! }
        let days = TripsUI.dayKeys(for: trip, events: all).filter { !selection.isFiltering || byDay[$0] != nil }
        let tripDays = trip.days.map { DayKey($0) }
        let tint = TripsUI.tint(hue: trip.themeHue)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let origin = trip.originName {
                    TimelineNode(color: tint, big: true) {
                        Label("Leaving from \(origin)", systemImage: "house.fill").font(.subheadline.weight(.semibold))
                    }
                }
                ForEach(days) { day in
                    TimelineNode(color: tint, big: true) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(TripsUI.dayTitle(day)).font(.headline)
                            HStack(spacing: 6) {
                                if let i = tripDays.firstIndex(of: day) { Text("Day \(i + 1)").foregroundStyle(Lune.accent) }
                                if let city = TripsUI.cityLine(day, in: trip) { Text(city).foregroundStyle(.secondary) }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                    .accessibilityAddTraits(.isHeader)
                    let items = (byDay[day] ?? []).sorted(by: TripEvent.chronological)
                    if items.isEmpty {
                        TimelineNode(color: .secondary.opacity(0.4), big: false) {
                            Text("Free day").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, e in
                        if i > 0, let prevEnd = items[i - 1].effectiveEnd, let s = e.startAt, !e.allDay, !items[i - 1].allDay,
                           items[i - 1].kind != .stay, s.timeIntervalSince(prevEnd) >= 90 * 60 {
                            TimelineNode(color: .clear, big: false) {
                                Text("\(TripsUI.duration(minutes: Int(s.timeIntervalSince(prevEnd) / 60))) free")
                                    .font(.caption2.italic())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button { onEdit(e) } label: {
                            TimelineNode(color: e.kind.color, big: false) {
                                HStack(spacing: 8) {
                                    Text(e.allDay ? String(localized: "All day") : (e.startAt.map { TripsUI.time($0, e.timeZone) } ?? ""))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 44, alignment: .leading)
                                    Image(systemName: e.kind.symbol).foregroundStyle(e.kind.color).font(.caption)
                                    Text(e.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    if e.status == .confirmed {
                                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Lune.lagoon).font(.caption)
                                            .accessibilityLabel(Text("Confirmed"))
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                }
                let ideas = visible.filter { $0.startAt == nil }.count
                if ideas > 0 {
                    TimelineNode(color: Lune.gold, big: true) {
                        Text("^[\(ideas) idea](inflect: true) not scheduled yet").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(Lune.Space.l)
        }
    }
}

private struct TimelineNode<Content: View>: View {
    let color: Color
    let big: Bool
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 2)
                Circle()
                    .fill(color)
                    .frame(width: big ? 14 : 9, height: big ? 14 : 9)
                    .overlay(Circle().strokeBorder(.background, lineWidth: big ? 3 : 0))
            }
            .frame(width: 18)
            .accessibilityHidden(true)
            content
                .padding(.vertical, big ? 10 : 6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.rect)
    }
}

// MARK: - Cities

struct TripCitiesView: View {
    let trip: Trip
    @Environment(TripSelection.self) private var selection

    var body: some View {
        let stops = trip.liveStops
        let visible = trip.liveEvents.filter(selection.matches)
        let byDay = Dictionary(grouping: visible.filter { $0.startAt != nil }) { $0.dayKey! }
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                if stops.isEmpty {
                    ContentUnavailableView("No stops yet", systemImage: "building.2",
                                           description: Text("Add destinations to the trip to see each city at a glance."))
                }
                ForEach(Array(stops.enumerated()), id: \.element.id) { i, stop in
                    if i > 0 { arrival(into: stop) }
                    CityStrip(stop: stop, index: i, trip: trip, byDay: byDay) { d in
                        selection.day = d
                        selection.planMode = .day
                    }
                }
                if !byDay.isEmpty { KindLegend(kinds: Set(visible.map { KindGroup.of($0.kind) })) }
            }
            .padding(Lune.Space.l)
        }
    }

    @ViewBuilder
    private func arrival(into stop: Stop) -> some View {
        let day = stop.arriveDate.map { DayKey($0) }
        let transport = trip.liveEvents.filter { $0.kind.isTransport && day != nil && $0.dayKey == day }
        HStack(spacing: 8) {
            Image(systemName: "arrow.down").foregroundStyle(.secondary)
            if transport.isEmpty {
                Text("Travel to \(stop.name) — no transport planned yet").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(transport.prefix(2)) { t in
                    Label(t.title, systemImage: t.kind.symbol).font(.caption.weight(.semibold)).foregroundStyle(t.kind.color).lineLimit(1)
                }
            }
        }
        .padding(.leading, Lune.Space.l)
    }
}

private struct CityStrip: View {
    let stop: Stop
    let index: Int
    let trip: Trip
    let byDay: [DayKey: [TripEvent]]
    let onSelect: (DayKey) -> Void

    private var days: [DayKey] {
        guard let a = stop.arriveDate else { return [] }
        let start = DayKey(a)
        let end = stop.departDate.map { DayKey($0) } ?? start
        var out: [DayKey] = []
        var d = start
        while d <= end, out.count < 120 { out.append(d); d = d.adding(days: 1) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            HStack(spacing: 10) {
                Text("\(index + 1)")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(TripsUI.tint(hue: trip.themeHue).gradient, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(TripsUI.flag(stop.countryCode)) \(stop.name)").font(.headline)
                    if let a = stop.arriveDate {
                        Text(TripsUI.dateRange(a, stop.departDate) + " · " + nightsText)
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Dates to decide").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                let total = days.reduce(0) { $0 + (byDay[$1]?.count ?? 0) }
                Text("^[\(total) item](inflect: true)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if !days.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(days) { d in
                            let items = byDay[d] ?? []
                            Button { onSelect(d) } label: {
                                VStack(spacing: 4) {
                                    Text(d.start(in: .current).formatted(.dateTime.weekday(.abbreviated))).font(.caption2)
                                    Text("\(d.day)").font(.subheadline.weight(.bold).monospacedDigit())
                                    KindBar(events: items).frame(width: 34, height: 6)
                                    Text("\(items.count)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .frame(width: 50)
                                .padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(TripsUI.dayTitle(d)))
                            .accessibilityValue(Text("^[\(items.count) item](inflect: true)"))
                        }
                    }
                }
            }
        }
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
    }

    private var nightsText: String {
        let n = TripsUI.nights(stop) ?? 0
        return n == 0 ? String(localized: "Day visit") : Plural.nights(n)
    }
}

private struct KindBar: View {
    let events: [TripEvent]
    var body: some View {
        let groups = Dictionary(grouping: events) { KindGroup.of($0.kind) }
        let total = max(1, events.count)
        GeometryReader { geo in
            HStack(spacing: 1) {
                if events.isEmpty {
                    Capsule().fill(Color.secondary.opacity(0.2))
                } else {
                    ForEach(KindGroup.allCases.filter { groups[$0] != nil }) { g in
                        Rectangle().fill(g.color)
                            .frame(width: geo.size.width * CGFloat(groups[g]!.count) / CGFloat(total))
                    }
                }
            }
            .clipShape(.capsule)
        }
        .accessibilityHidden(true)
    }
}
