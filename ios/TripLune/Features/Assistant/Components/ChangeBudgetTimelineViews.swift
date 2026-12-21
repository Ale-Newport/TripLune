import Charts
import SwiftData
import SwiftUI

// MARK: - change_proposal

struct ChangeProposalComponent: View {
    let component: AIComponent
    var body: some View {
        ForEach(component.items(kind: "change").map(AIChange.init)) { ChangeProposalCard(change: $0, tripID: component.tripID) }
    }
}

private struct ChangeProposalCard: View {
    let change: AIChange
    let tripID: UUID?
    @Environment(\.aiContext) private var ctx
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }) private var trips: [Trip]
    @AppStorage private var decision: String
    @State private var working = false
    @State private var error: String?
    @State private var warning: String?

    init(change: AIChange, tripID: UUID?) {
        self.change = change
        self.tripID = tripID
        _decision = AppStorage(wrappedValue: "", "assistant.change.\(change.changeID ?? change.id)")
    }

    private var trip: Trip? { trips.first { $0.id == (tripID ?? ctx.contextTripID) } }

    var body: some View {
        AICard(title: change.summary, subtitle: subtitle, symbol: "wand.and.stars", tint: Lune.accent) {
            if !change.risks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(change.risks) { r in
                        Label {
                            Text("\(r.title ?? String(localized: "Outdoor plan")) · \(r.date.flatMap(ISO8601.parse).map(AIFormat.day) ?? r.date ?? "")\(r.summary.map { " · \($0)" } ?? "")\(r.rainProbability.map { " · \($0)% rain" } ?? "")")
                        } icon: { Image(systemName: "cloud.rain.fill").foregroundStyle(Lune.info) }
                        .font(.caption)
                    }
                    Text("Forecast from Open-Meteo.").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            VStack(spacing: 10) {
                ForEach(change.operations) { op in OperationRow(op: op, before: event(op.eventID), swap: change.swaps.first { $0.eventID == op.eventID }) }
            }
            if change.affectsBookings {
                Label("Some of these items are booked. Approving updates your itinerary only — reservations aren't changed or cancelled. Contact the provider to modify them.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(Lune.warning)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Lune.warning.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
            }
            if let warning {
                Label(warning, systemImage: "info.circle.fill").font(.caption).foregroundStyle(Lune.warning)
            }
            if let error {
                Label(error, systemImage: "xmark.octagon.fill").font(.caption).foregroundStyle(Lune.danger)
            }
            switch decision {
            case "applied":
                HStack {
                    Label("Applied to your trip", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Lune.lagoon)
                    Spacer()
                    if let trip { Button("Open trip") { appState.openTrip(trip.id) }.font(.subheadline.weight(.semibold)) }
                }
            case "rejected":
                Label("You kept your original plan", systemImage: "arrow.uturn.backward.circle").font(.subheadline).foregroundStyle(.secondary)
            default:
                if change.changeID != nil {
                    HStack(spacing: 10) {
                        Button { Task { await reject() } } label: { Text("Keep my plan").frame(maxWidth: .infinity) }
                            .buttonStyle(.luneQuiet)
                        Button { Task { await approve() } } label: {
                            Group {
                                if working { ProgressView() } else { Label("Approve", systemImage: "checkmark") }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.luneProminent)
                    }
                    .disabled(working)
                    Text("Nothing changes until you approve.").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .sensoryFeedback(.success, trigger: decision)
    }

    private var subtitle: String {
        let n = change.operations.count
        return n == 1 ? String(localized: "1 change for your approval") : String(localized: "\(n) changes for your approval")
    }

    private func event(_ id: String?) -> TripEvent? {
        guard let id, let uuid = UUID(uuidString: id) else { return nil }
        if let trip { return trip.events.first { $0.id == uuid } }
        return trips.lazy.flatMap(\.events).first { $0.id == uuid }
    }

    private func approve() async {
        guard let id = change.changeID else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            let res = try await AssistantAPI.applyChange(id)
            warning = res["warning"]?.string
            decision = "applied"
            await SyncEngine.shared.sync(context)
            appState.show(String(localized: "Your trip was updated"))
        } catch APIError.conflict(let message) {
            error = message
            if message.lowercased().contains("already applied") { decision = "applied" }
        } catch {
            self.error = AssistantRunner.describe(error)
        }
    }

    private func reject() async {
        guard let id = change.changeID else { return }
        working = true
        defer { working = false }
        do {
            try await AssistantAPI.rejectChange(id)
            decision = "rejected"
        } catch {
            self.error = AssistantRunner.describe(error)
        }
    }
}

private struct OperationRow: View {
    let op: AIChangeOperation
    let before: TripEvent?
    let swap: AIWeatherSwap?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if op.op != "add_event" {
                side(title: before?.title ?? swap?.insteadOf, time: before?.startAt, place: before?.location?.name, faded: true)
                Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Lune.accent).accessibilityHidden(true)
            }
            if op.op == "remove_event" {
                Label("Removed", systemImage: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Lune.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                side(title: op.title ?? swap?.alternative ?? before?.title, time: op.startAt ?? before?.startAt,
                     place: op.locationName, faded: false,
                     extra: [op.indoor == true ? String(localized: "Indoor") : nil,
                             swap?.distanceM.map { String(localized: "\(AIFormat.distance(meters: $0)) away") },
                             op.priceAmount.map { AIFormat.money($0, op.priceCurrency) }].compactMap { $0 })
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibility))
    }

    private func side(title: String?, time: Date?, place: String?, faded: Bool, extra: [String] = []) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title ?? String(localized: "Itinerary item")).font(.subheadline.weight(.semibold))
                .strikethrough(faded && op.op != "update_event", color: .secondary)
                .foregroundStyle(faded ? .secondary : .primary).lineLimit(2)
            if let time { Text(time.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.caption).foregroundStyle(.secondary) }
            if let place, place != title { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if !extra.isEmpty { Text(extra.joined(separator: " · ")).font(.caption2.weight(.semibold)).foregroundStyle(Lune.lagoon) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessibility: String {
        let old = before?.title ?? swap?.insteadOf ?? String(localized: "item")
        switch op.op {
        case "remove_event": return String(localized: "Remove \(old)")
        case "add_event": return String(localized: "Add \(op.title ?? "item")")
        default: return String(localized: "Change \(old) to \(op.title ?? swap?.alternative ?? old)")
        }
    }
}

// MARK: - conflicts

struct ConflictsComponent: View {
    let component: AIComponent

    var body: some View {
        ForEach(Array(component.items(kind: "conflicts").enumerated()), id: \.offset) { _, item in
            let conflicts = AIConflict.list(item["conflicts"])
            let risks = (item["weather_risks"]?.array ?? []).map(AIWeatherRisk.init)
            AICard(title: component.title ?? String(localized: "Itinerary check"),
                   subtitle: conflicts.isEmpty && risks.isEmpty ? String(localized: "No problems found") : String(localized: "\(conflicts.count + risks.count) things to look at"),
                   symbol: conflicts.isEmpty && risks.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                   tint: conflicts.isEmpty && risks.isEmpty ? Lune.lagoon : Lune.warning) {
                ConflictList(conflicts: conflicts)
                ForEach(risks) { r in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.title ?? String(localized: "Outdoor plan")) may be rained out").font(.subheadline.weight(.semibold))
                            Text([r.date.flatMap(ISO8601.parse).map(AIFormat.day), r.summary, r.rainProbability.map { String(localized: "\($0)% chance of rain") }]
                                .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "cloud.rain.fill").foregroundStyle(Lune.info) }
                }
            }
        }
    }
}

struct ConflictList: View {
    let conflicts: [AIConflict]
    var body: some View {
        ForEach(conflicts) { c in
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.message).font(.subheadline)
                    if let s = c.suggestion { Text(s).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: symbol(c)).foregroundStyle(color(c))
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func symbol(_ c: AIConflict) -> String {
        switch c.type {
        case "overlap": "rectangle.on.rectangle.angled"
        case "travel_time": "figure.walk.motion"
        case "opening_hours": "clock.badge.exclamationmark"
        case "overloaded_day": "calendar.badge.exclamationmark"
        default: "exclamationmark.triangle.fill"
        }
    }

    private func color(_ c: AIConflict) -> Color {
        switch c.severity { case "error": Lune.danger; case "info": .secondary; default: Lune.warning }
    }
}

// MARK: - budget_chart

struct BudgetChartComponent: View {
    let component: AIComponent
    @Environment(\.aiContext) private var ctx
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }) private var trips: [Trip]

    var body: some View {
        let plans = component.items(kind: "plan").map(AIPlan.init)
        if !plans.isEmpty {
            ForEach(plans) { plan in
                AICard(title: component.title ?? String(localized: "Budget"), subtitle: plan.title, symbol: "chart.pie.fill", tint: Lune.gold) {
                    PlanBudgetView(budget: plan.budget)
                }
            }
        } else if let trip = trips.first(where: { $0.id == (component.tripID ?? ctx.contextTripID) }) {
            AICard(title: component.title ?? String(localized: "Budget"), subtitle: trip.title, symbol: "chart.pie.fill", tint: Lune.gold) {
                TripBudgetSnapshot(trip: trip)
            }
        }
    }
}

/// Money for a researched plan, as the server reports it: what is checked, what is only reported, what may add
/// taxes and what has no price yet. Nothing is estimated; orientative figures appear apart only when asked for.
struct PlanBudgetView: View {
    let budget: AIPlanBudget

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Priced so far").font(.caption).foregroundStyle(.secondary)
                    if budget.isMixedCurrency {
                        Text("Mixed currencies").font(.title3.weight(.bold))
                    } else if let total = budget.totalKnown {
                        Text(AIFormat.money(total, budget.currency)).font(.display(28)).monospacedDigit()
                    } else {
                        Text("No prices yet").font(.headline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let b = budget.budget {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Budget").font(.caption).foregroundStyle(.secondary)
                        Text(AIFormat.money(b, budget.currency == "mixed" ? nil : budget.currency)).font(.headline).monospacedDigit()
                    }
                }
            }
            if let reported = budget.reportedSubtotal, reported > 0, let verified = budget.verifiedSubtotal {
                Text("\(AIFormat.money(verified, budget.currency)) checked with providers · \(AIFormat.money(reported, budget.currency)) reported, not re-checked")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let b = budget.budget, let total = budget.totalKnown, !budget.isMixedCurrency, b > 0 {
                Gauge(value: min(total, b * 1.5), in: 0...(b * 1.5)) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
                    .tint(statusColor)
                    .accessibilityLabel(Text("Priced total compared with budget"))
                statusLabel
            }
            let items = budget.items
            if !items.isEmpty {
                Chart(items) { item in
                    BarMark(x: .value("Amount", item.amount), y: .value("Item", item.title))
                        .foregroundStyle(by: .value("Category", item.isTransport ? String(localized: "Transport") : String(localized: "Accommodation")))
                        .annotation(position: .trailing) {
                            Text(AIFormat.money(item.amount, item.currency)).font(.caption2).foregroundStyle(.secondary)
                        }
                }
                .chartForegroundStyleScale([String(localized: "Transport"): BudgetCategory.transport.color,
                                            String(localized: "Accommodation"): BudgetCategory.accommodation.color])
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.caption2) } }
                .frame(height: CGFloat(items.count) * 38 + 30)
                .accessibilityLabel(Text("Price breakdown"))
                VStack(spacing: 8) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Circle().fill(item.isTransport ? BudgetCategory.transport.color : BudgetCategory.accommodation.color)
                                .frame(width: 8, height: 8).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
                                if item.taxesMayBeExtra {
                                    Text("Taxes and fees may be extra").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let level = item.level { EvidenceBadge(level: level) } else if let v = item.verification { VerificationBadge(verification: v) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !budget.unknown.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Not priced yet").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(budget.unknown, id: \.self) { u in
                        Label(u, systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !budget.planningEstimates.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Orientative estimates (not included above)").font(.caption.weight(.semibold)).foregroundStyle(Lune.gold)
                    ForEach(budget.planningEstimates, id: \.self) { e in
                        HStack {
                            Label(e.label, systemImage: "function").font(.caption)
                            Spacer()
                            Text("≈ \(AIFormat.money(e.amount, e.currency))").font(.caption).monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            if let note = budget.note { Text(note).font(.caption2).foregroundStyle(.tertiary) }
        }
    }

    private var statusColor: Color {
        switch budget.status {
        case .over, .likelyOver: Lune.warning
        case .within: Lune.lagoon
        default: Lune.accent
        }
    }

    @ViewBuilder private var statusLabel: some View {
        let pending = budget.unknown.count + budget.taxesPending.count
        switch budget.status {
        case .within:
            Label("Within budget: every item has a checked price", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(Lune.lagoon)
        case .over, .likelyOver:
            if let gap = budget.gap {
                Label(budget.status == .over ? String(localized: "\(AIFormat.money(-gap, budget.currency)) over budget")
                                             : String(localized: "About \(AIFormat.money(-gap, budget.currency)) over budget (some prices not re-checked)"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Lune.warning)
            }
        case .withinSoFar:
            Label(String(localized: "Priced items fit, but \(pending) item(s) are still pending, so the full cost isn't known yet"),
                  systemImage: "hourglass")
                .font(.caption.weight(.semibold)).foregroundStyle(Lune.accent)
        case .undetermined, .noBudget:
            EmptyView()
        }
    }
}

/// Budget of an existing trip from its own itinerary prices (no conversion; other currencies are listed apart).
struct TripBudgetSnapshot: View {
    let trip: Trip

    private struct Slice: Identifiable { let category: BudgetCategory; let amount: Double; var id: String { category.rawValue } }

    var body: some View {
        let priced = trip.liveEvents.filter { $0.priceAmount != nil && $0.status != .cancelled }
        let same = priced.filter { ($0.priceCurrency ?? trip.currency) == trip.currency }
        let other = priced.filter { ($0.priceCurrency ?? trip.currency) != trip.currency }
        let slices = Dictionary(grouping: same, by: { $0.kind.budgetCategory })
            .map { Slice(category: $0.key, amount: $0.value.compactMap(\.priceAmount).reduce(0, +)) }
            .sorted { $0.amount > $1.amount }
        let total = slices.map(\.amount).reduce(0, +)
        VStack(alignment: .leading, spacing: 12) {
            if slices.isEmpty {
                Text("No prices in this itinerary yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 16) {
                    Chart(slices) { s in
                        SectorMark(angle: .value("Amount", s.amount), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(s.category.color)
                            .cornerRadius(4)
                    }
                    .frame(width: 110, height: 110)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Planned").font(.caption).foregroundStyle(.secondary)
                        Text(AIFormat.money(total, trip.currency)).font(.display(24)).monospacedDigit()
                        if let b = trip.budgetTotal {
                            Text("of \(AIFormat.money(b, trip.currency)) budget").font(.caption).foregroundStyle(total > b ? Lune.warning : .secondary)
                        }
                    }
                }
                ForEach(slices) { s in
                    HStack {
                        Label { Text(s.category.label) } icon: { Image(systemName: s.category.symbol).foregroundStyle(s.category.color) }
                        Spacer()
                        Text(AIFormat.money(s.amount, trip.currency)).monospacedDigit()
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
            if !other.isEmpty {
                Text("\(other.count) items priced in other currencies aren't included.").font(.caption).foregroundStyle(.secondary)
            }
            Text("From prices saved in your itinerary.").font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - day_timeline

struct DayTimelineComponent: View {
    let component: AIComponent
    @ScaledMetric(relativeTo: .caption) private var timeWidth: CGFloat = 54
    @Environment(\.aiContext) private var ctx
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<Trip> { !$0.isRemoved }) private var trips: [Trip]

    private var trip: Trip? {
        let id = component.tripID ?? ctx.contextTripID
        return trips.first { $0.id == id }
    }

    private var day: Date? { component.date.flatMap { ISO8601.parse(String($0.prefix(10))) } }

    /// The item's calendar day in its own time zone ("2027-03-13"), so a Tokyo dinner isn't shown on the wrong day.
    private func localDay(_ date: Date, _ tz: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: tz).year().month().day())
    }

    var body: some View {
        if let trip, let day, let key = component.date.map({ String($0.prefix(10)) }) {
            let events = trip.liveEvents.filter { e in
                guard let s = e.startAt else { return false }
                if localDay(s, e.timeZone) == key { return true }
                guard e.kind == .stay, let end = e.endAt else { return false }
                return localDay(s, e.timeZone) < key && localDay(end, e.timeZone) > key  // staying overnight
            }
            AICard(title: component.title ?? AIFormat.day(day), subtitle: trip.title, symbol: "calendar.day.timeline.left", tint: Lune.accent) {
                if events.isEmpty {
                    Text("Nothing planned for this day yet.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(events.enumerated()), id: \.element.id) { i, e in
                            HStack(alignment: .top, spacing: 12) {
                                Text(e.startAt.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: e.timeZone)) } ?? "")
                                    .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: timeWidth, alignment: .trailing)
                                VStack(spacing: 0) {
                                    CategoryIcon(kind: e.kind, size: 30)
                                    if i < events.count - 1 { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 2).frame(minHeight: 18) }
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(e.title).font(.subheadline.weight(.semibold))
                                    if let place = e.location?.name, place != e.title { Text(place).font(.caption).foregroundStyle(.secondary) }
                                    HStack(spacing: 6) {
                                        StatusBadge(status: e.status)
                                        if e.indoor == true { Pill(text: "Indoor", systemImage: "house.fill") }
                                    }
                                }
                                .padding(.bottom, 12)
                                Spacer(minLength: 0)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Button { appState.openTrip(trip.id) } label: { Label("Open in trip", systemImage: "arrow.right.circle").frame(maxWidth: .infinity) }
                    .buttonStyle(.luneQuiet)
            }
        }
    }
}
