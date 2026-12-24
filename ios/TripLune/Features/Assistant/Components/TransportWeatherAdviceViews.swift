import SwiftUI

// MARK: - transport_options

struct TransportOptionsComponent: View {
    let component: AIComponent

    private var itineraries: [AITransport] { component.items(kind: "transport").map(AITransport.init) }
    private var offers: [AIOffer] { component.items(kind: "offer").map(AIOffer.init) }

    var body: some View {
        AICard(title: component.title ?? routeTitle ?? String(localized: "Getting there"),
               subtitle: String(localized: "Timetables from open data · fares on the operator's site"),
               symbol: "tram.fill", tint: EventKind.train.color) {
            ForEach(itineraries) { TransportItineraryRow(item: $0) }
            ForEach(offers.filter { !$0.isLinkOnly && $0.category == "flight" }) { FlightOfferCard(offer: $0) }
            LinkOnlyOffers(offers: offers.filter(\.isLinkOnly))
        }
    }

    private var routeTitle: String? {
        guard let first = itineraries.first, let a = first.from, let b = first.to else { return nil }
        return "\(a) → \(b)"
    }
}

struct TransportItineraryRow: View {
    let item: AITransport
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let d = item.departure, let a = item.arrival, !item.isEstimate {
                    Text("\(AIFormat.time(d)) – \(AIFormat.time(a))").font(.title3.weight(.semibold)).monospacedDigit()
                } else if let m = item.durationMinutes {
                    Text(item.isEstimate ? "≈ \(AIFormat.duration(m))" : AIFormat.duration(m)).font(.title3.weight(.semibold))
                }
                Spacer()
                if let m = item.durationMinutes, item.departure != nil, !item.isEstimate {
                    Text(AIFormat.duration(m)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            // Legs as a chain of mode chips.
            FlowLayout(spacing: 6) {
                ForEach(Array(item.rideLegs.enumerated()), id: \.offset) { i, leg in
                    HStack(spacing: 4) {
                        Image(systemName: leg.symbol)
                        Text([leg.line, leg.operatorName ?? leg.modeLabel].compactMap { $0 }.first ?? leg.modeLabel)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .foregroundStyle(EventKind.train.color)
                    .background(EventKind.train.color.opacity(0.12), in: .capsule)
                    if i < item.rideLegs.count - 1 {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
            }
            HStack(spacing: 10) {
                if let t = item.transfers, !item.isEstimate {
                    Label(t == 0 ? String(localized: "No changes") : String(localized: "\(t) changes"), systemImage: "arrow.triangle.swap")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !item.operators.isEmpty {
                    Text(item.operators.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let note = item.note {
                Label(note, systemImage: item.isEstimate ? "function" : "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if item.isEstimate {
                    Pill(text: "Estimate", systemImage: "function", tint: Lune.gold)
                } else if let v = item.verification {
                    VerificationBadge(verification: v)
                        .accessibilityHint(Text(v == .live ? "Real-time timetable" : "Scheduled timetable"))
                }
                Text(item.source.map(AIOffer.prettyProvider) ?? "").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if let url = item.bookingURL {
                    Button {
                        openURL(url)
                    } label: {
                        Label(item.isEstimate ? "Compare routes" : "Fares & tickets", systemImage: "ticket")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.luneQuiet)
                }
            }
            if !item.isEstimate {
                Text("Fare not included — prices are on the operator's site.").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - weather

struct WeatherComponent: View {
    let component: AIComponent

    var body: some View {
        ForEach(component.items(kind: "weather").map(AIWeather.init)) { w in
            AICard(title: component.title ?? w.place.map { String(localized: "Weather in \($0)") } ?? String(localized: "Weather"),
                   subtitle: w.isClimate ? String(localized: "Typical weather from past years — not a forecast") : String(localized: "Forecast"),
                   symbol: w.isClimate ? "chart.line.uptrend.xyaxis" : "cloud.sun.fill", tint: Lune.lagoon) {
                WeatherStrip(days: w.days, isClimate: w.isClimate)
                if let a = w.attribution { Text(a).font(.caption2).foregroundStyle(.tertiary) }
            }
        }
    }
}

/// Horizontal day-by-day weather. Climate outlooks are labelled as typical weather, never as a forecast.
struct WeatherStrip: View {
    let days: [AIWeatherDay]
    var isClimate: Bool
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth: CGFloat = 56

    var body: some View {
        if days.isEmpty {
            Text("No weather data for these dates.").font(.caption).foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(days) { d in
                        VStack(spacing: 6) {
                            Text(d.day.map { $0.formatted(.dateTime.weekday(.abbreviated)) } ?? d.date).font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Image(systemName: d.symbol).symbolRenderingMode(.multicolor).font(.title3).frame(height: 26)
                            if let hi = d.tempMax { Text(AIFormat.temperature(hi)).font(.subheadline.weight(.semibold)) }
                            if let lo = d.tempMin { Text(AIFormat.temperature(lo)).font(.caption).foregroundStyle(.secondary) }
                            if let p = d.precipitationProbability {
                                Text("\(p)%").font(.caption2.weight(.semibold)).foregroundStyle(p >= 60 ? Lune.info : .secondary)
                            } else if let mm = d.precipitationMM, mm > 0 {
                                Text("\(mm.formatted(.number.precision(.fractionLength(0...1)))) mm").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: tileWidth)
                        .padding(.vertical, 10)
                        .background(d.isWet ? Lune.info.opacity(0.08) : Color.primary.opacity(0.03), in: .rect(cornerRadius: 14, style: .continuous))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(accessibility(d)))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func accessibility(_ d: AIWeatherDay) -> String {
        var parts = [d.day.map(AIFormat.day) ?? d.date]
        if isClimate { parts.append(String(localized: "typical")) }
        if let s = d.summary { parts.append(s) }
        if let hi = d.tempMax { parts.append(String(localized: "high \(AIFormat.temperature(hi))")) }
        if let lo = d.tempMin { parts.append(String(localized: "low \(AIFormat.temperature(lo))")) }
        if let p = d.precipitationProbability { parts.append(String(localized: "\(p)% chance of rain")) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - travel_advice

struct TravelAdviceComponent: View {
    let component: AIComponent

    var body: some View {
        ForEach(component.items(kind: "advice").map(AIAdvice.init)) { AdviceCard(advice: $0) }
    }
}

private struct AdviceCard: View {
    let advice: AIAdvice
    @State private var expanded: Set<String> = []
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "building.columns.fill").font(.headline).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(Lune.atlas.gradient, in: .rect(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Official travel advice: \(advice.country)").font(.luneHeadline)
                    Text(advice.source ?? "GOV.UK Foreign travel advice (FCDO)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Label("Written for \(advice.audience ?? "British nationals"). Entry rules for your nationality may differ — check your own government's advice too.",
                  systemImage: "person.text.rectangle")
                .font(.caption).foregroundStyle(.secondary)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Lune.atlas.opacity(0.08), in: .rect(cornerRadius: 12, style: .continuous))

            if let updated = advice.updatedAt {
                Text("Updated \(updated.formatted(date: .long, time: .omitted))").font(.caption.weight(.semibold))
            }
            if let change = advice.changeDescription { Text(change).font(.caption).foregroundStyle(.secondary) }
            if !advice.alerts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(advice.alerts, id: \.self) { a in
                        Label(a.replacingOccurrences(of: "_", with: " ").capitalized, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Lune.warning)
                    }
                }
            }
            VStack(spacing: 0) {
                ForEach(advice.parts) { part in
                    DisclosureGroup(isExpanded: binding(part.slug)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(part.text).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                            if let url = part.url {
                                Button("Read this section on GOV.UK") { openURL(url) }.font(.caption.weight(.semibold))
                            }
                        }
                        .padding(.vertical, 6)
                    } label: {
                        Text(part.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    }
                    .padding(.vertical, 6)
                    if part.id != advice.parts.last?.id { Divider() }
                }
            }
            if let url = advice.url {
                Button {
                    openURL(url)
                } label: {
                    Label("Read the full advice on GOV.UK", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity)
                }
                .buttonStyle(.luneQuiet)
            }
            if let licence = advice.licence { Text(licence).font(.caption2).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard()
    }

    private func binding(_ slug: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(slug) }, set: { if $0 { expanded.insert(slug) } else { expanded.remove(slug) } })
    }
}
