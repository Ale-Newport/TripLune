import Charts
import SwiftUI

// MARK: - price_calendar

/// Flexible dates: one card per destination with the fare for each departure day and the cheapest highlighted.
struct PriceCalendarComponent: View {
    let component: AIComponent
    @Environment(\.assistantSend) private var send

    private var calendars: [AIPriceCalendar] { component.items.map(AIPriceCalendar.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            if calendars.count > 1 { ranking }
            ForEach(calendars) { calendar in card(calendar) }
        }
    }

    private var ranking: some View {
        AICard(title: component.title ?? String(localized: "Cheapest dates by destination"),
               subtitle: String(localized: "Whole round trip for everyone"), symbol: "calendar.badge.clock", tint: Lune.accent) {
            VStack(spacing: 8) {
                ForEach(Array(calendars.enumerated()), id: \.element.id) { index, calendar in
                    if let best = calendar.cheapest {
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.caption.weight(.bold)).monospacedDigit()
                                .frame(width: 22, height: 22).background(Lune.accent.opacity(0.14), in: .circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(calendar.destinationName).font(.subheadline.weight(.semibold))
                                if let d = best.date {
                                    Text(d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(AIFormat.money(best.amount, best.currency ?? calendar.currency)).font(.headline).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func card(_ calendar: AIPriceCalendar) -> some View {
        let days = calendar.days
        let best = calendar.cheapest
        return AICard(title: "\(calendar.origin) → \(calendar.destinationName)",
                      subtitle: String(localized: "\(calendar.nights) nights · \(calendar.adults) traveller(s)"),
                      symbol: "airplane.departure", tint: EventKind.flight.color) {
            VStack(alignment: .leading, spacing: 10) {
                if let best {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cheapest").font(.caption).foregroundStyle(.secondary)
                            Text(AIFormat.money(best.amount, best.currency ?? calendar.currency)).font(.display(26)).monospacedDigit()
                        }
                        Spacer()
                        if let level = best.level { EvidenceBadge(level: level) }
                    }
                }
                Chart(days) { day in
                    if let date = day.date {
                        BarMark(x: .value("Departure", date, unit: .day), y: .value("Fare", day.amount))
                            .foregroundStyle(day.id == best?.id ? Lune.accent : (day.withinCap ? Lune.lagoon.opacity(0.55) : Color.secondary.opacity(0.3)))
                            .cornerRadius(3)
                    }
                    if let cap = calendar.maxPrice {
                        RuleMark(y: .value("Your limit", cap))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine(); AxisValueLabel().font(.caption2) } }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.caption2) } }
                .frame(height: 150)
                .accessibilityLabel(Text("Fares by departure day"))
                if let best, let d = best.date {
                    Button {
                        send(String(localized: "Flights from \(calendar.origin) to \(calendar.destinationName) on \(d.formatted(date: .long, time: .omitted)) for \(calendar.adults)"))
                    } label: {
                        Label("See flights on \(d.formatted(.dateTime.weekday(.wide).day().month(.wide)))", systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Lune.accent)
                }
                if let basis = calendar.basis { Text(basis).font(.caption2).foregroundStyle(.secondary) }
                if let note = calendar.note { Text(note).font(.caption2).foregroundStyle(.tertiary) }
            }
        }
    }
}

// MARK: - airport_comparison

/// Arrival airports for each leg of a plan: cheapest fare next to the time it takes to reach the destination.
struct AirportComparisonComponent: View {
    let component: AIComponent

    var body: some View {
        ForEach(component.items(kind: "plan").map(AIPlan.init)) { plan in
            ForEach(plan.legs.filter { $0.airportMatrix.count > 1 }) { leg in
                AICard(title: component.title ?? String(localized: "Which airport?"),
                       subtitle: "\(leg.from) → \(leg.to)", symbol: "airplane.arrival", tint: EventKind.flight.color) {
                    let rows = leg.airportMatrix
                    let fastest = rows.compactMap(\.accessMinutes).min()
                    VStack(spacing: 10) {
                        ForEach(rows) { row in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(row.from) → \(row.to)").font(.subheadline.weight(.semibold)).monospaced()
                                    if let minutes = row.accessMinutes {
                                        Label("≈ \(minutes) min to \(leg.to)", systemImage: minutes == fastest ? "hare.fill" : "clock")
                                            .font(.caption).foregroundStyle(minutes == fastest ? Lune.lagoon : .secondary)
                                    }
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(AIFormat.money(row.cheapest, row.currency)).font(.headline).monospacedDigit()
                                    if row.id == rows.first?.id {
                                        Text("Cheapest fare").font(.caption2.weight(.semibold)).foregroundStyle(Lune.accent)
                                    }
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Text("Travel time to the destination is an estimate and its fare is not included.")
                            .font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
